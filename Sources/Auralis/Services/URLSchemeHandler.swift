import Foundation

/// Parsed command from an `auralis://` custom URL scheme.
enum AuralisURLCommand: Equatable {
    case play
    case pause
    case playPause
    case next
    case previous
    case volume(Double)
    case source(MusicSource)
    case mood(String)
    case ambient(String)
    case duck(Bool?)
    case nightMode(Bool?)
    case peqToggle
    case peqProfile(String)
    case peqImportShare(String)
    case focusStart(minutes: Int)
    case focusStop
    case lyrics
    case desktopLyrics
    case library(LibraryManagerTab)
    case stats
    case show
}

enum AuralisURLParser {
    /// Parses `auralis://...` URLs cleanly into typed actions for Shortcuts, Raycast, Notion, or Terminal `open`.
    nonisolated static func parse(_ url: URL) -> AuralisURLCommand? {
        guard url.scheme?.lowercased() == "auralis" else { return nil }
        let host = (url.host ?? "").lowercased()
        let parts = url.pathComponents
            .filter { $0 != "/" && !$0.isEmpty }
            .map { $0.removingPercentEncoding ?? $0 }

        var query: [String: String] = [:]
        if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let items = comps.queryItems {
            for item in items {
                query[item.name.lowercased()] = item.value ?? ""
            }
        }

        let firstArg = parts.first

        func parseBool(_ raw: String?) -> Bool? {
            guard let r = raw?.lowercased(), !r.isEmpty else { return nil }
            if r == "true" || r == "1" || r == "on" { return true }
            if r == "false" || r == "0" || r == "off" { return false }
            return nil
        }

        switch host {
        case "play": return .play
        case "pause": return .pause
        case "playpause", "toggle": return .playPause
        case "next": return .next
        case "prev", "previous": return .previous
        case "volume", "vol":
            let raw = firstArg ?? query["value"]
            if let raw, let v = Double(raw), v.isFinite {
                return .volume(min(max(v, 0), 100))
            }
            return nil
        case "source", "app":
            let raw = (firstArg ?? query["app"] ?? "").lowercased()
            switch raw {
            case "yt", "ytm", "youtube", "youtubemusic": return .source(.youtubeMusic)
            case "spotify": return .source(.spotify)
            case "apple", "music", "applemusic": return .source(.appleMusic)
            case "tidal": return .source(.tidal)
            case "local", "files", "lossless", "localfiles": return .source(.localFiles)
            default: return nil
            }
        case "mood":
            let raw = firstArg ?? query["name"] ?? query["id"] ?? ""
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : .mood(trimmed)
        case "ambient":
            let raw = firstArg ?? query["scene"] ?? (query["off"] == "true" ? "off" : "")
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : .ambient(trimmed)
        case "duck":
            return .duck(parseBool(firstArg ?? query["enabled"]))
        case "night", "nightmode":
            return .nightMode(parseBool(firstArg ?? query["enabled"]))
        case "peq", "eq":
            let sub = (firstArg ?? "").lowercased()
            if let data = query["data"], !data.isEmpty {
                return .peqImportShare(data)
            }
            if sub == "profile", let name = query["name"], !name.isEmpty {
                return .peqProfile(name)
            }
            if let name = query["name"], !name.isEmpty {
                return .peqProfile(name)
            }
            return .peqToggle
        case "focus":
            let sub = (firstArg ?? query["action"] ?? "start").lowercased()
            if sub == "stop" || sub == "cancel" { return .focusStop }
            let mins = max(1, min(180, Int(query["minutes"] ?? "25") ?? 25))
            return .focusStart(minutes: mins)
        case "lyrics": return .lyrics
        case "desktop-lyrics", "desktoplyrics": return .desktopLyrics
        case "library":
            switch (firstArg ?? "").lowercased() {
            case "bookmarks", "bookmark": return .library(.bookmarks)
            case "moods", "mood": return .library(.moods)
            default: return .library(.memories)
            }
        case "stats": return .stats
        case "show", "open", "": return .show
        default: return nil
        }
    }
}
