import Foundation
import AppKit
import ApplicationServices

/// Snapshot of Now Playing metadata read from TIDAL Desktop (`com.tidal.desktop`).
struct TidalNowPlayingSnapshot: Equatable, Sendable {
    let title: String
    let artist: String
    let album: String
    let duration: Double
    let elapsedTime: Double
    let isPlaying: Bool
    let artworkURL: String
    let volume: Double?
}

/// Zero-Accessibility MediaRemote helper bridge for `TIDAL.app` (`com.tidal.desktop`).
/// Since TIDAL Desktop is Electron-based and ships no AppleScript dictionary, this bridge
/// prefers `media-control` (`brew tap ungive/media-control && brew trust ungive/media-control && brew install media-control`)
/// with real-time `media-control stream` push updates + `--bundle-id=com.tidal.desktop` polling,
/// and falls back to `nowplaying-cli`.
enum TidalMediaBridge {
    nonisolated static let bundleID = "com.tidal.desktop"
    nonisolated static let installCommand = "brew tap ungive/media-control && brew trust ungive/media-control && brew install media-control"

    @MainActor
    static func copyInstallCommand() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(installCommand, forType: .string)
    }

    enum HelperTool: Equatable, Sendable {
        case mediaControl(path: String)
        case nowPlayingCLI(path: String)

        var displayName: String {
            switch self {
            case .mediaControl: return "media-control"
            case .nowPlayingCLI: return "nowplaying-cli"
            }
        }
    }

    private nonisolated static let searchPaths = [
        "/opt/homebrew/bin",
        "/usr/local/bin",
        "/usr/bin"
    ]

    /// Detects the best available MediaRemote CLI helper on disk.
    nonisolated static func detectHelper() -> HelperTool? {
        let fm = FileManager.default
        for dir in searchPaths {
            let p = "\(dir)/media-control"
            if fm.isExecutableFile(atPath: p) { return .mediaControl(path: p) }
        }
        for dir in searchPaths {
            let p = "\(dir)/nowplaying-cli"
            if fm.isExecutableFile(atPath: p) { return .nowPlayingCLI(path: p) }
        }
        return nil
    }

    /// Runs a short-lived CLI helper safely without shell interpolation.
    nonisolated static func runProcess(executable: String, arguments: [String], timeout: TimeInterval = 1.5) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice

        let done = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in done.signal() }

        do {
            try proc.run()
        } catch {
            return nil
        }

        if done.wait(timeout: .now() + timeout) == .timedOut {
            proc.terminate()
            return nil
        }
        guard proc.terminationStatus == 0 else { return nil }
        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        return String(data: data, encoding: .utf8)
    }

    /// Reads TIDAL's current Now Playing state directly via `--bundle-id=com.tidal.desktop`
    /// so Auralis's own `MPNowPlayingInfoCenter` never interferes.
    nonisolated static func poll(helper: HelperTool) -> TidalNowPlayingSnapshot? {
        switch helper {
        case .mediaControl(let path):
            if let targeted = runProcess(executable: path, arguments: ["get", "--bundle-id=\(bundleID)"]),
               !targeted.isEmpty,
               let snap = parseMediaControlJSON(targeted) {
                return snap
            }
            guard let raw = runProcess(executable: path, arguments: ["get"]), !raw.isEmpty else { return nil }
            return parseMediaControlJSON(raw)
        case .nowPlayingCLI(let path):
            guard let raw = runProcess(executable: path, arguments: ["get", "title", "artist", "album", "duration", "elapsedTime", "playbackRate"]) else {
                return nil
            }
            return parseNowPlayingCLI(raw)
        }
    }

    /// Pure check: returns true only when `media-control get --no-artwork` reports TIDAL as the active client.
    nonisolated static func isActiveMediaRemoteClientTidal(_ raw: String) -> Bool {
        guard let data = raw.data(using: .utf8),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return false
        }
        let bid = ((json["bundleIdentifier"] as? String) ?? (json["clientBundleIdentifier"] as? String) ?? "").lowercased()
        return bid.contains("tidal")
    }

    /// Returns true only when `media-control` confirms TIDAL is currently the active MediaRemote Now Playing client.
    nonisolated static func isTidalActiveClient(helper: HelperTool) -> Bool {
        switch helper {
        case .mediaControl(let path):
            guard let raw = runProcess(executable: path, arguments: ["get", "--no-artwork"]), !raw.isEmpty else {
                return false
            }
            return isActiveMediaRemoteClientTidal(raw)
        case .nowPlayingCLI:
            // nowplaying-cli does not report bundleIdentifier, so never blindly fire global commands from pauseAppIfRunning.
            return false
        }
    }

    /// Checks whether macOS Accessibility permission is granted (needed only for background
    /// `System Events` menu-bar control when another app currently owns MediaRemote).
    nonisolated static func isAccessibilityTrusted(prompt: Bool = false) -> Bool {
        if prompt {
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            return AXIsProcessTrustedWithOptions(options)
        }
        return AXIsProcessTrusted()
    }

    /// Sends Play / Pause / Next / Previous directly to `TIDAL.app`'s native `Playback` menu bar
    /// via System Events — works reliably in the background even when Apple Music or Spotify owns MediaRemote.
    /// Returns `true` only if Accessibility is granted and the command succeeded.
    @discardableResult
    nonisolated static func sendMenuBarCommand(_ command: String) -> Bool {
        guard isAccessibilityTrusted(prompt: false) else { return false }

        let body: String
        switch command {
        case "play":
            body = """
            if exists menu item "Play" of menu "Playback" of menu bar 1 then
                click menu item "Play" of menu "Playback" of menu bar 1
                return "ok"
            end if
            """
        case "pause":
            body = """
            if exists menu item "Pause" of menu "Playback" of menu bar 1 then
                click menu item "Pause" of menu "Playback" of menu bar 1
                return "ok"
            end if
            """
        case "playpause":
            body = """
            if exists menu item "Pause" of menu "Playback" of menu bar 1 then
                click menu item "Pause" of menu "Playback" of menu bar 1
                return "ok"
            else if exists menu item "Play" of menu "Playback" of menu bar 1 then
                click menu item "Play" of menu "Playback" of menu bar 1
                return "ok"
            end if
            """
        case "next":
            body = """
            if exists menu item "Next" of menu "Playback" of menu bar 1 then
                click menu item "Next" of menu "Playback" of menu bar 1
                return "ok"
            end if
            """
        case "previous":
            body = """
            if exists menu item "Previous" of menu "Playback" of menu bar 1 then
                click menu item "Previous" of menu "Playback" of menu bar 1
                return "ok"
            end if
            """
        case "shuffle":
            body = """
            if exists menu item "Shuffle" of menu "Playback" of menu bar 1 then
                click menu item "Shuffle" of menu "Playback" of menu bar 1
                return "ok"
            end if
            """
        case "repeat":
            body = """
            if exists menu item "Repeat" of menu "Playback" of menu bar 1 then
                click menu item "Repeat" of menu "Playback" of menu bar 1
                return "ok"
            end if
            """
        case "volup":
            body = """
            if exists menu item "Volume up" of menu "Playback" of menu bar 1 then
                click menu item "Volume up" of menu "Playback" of menu bar 1
                return "ok"
            end if
            """
        case "voldown":
            body = """
            if exists menu item "Volume down" of menu "Playback" of menu bar 1 then
                click menu item "Volume down" of menu "Playback" of menu bar 1
                return "ok"
            end if
            """
        default:
            return false
        }

        let source = """
        tell application "System Events"
            if exists process "TIDAL" then
                tell process "TIDAL"
                    \(body)
                end tell
            end if
        end tell
        return "miss"
        """
        guard let script = NSAppleScript(source: source) else { return false }
        var err: NSDictionary?
        let out = script.executeAndReturnError(&err).stringValue
        return err == nil && out == "ok"
    }

    /// Reads TIDAL's native `Playback` menu checkmarks (`AXMenuItemMarkChar`) for Shuffle & Repeat.
    /// Returns `nil` when Accessibility isn't granted or TIDAL isn't running.
    nonisolated static func readPlaybackMenuToggles() -> (shuffle: Bool, repeating: Bool)? {
        guard isAccessibilityTrusted(prompt: false) else { return nil }
        let source = """
        tell application "System Events"
            if not (exists process "TIDAL") then return ""
            tell process "TIDAL"
                set shuf to "0"
                set rep to "0"
                try
                    set m1 to value of attribute "AXMenuItemMarkChar" of menu item "Shuffle" of menu "Playback" of menu bar 1
                    if m1 is not missing value and m1 is not "" then set shuf to "1"
                end try
                try
                    set m2 to value of attribute "AXMenuItemMarkChar" of menu item "Repeat" of menu "Playback" of menu bar 1
                    if m2 is not missing value and m2 is not "" then set rep to "1"
                end try
                return shuf & "," & rep
            end tell
        end tell
        """
        guard let script = NSAppleScript(source: source) else { return nil }
        var err: NSDictionary?
        guard err == nil,
              let out = script.executeAndReturnError(&err).stringValue,
              out.contains(",") else { return nil }
        let parts = out.split(separator: ",")
        guard parts.count == 2 else { return nil }
        return (parts[0] == "1", parts[1] == "1")
    }

    /// Sends a transport command via the detected MediaRemote helper.
    /// When `requireTidalActiveClient` is true (always for `pause`), verifies TIDAL is the active MediaRemote client
    /// first so global `media-control` commands never accidentally pause YouTube Music, Spotify, Apple Music, or Local!
    nonisolated static func sendCommand(
        _ command: String,
        value: Double? = nil,
        helper: HelperTool,
        requireTidalActiveClient: Bool = true
    ) {
        if requireTidalActiveClient && !isTidalActiveClient(helper: helper) {
            return
        }
        switch helper {
        case .mediaControl(let path):
            switch command {
            case "play":
                _ = runProcess(executable: path, arguments: ["play"])
            case "pause":
                _ = runProcess(executable: path, arguments: ["pause"])
            case "playpause":
                _ = runProcess(executable: path, arguments: ["toggle-play-pause"])
            case "next":
                _ = runProcess(executable: path, arguments: ["next-track"])
            case "previous":
                _ = runProcess(executable: path, arguments: ["previous-track"])
            case "seek":
                if let sec = value, sec.isFinite {
                    _ = runProcess(executable: path, arguments: ["seek", String(format: "%.2f", max(0, sec))])
                }
            default:
                break
            }
        case .nowPlayingCLI(let path):
            switch command {
            case "play":
                _ = runProcess(executable: path, arguments: ["play"])
            case "pause":
                _ = runProcess(executable: path, arguments: ["pause"])
            case "playpause":
                _ = runProcess(executable: path, arguments: ["togglePlayPause"])
            case "next":
                _ = runProcess(executable: path, arguments: ["next"])
            case "previous":
                _ = runProcess(executable: path, arguments: ["previous"])
            case "seek":
                if let sec = value, sec.isFinite {
                    _ = runProcess(executable: path, arguments: ["seek", String(format: "%.2f", max(0, sec))])
                }
            default:
                break
            }
        }
    }

    private nonisolated static let maxArtworkBase64Chars = 3 * 1024 * 1024

    private nonisolated static func decodeCachedArtwork(from payload: [String: Any], title: String, artist: String) -> String {
        guard let artB64 = payload["artworkData"] as? String,
              !artB64.isEmpty,
              artB64.count <= maxArtworkBase64Chars,
              let artData = Data(base64Encoded: artB64) else {
            return ""
        }
        return writeCachedArtwork(artData, trackKey: "\(title)|\(artist)")
    }

    enum StreamLineResult: Equatable, Sendable {
        case snapshot(TidalNowPlayingSnapshot)
        case otherClient
        case ignored
    }

    /// Returns true when a `media-control stream` NDJSON line reports a non-TIDAL bundle ID
    /// (meaning another app just became active or updated playback on MediaRemote).
    nonisolated static func isNonTidalStreamLine(_ rawLine: String) -> Bool {
        if case .otherClient = parseStreamLine(rawLine, persistArtwork: false) { return true }
        return false
    }

    /// Pure parser for a single NDJSON line from `media-control stream`.
    /// Supports both flat objects and `{"type":"data","diff":...,"payload":{...}}` envelopes.
    /// Returns `nil` when the payload belongs to a non-TIDAL bundle ID or carries no track title.
    nonisolated static func parseStreamLineJSON(
        _ rawLine: String,
        previous: TidalNowPlayingSnapshot? = nil,
        persistArtwork: Bool = true,
        now: Date = Date()
    ) -> TidalNowPlayingSnapshot? {
        if case .snapshot(let snap) = parseStreamLine(rawLine, previous: previous, persistArtwork: persistArtwork, now: now) {
            return snap
        }
        return nil
    }

    /// Single-pass parser for `media-control stream` NDJSON lines (avoids double-decoding large artwork JSON).
    nonisolated static func parseStreamLine(
        _ rawLine: String,
        previous: TidalNowPlayingSnapshot? = nil,
        persistArtwork: Bool = true,
        now: Date = Date()
    ) -> StreamLineResult {
        let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let data = trimmed.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: data) else {
            return .ignored
        }

        let root: [String: Any]
        if let dict = parsed as? [String: Any] {
            root = dict
        } else if let arr = parsed as? [[String: Any]], let first = arr.first(where: { isTidalDict($0) }) {
            root = first
        } else {
            return .ignored
        }

        let isDiff = (root["diff"] as? Bool) ?? false
        let payload = (root["payload"] as? [String: Any]) ?? root
        let bid = ((payload["bundleIdentifier"] as? String) ?? (payload["clientBundleIdentifier"] as? String) ?? "").lowercased()
        if !bid.isEmpty && !bid.contains("tidal") {
            return .otherClient
        }

        if isDiff, let prev = previous {
            let title = ((payload["title"] as? String) ?? prev.title).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return .ignored }
            let artist = ((payload["artist"] as? String) ?? prev.artist).trimmingCharacters(in: .whitespacesAndNewlines)
            let album = ((payload["album"] as? String) ?? prev.album).trimmingCharacters(in: .whitespacesAndNewlines)
            let duration = numberValue(payload["duration"]) ?? prev.duration
            let playing: Bool
            if let b = payload["playing"] as? Bool {
                playing = b
            } else if let rate = numberValue(payload["playbackRate"]) {
                playing = rate > 0.01
            } else {
                playing = prev.isPlaying
            }
            let elapsed = computeElapsed(payload: payload, fallback: prev.elapsedTime, isPlaying: playing, duration: duration, now: now)
            var art = (title == prev.title && artist == prev.artist) ? prev.artworkURL : ""
            if persistArtwork {
                let decoded = decodeCachedArtwork(from: payload, title: title, artist: artist)
                if !decoded.isEmpty { art = decoded }
            }
            return .snapshot(TidalNowPlayingSnapshot(
                title: title,
                artist: artist,
                album: album,
                duration: max(0, duration),
                elapsedTime: max(0, elapsed),
                isPlaying: playing,
                artworkURL: art,
                volume: nil
            ))
        }

        if let snap = parseMediaControlDictionary(payload, persistArtwork: persistArtwork, now: now) {
            return .snapshot(snap)
        }
        return .ignored
    }

    /// Pure parser for `media-control get` JSON output (accepts either a JSON object or JSON array from `--bundle-id`).
    /// Rejects tracks reported by non-TIDAL bundle IDs so Spotify/YT Music/Auralis never bleed into the TIDAL deck.
    nonisolated static func parseMediaControlJSON(
        _ raw: String,
        persistArtwork: Bool = true,
        now: Date = Date()
    ) -> TidalNowPlayingSnapshot? {
        guard let data = raw.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: data) else {
            return nil
        }
        if let dict = parsed as? [String: Any] {
            return parseMediaControlDictionary(dict, persistArtwork: persistArtwork, now: now)
        }
        if let list = parsed as? [[String: Any]], let match = list.first(where: { isTidalDict($0) }) {
            return parseMediaControlDictionary(match, persistArtwork: persistArtwork, now: now)
        }
        return nil
    }

    private nonisolated static func isTidalDict(_ json: [String: Any]) -> Bool {
        let bid = ((json["bundleIdentifier"] as? String) ?? (json["clientBundleIdentifier"] as? String) ?? "").lowercased()
        return bid.contains("tidal")
    }

    private nonisolated static func parseMediaControlDictionary(
        _ json: [String: Any],
        persistArtwork: Bool,
        now: Date
    ) -> TidalNowPlayingSnapshot? {
        let bid = ((json["bundleIdentifier"] as? String) ?? (json["clientBundleIdentifier"] as? String) ?? "").lowercased()
        if !bid.isEmpty && !bid.contains("tidal") {
            return nil
        }
        let title = ((json["title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        let artist = ((json["artist"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let album = ((json["album"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let duration = numberValue(json["duration"]) ?? 0
        let playing: Bool
        if let b = json["playing"] as? Bool {
            playing = b
        } else if let rate = numberValue(json["playbackRate"]) {
            playing = rate > 0.01
        } else {
            playing = false
        }
        let elapsed = computeElapsed(payload: json, fallback: 0, isPlaying: playing, duration: duration, now: now)

        let artworkURL = persistArtwork ? decodeCachedArtwork(from: json, title: title, artist: artist) : ""

        return TidalNowPlayingSnapshot(
            title: title,
            artist: artist,
            album: album,
            duration: max(0, duration),
            elapsedTime: max(0, elapsed),
            isPlaying: playing,
            artworkURL: artworkURL,
            volume: nil
        )
    }

    /// Computes live playback position using `elapsedTimeNow` or `elapsedTime + (now - timestamp) * playbackRate`.
    private nonisolated static func computeElapsed(
        payload: [String: Any],
        fallback: Double,
        isPlaying: Bool,
        duration: Double,
        now: Date
    ) -> Double {
        var value: Double
        if let live = numberValue(payload["elapsedTimeNow"]) {
            value = live
        } else {
            let base = numberValue(payload["elapsedTime"]) ?? fallback
            let rate = numberValue(payload["playbackRate"]) ?? (isPlaying ? 1.0 : 0.0)
            if isPlaying, rate > 0.01, let tsStr = payload["timestamp"] as? String,
               let ts = parseISODate(tsStr) {
                let delta = max(0, now.timeIntervalSince(ts))
                value = base + delta * rate
            } else {
                value = base
            }
        }
        value = max(0, value)
        if duration > 0 {
            value = min(value, duration)
        }
        return value
    }

    /// Pure parser for line-delimited `nowplaying-cli get title artist album duration elapsedTime playbackRate`.
    nonisolated static func parseNowPlayingCLI(_ raw: String) -> TidalNowPlayingSnapshot? {
        let lines = raw.components(separatedBy: .newlines)
        guard lines.count >= 6 else { return nil }
        func clean(_ s: String) -> String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return (t == "null" || t == "(null)") ? "" : t
        }
        let title = clean(lines[0])
        guard !title.isEmpty else { return nil }
        let artist = clean(lines[1])
        let album = clean(lines[2])
        let duration = Double(clean(lines[3])) ?? 0
        let elapsed = Double(clean(lines[4])) ?? 0
        let rate = Double(clean(lines[5])) ?? 0
        return TidalNowPlayingSnapshot(
            title: title,
            artist: artist,
            album: album,
            duration: max(0, duration),
            elapsedTime: max(0, elapsed),
            isPlaying: rate > 0.01,
            artworkURL: "",
            volume: nil
        )
    }

    private nonisolated static func parseISODate(_ raw: String) -> Date? {
        if let d = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(raw) {
            return d
        }
        return try? Date.ISO8601FormatStyle(includingFractionalSeconds: false).parse(raw)
    }

    private nonisolated static func numberValue(_ raw: Any?) -> Double? {
        if let d = raw as? Double, d.isFinite { return d }
        if let i = raw as? Int { return Double(i) }
        if let n = raw as? NSNumber, n.doubleValue.isFinite { return n.doubleValue }
        if let s = raw as? String, let d = Double(s), d.isFinite { return d }
        return nil
    }

    private nonisolated static func writeCachedArtwork(_ data: Data, trackKey: String) -> String {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return ""
        }
        let fm = FileManager.default
        let dir = caches.appendingPathComponent("com.nonbytes.auralis", isDirectory: true)
        let hash = fnv1aHex(trackKey)
        let keyFile = dir.appendingPathComponent("tidal-artwork.key")
        let imgFile = dir.appendingPathComponent("tidal-artwork-\(hash).img")
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        if let existingKey = try? String(contentsOf: keyFile, encoding: .utf8),
           existingKey == trackKey,
           fm.fileExists(atPath: imgFile.path) {
            return imgFile.absoluteString
        }
        do {
            // Keep only one cached artwork file on disk, with a unique URL per track so NSCache never serves stale art.
            if let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
                for entry in entries where entry.lastPathComponent.hasPrefix("tidal-artwork") && entry.lastPathComponent.hasSuffix(".img") && entry != imgFile {
                    try? fm.removeItem(at: entry)
                }
            }
            try data.write(to: imgFile, options: .atomic)
            try trackKey.write(to: keyFile, atomically: true, encoding: .utf8)
            return imgFile.absoluteString
        } catch {
            return ""
        }
    }

    private nonisolated static func fnv1aHex(_ string: String) -> String {
        var hash: UInt64 = 14695981039346656037
        for byte in string.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return String(format: "%016llx", hash)
    }
}

/// Manages a long-lived `media-control stream` subprocess for instant 0 ms TIDAL updates with near-zero CPU.
final class TidalStreamController: @unchecked Sendable {
    private var lock = os_unfair_lock()
    private var process: Process?
    private var stdoutPipe: Pipe?
    private var lineBuffer = Data()
    private var lastSnapshot: TidalNowPlayingSnapshot?
    private let maxLineBufferBytes = 4 * 1024 * 1024 // 4 MB safety cap (base64 artwork can be ~1 MB)

    var isRunning: Bool {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        return process?.isRunning ?? false
    }

    func start(
        mediaControlPath: String,
        onSnapshot: @escaping @Sendable (TidalNowPlayingSnapshot) -> Void,
        onOtherClientActive: (@Sendable () -> Void)? = nil,
        onStopped: @escaping @Sendable () -> Void
    ) {
        stop()

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: mediaControlPath)
        proc.arguments = ["stream"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty, let self = self else { return }
            self.consumeChunk(chunk, onSnapshot: onSnapshot, onOtherClientActive: onOtherClientActive)
        }

        proc.terminationHandler = { [weak self] _ in
            pipe.fileHandleForReading.readabilityHandler = nil
            self?.clearProcessRef()
            onStopped()
        }

        do {
            try proc.run()
            os_unfair_lock_lock(&lock)
            process = proc
            stdoutPipe = pipe
            lineBuffer.removeAll(keepingCapacity: true)
            os_unfair_lock_unlock(&lock)
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            onStopped()
        }
    }

    func stop() {
        os_unfair_lock_lock(&lock)
        let proc = process
        let pipe = stdoutPipe
        process = nil
        stdoutPipe = nil
        lineBuffer.removeAll(keepingCapacity: false)
        lastSnapshot = nil
        os_unfair_lock_unlock(&lock)

        pipe?.fileHandleForReading.readabilityHandler = nil
        if let proc, proc.isRunning {
            proc.terminate()
        }
    }

    private func clearProcessRef() {
        os_unfair_lock_lock(&lock)
        process = nil
        stdoutPipe = nil
        lineBuffer.removeAll(keepingCapacity: false)
        os_unfair_lock_unlock(&lock)
    }

    private func consumeChunk(
        _ chunk: Data,
        onSnapshot: @escaping @Sendable (TidalNowPlayingSnapshot) -> Void,
        onOtherClientActive: (@Sendable () -> Void)? = nil
    ) {
        var lines: [String] = []
        var prev: TidalNowPlayingSnapshot?
        os_unfair_lock_lock(&lock)
        if lineBuffer.count + chunk.count > maxLineBufferBytes {
            lineBuffer.removeAll(keepingCapacity: true)
        } else {
            lineBuffer.append(chunk)
        }
        while let nl = lineBuffer.firstIndex(of: 0x0A) {
            let slice = lineBuffer[..<nl]
            lineBuffer.removeSubrange(...nl)
            if let str = String(data: slice, encoding: .utf8), !str.isEmpty {
                lines.append(str)
            }
        }
        prev = lastSnapshot
        os_unfair_lock_unlock(&lock)

        var currentPrev = prev
        var sawOtherClient = false
        for line in lines {
            switch TidalMediaBridge.parseStreamLine(line, previous: currentPrev) {
            case .snapshot(let snap):
                currentPrev = snap
                os_unfair_lock_lock(&lock)
                lastSnapshot = snap
                os_unfair_lock_unlock(&lock)
                onSnapshot(snap)
            case .otherClient:
                sawOtherClient = true
            case .ignored:
                break
            }
        }
        if sawOtherClient {
            onOtherClientActive?()
        }
    }
}
