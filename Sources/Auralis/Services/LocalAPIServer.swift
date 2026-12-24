import Foundation
import Network
import Combine

/// Localhost-only (127.0.0.1) HTTP JSON REST API for Raycast, Apple Shortcuts, Stream Deck, and personal scripts.
/// Disabled by default; starts/stops cleanly with zero overhead when turned off.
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

    private var listener: NWListener?
    private let queue = DispatchQueue(label: "com.nonbytes.auralis.local-api", qos: .utility)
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

    func start(port: Int) {
        stop()
        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else {
            statusLabel = "Invalid port"
            return
        }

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

            newListener.newConnectionHandler = { [weak self] connection in
                self?.handleConnection(connection)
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

    private nonisolated func handleConnection(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, _, error in
            guard error == nil, let data = data, let rawReq = String(data: data, encoding: .utf8) else {
                connection.cancel()
                return
            }

            let firstLine = rawReq.prefix { $0 != "\r" && $0 != "\n" }
            let parts = firstLine.split(separator: " ").map(String.init)
            let method = parts.count > 0 ? parts[0].uppercased() : "GET"
            let rawTarget = parts.count > 1 ? parts[1] : "/"

            Task { @MainActor [weak self] in
                guard let self = self else {
                    connection.cancel()
                    return
                }
                let (statusCode, bodyObj) = self.routeRequest(method: method, target: rawTarget)
                let jsonData = (try? JSONSerialization.data(withJSONObject: bodyObj, options: [.sortedKeys])) ?? Data("{}".utf8)
                let statusText = statusCode == 200 ? "OK" : (statusCode == 404 ? "Not Found" : "Bad Request")
                let header = """
                HTTP/1.1 \(statusCode) \(statusText)\r
                Content-Type: application/json; charset=utf-8\r
                Access-Control-Allow-Origin: *\r
                Content-Length: \(jsonData.count)\r
                Connection: close\r
                \r\n
                """
                var responseData = Data(header.utf8)
                responseData.append(jsonData)

                connection.send(content: responseData, completion: .contentProcessed { _ in
                    connection.cancel()
                })
            }
        }
    }

    private func routeRequest(method: String, target: String) -> (Int, [String: Any]) {
        let comps = URLComponents(string: "http://127.0.0.1\(target)")
        let path = comps?.path ?? "/"
        var query: [String: String] = [:]
        for item in comps?.queryItems ?? [] {
            if let v = item.value { query[item.name] = v }
        }

        switch path {
        case "/", "/api/status":
            return (200, buildStatusPayload())

        case "/api/play":
            router?.play()
            return (200, ["ok": true, "action": "play"])

        case "/api/pause":
            router?.pause()
            return (200, ["ok": true, "action": "pause"])

        case "/api/playpause":
            router?.playPause()
            return (200, ["ok": true, "action": "playpause"])

        case "/api/next":
            router?.nextTrack()
            return (200, ["ok": true, "action": "next"])

        case "/api/previous":
            router?.previousTrack()
            return (200, ["ok": true, "action": "previous"])

        case "/api/like":
            router?.toggleLike()
            return (200, ["ok": true, "action": "like"])

        case "/api/mute":
            router?.toggleMute()
            return (200, ["ok": true, "action": "mute"])

        case "/api/volume":
            if let valStr = query["value"], let v = Double(valStr) {
                router?.setVolume(v)
                return (200, ["ok": true, "volume": min(max(v, 0), 100)])
            }
            return (400, ["ok": false, "error": "Missing ?value=0..100"])

        case "/api/source":
            if let s = query["app"], let src = MusicSource(rawValue: s) {
                settings.activeMusicSource = src
                return (200, ["ok": true, "source": src.rawValue])
            }
            return (400, ["ok": false, "error": "Use ?app=youtubeMusic|spotify|appleMusic"])

        case "/api/peq/toggle":
            peqStore.isEnabled.toggle()
            return (200, ["ok": true, "peqEnabled": peqStore.isEnabled])

        case "/api/peq/slot":
            if let s = query["slot"]?.uppercased(), let slot = PEQSlot(rawValue: s) {
                peqStore.switchSlot(slot)
            } else {
                peqStore.toggleSlot()
            }
            return (200, ["ok": true, "slot": peqStore.activeSlot.rawValue, "profile": peqStore.activeProfile.name])

        case "/api/peq/profile":
            if let name = query["name"],
               let match = peqStore.allProfiles.first(where: { $0.name.localizedCaseInsensitiveContains(name) }) {
                peqStore.selectProfile(match)
                peqStore.isEnabled = true
                return (200, ["ok": true, "profile": match.name])
            }
            return (404, ["ok": false, "error": "Profile not found"])

        case "/api/profiles":
            let list = peqStore.allProfiles.map { ["name": $0.name, "bands": $0.bands.count, "preamp": $0.preamp] }
            return (200, ["ok": true, "active": peqStore.activeProfile.name, "profiles": list])

        case "/api/spatial":
            if let m = query["mode"]?.lowercased(), let mode = SpatialAudioMode(rawValue: m) {
                settings.spatialAudioMode = mode
                return (200, ["ok": true, "spatialMode": mode.rawValue])
            }
            return (400, ["ok": false, "error": "Use ?mode=off|studio|cinema|concert"])

        case "/api/dsp/scope":
            if let m = query["mode"], let scope = DSPAudioScope(rawValue: m) {
                settings.dspAudioScope = scope
                return (200, ["ok": true, "dspScope": scope.rawValue])
            }
            return (400, ["ok": false, "error": "Use ?mode=selectedApps|systemWide"])

        case "/api/outputs":
            if let name = query["name"],
               let dev = dspService.availableOutputDevices.first(where: { $0.name.localizedCaseInsensitiveContains(name) }) {
                let switched = dspService.setDefaultOutputDevice(uid: dev.uid)
                return (200, ["ok": switched, "output": dev.name])
            }
            let devs = dspService.availableOutputDevices.map { ["uid": $0.uid, "name": $0.name] }
            return (200, ["ok": true, "current": dspService.currentOutputDeviceName, "devices": devs])

        default:
            return (404, [
                "ok": false,
                "error": "Unknown endpoint \(path)",
                "endpoints": [
                    "GET /api/status", "GET /api/profiles", "GET /api/outputs",
                    "POST /api/playpause", "POST /api/next", "POST /api/previous",
                    "POST /api/volume?value=60", "POST /api/source?app=youtubeMusic|spotify|appleMusic",
                    "POST /api/peq/toggle", "POST /api/peq/slot?slot=A",
                    "POST /api/peq/profile?name=HD", "POST /api/spatial?mode=cinema"
                ]
            ])
        }
    }

    private func buildStatusPayload() -> [String: Any] {
        [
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
            "dspScope": settings.dspAudioScope.rawValue,
            "spatialMode": settings.spatialAudioMode.rawValue,
            "outputDevice": dspService.currentOutputDeviceName,
            "abLoop": abLoop.statusLabel ?? "",
            "focusTimer": focusTimer.shortLabel ?? ""
        ]
    }
}
