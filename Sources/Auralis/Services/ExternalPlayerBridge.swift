import Foundation
import AppKit
import Carbon
import Combine

struct ExternalSearchResult: Identifiable, Hashable {
    let id: String
    let title: String
    let artist: String
    let album: String
    let durationSeconds: Double
    let artworkURL: String?
    let appleLibraryDatabaseID: Int?
    let deepLinkURL: String?

    var formattedDuration: String {
        guard durationSeconds > 0, durationSeconds.isFinite else { return "" }
        let total = Int(round(durationSeconds))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// Native macOS bridge for Spotify.app (`com.spotify.client`) and Apple Music.app (`com.apple.Music`).
/// Runs all AppleScript queries on a dedicated background serial queue so the UI never blocks,
/// listens to DistributedNotifications for instant track updates, and fetches crisp 600×600 artwork
/// for Apple Music via iTunes Search API (enabling Cinema Mode, Share Cards & Discord RPC).
@MainActor
final class ExternalPlayerBridge: ObservableObject {
    @Published private(set) var activeSource: MusicSource = .youtubeMusic
    @Published private(set) var isTargetAppRunning: Bool = false
    @Published private(set) var isTargetAppInstalled: Bool = true
    @Published private(set) var externalTrackURL: String = ""
    @Published private(set) var searchResultsLibrary: [ExternalSearchResult] = []
    @Published private(set) var searchResultsCatalog: [ExternalSearchResult] = []
    @Published private(set) var isSearching: Bool = false
    @Published private(set) var lastSearchQuery: String = ""
    @Published private(set) var tidalHelperName: String? = nil
    @Published private(set) var tidalStreamActive: Bool = false
    @Published private(set) var tidalAccessibilityTrusted: Bool = false
    @Published private(set) var tidalShuffleOn: Bool = false
    @Published private(set) var tidalRepeatOn: Bool = false

    private let playbackState: PlaybackState
    private let scriptQueue = DispatchQueue(label: "com.nonbytes.auralis.external-player", qos: .userInitiated)
    private let volumeQueue = DispatchQueue(label: "com.nonbytes.auralis.external-volume", qos: .userInteractive)
    /// Accessed exclusively on `scriptQueue`: caches pre-compiled NSAppleScript objects so repeated polls
    /// and transport commands skip AppleScript parsing/sdef compilation overhead.
    private final class CompiledScriptStore: @unchecked Sendable {
        private var cache: [String: NSAppleScript] = [:]
        var isPollInFlight: Bool = false

        func execute(_ source: String, cacheKey: String? = nil) -> String? {
            var err: NSDictionary?
            let script: NSAppleScript?
            if let key = cacheKey {
                if let cached = cache[key] {
                    script = cached
                } else if let compiled = NSAppleScript(source: source) {
                    _ = compiled.compileAndReturnError(&err)
                    cache[key] = compiled
                    script = compiled
                } else {
                    script = nil
                }
            } else {
                script = NSAppleScript(source: source)
            }
            return script?.executeAndReturnError(&err).stringValue
        }

        /// Executes a precompiled single-argument AppleScript subroutine (`setVol(v)` or `seekTo(pos)`)
        /// via AppleEvent, skipping parsing/sdef compilation completely.
        private var handlerScripts: [String: NSAppleScript] = [:]

        func callHandler(appName: String, handlerName: String, scriptBody: String, arg: NSAppleEventDescriptor) {
            let key = "\(appName)::\(handlerName)"
            let script: NSAppleScript
            if let cached = handlerScripts[key] {
                script = cached
            } else {
                let src = """
                on \(handlerName)(v)
                    \(scriptBody)
                end \(handlerName)
                """
                guard let compiled = NSAppleScript(source: src) else { return }
                var compileErr: NSDictionary?
                guard compiled.compileAndReturnError(&compileErr) else { return }
                handlerScripts[key] = compiled
                script = compiled
            }

            let params = NSAppleEventDescriptor.list()
            params.insert(arg, at: 1)

            let event = NSAppleEventDescriptor.appleEvent(
                withEventClass: AEEventClass(kASAppleScriptSuite),
                eventID: AEEventID(kASSubroutineEvent),
                targetDescriptor: NSAppleEventDescriptor.null(),
                returnID: AEReturnID(kAutoGenerateReturnID),
                transactionID: AETransactionID(kAnyTransactionID)
            )
            event.setParam(NSAppleEventDescriptor(string: handlerName), forKeyword: AEKeyword(keyASSubroutineName))
            event.setParam(params, forKeyword: AEKeyword(keyDirectObject))

            var err: NSDictionary?
            script.executeAppleEvent(event, error: &err)
        }

        func setVolume(appName: String, value: Int) {
            callHandler(
                appName: appName,
                handlerName: "setVol",
                scriptBody: "tell application \"\(appName)\" to set sound volume to v",
                arg: NSAppleEventDescriptor(int32: Int32(value))
            )
        }

        func seek(appName: String, seconds: Double) {
            callHandler(
                appName: appName,
                handlerName: "seekTo",
                scriptBody: "tell application \"\(appName)\" to set player position to v",
                arg: NSAppleEventDescriptor(double: seconds)
            )
        }
    }
    private let scriptStore = CompiledScriptStore()
    private var pendingVolumeBySource: [MusicSource: Int] = [:]
    private var volumeDispatchInFlight: Set<MusicSource> = []
    private var lastLocalVolumeSetAt: [MusicSource: Date] = [:]
    private var lastLocalSeekAt: [MusicSource: Date] = [:]
    private var pollTimer: Timer?
    private var pollIntervalCurrent: TimeInterval = 0
    private var distributedObservers: [NSObjectProtocol] = []
    private var fadeTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var switchRefreshTask: Task<Void, Never>?
    private var installedBySource: [MusicSource: Bool] = [:]
    private var preMuteVolumeBySource: [MusicSource: Double] = [.spotify: 70, .appleMusic: 70]
    private var mutedBySource: [MusicSource: Bool] = [:]
    private var lastTrackTitleBySource: [MusicSource: String] = [:]
    private var appleArtworkCache: [String: String] = [:]
    private var appleTrackURLCache: [String: String] = [:]
    private var cachedSnapshotBySource: [MusicSource: [String: Any]] = [:]
    private var lastPositionUpdatedAtBySource: [MusicSource: Date] = [:]
    private var inFlightArtworkKeys: Set<String> = []
    private var lastReportedTrackKey: String = ""
    private var lastSpotifyIsPlaying: Bool = false
    private var lastAppleMusicIsPlaying: Bool = false
    private var lastTidalIsPlaying: Bool = false
    private var tidalHelper: TidalMediaBridge.HelperTool?
    private let tidalStreamController = TidalStreamController()
    private var lastOtherClientPollAt: Date = .distantPast
    private var suppressStartUntil: [MusicSource: Date] = [:]
    var onExternalTrackChanged: (() -> Void)?
    var onExternalPlaybackStarted: ((MusicSource, [AnyHashable: Any]?) -> Void)?
    var onAnySourceStateChanged: (() -> Void)?

    var isSpotifyPlaying: Bool { lastSpotifyIsPlaying }
    var isAppleMusicPlaying: Bool { lastAppleMusicIsPlaying }
    var isTidalPlaying: Bool { lastTidalIsPlaying }

    func isMuted(for source: MusicSource) -> Bool {
        if source == activeSource {
            return (mutedBySource[source] ?? false) || playbackState.volume <= 0.5
        }
        return mutedBySource[source] ?? false
    }

    func trackTitle(for source: MusicSource) -> String {
        if let t = lastTrackTitleBySource[source], !t.isEmpty {
            return t
        }
        if let cached = cachedSnapshotBySource[source]?["title"] as? String,
           !cached.isEmpty, cached != source.displayName {
            return cached
        }
        return ""
    }

    func trackMetadata(for source: MusicSource) -> LiveTrackMetadata {
        guard let snap = cachedSnapshotBySource[source] else {
            let fallbackTitle = lastTrackTitleBySource[source] ?? ""
            return fallbackTitle.isEmpty ? .empty : LiveTrackMetadata(
                videoId: "", title: fallbackTitle, artist: "", album: "", artworkURL: "", duration: 0
            )
        }
        let title = (snap["title"] as? String) ?? ""
        guard !title.isEmpty, title != source.displayName else { return .empty }
        return LiveTrackMetadata(
            videoId: (snap["videoId"] as? String) ?? "",
            title: title,
            artist: (snap["artist"] as? String) ?? "",
            album: (snap["album"] as? String) ?? "",
            artworkURL: (snap["artworkURL"] as? String) ?? "",
            duration: (snap["duration"] as? Double) ?? 0
        )
    }

    func estimatedPosition(for source: MusicSource) -> Double {
        guard let snap = cachedSnapshotBySource[source],
              let base = snap["currentTime"] as? Double else { return 0 }
        let duration = (snap["duration"] as? Double) ?? 0
        let playing: Bool
        switch source {
        case .spotify: playing = isSpotifyPlaying
        case .appleMusic: playing = isAppleMusicPlaying
        case .tidal: playing = isTidalPlaying
        case .youtubeMusic, .localFiles: playing = false
        }
        let elapsed: Double
        if playing, let updatedAt = lastPositionUpdatedAtBySource[source] {
            elapsed = max(0, Date().timeIntervalSince(updatedAt))
        } else {
            elapsed = 0
        }
        let est = base + elapsed
        return duration > 0 ? min(est, duration) : est
    }

    init(playbackState: PlaybackState) {
        self.playbackState = playbackState
        self.refreshTidalHelper()
        installDistributedObservers()
        // Probe any already-running external apps once on startup so the Toolbar
        // Now-Playing pill and tab cache are synced immediately without visiting each tab first.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.probeAllRunningAppsOnce()
        }
    }

    func refreshTidalHelper() {
        let detected = TidalMediaBridge.detectHelper()
        if tidalHelper != detected { tidalHelper = detected }
        let nextName = detected?.displayName
        if tidalHelperName != nextName { tidalHelperName = nextName }
        let trusted = TidalMediaBridge.isAccessibilityTrusted(prompt: false)
        if tidalAccessibilityTrusted != trusted { tidalAccessibilityTrusted = trusted }
        if trusted && activeSource == .tidal {
            refreshTidalMenuStates()
        }
    }

    func refreshTidalMenuStates() {
        guard tidalAccessibilityTrusted else { return }
        scriptQueue.async { [weak self] in
            guard let states = TidalMediaBridge.readPlaybackMenuToggles() else { return }
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                if self.tidalShuffleOn != states.shuffle { self.tidalShuffleOn = states.shuffle }
                if self.tidalRepeatOn != states.repeating { self.tidalRepeatOn = states.repeating }
            }
        }
    }

    func toggleTidalShuffle() {
        guard tidalAccessibilityTrusted else {
            requestTidalAccessibility()
            return
        }
        tidalShuffleOn.toggle()
        scriptQueue.async { [weak self] in
            _ = TidalMediaBridge.sendMenuBarCommand("shuffle")
            Thread.sleep(forTimeInterval: 0.15)
            guard let self else { return }
            Task { @MainActor in self.refreshTidalMenuStates() }
        }
    }

    func toggleTidalRepeat() {
        guard tidalAccessibilityTrusted else {
            requestTidalAccessibility()
            return
        }
        tidalRepeatOn.toggle()
        scriptQueue.async { [weak self] in
            _ = TidalMediaBridge.sendMenuBarCommand("repeat")
            Thread.sleep(forTimeInterval: 0.15)
            guard let self else { return }
            Task { @MainActor in self.refreshTidalMenuStates() }
        }
    }

    func requestTidalAccessibility() {
        let trusted = TidalMediaBridge.isAccessibilityTrusted(prompt: true)
        tidalAccessibilityTrusted = trusted
        if !trusted, let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private func startTidalStreamIfPossible() {
        guard case .mediaControl(let path) = tidalHelper else {
            tidalStreamController.stop()
            tidalStreamActive = false
            return
        }
        guard !tidalStreamController.isRunning else {
            if !tidalStreamActive { tidalStreamActive = true }
            return
        }
        tidalStreamActive = true
        tidalStreamController.start(
            mediaControlPath: path,
            onSnapshot: { [weak self] snap in
                Task { @MainActor [weak self] in
                    guard let self = self else { return }
                    self.applyTidalSnapshot(snap, isActiveDeck: self.activeSource == .tidal)
                }
            },
            onOtherClientActive: { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self = self else { return }
                    // Another app took over MediaRemote; stream won't emit TIDAL's paused state, so do a targeted poll.
                    let now = Date()
                    guard now.timeIntervalSince(self.lastOtherClientPollAt) >= 0.4 else { return }
                    self.lastOtherClientPollAt = now
                    self.pollTidalStateNow()
                }
            },
            onStopped: { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self = self else { return }
                    self.tidalStreamActive = false
                }
            }
        )
    }

    private func probeAllRunningAppsOnce() {
        for src in [MusicSource.spotify, MusicSource.appleMusic, MusicSource.tidal] {
            guard let bid = src.externalBundleID,
                  !NSRunningApplication.runningApplications(withBundleIdentifier: bid).isEmpty else { continue }
            if src == .tidal {
                guard let helper = tidalHelper else { continue }
                scriptQueue.async { [weak self] in
                    guard let snap = TidalMediaBridge.poll(helper: helper) else { return }
                    Task { @MainActor [weak self] in
                        self?.applyTidalSnapshot(snap, isActiveDeck: self?.activeSource == .tidal)
                    }
                }
                continue
            }
            guard let scriptSource = pollScriptSource(for: src) else { continue }
            let store = scriptStore
            let cacheKey = "poll.\(src.rawValue)"
            scriptQueue.async { [weak self] in
                guard let output = store.execute(scriptSource, cacheKey: cacheKey) else { return }
                Task { @MainActor [weak self] in
                    self?.applyBackgroundProbeOutput(output, source: src)
                }
            }
        }
    }

    private func applyBackgroundProbeOutput(_ output: String, source: MusicSource) {
        let fields = output.components(separatedBy: "||")
        guard fields.count >= 9, fields[0].uppercased() != "STOPPED" else { return }
        let isPlaying = fields[0].lowercased() == "playing"
        let title = fields[1]
        let artist = fields[2]
        let album = fields[3]
        let duration = Double(fields[4].replacingOccurrences(of: ",", with: ".")) ?? 0
        let position = Double(fields[5].replacingOccurrences(of: ",", with: ".")) ?? 0
        let volume = Double(fields[6].replacingOccurrences(of: ",", with: ".")) ?? 100
        let artworkURL = fields[7]
        let rawId = fields[8]

        if source == .spotify { lastSpotifyIsPlaying = isPlaying }
        if source == .appleMusic { lastAppleMusicIsPlaying = isPlaying }
        if !title.isEmpty { lastTrackTitleBySource[source] = title }
        mutedBySource[source] = volume <= 0.5
        if volume > 1 { preMuteVolumeBySource[source] = volume }

        cachedSnapshotBySource[source] = [
            "hasTrack": !title.isEmpty,
            "videoId": rawId,
            "title": title,
            "artist": artist,
            "album": album,
            "artworkURL": artworkURL,
            "isPlaying": isPlaying,
            "currentTime": position,
            "duration": duration,
            "volume": volume,
            "isMuted": volume <= 0.5,
            "likeStatus": "INDIFFERENT"
        ]
        lastPositionUpdatedAtBySource[source] = Date()
        if source == .appleMusic && !title.isEmpty {
            fetchAppleMusicArtworkIfNeeded(title: title, artist: artist, key: "\(title)|\(artist)")
        }
        onAnySourceStateChanged?()
    }

    func stop() {
        tidalStreamController.stop()
        tidalStreamActive = false
        pollTimer?.invalidate()
        pollTimer = nil
        fadeTask?.cancel()
        fadeTask = nil
        searchTask?.cancel()
        searchTask = nil
        switchRefreshTask?.cancel()
        switchRefreshTask = nil
        for obs in distributedObservers {
            DistributedNotificationCenter.default().removeObserver(obs)
        }
        distributedObservers.removeAll()
    }

    func setActiveSource(_ source: MusicSource) {
        let changed = (activeSource != source)
        activeSource = source
        fadeTask?.cancel()
        fadeTask = nil
        switchRefreshTask?.cancel()
        switchRefreshTask = nil
        clearSearchResults()
        if changed {
            lastReportedTrackKey = ""
        }

        if source == .youtubeMusic || source == .localFiles {
            tidalStreamController.stop()
            tidalStreamActive = false
            pollTimer?.invalidate()
            pollTimer = nil
            isTargetAppRunning = false
            externalTrackURL = ""
            return
        }
        if source == .tidal {
            refreshTidalHelper()
            startTidalStreamIfPossible()
        } else {
            tidalStreamController.stop()
            tidalStreamActive = false
        }

        if changed {
            if let cached = cachedSnapshotBySource[source] {
                playbackState.update(from: cached)
                if !isTargetAppRunning { isTargetAppRunning = true }
            } else {
                playbackState.update(from: [
                    "hasTrack": false,
                    "videoId": "",
                    "title": source.displayName,
                    "artist": "Connecting…",
                    "album": "",
                    "artworkURL": "",
                    "isPlaying": false,
                    "currentTime": 0.0,
                    "duration": 0.0,
                    "likeStatus": "INDIFFERENT"
                ])
            }
        }

        updateAppInstalledStatus(for: source)
        // Coalesce IPC/AppleScript refresh on rapid tab switches so spam-clicking stays 120fps smooth
        switchRefreshTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 100_000_000)
            guard !Task.isCancelled, let self = self, self.activeSource == source else { return }
            self.refreshStateNow()
            self.startPolling()
        }
    }

    func openTargetApp() {
        guard let bid = activeSource.externalBundleID else { return }
        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) {
            let cfg = NSWorkspace.OpenConfiguration()
            cfg.activates = true
            NSWorkspace.shared.openApplication(at: appURL, configuration: cfg) { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 600_000_000)
                    self?.refreshStateNow()
                }
            }
        }
    }

    func clearSearchResults() {
        searchTask?.cancel()
        searchTask = nil
        isSearching = false
        lastSearchQuery = ""
        searchResultsLibrary = []
        searchResultsCatalog = []
    }

    nonisolated static func tidalSearchURL(query: String) -> URL? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = "listen.tidal.com"
        comps.path = "/search"
        comps.queryItems = [URLQueryItem(name: "q", value: trimmed)]
        return comps.url
    }

    func searchInTargetApp(_ query: String, for target: MusicSource? = nil, autoPlayTitle: String? = nil) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        switch target ?? activeSource {
        case .spotify:
            if let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
               let url = URL(string: "spotify:search:\(encoded)") {
                NSWorkspace.shared.open(url)
            }
        case .appleMusic:
            performAppleMusicSearch(trimmed, autoPlayTitle: autoPlayTitle)
        case .tidal:
            guard let url = Self.tidalSearchURL(query: trimmed) else { return }
            if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: TidalMediaBridge.bundleID) {
                let cfg = NSWorkspace.OpenConfiguration()
                cfg.activates = true
                NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: cfg)
            } else {
                NSWorkspace.shared.open(url)
            }
        case .youtubeMusic, .localFiles:
            break
        }
    }

    func playOrOpenSearchResult(_ result: ExternalSearchResult) {
        if let dbID = result.appleLibraryDatabaseID {
            onExternalPlaybackStarted?(.appleMusic, nil)
            let script = """
            tell application "Music"
                play (first track of library playlist 1 whose database ID is \(dbID))
            end tell
            """
            runScript(script)
            scheduleQuickRefresh()
            return
        }
        if let deepLink = result.deepLinkURL,
           let url = URL(string: deepLink),
           let scheme = url.scheme?.lowercased(),
           (scheme == "https" || scheme == "music") {
            if url.host == "listen.tidal.com",
               let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: TidalMediaBridge.bundleID) {
                let cfg = NSWorkspace.OpenConfiguration()
                cfg.activates = true
                NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: cfg)
            } else {
                NSWorkspace.shared.open(url)
            }
            scheduleQuickRefresh()
        }
    }

    /// In-app catalog search dropdown for the TIDAL tab (reuses public iTunes metadata, opens directly in TIDAL.app).
    func searchTidalCatalog(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        searchTask?.cancel()
        lastSearchQuery = trimmed
        isSearching = true
        searchResultsLibrary = []
        searchResultsCatalog = []

        let regionCode = (Locale.current.region?.identifier.lowercased()).flatMap { $0.count == 2 ? $0 : nil } ?? "th"
        searchTask = Task { [weak self] in
            guard let self = self else { return }
            let rawHits = await Self.fetchAppleCatalogSearch(query: trimmed, country: regionCode)
            guard !Task.isCancelled else { return }
            let mapped = rawHits.map { item -> ExternalSearchResult in
                let q = PlaybackRouter.crossAppSearchQuery(title: item.title, artist: item.artist)
                let link = Self.tidalSearchURL(query: q)?.absoluteString
                return ExternalSearchResult(
                    id: "tidal.\(item.id)",
                    title: item.title,
                    artist: item.artist,
                    album: item.album,
                    durationSeconds: item.durationSeconds,
                    artworkURL: item.artworkURL,
                    appleLibraryDatabaseID: nil,
                    deepLinkURL: link
                )
            }
            self.searchResultsCatalog = mapped
            self.isSearching = false
        }
    }

    /// Safely pauses Spotify or Apple Music ONLY if that app is currently running and playing (never launches closed apps).
    func pauseAppIfRunning(_ source: MusicSource) {
        suppressStartUntil[source] = Date().addingTimeInterval(1.0)
        guard let bid = source.externalBundleID,
              !NSRunningApplication.runningApplications(withBundleIdentifier: bid).isEmpty else {
            if source == .spotify { lastSpotifyIsPlaying = false }
            if source == .appleMusic { lastAppleMusicIsPlaying = false }
            if source == .tidal { lastTidalIsPlaying = false }
            return
        }
        switch source {
        case .spotify:
            lastSpotifyIsPlaying = false
            runScript("""
            if application "Spotify" is running then
                tell application "Spotify"
                    if player state is playing then pause
                end tell
            end if
            """)
        case .appleMusic:
            lastAppleMusicIsPlaying = false
            runScript("""
            if application "Music" is running then
                tell application "Music"
                    if player state is playing then pause
                end tell
            end if
            """)
        case .tidal:
            let wasPlaying = lastTidalIsPlaying || (cachedSnapshotBySource[.tidal]?["isPlaying"] as? Bool == true)
            markTidalPausedOptimistically()
            let helper = tidalHelper
            // Never trust a stale `wasPlaying == false` cache alone: verify live MediaRemote ownership
            // so a background TIDAL stream cannot keep playing and sum into YouTube Music's mixdown tap.
            scriptQueue.async { [weak self] in
                if let helper, TidalMediaBridge.isTidalActiveClient(helper: helper) {
                    TidalMediaBridge.sendCommand("pause", helper: helper, requireTidalActiveClient: false)
                } else if wasPlaying {
                    _ = TidalMediaBridge.sendMenuBarCommand("pause")
                } else {
                    return
                }
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 450_000_000)
                    self?.pollTidalStateNow()
                }
            }
        case .youtubeMusic, .localFiles:
            break
        }
    }

    private func performAppleMusicSearch(_ query: String, autoPlayTitle: String? = nil) {
        searchTask?.cancel()
        lastSearchQuery = query
        isSearching = true
        searchResultsLibrary = []
        searchResultsCatalog = []

        let shouldSearchLibrary = isTargetAppRunning || (autoPlayTitle != nil && !NSRunningApplication.runningApplications(withBundleIdentifier: MusicSource.appleMusic.externalBundleID ?? "").isEmpty)
        let regionCode = (Locale.current.region?.identifier.lowercased()).flatMap { $0.count == 2 ? $0 : nil } ?? "th"

        searchTask = Task { [weak self] in
            guard let self = self else { return }

            async let catalogTask = Self.fetchAppleCatalogSearch(query: query, country: regionCode)
            async let libraryTask = shouldSearchLibrary
                ? self.fetchAppleLibrarySearch(query: query)
                : []

            let (libraryHits, catalogHits) = await (libraryTask, catalogTask)
            guard !Task.isCancelled else { return }

            self.searchResultsLibrary = libraryHits
            self.searchResultsCatalog = catalogHits
            self.isSearching = false

            if let targetTitle = autoPlayTitle?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
               !targetTitle.isEmpty,
               let match = libraryHits.first(where: { $0.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == targetTitle })
                ?? libraryHits.first(where: { $0.title.lowercased().contains(targetTitle) }) {
                self.playOrOpenSearchResult(match)
            }
        }
    }

    private func fetchAppleLibrarySearch(query: String) async -> [ExternalSearchResult] {
        let escaped = query
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let source = """
        tell application "Music"
            set matchedTracks to (search library playlist 1 for "\(escaped)")
            set outList to {}
            set maxCount to count of matchedTracks
            if maxCount > 8 then set maxCount to 8
            repeat with idx from 1 to maxCount
                set trk to item idx of matchedTracks
                try
                    set dbId to database ID of trk
                    set tName to name of trk
                    set tArtist to artist of trk
                    set tAlbum to album of trk
                    set tDur to duration of trk
                    set end of outList to ((dbId as string) & "\t" & tName & "\t" & tArtist & "\t" & tAlbum & "\t" & (tDur as string))
                end try
            end repeat
            set AppleScript's text item delimiters to linefeed
            return outList as string
        end tell
        """
        let queue = scriptQueue
        return await withCheckedContinuation { continuation in
            queue.async {
                var err: NSDictionary?
                let raw = NSAppleScript(source: source)?.executeAndReturnError(&err).stringValue ?? ""
                guard err == nil, !raw.isEmpty else {
                    continuation.resume(returning: [])
                    return
                }
                var results: [ExternalSearchResult] = []
                for line in raw.components(separatedBy: "\n") where !line.isEmpty {
                    let cols = line.components(separatedBy: "\t")
                    guard cols.count >= 5, let dbID = Int(cols[0]) else { continue }
                    let dur = Double(cols[4].replacingOccurrences(of: ",", with: ".")) ?? 0
                    results.append(ExternalSearchResult(
                        id: "lib-\(dbID)",
                        title: cols[1],
                        artist: cols[2],
                        album: cols[3],
                        durationSeconds: dur,
                        artworkURL: nil,
                        appleLibraryDatabaseID: dbID,
                        deepLinkURL: nil
                    ))
                }
                continuation.resume(returning: results)
            }
        }
    }

    private static func fetchAppleCatalogSearch(query: String, country: String) async -> [ExternalSearchResult] {
        var comps = URLComponents(string: "https://itunes.apple.com/search")!
        comps.queryItems = [
            URLQueryItem(name: "term", value: query),
            URLQueryItem(name: "media", value: "music"),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "12"),
            URLQueryItem(name: "country", value: country)
        ]
        guard let url = comps.url,
              let (data, resp) = try? await URLSession.shared.data(from: url),
              let http = resp as? HTTPURLResponse, http.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = json["results"] as? [[String: Any]] else {
            return []
        }

        var results: [ExternalSearchResult] = []
        results.reserveCapacity(items.count)
        for item in items {
            guard let trackId = item["trackId"] as? Int,
                  let title = item["trackName"] as? String else { continue }
            let artist = (item["artistName"] as? String) ?? ""
            let album = (item["collectionName"] as? String) ?? ""
            let durMs = (item["trackTimeMillis"] as? Double) ?? Double(item["trackTimeMillis"] as? Int ?? 0)
            let art = (item["artworkUrl100"] as? String) ?? (item["artworkUrl60"] as? String)
            let rawURL = (item["trackViewUrl"] as? String) ?? (item["collectionViewUrl"] as? String)
            let deepLink: String? = rawURL.map {
                $0.replacingOccurrences(of: "https://", with: "music://")
                  .replacingOccurrences(of: "http://", with: "music://")
            }
            results.append(ExternalSearchResult(
                id: "cat-\(trackId)",
                title: title,
                artist: artist,
                album: album,
                durationSeconds: durMs / 1000.0,
                artworkURL: art,
                appleLibraryDatabaseID: nil,
                deepLinkURL: deepLink
            ))
        }
        return results
    }

    // MARK: - Playback Commands

    private func dispatchTidalTransport(_ command: String, fallbackActivateOnMiss: Bool = false) {
        let helper = tidalHelper
        scriptQueue.async { [weak self] in
            // 1. Fast path: TIDAL owns MediaRemote -> direct `media-control` command (0 ms, no Accessibility needed).
            if let helper, TidalMediaBridge.isTidalActiveClient(helper: helper) {
                TidalMediaBridge.sendCommand(command, helper: helper, requireTidalActiveClient: false)
                return
            }
            // 2. Targeted background fallback: System Events -> TIDAL Playback menu (works even while Apple Music / Spotify holds MediaRemote!).
            if TidalMediaBridge.sendMenuBarCommand(command) {
                return
            }
            // 3. Final fallback if Accessibility isn't granted: give macOS a moment to release MediaRemote, else bring TIDAL forward.
            if fallbackActivateOnMiss {
                if let helper {
                    Thread.sleep(forTimeInterval: 0.18)
                    if TidalMediaBridge.isTidalActiveClient(helper: helper) {
                        TidalMediaBridge.sendCommand(command, helper: helper, requireTidalActiveClient: false)
                        return
                    }
                }
                Task { @MainActor [weak self] in
                    guard let self = self, self.activeSource == .tidal else { return }
                    self.lastTidalIsPlaying = false
                    self.openTargetApp()
                }
            }
        }
    }

    func playPause(for source: MusicSource? = nil) {
        let target = source ?? activeSource
        switch target {
        case .spotify:
            lastSpotifyIsPlaying.toggle()
            runScript("tell application \"Spotify\" to playpause")
        case .appleMusic:
            lastAppleMusicIsPlaying.toggle()
            runScript("tell application \"Music\" to playpause")
        case .tidal:
            let willPlay = !lastTidalIsPlaying
            lastTidalIsPlaying = willPlay
            dispatchTidalTransport("playpause", fallbackActivateOnMiss: willPlay)
        case .youtubeMusic, .localFiles:
            break
        }
        onAnySourceStateChanged?()
        if target == activeSource { scheduleQuickRefresh() }
    }

    func play(for source: MusicSource? = nil) {
        let target = source ?? activeSource
        switch target {
        case .spotify:
            lastSpotifyIsPlaying = true
            runScript("tell application \"Spotify\" to play")
        case .appleMusic:
            lastAppleMusicIsPlaying = true
            runScript("tell application \"Music\" to play")
        case .tidal:
            lastTidalIsPlaying = true
            dispatchTidalTransport("play", fallbackActivateOnMiss: true)
        case .youtubeMusic, .localFiles:
            break
        }
        onAnySourceStateChanged?()
        if target == activeSource { scheduleQuickRefresh() }
    }

    func pause(for source: MusicSource? = nil) {
        let target = source ?? activeSource
        switch target {
        case .spotify:
            lastSpotifyIsPlaying = false
            runScript("tell application \"Spotify\" to pause")
        case .appleMusic:
            lastAppleMusicIsPlaying = false
            runScript("tell application \"Music\" to pause")
        case .tidal:
            lastTidalIsPlaying = false
            dispatchTidalTransport("pause")
        case .youtubeMusic, .localFiles:
            break
        }
        onAnySourceStateChanged?()
        if target == activeSource { scheduleQuickRefresh() }
    }

    func nextTrack(for source: MusicSource? = nil) {
        let target = source ?? activeSource
        switch target {
        case .spotify: runScript("tell application \"Spotify\" to next track")
        case .appleMusic: runScript("tell application \"Music\" to next track")
        case .tidal: dispatchTidalTransport("next")
        case .youtubeMusic, .localFiles: break
        }
        if target == activeSource { scheduleQuickRefresh() }
    }

    func previousTrack(for source: MusicSource? = nil) {
        let target = source ?? activeSource
        switch target {
        case .spotify: runScript("tell application \"Spotify\" to previous track")
        case .appleMusic: runScript("tell application \"Music\" to previous track")
        case .tidal: dispatchTidalTransport("previous")
        case .youtubeMusic, .localFiles: break
        }
        if target == activeSource { scheduleQuickRefresh() }
    }

    func seek(to seconds: Double, for source: MusicSource? = nil) {
        guard seconds.isFinite else { return }
        let target = source ?? activeSource
        if target == .tidal {
            guard let helper = tidalHelper else { return }
            let maxDur = (target == activeSource) ? playbackState.duration : ((cachedSnapshotBySource[.tidal]?["duration"] as? Double) ?? 0)
            let clamped = maxDur > 0 ? max(0, min(seconds, maxDur)) : max(0, seconds)
            if target == activeSource {
                playbackState.clock.currentTime = clamped
            }
            if var cached = cachedSnapshotBySource[.tidal] {
                cached["currentTime"] = clamped
                cachedSnapshotBySource[.tidal] = cached
                lastPositionUpdatedAtBySource[.tidal] = Date()
            }
            scriptQueue.async {
                TidalMediaBridge.sendCommand("seek", value: clamped, helper: helper)
            }
            return
        }
        guard target == .spotify || target == .appleMusic else { return }
        let maxDur = (target == activeSource) ? playbackState.duration : ((cachedSnapshotBySource[target]?["duration"] as? Double) ?? 0)
        let clamped = maxDur > 0 ? max(0, min(seconds, maxDur)) : max(0, seconds)
        lastLocalSeekAt[target] = Date()

        // 0 ms optimistic UI update so seek bar never snaps back
        if target == activeSource {
            playbackState.clock.currentTime = clamped
        }
        if var cached = cachedSnapshotBySource[target] {
            cached["currentTime"] = clamped
            cachedSnapshotBySource[target] = cached
            lastPositionUpdatedAtBySource[target] = Date()
        }

        let appName = (target == .spotify) ? "Spotify" : "Music"
        let store = scriptStore
        volumeQueue.async {
            store.seek(appName: appName, seconds: clamped)
        }
    }

    func setVolume(_ percent: Double, for source: MusicSource? = nil) {
        let target = source ?? activeSource
        guard target == .spotify || target == .appleMusic else { return }
        let clamped = Int(round(min(max(percent, 0), 100)))
        let isMutedNow = clamped <= 0
        lastLocalVolumeSetAt[target] = Date()

        if clamped > 0 {
            mutedBySource[target] = false
            preMuteVolumeBySource[target] = Double(clamped)
        } else {
            mutedBySource[target] = true
        }

        // 0 ms optimistic UI update so slider & % label track the finger with zero lag
        if target == activeSource {
            if abs(playbackState.volume - Double(clamped)) >= 0.5 {
                playbackState.volume = Double(clamped)
            }
            if playbackState.isMuted != isMutedNow {
                playbackState.isMuted = isMutedNow
            }
        }
        if var cached = cachedSnapshotBySource[target] {
            cached["volume"] = Double(clamped)
            cached["isMuted"] = isMutedNow
            cachedSnapshotBySource[target] = cached
        }

        // Latest-wins coalescing on dedicated volumeQueue with precompiled subroutine
        pendingVolumeBySource[target] = clamped
        dispatchNextVolumeIfNeeded(for: target)
        onAnySourceStateChanged?()
    }

    private func dispatchNextVolumeIfNeeded(for target: MusicSource) {
        guard !volumeDispatchInFlight.contains(target),
              let nextVol = pendingVolumeBySource.removeValue(forKey: target) else {
            return
        }
        let appName = (target == .spotify) ? "Spotify" : "Music"
        volumeDispatchInFlight.insert(target)
        let store = scriptStore
        volumeQueue.async { [weak self] in
            store.setVolume(appName: appName, value: nextVol)
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.volumeDispatchInFlight.remove(target)
                // Immediately flush the latest target if user moved slider while IPC was in flight
                if self.pendingVolumeBySource[target] != nil {
                    self.dispatchNextVolumeIfNeeded(for: target)
                }
            }
        }
    }

    func toggleMute(for source: MusicSource? = nil) {
        let target = source ?? activeSource
        let currentlyMuted = isMuted(for: target)
        if currentlyMuted {
            let restore = max(20, preMuteVolumeBySource[target] ?? 70)
            mutedBySource[target] = false
            setVolume(restore, for: target)
        } else {
            let curVol: Double
            if target == activeSource {
                curVol = playbackState.volume
            } else if let cachedVol = cachedSnapshotBySource[target]?["volume"] as? Double {
                curVol = cachedVol
            } else {
                curVol = preMuteVolumeBySource[target] ?? 70
            }
            if curVol > 1 { preMuteVolumeBySource[target] = curVol }
            mutedBySource[target] = true
            setVolume(0, for: target)
        }
    }

    func fadeOutAndPause(durationMs: Int = 4500) {
        fadeTask?.cancel()
        let startVol = playbackState.volume
        guard startVol > 1, playbackState.isPlaying else {
            pause()
            return
        }
        let steps = 16
        let stepNs = UInt64(max(80, durationMs / steps)) * 1_000_000
        fadeTask = Task { [weak self] in
            for i in 1...steps {
                guard !Task.isCancelled, let self = self else { return }
                let t = Double(i) / Double(steps)
                let ease = 0.5 + 0.5 * cos(Double.pi * t)
                self.setVolume(startVol * ease)
                try? await Task.sleep(nanoseconds: stepNs)
            }
            guard !Task.isCancelled, let self = self else { return }
            self.pause()
            try? await Task.sleep(nanoseconds: 200_000_000)
            self.setVolume(startVol)
        }
    }

    // MARK: - Polling & Instant Distributed Notifications

    private func installDistributedObservers() {
        let spotifyObs = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.spotify.client.PlaybackStateChanged"),
            object: nil,
            queue: .main
        ) { [weak self] note in
            let info = note.userInfo
            Task { @MainActor in
                guard let self = self else { return }
                let rawState = (info?["Player State"] as? String ?? "").lowercased()
                let isPlaying = (rawState == "playing")
                let noteTitle = (info?["Name"] as? String) ?? ""
                let noteArtist = (info?["Artist"] as? String) ?? ""
                let noteAlbum = (info?["Album"] as? String) ?? ""
                let titleChanged = !noteTitle.isEmpty && self.lastTrackTitleBySource[.spotify] != noteTitle
                if !noteTitle.isEmpty {
                    self.lastTrackTitleBySource[.spotify] = noteTitle
                    var snap = self.cachedSnapshotBySource[.spotify] ?? [:]
                    snap["hasTrack"] = true
                    snap["title"] = noteTitle
                    if !noteArtist.isEmpty { snap["artist"] = noteArtist }
                    if !noteAlbum.isEmpty { snap["album"] = noteAlbum }
                    snap["isPlaying"] = isPlaying
                    if let durMs = info?["Duration"] as? Double {
                        snap["duration"] = durMs > 1000 ? durMs / 1000.0 : durMs
                    }
                    self.cachedSnapshotBySource[.spotify] = snap
                }
                let suppressed = Date() < (self.suppressStartUntil[.spotify] ?? .distantPast)
                let startedPlaying = !suppressed && isPlaying && !self.lastSpotifyIsPlaying
                let changed = (self.lastSpotifyIsPlaying != isPlaying) || titleChanged
                if !suppressed || !isPlaying {
                    self.lastSpotifyIsPlaying = isPlaying
                }

                if startedPlaying {
                    self.onExternalPlaybackStarted?(.spotify, info)
                }
                if changed {
                    self.onAnySourceStateChanged?()
                }
                if self.activeSource == .spotify {
                    self.applyDistributedUserInfo(info, source: .spotify)
                    self.refreshStateNow()
                }
            }
        }

        let musicObs = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.Music.playerInfo"),
            object: nil,
            queue: .main
        ) { [weak self] note in
            let info = note.userInfo
            Task { @MainActor in
                guard let self = self else { return }
                let rawState = (info?["Player State"] as? String ?? "").lowercased()
                let isPlaying = (rawState == "playing")
                let noteTitle = (info?["Name"] as? String) ?? ""
                let noteArtist = (info?["Artist"] as? String) ?? ""
                let noteAlbum = (info?["Album"] as? String) ?? ""
                let titleChanged = !noteTitle.isEmpty && self.lastTrackTitleBySource[.appleMusic] != noteTitle
                if !noteTitle.isEmpty {
                    self.lastTrackTitleBySource[.appleMusic] = noteTitle
                    var snap = self.cachedSnapshotBySource[.appleMusic] ?? [:]
                    snap["hasTrack"] = true
                    snap["title"] = noteTitle
                    if !noteArtist.isEmpty { snap["artist"] = noteArtist }
                    if !noteAlbum.isEmpty { snap["album"] = noteAlbum }
                    snap["isPlaying"] = isPlaying
                    if let totalMs = info?["Total Time"] as? Double {
                        snap["duration"] = totalMs > 1000 ? totalMs / 1000.0 : totalMs
                    } else if let totalMs = info?["Total Time"] as? Int {
                        snap["duration"] = Double(totalMs) > 1000 ? Double(totalMs) / 1000.0 : Double(totalMs)
                    }
                    self.cachedSnapshotBySource[.appleMusic] = snap
                }
                let suppressed = Date() < (self.suppressStartUntil[.appleMusic] ?? .distantPast)
                let startedPlaying = !suppressed && isPlaying && !self.lastAppleMusicIsPlaying
                let changed = (self.lastAppleMusicIsPlaying != isPlaying) || titleChanged
                if !suppressed || !isPlaying {
                    self.lastAppleMusicIsPlaying = isPlaying
                }

                if startedPlaying {
                    self.onExternalPlaybackStarted?(.appleMusic, info)
                }
                if changed {
                    self.onAnySourceStateChanged?()
                }
                if self.activeSource == .appleMusic {
                    self.applyDistributedUserInfo(info, source: .appleMusic)
                    self.refreshStateNow()
                }
            }
        }

        distributedObservers = [spotifyObs, musicObs]
    }

    /// Instant 0ms UI update directly from macOS DistributedNotification payload (works even before AppleScript returns).
    func applyDistributedUserInfo(_ userInfo: [AnyHashable: Any]?, source: MusicSource) {
        guard let info = userInfo else { return }
        let rawState = (info["Player State"] as? String ?? "").lowercased()
        let isPlaying = rawState == "playing"
        let title = (info["Name"] as? String) ?? ""
        let artist = (info["Artist"] as? String) ?? ""
        let album = (info["Album"] as? String) ?? ""

        let durationSec: Double
        if let totalMs = info["Total Time"] as? Double {
            durationSec = totalMs > 1000 ? totalMs / 1000.0 : totalMs
        } else if let totalMs = info["Total Time"] as? Int {
            durationSec = Double(totalMs) > 1000 ? Double(totalMs) / 1000.0 : Double(totalMs)
        } else if let durMs = info["Duration"] as? Double {
            durationSec = durMs > 1000 ? durMs / 1000.0 : durMs
        } else {
            durationSec = playbackState.duration
        }

        guard !title.isEmpty else { return }
        isTargetAppRunning = true

        var payload: [String: Any] = [
            "hasTrack": true,
            "title": title,
            "artist": artist,
            "album": album,
            "isPlaying": isPlaying,
            "duration": durationSec,
            "likeStatus": "INDIFFERENT"
        ]

        if source == .appleMusic {
            let artKey = "\(title)|\(artist)"
            if let cached = appleArtworkCache[artKey] {
                payload["artworkURL"] = cached
            } else {
                fetchAppleMusicArtworkIfNeeded(title: title, artist: artist, key: artKey)
            }
        }

        let trackKey = "\(source.rawValue)|\(title)|\(artist)"
        let trackChanged = !lastReportedTrackKey.isEmpty && trackKey != lastReportedTrackKey
        lastReportedTrackKey = trackKey

        playbackState.update(from: payload)
        if trackChanged {
            onExternalTrackChanged?()
        }
        updatePollingCadence(isPlaying: isPlaying)
    }

    private func startPolling() {
        updatePollingCadence(isPlaying: playbackState.isPlaying)
    }

    private func updatePollingCadence(isPlaying: Bool) {
        guard activeSource.isExternalApp else { return }
        if activeSource == .tidal && tidalStreamActive {
            // Real-time `media-control stream` handles instant updates with near-zero CPU;
            // only keep a slow 5s safety heartbeat while active.
            let desired: TimeInterval = 5.0
            if pollTimer != nil && abs(pollIntervalCurrent - desired) < 0.05 { return }
            pollTimer?.invalidate()
            pollIntervalCurrent = desired
            let t = Timer.scheduledTimer(withTimeInterval: desired, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    self?.refreshStateNow()
                }
            }
            t.tolerance = 1.5
            pollTimer = t
            return
        }
        // DistributedNotificationCenter already wakes Spotify/Music at 0ms on track changes;
        // polling keeps the scrubber & TIDAL fallback metadata synced smoothly.
        let desired: TimeInterval = isPlaying ? (activeSource == .tidal ? 0.85 : 0.65) : 2.5
        if pollTimer != nil && abs(pollIntervalCurrent - desired) < 0.05 { return }
        pollTimer?.invalidate()
        pollIntervalCurrent = desired
        let t = Timer.scheduledTimer(withTimeInterval: desired, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshStateNow()
            }
        }
        t.tolerance = desired * 0.25
        pollTimer = t
    }

    private func scheduleQuickRefresh() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
            self?.refreshStateNow()
        }
    }

    private func updateAppInstalledStatus(for source: MusicSource) {
        guard let bid = source.externalBundleID else {
            isTargetAppInstalled = true
            return
        }
        if let cached = installedBySource[source] {
            isTargetAppInstalled = cached
            return
        }
        let installed = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) != nil
        installedBySource[source] = installed
        isTargetAppInstalled = installed
    }

    func refreshStateNow() {
        let source = activeSource
        guard let bid = source.externalBundleID else { return }

        let running = !NSRunningApplication.runningApplications(withBundleIdentifier: bid).isEmpty
        if isTargetAppRunning != running {
            isTargetAppRunning = running
        }

        guard running else {
            if playbackState.hasTrack || playbackState.isPlaying {
                playbackState.update(from: [
                    "hasTrack": false,
                    "videoId": "",
                    "title": source.displayName,
                    "artist": "Not Running",
                    "album": "",
                    "artworkURL": "",
                    "isPlaying": false,
                    "currentTime": 0.0,
                    "duration": 0.0,
                    "likeStatus": "INDIFFERENT"
                ])
            }
            externalTrackURL = ""
            return
        }

        if source == .tidal {
            refreshTidalHelper()
            guard let helper = tidalHelper else {
                tidalStreamController.stop()
                tidalStreamActive = false
                playbackState.update(from: [
                    "hasTrack": false,
                    "videoId": "",
                    "title": "TIDAL Connected · DSP Active",
                    "artist": "Install media-control for Now Playing metadata & controls",
                    "album": "Audio routes directly through 64-bit PEQ & Spatial Audio",
                    "artworkURL": "",
                    "isPlaying": false,
                    "currentTime": 0.0,
                    "duration": 0.0,
                    "likeStatus": "INDIFFERENT"
                ])
                return
            }
            // Keep `media-control stream` running for instant updates, and still allow the
            // 5s safety heartbeat / explicit refreshes to poll `--bundle-id=com.tidal.desktop`
            // so Play/Pause never goes stale when another app owns MediaRemote.
            if case .mediaControl = helper {
                startTidalStreamIfPossible()
            }
            pollTidalStateNow(helper: helper)
            return
        }

        guard let scriptSource = pollScriptSource(for: source) else { return }

        let store = scriptStore
        let cacheKey = "poll.\(source.rawValue)"
        scriptQueue.async { [weak self] in
            // Coalesce overlapping polls if Spotify/Music is momentarily busy
            guard !store.isPollInFlight else { return }
            store.isPollInFlight = true
            defer { store.isPollInFlight = false }

            let result = store.execute(scriptSource, cacheKey: cacheKey)

            Task { @MainActor [weak self] in
                guard let self = self, self.activeSource == source else { return }
                guard let output = result else { return }
                self.applyParsedScriptOutput(output, source: source)
            }
        }
    }

    private func pollScriptSource(for source: MusicSource) -> String? {
        switch source {
        case .spotify:
            return """
            tell application "Spotify"
                set pState to (player state as string)
                set pVol to sound volume
                if pState is "stopped" then
                    return "STOPPED||" & pVol
                end if
                try
                    set pPos to player position
                    set tName to name of current track
                    set tArtist to artist of current track
                    set tAlbum to album of current track
                    set tDur to (duration of current track) / 1000.0
                    set tArt to artwork url of current track
                    set tId to id of current track
                    return pState & "||" & tName & "||" & tArtist & "||" & tAlbum & "||" & tDur & "||" & pPos & "||" & pVol & "||" & tArt & "||" & tId
                on error
                    return "STOPPED||" & pVol
                end try
            end tell
            """
        case .appleMusic:
            return """
            tell application "Music"
                set pState to (player state as string)
                set pVol to sound volume
                if pState is "stopped" then
                    return "STOPPED||" & pVol
                end if
                try
                    set pPos to player position
                    set tName to name of current track
                    set tArtist to artist of current track
                    set tAlbum to album of current track
                    set tDur to duration of current track
                    set tId to persistent ID of current track
                    set tBR to 0
                    set tSR to 0
                    try
                        set tBR to bit rate of current track
                    end try
                    try
                        set tSR to sample rate of current track
                    end try
                    return pState & "||" & tName & "||" & tArtist & "||" & tAlbum & "||" & tDur & "||" & pPos & "||" & pVol & "||" & "" & "||" & tId & "||" & tBR & "||" & tSR
                on error
                    return "STOPPED||" & pVol
                end try
            end tell
            """
        case .youtubeMusic, .localFiles, .tidal:
            return nil
        }
    }

    private func markTidalPausedOptimistically() {
        lastTidalIsPlaying = false
        if var cached = cachedSnapshotBySource[.tidal] {
            cached["isPlaying"] = false
            cachedSnapshotBySource[.tidal] = cached
        }
        if activeSource == .tidal {
            if playbackState.isPlaying {
                playbackState.update(from: ["isPlaying": false])
            }
            updatePollingCadence(isPlaying: false)
        }
        onAnySourceStateChanged?()
    }

    private func pollTidalStateNow(helper explicitHelper: TidalMediaBridge.HelperTool? = nil) {
        guard let helper = explicitHelper ?? tidalHelper else { return }
        let store = scriptStore
        scriptQueue.async { [weak self] in
            guard !store.isPollInFlight else { return }
            store.isPollInFlight = true
            defer { store.isPollInFlight = false }
            let snap = TidalMediaBridge.poll(helper: helper)
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                let isActive = (self.activeSource == .tidal)
                if let snap {
                    self.applyTidalSnapshot(snap, isActiveDeck: isActive)
                } else if isActive && self.playbackState.isPlaying {
                    self.markTidalPausedOptimistically()
                }
            }
        }
    }

    private func applyTidalSnapshot(_ snap: TidalNowPlayingSnapshot, isActiveDeck: Bool) {
        let suppressed = Date() < (suppressStartUntil[.tidal] ?? .distantPast)
        let effectivePlaying = (suppressed && snap.isPlaying) ? false : snap.isPlaying
        let startedPlaying = !suppressed && effectivePlaying && !lastTidalIsPlaying
        lastTidalIsPlaying = effectivePlaying
        lastTrackTitleBySource[.tidal] = snap.title
        lastPositionUpdatedAtBySource[.tidal] = Date()

        let artKey = "\(snap.title)|\(snap.artist)"
        let cachedSameTrackArt: String = {
            guard let cached = cachedSnapshotBySource[.tidal],
                  (cached["title"] as? String) == snap.title,
                  (cached["artist"] as? String) == snap.artist,
                  let art = cached["artworkURL"] as? String,
                  !art.isEmpty else { return "" }
            return art
        }()
        let resolvedArtwork = !snap.artworkURL.isEmpty
            ? snap.artworkURL
            : (!cachedSameTrackArt.isEmpty ? cachedSameTrackArt : (appleArtworkCache[artKey] ?? ""))

        let payload: [String: Any] = [
            "hasTrack": true,
            "videoId": "",
            "title": snap.title,
            "artist": snap.artist,
            "album": snap.album,
            "artworkURL": resolvedArtwork,
            "isPlaying": effectivePlaying,
            "currentTime": snap.elapsedTime,
            "duration": snap.duration,
            "likeStatus": "INDIFFERENT",
            "audioFormatLabel": "Stream"
        ]
        cachedSnapshotBySource[.tidal] = payload

        if resolvedArtwork.isEmpty && !snap.title.isEmpty {
            fetchAppleMusicArtworkIfNeeded(title: snap.title, artist: snap.artist, key: artKey)
        }

        if startedPlaying && isActiveDeck {
            onExternalPlaybackStarted?(.tidal, nil)
        }
        onAnySourceStateChanged?()

        guard isActiveDeck else { return }
        let searchQuery = PlaybackRouter.crossAppSearchQuery(title: snap.title, artist: snap.artist)
        externalTrackURL = Self.tidalSearchURL(query: searchQuery)?.absoluteString ?? ""
        let trackKey = "\(MusicSource.tidal.rawValue)|\(snap.title)|\(snap.artist)"
        let trackChanged = !lastReportedTrackKey.isEmpty && trackKey != lastReportedTrackKey
        lastReportedTrackKey = trackKey

        playbackState.update(from: payload)
        if trackChanged {
            onExternalTrackChanged?()
        }
        updatePollingCadence(isPlaying: effectivePlaying)
    }

    private func applyParsedScriptOutput(_ output: String, source: MusicSource) {
        let fields = output.components(separatedBy: "||")
        guard !fields.isEmpty else { return }

        if fields[0].uppercased() == "STOPPED" {
            if source == .spotify { lastSpotifyIsPlaying = false }
            if source == .appleMusic { lastAppleMusicIsPlaying = false }
            let ignoreStaleVol = Date().timeIntervalSince(lastLocalVolumeSetAt[source] ?? .distantPast) < 0.9
            let vol = ignoreStaleVol
                ? playbackState.volume
                : (fields.count > 1 ? (Double(fields[1]) ?? playbackState.volume) : playbackState.volume)
            playbackState.update(from: [
                "hasTrack": false,
                "videoId": "",
                "title": source.displayName,
                "artist": "Paused / Idle",
                "album": "",
                "artworkURL": "",
                "isPlaying": false,
                "currentTime": 0.0,
                "duration": 0.0,
                "volume": vol,
                "isMuted": vol <= 0.5,
                "likeStatus": "INDIFFERENT"
            ])
            externalTrackURL = ""
            return
        }

        guard fields.count >= 9 else { return }
        let isPlaying = fields[0].lowercased() == "playing"
        let suppressed = Date() < (suppressStartUntil[source] ?? .distantPast)
        if source == .spotify {
            let started = !suppressed && isPlaying && !lastSpotifyIsPlaying
            if !suppressed || !isPlaying { lastSpotifyIsPlaying = isPlaying }
            if started { onExternalPlaybackStarted?(.spotify, nil) }
        } else if source == .appleMusic {
            let started = !suppressed && isPlaying && !lastAppleMusicIsPlaying
            if !suppressed || !isPlaying { lastAppleMusicIsPlaying = isPlaying }
            if started { onExternalPlaybackStarted?(.appleMusic, nil) }
        }
        let title = fields[1]
        if !title.isEmpty {
            lastTrackTitleBySource[source] = title
        }
        let artist = fields[2]
        let album = fields[3]
        let duration = Double(fields[4].replacingOccurrences(of: ",", with: ".")) ?? 0
        let polledPos = Double(fields[5].replacingOccurrences(of: ",", with: ".")) ?? 0
        let ignoreStaleSeek = Date().timeIntervalSince(lastLocalSeekAt[source] ?? .distantPast) < 0.9
        let position = ignoreStaleSeek ? playbackState.clock.currentTime : polledPos
        let ignoreStaleVol = Date().timeIntervalSince(lastLocalVolumeSetAt[source] ?? .distantPast) < 0.9
        let polledVol = Double(fields[6].replacingOccurrences(of: ",", with: ".")) ?? 100
        let volume = ignoreStaleVol ? playbackState.volume : polledVol
        if !ignoreStaleVol {
            mutedBySource[source] = volume <= 0.5
            if volume > 1 { preMuteVolumeBySource[source] = volume }
        }
        var artworkURL = fields[7]
        let rawId = fields[8]

        // Derive clean share URL for Spotify
        if source == .spotify {
            // rawId looks like "spotify:track:4cOdK2wGLETKBW3PvgPWqT"
            if let last = rawId.split(separator: ":").last, rawId.contains(":track:") {
                externalTrackURL = "https://open.spotify.com/track/\(last)"
            } else {
                externalTrackURL = ""
            }
        } else if source == .appleMusic {
            let artKey = "\(title)|\(artist)"
            externalTrackURL = appleTrackURLCache[artKey] ?? ""
            if let cached = appleArtworkCache[artKey] {
                artworkURL = cached
            } else if !title.isEmpty {
                fetchAppleMusicArtworkIfNeeded(title: title, artist: artist, key: artKey)
            }
        }

        let trackKey = "\(source.rawValue)|\(title)|\(artist)"
        let trackChanged = !lastReportedTrackKey.isEmpty && trackKey != lastReportedTrackKey
        lastReportedTrackKey = trackKey

        let audioFormatLabel: String = {
            if source == .appleMusic && fields.count > 9 {
                let rawBR = Double(fields[9].replacingOccurrences(of: ",", with: ".")) ?? 0
                let rawSR = fields.count > 10 ? (Double(fields[10].replacingOccurrences(of: ",", with: ".")) ?? 0) : 0
                if rawBR.isFinite && rawBR > 0 && rawBR <= 50_000 {
                    let br = Int(rawBR.rounded())
                    if rawSR.isFinite && rawSR > 0 && rawSR <= 768_000 {
                        let sr = Int(rawSR.rounded())
                        let srText = (sr % 1000 == 0) ? "\(sr / 1000)kHz" : String(format: "%.1fkHz", Double(sr) / 1000.0)
                        return "\(br)k · \(srText)"
                    }
                    return "\(br)k"
                }
            }
            return "Stream"
        }()

        let payload: [String: Any] = [
            "hasTrack": !title.isEmpty,
            "videoId": rawId,
            "title": title,
            "artist": artist,
            "album": album,
            "artworkURL": artworkURL,
            "isPlaying": isPlaying,
            "currentTime": position,
            "duration": duration,
            "volume": volume,
            "isMuted": volume <= 0.5,
            "likeStatus": "INDIFFERENT",
            "audioFormatLabel": audioFormatLabel
        ]
        cachedSnapshotBySource[source] = payload
        lastPositionUpdatedAtBySource[source] = Date()
        playbackState.update(from: payload)
        onAnySourceStateChanged?()
        if trackChanged {
            onExternalTrackChanged?()
        }
        updatePollingCadence(isPlaying: isPlaying)
    }

    private func fetchAppleMusicArtworkIfNeeded(title: String, artist: String, key: String) {
        guard !inFlightArtworkKeys.contains(key) else { return }
        inFlightArtworkKeys.insert(key)

        var comps = URLComponents(string: "https://itunes.apple.com/search")!
        comps.queryItems = [
            URLQueryItem(name: "term", value: "\(title) \(artist)"),
            URLQueryItem(name: "media", value: "music"),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "1")
        ]
        guard let url = comps.url else {
            inFlightArtworkKeys.remove(key)
            return
        }

        Task {
            defer { self.inFlightArtworkKeys.remove(key) }
            guard let (data, resp) = try? await URLSession.shared.data(from: url),
                  let http = resp as? HTTPURLResponse, http.statusCode == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let results = json["results"] as? [[String: Any]],
                  let first = results.first,
                  let art100 = first["artworkUrl100"] as? String else { return }

            let hiRes = art100.replacingOccurrences(of: "100x100bb", with: "600x600bb")
            if self.appleArtworkCache.count > 120 {
                self.appleArtworkCache.removeAll(keepingCapacity: true)
                self.appleTrackURLCache.removeAll(keepingCapacity: true)
            }
            self.appleArtworkCache[key] = hiRes
            if let trackViewURL = first["trackViewUrl"] as? String {
                self.appleTrackURLCache[key] = trackViewURL
            }

            if (self.activeSource == .appleMusic || self.activeSource == .tidal) && "\(self.playbackState.title)|\(self.playbackState.artist)" == key {
                self.playbackState.update(from: ["artworkURL": hiRes])
                if var cached = self.cachedSnapshotBySource[self.activeSource] {
                    cached["artworkURL"] = hiRes
                    self.cachedSnapshotBySource[self.activeSource] = cached
                }
                if self.activeSource == .appleMusic, let trackViewURL = self.appleTrackURLCache[key] {
                    self.externalTrackURL = trackViewURL
                }
            }
        }
    }

    private func runScript(_ source: String) {
        let store = scriptStore
        // Cache static transport/pause scripts (short fixed commands without dynamic numbers)
        let cacheKey: String? = source.count < 220 && !source.contains("position to") && !source.contains("volume to") && !source.contains("database ID") ? source : nil
        scriptQueue.async {
            _ = store.execute(source, cacheKey: cacheKey)
        }
    }
}
