import Foundation
import CryptoKit
import Combine

/// Zero-dependency scrobbling service supporting both **ListenBrainz** (single token)
/// and **Last.fm** (API Key + Secret + Session Key with MD5 signature) across all 3 apps.
@MainActor
final class ScrobbleService: ObservableObject {
    @Published private(set) var lastStatus: String = "Idle"
    @Published private(set) var scrobbledCount: Int = 0

    private let settings: AppSettings

    init(settings: AppSettings) {
        self.settings = settings
    }

    func scrobble(_ event: ListeningPlayEvent) {
        let title = event.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let artist = event.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !artist.isEmpty else { return }

        if settings.listenBrainzEnabled {
            let token = settings.listenBrainzToken.trimmingCharacters(in: .whitespacesAndNewlines)
            if !token.isEmpty {
                Task.detached(priority: .utility) { [weak self] in
                    let ok = await Self.submitListenBrainz(event: event, token: token)
                    await MainActor.run { [weak self] in
                        guard let self else { return }
                        if ok {
                            self.scrobbledCount += 1
                            self.lastStatus = "ListenBrainz ✓ \(title)"
                        } else {
                            self.lastStatus = "ListenBrainz failed"
                        }
                    }
                }
            }
        }

        if settings.lastFmEnabled {
            let apiKey = settings.lastFmApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            let apiSecret = settings.lastFmApiSecret.trimmingCharacters(in: .whitespacesAndNewlines)
            let sessionKey = settings.lastFmSessionKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if !apiKey.isEmpty && !apiSecret.isEmpty && !sessionKey.isEmpty {
                Task.detached(priority: .utility) { [weak self] in
                    let ok = await Self.submitLastFm(event: event, apiKey: apiKey, apiSecret: apiSecret, sessionKey: sessionKey)
                    await MainActor.run { [weak self] in
                        guard let self else { return }
                        if ok {
                            self.scrobbledCount += 1
                            self.lastStatus = "Last.fm ✓ \(title)"
                        } else {
                            self.lastStatus = "Last.fm failed"
                        }
                    }
                }
            }
        }
    }

    // MARK: - ListenBrainz API

    nonisolated static func submitListenBrainz(event: ListeningPlayEvent, token: String) async -> Bool {
        guard let url = URL(string: "https://api.listenbrainz.org/1/submit-listens") else { return false }
        var trackMeta: [String: Any] = [
            "artist_name": event.artist,
            "track_name": event.title,
            "additional_info": [
                "submission_client": "Auralis",
                "media_player": event.source ?? "YouTube Music"
            ]
        ]
        if !event.album.isEmpty {
            trackMeta["release_name"] = event.album
        }
        let body: [String: Any] = [
            "listen_type": "single",
            "payload": [
                [
                    "listened_at": Int(event.playedAt.timeIntervalSince1970),
                    "track_metadata": trackMeta
                ]
            ]
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return false }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 12
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Token \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("Auralis-macOS/1.1", forHTTPHeaderField: "User-Agent")
        req.httpBody = data

        guard let (_, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse else {
            return false
        }
        return (200...299).contains(http.statusCode)
    }

    // MARK: - Last.fm API (MD5 Signed Form POST)

    nonisolated static func lastFmSignature(params: [String: String], secret: String) -> String {
        let sorted = params.keys.sorted()
        var sigInput = ""
        for k in sorted where k != "format" && k != "callback" {
            sigInput += k + (params[k] ?? "")
        }
        sigInput += secret
        let digest = Insecure.MD5.hash(data: Data(sigInput.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static func submitLastFm(
        event: ListeningPlayEvent,
        apiKey: String,
        apiSecret: String,
        sessionKey: String
    ) async -> Bool {
        guard let url = URL(string: "https://ws.audioscrobbler.com/2.0/") else { return false }
        var params: [String: String] = [
            "method": "track.scrobble",
            "artist": event.artist,
            "track": event.title,
            "timestamp": String(Int(event.playedAt.timeIntervalSince1970)),
            "api_key": apiKey,
            "sk": sessionKey
        ]
        if !event.album.isEmpty {
            params["album"] = event.album
        }
        params["api_sig"] = lastFmSignature(params: params, secret: apiSecret)
        params["format"] = "json"

        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?")
        let formBody = params.keys.sorted().compactMap { k -> String? in
            guard let v = params[k],
                  let ek = k.addingPercentEncoding(withAllowedCharacters: allowed),
                  let ev = v.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
            return "\(ek)=\(ev)"
        }.joined(separator: "&")

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 12
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue("Auralis-macOS/1.1", forHTTPHeaderField: "User-Agent")
        req.httpBody = Data(formBody.utf8)

        guard let (_, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse else {
            return false
        }
        return (200...299).contains(http.statusCode)
    }
}
