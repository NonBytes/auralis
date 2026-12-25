import Foundation
import Network
import Combine

/// Parsed and validated HTTP request header frame used by `LocalAPIServer`.
struct LocalAPIRequest: Equatable {
    let method: String
    let target: String
    let headers: [String: String]
}

struct LocalAPIParseError: Error, Equatable {
    let statusCode: Int
    let message: String
}

/// Pure, testable security validators for the localhost HTTP API.
enum LocalAPISecurity {
    nonisolated static let maxRequestBytes = 8_192
    nonisolated static let maxURILength = 2_048
    nonisolated static let maxHeaderCount = 32
    nonisolated static let rateLimitMaxRequests = 60
    nonisolated static let rateLimitWindowSeconds: TimeInterval = 10.0

    /// Parses raw HTTP/1.x request bytes (up to header terminator `\r\n\r\n`).
    /// Returns `.failure(LocalAPIParseError)` on malformed or oversized input.
    nonisolated static func parseRequest(_ raw: String) -> Result<LocalAPIRequest, LocalAPIParseError> {
        guard let headerEnd = raw.range(of: "\r\n\r\n") else {
            return .failure(LocalAPIParseError(statusCode: 400, message: "Incomplete HTTP headers"))
        }
        let headerBlock = raw[..<headerEnd.lowerBound]
        let lines = headerBlock.split(separator: "\r\n", omittingEmptySubsequences: false)
        guard let requestLine = lines.first else {
            return .failure(LocalAPIParseError(statusCode: 400, message: "Empty request"))
        }
        let reqParts = requestLine.split(separator: " ", omittingEmptySubsequences: false)
        guard reqParts.count == 3 else {
            return .failure(LocalAPIParseError(statusCode: 400, message: "Malformed request line"))
        }
        let method = String(reqParts[0]).uppercased()
        let target = String(reqParts[1])
        let version = String(reqParts[2]).uppercased()

        guard version == "HTTP/1.1" || version == "HTTP/1.0" else {
            return .failure(LocalAPIParseError(statusCode: 400, message: "Unsupported HTTP version"))
        }
        guard target.count <= maxURILength else {
            return .failure(LocalAPIParseError(statusCode: 414, message: "URI too long"))
        }
        guard target.hasPrefix("/"), !target.hasPrefix("//"),
              !target.contains("\\"),
              target.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7F }) else {
            return .failure(LocalAPIParseError(statusCode: 400, message: "Invalid request target"))
        }
        guard lines.count - 1 <= maxHeaderCount else {
            return .failure(LocalAPIParseError(statusCode: 400, message: "Too many headers"))
        }

        var headers: [String: String] = [:]
        headers.reserveCapacity(lines.count - 1)
        for line in lines.dropFirst() {
            guard !line.isEmpty else { continue }
            guard let colon = line.firstIndex(of: ":") else {
                return .failure(LocalAPIParseError(statusCode: 400, message: "Malformed header"))
            }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let val = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else {
                return .failure(LocalAPIParseError(statusCode: 400, message: "Empty header name"))
            }
            // Reject duplicate security-sensitive headers (prevents header smuggling).
            if headers[key] != nil,
               key == "host" || key == "authorization" || key == "x-auralis-token" || key == "origin" || key == "sec-fetch-site" {
                return .failure(LocalAPIParseError(statusCode: 400, message: "Duplicate header"))
            }
            headers[key] = val
        }

        return .success(LocalAPIRequest(method: method, target: target, headers: headers))
    }

    /// Blocks DNS rebinding and browser-initiated cross-site requests.
    nonisolated static func validateOriginAndHost(headers: [String: String], port: Int) -> (Int, String)? {
        // Reject any browser Origin header (blocks CSRF / web-page-to-localhost attacks).
        if headers["origin"] != nil {
            return (403, "Cross-origin browser requests are blocked")
        }
        if let fetchSite = headers["sec-fetch-site"]?.lowercased(), fetchSite != "none" {
            return (403, "Cross-site fetch requests are blocked")
        }

        // Strict Host allow-list (blocks DNS rebinding attacks).
        guard let host = headers["host"]?.lowercased(), !host.isEmpty else {
            return (403, "Missing Host header")
        }
        let allowed: Set<String> = [
            "127.0.0.1:\(port)",
            "localhost:\(port)",
            "[::1]:\(port)",
            "127.0.0.1",
            "localhost",
            "[::1]"
        ]
        guard allowed.contains(host) else {
            return (403, "Forbidden Host header")
        }
        return nil
    }

    /// Extracts bearer token from `Authorization: Bearer <token>` or `X-Auralis-Token: <token>`.
    nonisolated static func extractToken(from headers: [String: String]) -> String? {
        if let auth = headers["authorization"] {
            let trimmed = auth.trimmingCharacters(in: .whitespaces)
            if trimmed.lowercased().hasPrefix("bearer ") {
                let candidate = String(trimmed.dropFirst(7)).trimmingCharacters(in: .whitespaces)
                return candidate.isEmpty ? nil : candidate
            }
        }
        if let custom = headers["x-auralis-token"]?.trimmingCharacters(in: .whitespaces), !custom.isEmpty {
            return custom
        }
        return nil
    }

    /// Constant-time UTF-8 equality check to prevent timing side-channel leaks.
    nonisolated static func constantTimeEquals(_ a: String, _ b: String) -> Bool {
        let aBytes = Array(a.utf8)
        let bBytes = Array(b.utf8)
        var diff: UInt8 = UInt8(truncatingIfNeeded: aBytes.count ^ bBytes.count)
        let count = max(aBytes.count, bBytes.count)
        for i in 0..<count {
            let x = i < aBytes.count ? aBytes[i] : 0
            let y = i < bBytes.count ? bBytes[i] : 0
            diff |= x ^ y
        }
        return aBytes.count == bBytes.count && diff == 0
    }

    nonisolated static func isAuthorized(headers: [String: String], expectedToken: String) -> Bool {
        guard !expectedToken.isEmpty, let provided = extractToken(from: headers) else {
            return false
        }
        return constantTimeEquals(provided, expectedToken)
    }

    nonisolated static func reasonPhrase(for statusCode: Int) -> String {
        switch statusCode {
        case 200: return "OK"
        case 400: return "Bad Request"
        case 401: return "Unauthorized"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 405: return "Method Not Allowed"
        case 413: return "Payload Too Large"
        case 414: return "URI Too Long"
        case 429: return "Too Many Requests"
        case 503: return "Service Unavailable"
        default: return "Error"
        }
    }
}

/// Thread-safe sliding-window rate limiter protecting the API from floods.
private final class LocalAPIRateLimiter: @unchecked Sendable {
    private var lock = os_unfair_lock()
    private var timestamps: [TimeInterval] = []
    private let maxRequests: Int
    private let window: TimeInterval

    init(maxRequests: Int, window: TimeInterval) {
        self.maxRequests = maxRequests
        self.window = window
    }

    func allow(now: TimeInterval = Date().timeIntervalSinceReferenceDate) -> Bool {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        let cutoff = now - window
        timestamps.removeAll { $0 < cutoff }
        if timestamps.count >= maxRequests {
            return false
        }
        timestamps.append(now)
        return true
    }
}

/// Ensures connection timeout cancellation and read completion happen at most once.
private final class ConnectionReadState: @unchecked Sendable {
    private var lock = os_unfair_lock()
    private var finished = false
    private var timeoutWork: DispatchWorkItem?
    var buffer = Data()

    func setTimeout(_ work: DispatchWorkItem) {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        if finished {
            work.cancel()
        } else {
            timeoutWork = work
        }
    }

    func finish() -> Bool {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        guard !finished else { return false }
        finished = true
        timeoutWork?.cancel()
        timeoutWork = nil
        return true
    }
}

/// Localhost-only (127.0.0.1) HTTP JSON REST API for Raycast, Apple Shortcuts, Stream Deck, and personal scripts.
/// Disabled by default; hardened with Bearer token auth, Host validation, CSRF/Origin blocking,
/// strict HTTP method enforcement, connection timeouts, and sliding-window rate limiting.
@MainActor
final class LocalAPIServer: ObservableObject {
    @Published private(set) var isRunning: Bool = false
    @Published private(set) var statusLabel: String = "Disabled"

    private let playbackState: PlaybackState
    private let settings: AppSettings
    private let peqStore: PEQStore
    private let dspService: NativeAudioDSPService
    private let abLoop: ABLoopService
    private let focusTimer: FocusTimerService
    private weak var router: PlaybackRouter?
    private weak var ambientService: AmbientSoundService?
    private weak var statsService: ListeningStatsService?
    private weak var trackMemory: TrackMemoryService?
    private weak var moodModeService: MoodModeService?
    private weak var audioDuckService: AudioDuckService?

    private var listener: NWListener?
    private let queue = DispatchQueue(label: "com.nonbytes.auralis.local-api", qos: .utility)
    private nonisolated let rateLimiter = LocalAPIRateLimiter(
        maxRequests: LocalAPISecurity.rateLimitMaxRequests,
        window: LocalAPISecurity.rateLimitWindowSeconds
    )
    private var activePort: Int = 26538
    private var cancellables = Set<AnyCancellable>()

    init(
        playbackState: PlaybackState,
        settings: AppSettings,
        peqStore: PEQStore,
        dspService: NativeAudioDSPService,
        abLoop: ABLoopService,
        focusTimer: FocusTimerService,
        router: PlaybackRouter
    ) {
        self.playbackState = playbackState
        self.settings = settings
        self.peqStore = peqStore
        self.dspService = dspService
        self.abLoop = abLoop
        self.focusTimer = focusTimer
        self.router = router

        Publishers.CombineLatest(settings.$localAPIEnabled, settings.$localAPIPort)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] enabled, port in
                guard let self = self else { return }
                if enabled {
                    self.start(port: port)
                } else {
                    self.stop()
                }
            }
            .store(in: &cancellables)
    }

    func attachExtras(
        ambientService: AmbientSoundService,
        statsService: ListeningStatsService,
        trackMemory: TrackMemoryService,
        moodModeService: MoodModeService? = nil,
        audioDuckService: AudioDuckService? = nil
    ) {
        self.ambientService = ambientService
        self.statsService = statsService
        self.trackMemory = trackMemory
        self.moodModeService = moodModeService
        self.audioDuckService = audioDuckService
    }

    func start(port: Int) {
        stop()
        settings.ensureLocalAPITokenLoaded()
        guard port >= 1024 && port <= 65535, let nwPort = NWEndpoint.Port(rawValue: UInt16(port)) else {
            statusLabel = "Invalid port (1024–65535)"
            return
        }
        activePort = port

        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: nwPort)

        do {
            let newListener = try NWListener(using: params)
            newListener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor [weak self] in
                    guard let self = self else { return }
                    switch state {
                    case .ready:
                        self.isRunning = true
                        self.statusLabel = "Listening on http://127.0.0.1:\(port)"
                    case .failed(let err):
                        self.isRunning = false
                        self.statusLabel = "Error: \(err.localizedDescription)"
                    case .cancelled:
                        self.isRunning = false
                        self.statusLabel = self.settings.localAPIEnabled ? "Stopped" : "Disabled"
                    default:
                        break
                    }
                }
            }

            let boundPort = port
            newListener.newConnectionHandler = { [weak self] connection in
                self?.handleConnection(connection, boundPort: boundPort)
            }

            newListener.start(queue: queue)
            self.listener = newListener
        } catch {
            isRunning = false
            statusLabel = "Failed: \(error.localizedDescription)"
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        isRunning = false
        statusLabel = "Disabled"
    }

    private nonisolated func handleConnection(_ connection: NWConnection, boundPort: Int) {
        connection.start(queue: queue)

        if !rateLimiter.allow() {
            sendJSONResponse(
                connection: connection,
                statusCode: 429,
                body: ["ok": false, "error": "Too many requests"],
                extraHeaders: ["Retry-After": "10"]
            )
            return
        }

        // Guard against slowloris / stalled client connections.
        let readState = ConnectionReadState()
        let timeoutWork = DispatchWorkItem { [weak connection] in
            guard readState.finish() else { return }
            connection?.cancel()
        }
        readState.setTimeout(timeoutWork)
        queue.asyncAfter(deadline: .now() + 3.0, execute: timeoutWork)

        func readNext() {
            let remaining = LocalAPISecurity.maxRequestBytes - readState.buffer.count
            if remaining <= 0 {
                guard readState.finish() else { return }
                sendJSONResponse(
                    connection: connection,
                    statusCode: 413,
                    body: ["ok": false, "error": "Request header too large"]
                )
                return
            }

            connection.receive(minimumIncompleteLength: 1, maximumLength: min(remaining, 4_096)) { [weak self] data, _, isComplete, error in
                guard error == nil else {
                    if readState.finish() { connection.cancel() }
                    return
                }
                if let data = data, !data.isEmpty {
                    readState.buffer.append(data)
                }
                if readState.buffer.count > LocalAPISecurity.maxRequestBytes {
                    guard readState.finish() else { return }
                    self?.sendJSONResponse(
                        connection: connection,
                        statusCode: 413,
                        body: ["ok": false, "error": "Request header too large"]
                    )
                    return
                }

                let terminator = Data([0x0D, 0x0A, 0x0D, 0x0A]) // \r\n\r\n
                if readState.buffer.range(of: terminator) != nil {
                    guard readState.finish() else { return }
                    guard let self = self else {
                        connection.cancel()
                        return
                    }
                    self.processRawRequest(readState.buffer, connection: connection, boundPort: boundPort)
                } else if isComplete {
                    guard readState.finish() else { return }
                    self?.sendJSONResponse(
                        connection: connection,
                        statusCode: 400,
                        body: ["ok": false, "error": "Incomplete HTTP request"]
                    )
                } else {
                    readNext()
                }
            }
        }
        readNext()
    }

    private nonisolated func processRawRequest(_ buffer: Data, connection: NWConnection, boundPort: Int) {
        guard let rawReq = String(data: buffer, encoding: .utf8) else {
            sendJSONResponse(connection: connection, statusCode: 400, body: ["ok": false, "error": "Invalid UTF-8"])
            return
        }

        let request: LocalAPIRequest
        switch LocalAPISecurity.parseRequest(rawReq) {
        case .success(let parsed):
            request = parsed
        case .failure(let err):
            sendJSONResponse(connection: connection, statusCode: err.statusCode, body: ["ok": false, "error": err.message])
            return
        }

        // Only GET and POST are permitted.
        guard request.method == "GET" || request.method == "POST" else {
            sendJSONResponse(
                connection: connection,
                statusCode: 405,
                body: ["ok": false, "error": "Method not allowed"],
                extraHeaders: ["Allow": "GET, POST"]
            )
            return
        }

        if let (code, message) = LocalAPISecurity.validateOriginAndHost(headers: request.headers, port: boundPort) {
            sendJSONResponse(connection: connection, statusCode: code, body: ["ok": false, "error": message])
            return
        }

        Task { @MainActor [weak self] in
            guard let self = self else {
                connection.cancel()
                return
            }

            guard LocalAPISecurity.isAuthorized(headers: request.headers, expectedToken: self.settings.localAPIToken) else {
                self.sendJSONResponse(
                    connection: connection,
                    statusCode: 401,
                    body: ["ok": false, "error": "Unauthorized: valid Bearer token required"],
                    extraHeaders: ["WWW-Authenticate": "Bearer realm=\"Auralis Local API\""]
                )
                return
            }

            let (statusCode, bodyObj, extraHeaders) = self.routeRequest(method: request.method, target: request.target)
            self.sendJSONResponse(
                connection: connection,
                statusCode: statusCode,
                body: bodyObj,
                extraHeaders: extraHeaders
            )
        }
    }

    private nonisolated func sendJSONResponse(
        connection: NWConnection,
        statusCode: Int,
        body: [String: Any],
        extraHeaders: [String: String] = [:]
    ) {
        let jsonData = (try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])) ?? Data("{}".utf8)
        let statusText = LocalAPISecurity.reasonPhrase(for: statusCode)
        var lines = [
            "HTTP/1.1 \(statusCode) \(statusText)",
            "Content-Type: application/json; charset=utf-8",
            "X-Content-Type-Options: nosniff",
            "X-Frame-Options: DENY",
            "Cache-Control: no-store",
            "Content-Security-Policy: default-src 'none'",
            "Referrer-Policy: no-referrer",
            "Content-Length: \(jsonData.count)",
            "Connection: close"
        ]
        for (k, v) in extraHeaders.sorted(by: { $0.key < $1.key }) {
            lines.append("\(k): \(v)")
        }
        var responseData = Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        responseData.append(jsonData)

        connection.send(content: responseData, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func requirePOST(_ method: String) -> (Int, [String: Any], [String: String])? {
        guard method == "POST" else {
            return (405, ["ok": false, "error": "Use POST for state-changing endpoints"], ["Allow": "POST"])
        }
        return nil
    }

    private func routeRequest(method: String, target: String) -> (Int, [String: Any], [String: String]) {
        guard let comps = URLComponents(string: "http://127.0.0.1\(target)") else {
            return (400, ["ok": false, "error": "Malformed URL"], [:])
        }
        let path = comps.path
        var query: [String: String] = [:]
        for item in comps.queryItems ?? [] {
            if let v = item.value { query[item.name] = v }
        }

        switch path {
        case "/", "/api/status":
            return (200, buildStatusPayload(), [:])

        case "/api/play":
            if let err = requirePOST(method) { return err }
            router?.play()
            return (200, ["ok": true, "action": "play"], [:])

        case "/api/pause":
            if let err = requirePOST(method) { return err }
            router?.pause()
            return (200, ["ok": true, "action": "pause"], [:])

        case "/api/playpause":
            if let err = requirePOST(method) { return err }
            router?.playPause()
            return (200, ["ok": true, "action": "playpause"], [:])

        case "/api/next":
            if let err = requirePOST(method) { return err }
            router?.nextTrack()
            return (200, ["ok": true, "action": "next"], [:])

        case "/api/previous":
            if let err = requirePOST(method) { return err }
            router?.previousTrack()
            return (200, ["ok": true, "action": "previous"], [:])

        case "/api/like":
            if let err = requirePOST(method) { return err }
            router?.toggleLike()
            return (200, ["ok": true, "action": "like"], [:])

        case "/api/mute":
            if let err = requirePOST(method) { return err }
            router?.toggleMute()
            return (200, ["ok": true, "action": "mute"], [:])

        case "/api/volume":
            if let err = requirePOST(method) { return err }
            if let valStr = query["value"], let v = Double(valStr), v.isFinite {
                router?.setVolume(v)
                return (200, ["ok": true, "volume": min(max(v, 0), 100)], [:])
            }
            return (400, ["ok": false, "error": "Missing or invalid ?value=0..100"], [:])

        case "/api/source":
            if let err = requirePOST(method) { return err }
            if let s = query["app"], let src = MusicSource(rawValue: s) {
                settings.activeMusicSource = src
                return (200, ["ok": true, "source": src.rawValue], [:])
            }
            return (400, ["ok": false, "error": "Use ?app=youtubeMusic|spotify|appleMusic|tidal|localFiles"], [:])

        case "/api/peq/toggle":
            if let err = requirePOST(method) { return err }
            peqStore.isEnabled.toggle()
            return (200, ["ok": true, "peqEnabled": peqStore.isEnabled], [:])

        case "/api/peq/slot":
            if let err = requirePOST(method) { return err }
            if let s = query["slot"]?.uppercased(), let slot = PEQSlot(rawValue: s) {
                peqStore.switchSlot(slot)
            } else {
                peqStore.toggleSlot()
            }
            return (200, ["ok": true, "slot": peqStore.activeSlot.rawValue, "profile": peqStore.activeProfile.name], [:])

        case "/api/peq/profile":
            if let err = requirePOST(method) { return err }
            if let name = query["name"],
               let match = peqStore.allProfiles.first(where: { $0.name.localizedCaseInsensitiveContains(name) }) {
                peqStore.selectProfile(match)
                peqStore.isEnabled = true
                return (200, ["ok": true, "profile": match.name], [:])
            }
            return (404, ["ok": false, "error": "Profile not found"], [:])

        case "/api/peq/preamp":
            let mutating = query["auto"] != nil || query["value"] != nil
            if mutating, let err = requirePOST(method) { return err }
            if query["auto"] == "true" || query["auto"] == "1" {
                peqStore.applyAutoPreamp(sampleRate: dspService.liveSampleRate)
                return (200, [
                    "ok": true,
                    "preamp": peqStore.activeProfile.preamp,
                    "auto": true,
                    "overshootDB": rounded2(peqStore.headroomOvershootDB(sampleRate: dspService.liveSampleRate))
                ], [:])
            }
            if let valStr = query["value"] {
                guard let val = Double(valStr), val.isFinite else {
                    return (400, ["ok": false, "error": "Invalid ?value=-15..15"], [:])
                }
                peqStore.recordUndoCheckpoint(force: true)
                peqStore.activeProfile.preamp = min(max(round(val * 10) / 10, -15), 15)
                peqStore.notifyBandChanged()
            }
            return (200, [
                "ok": true,
                "preamp": peqStore.activeProfile.preamp,
                "overshootDB": rounded2(peqStore.headroomOvershootDB(sampleRate: dspService.liveSampleRate))
            ], [:])

        case "/api/peq/headroom":
            let sr = dspService.liveSampleRate
            let maxPeak = peqStore.activeProfile.maxPeakDB(sampleRate: sr)
            let overshoot = peqStore.headroomOvershootDB(sampleRate: sr)
            let recommended = peqStore.activeProfile.recommendedPreamp(sampleRate: sr)
            return (200, [
                "ok": true,
                "sampleRate": Int(round(sr)),
                "preampDB": peqStore.activeProfile.preamp,
                "maxPeakDB": rounded2(maxPeak),
                "overshootDB": rounded2(overshoot),
                "recommendedPreampDB": recommended,
                "hasWarning": overshoot > 0.25
            ], [:])

        case "/api/peq/solo":
            let mutating = query["clear"] != nil || query["band"] != nil
            if mutating, let err = requirePOST(method) { return err }
            if query["clear"] == "true" || query["band"] == "0" || query["band"] == "off" {
                peqStore.clearSolo()
                return (200, ["ok": true, "soloBand": 0], [:])
            }
            if let idxStr = query["band"], let oneBased = Int(idxStr) {
                let idx = oneBased - 1
                guard peqStore.activeProfile.bands.indices.contains(idx) else {
                    return (404, ["ok": false, "error": "Band index out of range (1..\(peqStore.activeProfile.bands.count))"], [:])
                }
                peqStore.soloBandID = peqStore.activeProfile.bands[idx].id
                return (200, [
                    "ok": true,
                    "soloBand": oneBased,
                    "frequency": peqStore.activeProfile.bands[idx].frequency
                ], [:])
            }
            return (200, ["ok": true, "soloBand": currentSoloBandIndex()], [:])

        case "/api/peq/fir":
            let mutating = query["enabled"] != nil || query["mix"] != nil
            if mutating, let err = requirePOST(method) { return err }
            if let enStr = query["enabled"]?.lowercased() {
                if enStr == "true" || enStr == "1" {
                    guard dspService.firMetadata != nil else {
                        return (400, ["ok": false, "error": "No IR file loaded"], [:])
                    }
                    settings.firConvolutionEnabled = true
                } else if enStr == "false" || enStr == "0" {
                    settings.firConvolutionEnabled = false
                }
            }
            if let mixStr = query["mix"] {
                guard let mix = Double(mixStr), mix.isFinite else {
                    return (400, ["ok": false, "error": "Invalid ?mix=0..1"], [:])
                }
                settings.firConvolutionMix = min(max(round(mix * 100) / 100, 0.0), 1.0)
            }
            return (200, [
                "ok": true,
                "enabled": settings.firConvolutionEnabled && dspService.firMetadata != nil,
                "mix": settings.firConvolutionMix,
                "file": dspService.firMetadata?.fileName ?? "",
                "tapCount": dspService.firMetadata?.tapCount ?? 0,
                "sampleRate": dspService.firMetadata?.sampleRate ?? 0
            ], [:])

        case "/api/peq/bindings":
            let devs = peqStore.deviceBindings.values.map { [
                "deviceUID": $0.deviceUID,
                "deviceName": $0.deviceName,
                "profile": peqStore.profileName(for: $0)
            ] }
            let apps = peqStore.appBindings.values.map { [
                "sourceID": $0.sourceID,
                "appName": $0.appName,
                "isExternal": $0.isExternalBundle,
                "profile": peqStore.profileName(for: $0.profileID, fallbackName: $0.profileName)
            ] }
            return (200, ["ok": true, "devices": devs, "apps": apps], [:])

        case "/api/profiles":
            let list = peqStore.allProfiles.map { ["name": $0.name, "bands": $0.bands.count, "preamp": $0.preamp] }
            return (200, ["ok": true, "active": peqStore.activeProfile.name, "profiles": list], [:])

        case "/api/spatial":
            if let err = requirePOST(method) { return err }
            if let m = query["mode"]?.lowercased(), let mode = SpatialAudioMode(rawValue: m) {
                settings.spatialAudioMode = mode
                return (200, ["ok": true, "spatialMode": mode.rawValue], [:])
            }
            return (400, ["ok": false, "error": "Use ?mode=off|studio|cinema|concert"], [:])

        case "/api/dsp/scope":
            if let err = requirePOST(method) { return err }
            if let m = query["mode"], let scope = DSPAudioScope(rawValue: m) {
                settings.dspAudioScope = scope
                return (200, ["ok": true, "dspScope": scope.rawValue], [:])
            }
            return (400, ["ok": false, "error": "Use ?mode=selectedApps|systemWide"], [:])

        case "/api/outputs":
            if let name = query["name"] {
                if let err = requirePOST(method) { return err }
                if let dev = dspService.availableOutputDevices.first(where: { $0.name.localizedCaseInsensitiveContains(name) }) {
                    let switched = dspService.setDefaultOutputDevice(uid: dev.uid)
                    return (200, ["ok": switched, "output": dev.name], [:])
                }
                return (404, ["ok": false, "error": "Output device not found"], [:])
            }
            let devs = dspService.availableOutputDevices.map { ["uid": $0.uid, "name": $0.name] }
            return (200, ["ok": true, "current": dspService.currentOutputDeviceName, "devices": devs], [:])

        case "/api/nightmode":
            if let err = requirePOST(method) { return err }
            if let e = query["enabled"]?.lowercased() {
                settings.nightModeEnabled = (e == "true" || e == "1" || e == "on")
            } else {
                settings.nightModeEnabled.toggle()
            }
            return (200, ["ok": true, "nightModeEnabled": settings.nightModeEnabled], [:])

        case "/api/mood":
            guard let moodModeService else {
                return (503, ["ok": false, "error": "Mood service unavailable"], [:])
            }
            if let q = query["name"] ?? query["id"] {
                if let err = requirePOST(method) { return err }
                if let applied = moodModeService.apply(query: q) {
                    return (200, ["ok": true, "mood": applied.name], [:])
                }
                return (404, ["ok": false, "error": "Mood not found"], [:])
            }
            return (200, [
                "ok": true,
                "active": moodModeService.activeMoodID ?? NSNull(),
                "moods": moodModeService.allMoods.map { ["id": $0.id, "name": $0.name] }
            ], [:])

        case "/api/duck":
            guard let audioDuckService else {
                return (503, ["ok": false, "error": "Duck service unavailable"], [:])
            }
            if method == "GET" && query["enabled"] == nil {
                return (200, ["ok": true, "ducked": audioDuckService.isDucked], [:])
            }
            if let err = requirePOST(method) { return err }
            if let e = query["enabled"]?.lowercased() {
                if e == "true" || e == "1" || e == "on" {
                    audioDuckService.duck()
                } else {
                    audioDuckService.unduck()
                }
            } else {
                audioDuckService.toggle()
            }
            return (200, ["ok": true, "ducked": audioDuckService.isDucked], [:])

        case "/api/ambient":
            guard let ambientService else {
                return (503, ["ok": false, "error": "Ambient service unavailable"], [:])
            }
            let mutating = query["off"] != nil || query["scene"] != nil
            if mutating, let err = requirePOST(method) { return err }
            if query["off"] == "true" || query["off"] == "1" || query["scene"]?.lowercased() == "off" {
                ambientService.stopAll()
                return (200, ["ok": true, "ambientPlaying": false], [:])
            }
            if let sceneQuery = query["scene"]?.lowercased() {
                if let scene = AmbientScene.presets.first(where: {
                    $0.id.lowercased() == sceneQuery || $0.name.lowercased().contains(sceneQuery)
                }) {
                    ambientService.applyScene(scene)
                    return (200, ["ok": true, "scene": scene.name, "ambientPlaying": true], [:])
                }
                if let custom = ambientService.customPresets.first(where: { $0.name.lowercased().contains(sceneQuery) }) {
                    ambientService.applyCustomPreset(custom)
                    return (200, ["ok": true, "scene": custom.name, "ambientPlaying": true], [:])
                }
                return (404, ["ok": false, "error": "Scene not found"], [:])
            }
            return (200, [
                "ok": true,
                "ambientPlaying": ambientService.isPlaying,
                "activeChannels": ambientService.activeCount,
                "scenes": AmbientScene.presets.map { ["id": $0.id, "name": $0.name] }
            ], [:])

        case "/api/focus":
            let action = query["action"]?.lowercased() ?? "status"
            if action != "status" {
                if let err = requirePOST(method) { return err }
            }
            switch action {
            case "start":
                let mins = max(1, min(180, Int(query["minutes"] ?? "25") ?? 25))
                let brk = max(1, min(60, Int(query["break"] ?? "5") ?? 5))
                focusTimer.startFocus(focusMinutes: mins, breakMinutes: brk)
            case "cancel", "stop":
                focusTimer.cancel()
            case "break":
                focusTimer.startBreak(minutes: max(1, min(60, Int(query["minutes"] ?? "5") ?? 5)), nextFocusMinutes: 25)
            case "status":
                break
            default:
                return (400, ["ok": false, "error": "Use ?action=status|start|break|cancel"], [:])
            }
            return (200, [
                "ok": true,
                "active": focusTimer.isActive,
                "focusing": focusTimer.isFocusing,
                "remainingSeconds": focusTimer.remainingSeconds,
                "completedToday": focusTimer.completedSessionsToday
            ], [:])

        case "/api/lyrics/desktop":
            if let err = requirePOST(method) { return err }
            if let e = query["enabled"]?.lowercased() {
                settings.isDesktopLyricsActive = (e == "true" || e == "1" || e == "on")
            } else {
                settings.isDesktopLyricsActive.toggle()
            }
            return (200, ["ok": true, "desktopLyrics": settings.isDesktopLyricsActive], [:])

        case "/api/stats/summary":
            guard let statsService else {
                return (503, ["ok": false, "error": "Stats unavailable"], [:])
            }
            let snap = statsService.dashboardSnapshot(for: .month)
            return (200, [
                "ok": true,
                "range": "month",
                "totalPlays": snap.playCount,
                "totalSeconds": Int(round(snap.totalSeconds)),
                "streakDays": snap.streakDays,
                "topArtists": snap.topArtists.prefix(5).map { ["artist": $0.artist, "plays": $0.playCount] }
            ], [:])

        case "/api/track/memory":
            guard let trackMemory else {
                return (503, ["ok": false, "error": "Track memory unavailable"], [:])
            }
            if let entry = trackMemory.currentEntry() {
                return (200, [
                    "ok": true,
                    "title": entry.title,
                    "artist": entry.artist,
                    "introSkipSeconds": entry.introSkipSeconds,
                    "outroSkipSeconds": entry.outroSkipSeconds,
                    "volumeOverride": entry.volumeOverride ?? NSNull(),
                    "playbackRate": entry.playbackRate ?? NSNull()
                ], [:])
            }
            return (200, ["ok": true, "hasMemory": false], [:])

        default:
            return (404, [
                "ok": false,
                "error": "Unknown endpoint"
            ], [:])
        }
    }

    private func rounded2(_ v: Double) -> Double {
        round(v * 100.0) / 100.0
    }

    private func currentSoloBandIndex() -> Int {
        peqStore.soloBandID.flatMap { sid in
            peqStore.activeProfile.bands.firstIndex(where: { $0.id == sid }).map { $0 + 1 }
        } ?? 0
    }

    private func buildStatusPayload() -> [String: Any] {
        let sr = dspService.liveSampleRate
        return [
            "source": settings.activeMusicSource.rawValue,
            "hasTrack": playbackState.hasTrack,
            "videoId": playbackState.videoId,
            "url": router?.cleanShareURL() ?? "",
            "title": playbackState.title,
            "artist": playbackState.artist,
            "album": playbackState.album,
            "isPlaying": playbackState.isPlaying,
            "currentTime": round(playbackState.currentTime * 10) / 10,
            "duration": round(playbackState.duration * 10) / 10,
            "volume": Int(round(playbackState.volume)),
            "isMuted": playbackState.isMuted,
            "likeStatus": playbackState.likeStatus.rawValue,
            "peqEnabled": peqStore.isEnabled,
            "peqSlot": peqStore.activeSlot.rawValue,
            "peqProfile": peqStore.activeProfile.name,
            "peqPreamp": peqStore.activeProfile.preamp,
            "peqHeadroomOvershootDB": rounded2(peqStore.headroomOvershootDB(sampleRate: sr)),
            "peqSoloBand": currentSoloBandIndex(),
            "peqEqualLoudnessMatch": settings.abEqualLoudnessMatch,
            "firEnabled": settings.firConvolutionEnabled && dspService.firMetadata != nil,
            "firFile": dspService.firMetadata?.fileName ?? "",
            "firMix": settings.firConvolutionMix,
            "sampleRate": Int(round(sr)),
            "dspScope": settings.dspAudioScope.rawValue,
            "spatialMode": settings.spatialAudioMode.rawValue,
            "outputDevice": dspService.currentOutputDeviceName,
            "abLoop": abLoop.statusLabel ?? "",
            "focusTimer": focusTimer.shortLabel ?? ""
        ]
    }
}
