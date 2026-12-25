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
    private weak var ambientService: AmbientSoundService?
    private weak var statsService: ListeningStatsService?
    private weak var trackMemory: TrackMemoryService?
    private weak var moodModeService: MoodModeService?
    private weak var audioDuckService: AudioDuckService?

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

        case "/api/peq/preamp":
            if query["auto"] == "true" || query["auto"] == "1" {
                peqStore.applyAutoPreamp(sampleRate: dspService.liveSampleRate)
                return (200, [
                    "ok": true,
                    "preamp": peqStore.activeProfile.preamp,
                    "auto": true,
                    "overshootDB": rounded2(peqStore.headroomOvershootDB(sampleRate: dspService.liveSampleRate))
                ])
            }
            if let valStr = query["value"], let val = Double(valStr) {
                peqStore.recordUndoCheckpoint(force: true)
                peqStore.activeProfile.preamp = min(max(round(val * 10) / 10, -15), 15)
                peqStore.notifyBandChanged()
            }
            return (200, [
                "ok": true,
                "preamp": peqStore.activeProfile.preamp,
                "overshootDB": rounded2(peqStore.headroomOvershootDB(sampleRate: dspService.liveSampleRate))
            ])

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
            ])

        case "/api/peq/solo":
            if query["clear"] == "true" || query["band"] == "0" || query["band"] == "off" {
                peqStore.clearSolo()
                return (200, ["ok": true, "soloBand": 0])
            }
            if let idxStr = query["band"], let oneBased = Int(idxStr) {
                let idx = oneBased - 1
                guard peqStore.activeProfile.bands.indices.contains(idx) else {
                    return (404, ["ok": false, "error": "Band index out of range (1..\(peqStore.activeProfile.bands.count))"])
                }
                peqStore.soloBandID = peqStore.activeProfile.bands[idx].id
                return (200, [
                    "ok": true,
                    "soloBand": oneBased,
                    "frequency": peqStore.activeProfile.bands[idx].frequency
                ])
            }
            return (200, ["ok": true, "soloBand": currentSoloBandIndex()])

        case "/api/peq/fir":
            if let enStr = query["enabled"]?.lowercased() {
                if enStr == "true" || enStr == "1" {
                    guard dspService.firMetadata != nil else {
                        return (400, ["ok": false, "error": "No IR file loaded"])
                    }
                    settings.firConvolutionEnabled = true
                } else if enStr == "false" || enStr == "0" {
                    settings.firConvolutionEnabled = false
                }
            }
            if let mixStr = query["mix"], let mix = Double(mixStr) {
                settings.firConvolutionMix = min(max(round(mix * 100) / 100, 0.0), 1.0)
            }
            return (200, [
                "ok": true,
                "enabled": settings.firConvolutionEnabled && dspService.firMetadata != nil,
                "mix": settings.firConvolutionMix,
                "file": dspService.firMetadata?.fileName ?? "",
                "tapCount": dspService.firMetadata?.tapCount ?? 0,
                "sampleRate": dspService.firMetadata?.sampleRate ?? 0
            ])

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
            return (200, ["ok": true, "devices": devs, "apps": apps])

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

        case "/api/nightmode":
            if let e = query["enabled"] {
                settings.nightModeEnabled = (e == "true" || e == "1" || e == "on")
            } else {
                settings.nightModeEnabled.toggle()
            }
            return (200, ["ok": true, "nightModeEnabled": settings.nightModeEnabled])

        case "/api/mood":
            guard let moodModeService else {
                return (503, ["ok": false, "error": "Mood service unavailable"])
            }
            if let q = query["name"] ?? query["id"] {
                if let applied = moodModeService.apply(query: q) {
                    return (200, ["ok": true, "mood": applied.name])
                }
                return (404, ["ok": false, "error": "Mood not found"])
            }
            return (200, [
                "ok": true,
                "active": moodModeService.activeMoodID ?? NSNull(),
                "moods": moodModeService.allMoods.map { ["id": $0.id, "name": $0.name] }
            ])

        case "/api/duck":
            guard let audioDuckService else {
                return (503, ["ok": false, "error": "Duck service unavailable"])
            }
            if let e = query["enabled"] {
                if e == "true" || e == "1" || e == "on" {
                    audioDuckService.duck()
                } else {
                    audioDuckService.unduck()
                }
            } else {
                audioDuckService.toggle()
            }
            return (200, ["ok": true, "ducked": audioDuckService.isDucked])

        case "/api/ambient":
            guard let ambientService else {
                return (503, ["ok": false, "error": "Ambient service unavailable"])
            }
            if query["off"] == "true" || query["off"] == "1" || query["scene"]?.lowercased() == "off" {
                ambientService.stopAll()
                return (200, ["ok": true, "ambientPlaying": false])
            }
            if let sceneQuery = query["scene"]?.lowercased() {
                if let scene = AmbientScene.presets.first(where: {
                    $0.id.lowercased() == sceneQuery || $0.name.lowercased().contains(sceneQuery)
                }) {
                    ambientService.applyScene(scene)
                    return (200, ["ok": true, "scene": scene.name, "ambientPlaying": true])
                }
                if let custom = ambientService.customPresets.first(where: { $0.name.lowercased().contains(sceneQuery) }) {
                    ambientService.applyCustomPreset(custom)
                    return (200, ["ok": true, "scene": custom.name, "ambientPlaying": true])
                }
                return (404, ["ok": false, "error": "Scene not found"])
            }
            return (200, [
                "ok": true,
                "ambientPlaying": ambientService.isPlaying,
                "activeChannels": ambientService.activeCount,
                "scenes": AmbientScene.presets.map { ["id": $0.id, "name": $0.name] }
            ])

        case "/api/focus":
            let action = query["action"]?.lowercased() ?? "status"
            switch action {
            case "start":
                let mins = max(1, min(180, Int(query["minutes"] ?? "25") ?? 25))
                let brk = max(1, min(60, Int(query["break"] ?? "5") ?? 5))
                focusTimer.startFocus(focusMinutes: mins, breakMinutes: brk)
            case "cancel", "stop":
                focusTimer.cancel()
            case "break":
                focusTimer.startBreak(minutes: max(1, min(60, Int(query["minutes"] ?? "5") ?? 5)), nextFocusMinutes: 25)
            default:
                break
            }
            return (200, [
                "ok": true,
                "active": focusTimer.isActive,
                "focusing": focusTimer.isFocusing,
                "remainingSeconds": focusTimer.remainingSeconds,
                "completedToday": focusTimer.completedSessionsToday
            ])

        case "/api/lyrics/desktop":
            if let e = query["enabled"] {
                settings.isDesktopLyricsActive = (e == "true" || e == "1" || e == "on")
            } else {
                settings.isDesktopLyricsActive.toggle()
            }
            return (200, ["ok": true, "desktopLyrics": settings.isDesktopLyricsActive])

        case "/api/stats/summary":
            guard let statsService else {
                return (503, ["ok": false, "error": "Stats unavailable"])
            }
            let snap = statsService.dashboardSnapshot(for: .month)
            return (200, [
                "ok": true,
                "range": "month",
                "totalPlays": snap.playCount,
                "totalSeconds": Int(round(snap.totalSeconds)),
                "streakDays": snap.streakDays,
                "topArtists": snap.topArtists.prefix(5).map { ["artist": $0.artist, "plays": $0.playCount] }
            ])

        case "/api/track/memory":
            guard let trackMemory else {
                return (503, ["ok": false, "error": "Track memory unavailable"])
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
                ])
            }
            return (200, ["ok": true, "hasMemory": false])

        default:
            return (404, [
                "ok": false,
                "error": "Unknown endpoint \(path)",
                "endpoints": [
                    "GET /api/status", "GET /api/profiles", "GET /api/outputs",
                    "GET /api/stats/summary", "GET /api/track/memory",
                    "POST /api/playpause", "POST /api/next", "POST /api/previous",
                    "POST /api/volume?value=60", "POST /api/source?app=youtubeMusic|spotify|appleMusic",
                    "POST /api/peq/toggle", "POST /api/peq/slot?slot=A",
                    "POST /api/peq/profile?name=HD", "POST /api/peq/preamp?value=-4.5|auto=true",
                    "GET /api/peq/headroom", "POST /api/peq/solo?band=1|clear=true",
                    "POST /api/peq/fir?enabled=true&mix=1.0", "GET /api/peq/bindings",
                    "POST /api/spatial?mode=cinema", "POST /api/nightmode?enabled=true|false",
                    "POST /api/ambient?scene=focus-rain|off=true",
                    "POST /api/mood?name=coding|late-night|podcast|cinema",
                    "POST /api/duck?enabled=true|false",
                    "POST /api/focus?action=start|break|cancel&minutes=25",
                    "POST /api/lyrics/desktop?enabled=true|false"
                ]
            ])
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
