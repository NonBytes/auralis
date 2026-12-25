import Foundation
import AppKit
import Darwin
import Combine

/// Pure-Swift Discord Rich Presence client over macOS local Unix domain socket (discord-ipc-0..9).
@MainActor
final class DiscordRPCService: ObservableObject {
    @Published private(set) var statusText: String = "Disabled"
    @Published private(set) var activityStatusText: String = "Idle"
    @Published private(set) var isConnected: Bool = false

    private let playbackState: PlaybackState
    private let settings: AppSettings
    private let worker = DiscordIPCWorker()
    private var cancellables = Set<AnyCancellable>()
    private var reconnectTimer: Timer?
    private var lastActivitySignature: String = ""

    init(playbackState: PlaybackState, settings: AppSettings) {
        self.playbackState = playbackState
        self.settings = settings

        bindSettingsAndPlayback()
        if settings.discordRPCEnabled {
            start()
        }
    }

    private func bindSettingsAndPlayback() {
        Publishers.CombineLatest(settings.$discordRPCEnabled, settings.$discordClientID)
            .dropFirst()
            .debounce(for: .milliseconds(350), scheduler: DispatchQueue.main)
            .sink { [weak self] enabled, _ in
                guard let self = self else { return }
                if enabled {
                    self.restart()
                } else {
                    self.stop()
                }
            }
            .store(in: &cancellables)

        Publishers.CombineLatest4(
            playbackState.$hasTrack,
            playbackState.$isPlaying,
            playbackState.$title,
            playbackState.$artist
        )
        .combineLatest(Publishers.CombineLatest3(playbackState.$videoId, playbackState.$artworkURL, playbackState.clock.$duration))
        .debounce(for: .milliseconds(600), scheduler: DispatchQueue.main)
        .sink { [weak self] _ in
            self?.pushPresenceUpdate(force: false)
        }
        .store(in: &cancellables)
    }

    func start() {
        guard settings.discordRPCEnabled else { return }
        statusText = "Connecting to Discord…"
        attemptConnect()

        reconnectTimer?.invalidate()
        reconnectTimer = Timer.scheduledTimer(withTimeInterval: 15.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self = self, self.settings.discordRPCEnabled else { return }
                if !self.isConnected {
                    self.attemptConnect()
                } else {
                    self.pushPresenceUpdate(force: false)
                }
            }
        }
        reconnectTimer?.tolerance = 3.0
    }

    func restart() {
        stop()
        start()
    }

    func stop() {
        reconnectTimer?.invalidate()
        reconnectTimer = nil
        lastActivitySignature = ""
        worker.clearAndDisconnect()
        isConnected = false
        statusText = settings.discordRPCEnabled ? "Waiting for Discord…" : "Disabled"
        activityStatusText = "Idle"
    }

    func refreshNow() {
        if !isConnected {
            attemptConnect()
        } else {
            pushPresenceUpdate(force: true)
        }
    }

    private static let discordBundleIDs = [
        "com.hnc.Discord",
        "com.hnc.DiscordCanary",
        "com.hnc.DiscordPTB",
        "com.hnc.DiscordDevelopment"
    ]

    private var isDiscordClientRunning: Bool {
        Self.discordBundleIDs.contains { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty }
    }

    private func attemptConnect() {
        let clientID = settings.discordClientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clientID.isEmpty else {
            statusText = "Missing Client ID"
            return
        }

        // Skip probing 10 Unix domain sockets when Discord desktop app is not running
        guard isDiscordClientRunning else {
            if isConnected { isConnected = false }
            let msg = "Discord not running (waiting…)"
            if statusText != msg { statusText = msg }
            return
        }

        worker.connect(clientID: clientID) { [weak self] result in
            Task { @MainActor in
                guard let self = self else { return }
                switch result {
                case .connected(let username):
                    self.isConnected = true
                    if let username = username, !username.isEmpty {
                        self.statusText = "Connected to Discord (@\(username))"
                    } else {
                        self.statusText = "Connected to Discord"
                    }
                    self.pushPresenceUpdate(force: true)
                case .notRunning:
                    self.isConnected = false
                    self.statusText = "Discord not running (retrying…)"
                case .error(let message):
                    self.isConnected = false
                    self.statusText = "Discord error: \(message)"
                }
            }
        }
    }

    private func pushPresenceUpdate(force: Bool) {
        guard settings.discordRPCEnabled, isConnected else { return }

        guard playbackState.hasTrack, playbackState.isPlaying, !playbackState.title.isEmpty else {
            if lastActivitySignature != "CLEARED" || force {
                lastActivitySignature = "CLEARED"
                worker.clearActivity()
            }
            activityStatusText = "Paused / waiting for playback"
            return
        }

        let signature = "\(playbackState.title)|\(playbackState.artist)|\(playbackState.videoId)|\(playbackState.isPlaying)"
        guard force || signature != lastActivitySignature else { return }
        lastActivitySignature = signature

        let now = Date().timeIntervalSince1970
        let startEpoch = Int(now - playbackState.currentTime)
        let endEpoch = playbackState.duration > 0 ? Int(now + max(0, playbackState.duration - playbackState.currentTime)) : 0

        let trackTitle = playbackState.title
        let trackArtist = playbackState.artist

        var activity: [String: Any] = [
            "type": 2, // Listening
            "details": truncateDiscordField(trackTitle),
            "state": truncateDiscordField("by \(trackArtist)")
        ]

        if endEpoch > startEpoch {
            activity["timestamps"] = [
                "start": startEpoch,
                "end": endEpoch
            ]
        } else {
            activity["timestamps"] = ["start": startEpoch]
        }

        var assets: [String: Any] = [:]
        if !playbackState.artworkURL.isEmpty && playbackState.artworkURL.count <= 256 {
            assets["large_image"] = playbackState.artworkURL
        }
        assets["large_text"] = truncateDiscordField(playbackState.album.isEmpty ? settings.activeMusicSource.displayName : playbackState.album)
        activity["assets"] = assets

        if settings.activeMusicSource == .youtubeMusic && !playbackState.videoId.isEmpty {
            activity["buttons"] = [
                [
                    "label": "Listen on YouTube Music",
                    "url": "https://music.youtube.com/watch?v=\(playbackState.videoId)"
                ]
            ]
        } else if settings.activeMusicSource == .spotify,
                  playbackState.videoId.contains(":track:"),
                  let trackCode = playbackState.videoId.split(separator: ":").last {
            activity["buttons"] = [
                [
                    "label": "Listen on Spotify",
                    "url": "https://open.spotify.com/track/\(trackCode)"
                ]
            ]
        } else if settings.activeMusicSource == .tidal,
                  let tidalURL = ExternalPlayerBridge.tidalSearchURL(
                    query: PlaybackRouter.crossAppSearchQuery(title: playbackState.title, artist: playbackState.artist)
                  )?.absoluteString,
                  tidalURL.count <= 512 {
            activity["buttons"] = [
                [
                    "label": "Listen on TIDAL",
                    "url": tidalURL
                ]
            ]
        }

        worker.setActivity(activity) { [weak self] result in
            Task { @MainActor in
                guard let self = self else { return }
                switch result {
                case .accepted(let appName):
                    let prefix = appName.map { "\($0): " } ?? ""
                    self.activityStatusText = "\(prefix)\(trackTitle) — \(trackArtist)"
                case .rejected(let err):
                    self.activityStatusText = "Rejected: \(err)"
                case .disconnected:
                    self.isConnected = false
                    self.statusText = "Discord disconnected (retrying…)"
                    self.activityStatusText = "Disconnected"
                }
            }
        }
    }

    private func truncateDiscordField(_ str: String) -> String {
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count < 2 { return trimmed + " " }
        if trimmed.count <= 128 { return trimmed }
        return String(trimmed.prefix(125)) + "…"
    }
}

private enum DiscordActivityResult: Sendable {
    case accepted(appName: String?)
    case rejected(String)
    case disconnected
}

private enum DiscordConnectResult: Sendable {
    case connected(username: String?)
    case notRunning
    case error(String)
}

private final class DiscordIPCWorker: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.nonbytes.auralis.discord-rpc", qos: .utility)
    private var fd: Int32 = -1
    private lazy var cachedCandidatePaths: [String] = buildCandidatePaths()

    func connect(clientID: String, completion: @escaping @Sendable (DiscordConnectResult) -> Void) {
        queue.async { [weak self] in
            guard let self = self else { return }
            self.closeSocket()

            guard let sock = self.openDiscordSocket() else {
                completion(.notRunning)
                return
            }
            self.fd = sock

            let handshake: [String: Any] = [
                "v": 1,
                "client_id": clientID
            ]
            guard self.sendFrame(opcode: 0, payload: handshake),
                  let respData = self.readFrame(),
                  let json = try? JSONSerialization.jsonObject(with: respData) as? [String: Any] else {
                self.closeSocket()
                completion(.notRunning)
                return
            }

            if let errMsg = json["message"] as? String, json["code"] != nil {
                self.closeSocket()
                completion(.error(errMsg))
                return
            }

            let dataDict = json["data"] as? [String: Any]
            let userDict = dataDict?["user"] as? [String: Any]
            let username = userDict?["username"] as? String
            completion(.connected(username: username))
        }
    }

    func setActivity(_ activity: [String: Any], completion: @escaping @Sendable (DiscordActivityResult) -> Void) {
        queue.async { [weak self] in
            guard let self = self, self.fd >= 0 else {
                completion(.disconnected)
                return
            }
            let payload: [String: Any] = [
                "cmd": "SET_ACTIVITY",
                "args": [
                    "pid": Int(ProcessInfo.processInfo.processIdentifier),
                    "activity": activity
                ],
                "nonce": UUID().uuidString
            ]
            guard self.sendFrame(opcode: 1, payload: payload),
                  let respData = self.readFrame() else {
                self.closeSocket()
                completion(.disconnected)
                return
            }

            if let json = try? JSONSerialization.jsonObject(with: respData) as? [String: Any] {
                if let evt = json["evt"] as? String, evt == "ERROR" {
                    let data = json["data"] as? [String: Any]
                    let msg = (data?["message"] as? String) ?? "Invalid activity payload"
                    completion(.rejected(msg))
                    return
                }
                let data = json["data"] as? [String: Any]
                let appName = data?["name"] as? String
                completion(.accepted(appName: appName))
            } else {
                completion(.accepted(appName: nil))
            }
        }
    }

    func clearActivity() {
        queue.async { [weak self] in
            guard let self = self, self.fd >= 0 else { return }
            let payload: [String: Any] = [
                "cmd": "SET_ACTIVITY",
                "args": [
                    "pid": Int(ProcessInfo.processInfo.processIdentifier)
                ],
                "nonce": UUID().uuidString
            ]
            _ = self.sendFrame(opcode: 1, payload: payload)
            _ = self.readFrame()
        }
    }

    func clearAndDisconnect() {
        queue.async { [weak self] in
            guard let self = self else { return }
            if self.fd >= 0 {
                let payload: [String: Any] = [
                    "cmd": "SET_ACTIVITY",
                    "args": ["pid": Int(ProcessInfo.processInfo.processIdentifier)],
                    "nonce": UUID().uuidString
                ]
                _ = self.sendFrame(opcode: 1, payload: payload)
                self.closeSocket()
            }
        }
    }

    private func buildCandidatePaths() -> [String] {
        var dirs: [String] = []

        // 1. Canonical macOS user temp dir (/var/folders/.../T) where Discord creates discord-ipc-0
        var buf = [CChar](repeating: 0, count: Int(PATH_MAX))
        if confstr(_CS_DARWIN_USER_TEMP_DIR, &buf, buf.count) > 0 {
            let darwinTmp = String(cString: buf)
            let trimmed = darwinTmp.hasSuffix("/") ? String(darwinTmp.dropLast()) : darwinTmp
            if !trimmed.isEmpty { dirs.append(trimmed) }
        }

        // 2. Foundation NSTemporaryDirectory & TMPDIR
        let nsTmp = NSTemporaryDirectory()
        let trimmedNS = nsTmp.hasSuffix("/") ? String(nsTmp.dropLast()) : nsTmp
        if !trimmedNS.isEmpty && !dirs.contains(trimmedNS) { dirs.append(trimmedNS) }

        if let tmp = ProcessInfo.processInfo.environment["TMPDIR"], !tmp.isEmpty {
            let trimmed = tmp.hasSuffix("/") ? String(tmp.dropLast()) : tmp
            if !dirs.contains(trimmed) { dirs.append(trimmed) }
        }
        if !dirs.contains("/tmp") { dirs.append("/tmp") }

        var paths: [String] = []
        for dir in dirs {
            for i in 0...9 {
                paths.append("\(dir)/discord-ipc-\(i)")
            }
        }
        return paths
    }

    private func openDiscordSocket() -> Int32? {
        let myUID = Darwin.getuid()
        for path in cachedCandidatePaths {
            // Verify path is a real Unix domain socket owned by the current user (prevents symlink/hijack attacks in /tmp).
            var st = stat()
            guard Darwin.lstat(path, &st) == 0,
                  (st.st_mode & S_IFMT) == S_IFSOCK,
                  st.st_uid == myUID else { continue }
            let sock = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
            guard sock >= 0 else { continue }

            var timeout = timeval(tv_sec: 2, tv_usec: 0)
            setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
            setsockopt(sock, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

            var addr = sockaddr_un()
            addr.sun_family = sa_family_t(AF_UNIX)
            let pathBytes = path.utf8CString
            guard pathBytes.count <= MemoryLayout.size(ofValue: addr.sun_path) else {
                Darwin.close(sock)
                continue
            }
            withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: pathBytes.count) { dst in
                    for i in 0..<pathBytes.count {
                        dst[i] = pathBytes[i]
                    }
                }
            }

            let connectResult = withUnsafePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    Darwin.connect(sock, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            if connectResult == 0 {
                return sock
            }
            Darwin.close(sock)
        }
        return nil
    }

    private func sendFrame(opcode: UInt32, payload: [String: Any]) -> Bool {
        guard fd >= 0,
              let jsonData = try? JSONSerialization.data(withJSONObject: payload) else {
            return false
        }

        var packet = Data(capacity: 8 + jsonData.count)
        var opLE = opcode.littleEndian
        var lenLE = UInt32(jsonData.count).littleEndian
        packet.append(Data(bytes: &opLE, count: 4))
        packet.append(Data(bytes: &lenLE, count: 4))
        packet.append(jsonData)

        return packet.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return false }
            var totalSent = 0
            while totalSent < packet.count {
                let n = Darwin.send(fd, base.advanced(by: totalSent), packet.count - totalSent, 0)
                if n <= 0 { return false }
                totalSent += n
            }
            return true
        }
    }

    private func readFrame() -> Data? {
        guard fd >= 0 else { return nil }
        var header = [UInt8](repeating: 0, count: 8)
        guard readExact(into: &header, count: 8) else { return nil }

        let length = header.withUnsafeBytes { ptr -> UInt32 in
            ptr.load(fromByteOffset: 4, as: UInt32.self).littleEndian
        }
        guard length > 0 && length < 262_144 else { return Data() }

        var body = [UInt8](repeating: 0, count: Int(length))
        guard readExact(into: &body, count: Int(length)) else { return nil }
        return Data(body)
    }

    private func readExact(into buffer: inout [UInt8], count: Int) -> Bool {
        var total = 0
        while total < count {
            let n = buffer.withUnsafeMutableBytes { rawBuf -> Int in
                guard let base = rawBuf.baseAddress else { return -1 }
                return Darwin.recv(fd, base.advanced(by: total), count - total, 0)
            }
            if n <= 0 { return false }
            total += n
        }
        return true
    }

    private func closeSocket() {
        if fd >= 0 {
            Darwin.close(fd)
            fd = -1
        }
    }
}
