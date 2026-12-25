import Foundation
import AppKit
import AVFoundation
import Combine
import CoreServices
import os.lock

enum LocalLibraryViewMode: String, CaseIterable, Identifiable {
    case tracks = "tracks"
    case albums = "albums"
    var id: String { rawValue }
    var label: String { self == .tracks ? "Tracks" : "Albums" }
}

enum LocalSmartPlaylist: String, CaseIterable, Identifiable {
    case hiRes24 = "hires24"
    case dsd = "dsd"
    case mqa = "mqa"
    case favorites = "favorites"
    case lossless = "lossless"
    case recent = "recent"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .hiRes24: return "Hi-Res 24-bit+"
        case .dsd: return "DSD"
        case .mqa: return "MQA"
        case .favorites: return "Favorites"
        case .lossless: return "Lossless"
        case .recent: return "Recently Added"
        }
    }

    var iconName: String {
        switch self {
        case .hiRes24: return "sparkles"
        case .dsd: return "waveform.path.ecg"
        case .mqa: return "checkmark.seal"
        case .favorites: return "star.fill"
        case .lossless: return "opticaldisc"
        case .recent: return "clock"
        }
    }
}

struct LocalPlaylist: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String
    var trackKeys: [String] = []
}

struct LocalAlbumGroup: Identifiable {
    let id: String
    let title: String
    let artist: String
    let tracks: [LocalAudioTrack]
    var isHiRes: Bool { tracks.contains(where: \.isHiRes) }
    var totalDuration: Double { tracks.reduce(0) { $0 + max(0, $1.duration) } }
    var representativeURL: URL? { tracks.first?.url }
}

enum LocalRepeatMode: String, Codable, CaseIterable {
    case off = "off"
    case all = "all"
    case one = "one"

    var next: LocalRepeatMode {
        switch self {
        case .off: return .all
        case .all: return .one
        case .one: return .off
        }
    }

    var iconName: String {
        switch self {
        case .off: return "repeat"
        case .all: return "repeat"
        case .one: return "repeat.1"
        }
    }
}

struct LocalAudioTrack: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var filePath: String
    var title: String
    var artist: String
    var album: String
    var duration: Double
    var sampleRate: Double
    var bitDepth: Int
    var channels: Int
    var codecLabel: String
    var fileSizeBytes: Int64? = nil
    var replayGain: ReplayGainTags? = nil
    var isMQA: Bool? = nil
    var isDSD: Bool? = nil
    var cueStartSeconds: Double? = nil
    var cueEndSeconds: Double? = nil
    var cueTrackNumber: Int? = nil
    var cueSheetPath: String? = nil
    var customArtworkPath: String? = nil

    var url: URL { URL(fileURLWithPath: filePath) }
    var isCueTrack: Bool { cueSheetPath != nil && cueStartSeconds != nil }
    var dedupKey: String {
        guard isCueTrack, let start = cueStartSeconds, start.isFinite, start >= 0,
              start <= Double(CueSheetParser.maxMinutes * 60 + 60) else { return filePath }
        return "\(filePath)#cue-\(Int(round(start * 75.0)))"
    }

    var isHiRes: Bool {
        sampleRate >= 88_200 || bitDepth >= 24
    }

    var fileSizeLabel: String {
        guard let bytes = fileSizeBytes, bytes > 0 else { return "—" }
        let mb = Double(bytes) / 1_048_576.0
        return mb >= 100 ? String(format: "%.0f MB", mb) : String(format: "%.1f MB", mb)
    }

    var estimatedBitrateLabel: String {
        guard duration > 1, let bytes = fileSizeBytes, bytes > 0 else { return "—" }
        let kbps = (Double(bytes) * 8.0) / duration / 1000.0
        return String(format: "%.0f kbps", kbps)
    }

    var formattedSampleRate: String {
        if abs(sampleRate.truncatingRemainder(dividingBy: 1000)) < 1.0 {
            return "\(Int(sampleRate / 1000)) kHz"
        }
        return String(format: "%.1f kHz", sampleRate / 1000.0)
    }

    var formatBadge: String {
        var parts = [codecLabel]
        if bitDepth > 0 { parts.append("\(bitDepth)-bit") }
        if sampleRate > 0 { parts.append(formattedSampleRate) }
        return parts.joined(separator: " · ")
    }

    var formattedDuration: String {
        guard duration.isFinite, duration > 0 else { return "0:00" }
        let s = Int(duration.rounded(.down))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// Lock-free / try-lock stereo Float32 ring buffer shared between the background decode queue
/// and the real-time `AVAudioSourceNode` render thread. Zero heap allocations during rendering.
private final class LocalStereoRing: @unchecked Sendable {
    let capacity: Int
    let mask: Int
    let left: UnsafeMutablePointer<Float>
    let right: UnsafeMutablePointer<Float>
    private var lock = os_unfair_lock()
    private var readIdx: Int = 0
    private var writeIdx: Int = 0
    private var count: Int = 0
    private var playedFrames: Int64 = 0
    private var reachedEOF: Bool = false

    init(powerOfTwoCapacity: Int = 262_144) {
        self.capacity = powerOfTwoCapacity
        self.mask = powerOfTwoCapacity - 1
        self.left = .allocate(capacity: powerOfTwoCapacity)
        self.right = .allocate(capacity: powerOfTwoCapacity)
        self.left.initialize(repeating: 0, count: powerOfTwoCapacity)
        self.right.initialize(repeating: 0, count: powerOfTwoCapacity)
    }

    deinit {
        left.deallocate()
        right.deallocate()
    }

    func reset(startFrame: Int64 = 0) {
        os_unfair_lock_lock(&lock)
        readIdx = 0
        writeIdx = 0
        count = 0
        playedFrames = startFrame
        reachedEOF = false
        os_unfair_lock_unlock(&lock)
    }

    func markEOF() {
        os_unfair_lock_lock(&lock)
        reachedEOF = true
        os_unfair_lock_unlock(&lock)
    }

    func availableToWrite() -> Int {
        os_unfair_lock_lock(&lock)
        let avail = capacity - count
        os_unfair_lock_unlock(&lock)
        return avail
    }

    func currentPlayedFrames() -> (frames: Int64, finished: Bool) {
        os_unfair_lock_lock(&lock)
        let f = playedFrames
        let done = reachedEOF && count == 0
        os_unfair_lock_unlock(&lock)
        return (f, done)
    }

    func write(srcL: UnsafePointer<Float>, srcR: UnsafePointer<Float>, frameCount: Int) -> Int {
        guard frameCount > 0 else { return 0 }
        os_unfair_lock_lock(&lock)
        let toWrite = min(frameCount, capacity - count)
        var w = writeIdx
        for i in 0..<toWrite {
            left[w] = srcL[i]
            right[w] = srcR[i]
            w = (w + 1) & mask
        }
        writeIdx = w
        count += toWrite
        os_unfair_lock_unlock(&lock)
        return toWrite
    }

    /// Real-time render pull: returns number of real audio frames copied (remaining zero-filled).
    func readInto(dstL: UnsafeMutablePointer<Float>, dstR: UnsafeMutablePointer<Float>, frameCount: Int) -> Int {
        guard os_unfair_lock_trylock(&lock) else {
            memset(dstL, 0, frameCount * MemoryLayout<Float>.size)
            memset(dstR, 0, frameCount * MemoryLayout<Float>.size)
            return 0
        }
        let toRead = min(frameCount, count)
        var r = readIdx
        for i in 0..<toRead {
            dstL[i] = left[r]
            dstR[i] = right[r]
            r = (r + 1) & mask
        }
        readIdx = r
        count -= toRead
        playedFrames += Int64(toRead)
        os_unfair_lock_unlock(&lock)

        if toRead < frameCount {
            let rem = frameCount - toRead
            memset(dstL.advanced(by: toRead), 0, rem * MemoryLayout<Float>.size)
            memset(dstR.advanced(by: toRead), 0, rem * MemoryLayout<Float>.size)
        }
        return toRead
    }
}

/// Tracks exact sample-frame boundary when Gapless Playback streams track N+1 directly into the ring buffer.
private struct GaplessBoundary: Sendable {
    let startPlayedFrames: Int64
    let nextTrackIndex: Int
}

private final class GaplessQueueBox: @unchecked Sendable {
    private var lock = os_unfair_lock()
    private var pending: [GaplessBoundary] = []

    func reset() {
        os_unfair_lock_lock(&lock)
        pending.removeAll()
        os_unfair_lock_unlock(&lock)
    }

    func enqueue(startPlayedFrames: Int64, nextTrackIndex: Int) {
        os_unfair_lock_lock(&lock)
        pending.append(GaplessBoundary(startPlayedFrames: startPlayedFrames, nextTrackIndex: nextTrackIndex))
        os_unfair_lock_unlock(&lock)
    }

    func popReached(playedFrames: Int64) -> GaplessBoundary? {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        guard let first = pending.first, playedFrames >= first.startPlayedFrames else { return nil }
        pending.removeFirst()
        return first
    }
}

private final class DecodeGenerationBox: @unchecked Sendable {
    private var lock = os_unfair_lock()
    private var value: Int = 0

    @discardableResult
    func bump() -> Int {
        os_unfair_lock_lock(&lock)
        value += 1
        let next = value
        os_unfair_lock_unlock(&lock)
        return next
    }

    func current() -> Int {
        os_unfair_lock_lock(&lock)
        let cur = value
        os_unfair_lock_unlock(&lock)
        return cur
    }
}

/// Real-time safe render state box captured directly by `AVAudioSourceNode`
/// so the CoreAudio thread never touches `[weak self]` or Objective-C weak-ref tables.
private final class LocalRenderStateBox: @unchecked Sendable {
    private var lock = os_unfair_lock()
    private var isPlaying: Bool = false
    private var gain: Float = 0.85
    private var bitPerfect: Bool = false
    private var directKernel: RealTimeDSPKernel? = nil

    func setKernel(_ kernel: RealTimeDSPKernel?) {
        os_unfair_lock_lock(&lock)
        directKernel = kernel
        os_unfair_lock_unlock(&lock)
    }

    func update(isPlaying: Bool, gain: Float, bitPerfect: Bool) {
        os_unfair_lock_lock(&lock)
        self.isPlaying = isPlaying
        self.gain = gain
        self.bitPerfect = bitPerfect
        os_unfair_lock_unlock(&lock)
    }

    func snapshot() -> (isPlaying: Bool, gain: Float, bitPerfect: Bool, kernel: RealTimeDSPKernel?)? {
        guard os_unfair_lock_trylock(&lock) else { return nil }
        let res = (isPlaying, gain, bitPerfect, directKernel)
        os_unfair_lock_unlock(&lock)
        return res
    }
}

/// Real-time Direct-to-DSP & Bit-Perfect Local Lossless audio engine (`FLAC`, `ALAC`, `WAV`, `AIFF`, `M4A`, `MP3`).
/// Plays straight through `AVAudioSourceNode` + optional dedicated 64-bit `RealTimeDSPKernel` —
/// zero CoreAudio Process Tap needed and true Bit-Perfect unity-gain bypass when enabled.
@MainActor
final class LocalLosslessPlayerService: ObservableObject {
    nonisolated static let supportedExtensions: Set<String> = [
        "flac", "alac", "wav", "wave", "aif", "aiff", "m4a", "mp3", "aac", "caf", "dsf", "dff", "cue"
    ]

    @Published private(set) var tracks: [LocalAudioTrack] = [] {
        didSet { rebuildLibraryStats() }
    }
    @Published private(set) var watchedFolders: [String] = []
    @Published var libraryViewMode: LocalLibraryViewMode = .tracks
    @Published private(set) var favoriteKeys: Set<String> = []
    @Published private(set) var playlists: [LocalPlaylist] = []
    @Published var selectedPlaylistID: UUID? = nil {
        didSet {
            if selectedPlaylistID != nil { selectedSmartPlaylist = nil }
            if selectedPlaylistID != oldValue { rebuildAlbumCache() }
        }
    }
    @Published var selectedSmartPlaylist: LocalSmartPlaylist? = nil {
        didSet {
            if selectedSmartPlaylist != nil { selectedPlaylistID = nil }
            if selectedSmartPlaylist != oldValue { rebuildAlbumCache() }
        }
    }
    @Published private(set) var isScanningReplayGain: Bool = false
    @Published private(set) var cachedHiResCount: Int = 0
    @Published private(set) var cachedTotalDuration: Double = 0
    @Published private(set) var cachedFormatFilters: [String] = ["All"]
    @Published private(set) var cachedFormatBreakdown: [(codec: String, count: Int, percent: Int)] = []
    @Published private(set) var currentTrack: LocalAudioTrack? = nil
    @Published private(set) var currentArtwork: NSImage? = nil
    @Published private(set) var isPlaying: Bool = false
    @Published private(set) var isMuted: Bool = false
    @Published var volume: Double = 85.0 {
        didSet { updateRenderFlags() }
    }
    @Published var bitPerfectEnabled: Bool = false {
        didSet {
            UserDefaults.standard.set(bitPerfectEnabled, forKey: "localPlayer.bitPerfect")
            updateRenderFlags()
        }
    }
    @Published var autoSampleRateEnabled: Bool = true {
        didSet { UserDefaults.standard.set(autoSampleRateEnabled, forKey: "localPlayer.autoSampleRate") }
    }
    @Published var gaplessEnabled: Bool = true {
        didSet { UserDefaults.standard.set(gaplessEnabled, forKey: "localPlayer.gapless") }
    }
    @Published var replayGainMode: ReplayGainMode = .off {
        didSet {
            UserDefaults.standard.set(replayGainMode.rawValue, forKey: "localPlayer.replayGainMode")
            updateRenderFlags()
        }
    }
    @Published var dsdGainMode: DSDGainMode = .db6 {
        didSet {
            UserDefaults.standard.set(dsdGainMode.rawValue, forKey: "localPlayer.dsdGainMode")
        }
    }
    @Published var exclusiveHogModeEnabled: Bool = false {
        didSet {
            UserDefaults.standard.set(exclusiveHogModeEnabled, forKey: "localPlayer.hogMode")
            reconcileHogMode()
        }
    }
    @Published private(set) var isHogModeActive: Bool = false
    @Published var shuffleEnabled: Bool = false
    @Published var repeatMode: LocalRepeatMode = .off
    @Published var searchQuery: String = "" {
        didSet { if searchQuery != oldValue { rebuildAlbumCache() } }
    }
    @Published var selectedFormatFilter: String = "All" {
        didSet { if selectedFormatFilter != oldValue { rebuildAlbumCache() } }
    }
    @Published private(set) var cachedAlbums: [LocalAlbumGroup] = []
    @Published private(set) var lastStatusMessage: String? = nil

    var isActiveSource: Bool = false {
        didSet {
            if !isActiveSource { releaseHogModeIfActive() }
        }
    }
    var onPlaybackStarted: (() -> Void)?
    var onStateChanged: (() -> Void)?

    private let playbackState: PlaybackState
    private let dspService: NativeAudioDSPService
    private let ring = LocalStereoRing()
    private let decodeQueue = DispatchQueue(label: "com.nonbytes.auralis.local-decode", qos: .userInitiated)
    private let storageURL: URL?
    private let hogController = AudioDeviceHogController()
    private let gaplessBox = GaplessQueueBox()
    private var currentTrackStartFrame: Int64 = 0
    private var terminateObserver: NSObjectProtocol?
    private let watchQueue = DispatchQueue(label: "com.nonbytes.auralis.folder-watch", qos: .utility)
    private var fsEventStream: FSEventStreamRef? = nil
    private var pendingChangedPaths = Set<String>()
    private var folderScanWorkItem: DispatchWorkItem?

    private var engine: AVAudioEngine?
    private var sourceNode: AVAudioSourceNode?
    private var activeFormatSR: Double = 0
    private let generationBox = DecodeGenerationBox()
    private var positionTimer: Timer?
    private var activeTrackIndex: Int? = nil
    private var lastReportedPosition: Double = 0
    private var currentArtworkURLString: String = ""

    // Lock-free / try-lock render state box read directly by the CoreAudio thread
    private let renderBox = LocalRenderStateBox()

    var filteredTracks: [LocalAudioTrack] {
        let baseTracks: [LocalAudioTrack]
        if let smart = selectedSmartPlaylist {
            switch smart {
            case .hiRes24:
                baseTracks = tracks.filter { $0.bitDepth >= 24 || $0.sampleRate >= 88_200 }
            case .dsd:
                baseTracks = tracks.filter { $0.isDSD == true }
            case .mqa:
                baseTracks = tracks.filter { $0.isMQA == true }
            case .favorites:
                baseTracks = tracks.filter { favoriteKeys.contains($0.dedupKey) }
            case .lossless:
                let losslessSet: Set<String> = ["FLAC", "ALAC", "WAV", "AIFF", "DSD"]
                baseTracks = tracks.filter { losslessSet.contains($0.codecLabel.uppercased()) }
            case .recent:
                baseTracks = Array(tracks.suffix(50).reversed())
            }
        } else if let pid = selectedPlaylistID, let pl = playlists.first(where: { $0.id == pid }) {
            let byKey = Dictionary(tracks.map { ($0.dedupKey, $0) }, uniquingKeysWith: { a, _ in a })
            baseTracks = pl.trackKeys.compactMap { byKey[$0] }
        } else {
            baseTracks = tracks
        }
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filter = selectedFormatFilter
        if filter == "All" && q.isEmpty { return baseTracks }
        return baseTracks.filter { track in
            switch filter {
            case "Favorites": if !favoriteKeys.contains(track.dedupKey) { return false }
            case "Hi-Res": if !track.isHiRes { return false }
            case "24-bit+": if track.bitDepth < 24 { return false }
            case "DSD": if track.isDSD != true { return false }
            case "MQA": if track.isMQA != true { return false }
            case "FLAC", "ALAC", "WAV", "AIFF", "M4A", "MP3":
                if track.codecLabel.uppercased() != filter { return false }
            default: break
            }
            guard !q.isEmpty else { return true }
            return track.title.lowercased().contains(q)
                || track.artist.lowercased().contains(q)
                || track.album.lowercased().contains(q)
                || track.codecLabel.lowercased().contains(q)
        }
    }

    private func rebuildAlbumCache() {
        var map: [String: (title: String, artist: String, tracks: [LocalAudioTrack])] = [:]
        for t in filteredTracks {
            let alb = t.album.trimmingCharacters(in: .whitespacesAndNewlines)
            let displayAlbum = alb.isEmpty ? "Singles / Uncategorized" : alb
            let key = "\(displayAlbum.lowercased())|\(t.artist.lowercased())"
            map[key, default: (displayAlbum, t.artist, [])].tracks.append(t)
        }
        cachedAlbums = map.map { k, v in
            LocalAlbumGroup(id: k, title: v.title, artist: v.artist, tracks: v.tracks)
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    func isFavorite(_ track: LocalAudioTrack) -> Bool {
        favoriteKeys.contains(track.dedupKey)
    }

    func toggleFavorite(_ track: LocalAudioTrack) {
        let key = track.dedupKey
        if favoriteKeys.contains(key) {
            favoriteKeys.remove(key)
        } else {
            favoriteKeys.insert(key)
        }
        UserDefaults.standard.set(Array(favoriteKeys).sorted(), forKey: "localPlayer.favoriteKeys")
        if selectedFormatFilter == "Favorites" { objectWillChange.send() }
        rebuildLibraryStats()
    }

    // MARK: - Local Playlists (CRUD & Ordering)

    private var playlistsStorageURL: URL? {
        storageURL?.deletingLastPathComponent().appendingPathComponent("local-playlists.json")
    }

    var activePlaylist: LocalPlaylist? {
        guard let pid = selectedPlaylistID else { return nil }
        return playlists.first { $0.id == pid }
    }

    @discardableResult
    func createPlaylist(name: String) -> LocalPlaylist? {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        let pl = LocalPlaylist(name: String(clean.prefix(64)))
        playlists.append(pl)
        savePlaylists()
        return pl
    }

    func renamePlaylist(id: UUID, name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let idx = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[idx].name = String(clean.prefix(64))
        savePlaylists()
    }

    func deletePlaylist(id: UUID) {
        playlists.removeAll { $0.id == id }
        if selectedPlaylistID == id { selectedPlaylistID = nil }
        savePlaylists()
    }

    func addTrack(_ track: LocalAudioTrack, toPlaylist id: UUID) {
        guard let idx = playlists.firstIndex(where: { $0.id == id }) else { return }
        let key = track.dedupKey
        guard !playlists[idx].trackKeys.contains(key) else { return }
        playlists[idx].trackKeys.append(key)
        savePlaylists()
        if selectedPlaylistID == id { rebuildAlbumCache() }
    }

    func removeTrack(key: String, fromPlaylist id: UUID) {
        guard let idx = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[idx].trackKeys.removeAll { $0 == key }
        savePlaylists()
        if selectedPlaylistID == id { rebuildAlbumCache() }
    }

    func moveTrack(inPlaylist id: UUID, key: String, by delta: Int) {
        guard let pIdx = playlists.firstIndex(where: { $0.id == id }),
              let tIdx = playlists[pIdx].trackKeys.firstIndex(of: key) else { return }
        let dest = tIdx + delta
        guard dest >= 0 && dest < playlists[pIdx].trackKeys.count else { return }
        playlists[pIdx].trackKeys.swapAt(tIdx, dest)
        savePlaylists()
        if selectedPlaylistID == id { rebuildAlbumCache() }
    }

    func moveTrack(inPlaylist id: UUID, fromKey: String, toKey: String) {
        guard fromKey != toKey,
              let pIdx = playlists.firstIndex(where: { $0.id == id }),
              let fromIdx = playlists[pIdx].trackKeys.firstIndex(of: fromKey),
              let toIdx = playlists[pIdx].trackKeys.firstIndex(of: toKey) else { return }
        let moved = playlists[pIdx].trackKeys.remove(at: fromIdx)
        playlists[pIdx].trackKeys.insert(moved, at: toIdx)
        savePlaylists()
        if selectedPlaylistID == id { rebuildAlbumCache() }
    }

    func playFilteredTracks(shuffle: Bool = false) {
        let items = filteredTracks
        guard !items.isEmpty else { return }
        shuffleEnabled = shuffle
        let chosen = shuffle ? items.randomElement() : items.first
        if let chosen { playTrack(id: chosen.id) }
    }

    // MARK: - Non-Destructive Local Metadata & Custom Artwork Overrides

    private var customCoversDirURL: URL? {
        guard let dir = storageURL?.deletingLastPathComponent().appendingPathComponent("custom-covers", isDirectory: true) else {
            return nil
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func updateTrackMetadata(id: UUID, title: String, artist: String, album: String) {
        guard let idx = tracks.firstIndex(where: { $0.id == id }) else { return }
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let a = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let alb = album.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { tracks[idx].title = String(t.prefix(160)) }
        if !a.isEmpty { tracks[idx].artist = String(a.prefix(160)) }
        tracks[idx].album = String(alb.prefix(160))
        if currentTrack?.id == id {
            currentTrack = tracks[idx]
            syncToPlaybackStateIfActive()
        }
        rebuildAlbumCache()
        saveLibrary()
    }

    func setCustomArtwork(forTrackID id: UUID, from imageURL: URL) {
        guard let idx = tracks.firstIndex(where: { $0.id == id }),
              let coversDir = customCoversDirURL else { return }
        let oldCover = tracks[idx].customArtworkPath
        Task { [weak self] in
            let savedPath = await Task.detached(priority: .userInitiated) { () -> String? in
                guard let attrs = try? FileManager.default.attributesOfItem(atPath: imageURL.path),
                      (attrs[.type] as? FileAttributeType) == .typeRegular,
                      let size = (attrs[.size] as? NSNumber)?.int64Value,
                      size > 0 && size <= 15 * 1024 * 1024,
                      let cg = LocalArtworkFallback.loadBoundedCGImage(at: imageURL, maxPixelDimension: 1024) else {
                    return nil
                }
                let rep = NSBitmapImageRep(cgImage: cg)
                guard let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.88]) else {
                    return nil
                }
                let dest = coversDir.appendingPathComponent("\(UUID().uuidString).jpg")
                do {
                    try jpeg.write(to: dest, options: .atomic)
                    return dest.path
                } catch {
                    return nil
                }
            }.value
            guard let self, let savedPath, let pos = self.tracks.firstIndex(where: { $0.id == id }) else { return }
            if let oldCover, oldCover != savedPath {
                try? FileManager.default.removeItem(atPath: oldCover)
            }
            self.tracks[pos].customArtworkPath = savedPath
            if self.currentTrack?.id == id {
                self.currentTrack?.customArtworkPath = savedPath
                self.loadArtworkAsync(for: self.tracks[pos].url)
            }
            self.rebuildAlbumCache()
            self.saveLibrary()
        }
    }

    func clearCustomArtwork(forTrackID id: UUID) {
        guard let idx = tracks.firstIndex(where: { $0.id == id }) else { return }
        if let old = tracks[idx].customArtworkPath {
            try? FileManager.default.removeItem(atPath: old)
            tracks[idx].customArtworkPath = nil
            if currentTrack?.id == id {
                currentTrack?.customArtworkPath = nil
                loadArtworkAsync(for: tracks[idx].url)
            }
            rebuildAlbumCache()
            saveLibrary()
        }
    }

    private func loadPlaylists() {
        guard let url = playlistsStorageURL,
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([LocalPlaylist].self, from: data) else { return }
        playlists = decoded
    }

    private func savePlaylists() {
        guard let url = playlistsStorageURL else { return }
        let snap = playlists
        Task.detached(priority: .utility) {
            if let data = try? JSONEncoder().encode(snap) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    func scanMissingReplayGain(targetLUFS: Double = -18.0) {
        guard !isScanningReplayGain else { return }
        let eligible = tracks.filter { $0.isDSD != true && !$0.isCueTrack }
        func albumKey(for t: LocalAudioTrack) -> String? {
            let alb = t.album.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !alb.isEmpty else { return nil }
            let art = t.artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return "\(alb)|\(art)"
        }

        // If any track in an album is missing Track/Album ReplayGain, re-scan the entire album
        // so albumGainDB / albumPeak stay consistent across every track in that album.
        let incompleteAlbumKeys = Set(
            eligible.compactMap { t in
                (t.replayGain == nil || t.replayGain?.albumGainDB == nil) ? albumKey(for: t) : nil
            }
        )
        let targets = eligible.filter { t in
            if t.replayGain == nil || t.replayGain?.albumGainDB == nil { return true }
            if let key = albumKey(for: t), incompleteAlbumKeys.contains(key) { return true }
            return false
        }
        guard !targets.isEmpty else {
            lastStatusMessage = "All tracks already have Track & Album ReplayGain tags"
            return
        }
        isScanningReplayGain = true
        lastStatusMessage = "Scanning LUFS (0/\(targets.count))…"
        Task { [weak self] in
            var updated = 0
            var albumResults: [String: [(id: UUID, res: EBU128Scanner.ScanResult)]] = [:]
            for (idx, t) in targets.enumerated() {
                let res = await Task.detached(priority: .utility) {
                    EBU128Scanner.scan(url: t.url, targetLUFS: targetLUFS)
                }.value
                guard let self else { return }
                if let res, let pos = self.tracks.firstIndex(where: { $0.id == t.id }) {
                    var tags = res.tags
                    if let groupKey = albumKey(for: t) {
                        albumResults[groupKey, default: []].append((t.id, res))
                    } else {
                        // Single / untagged-album tracks use track gain as album gain so they never re-scan endlessly.
                        tags.albumGainDB = tags.trackGainDB
                        tags.albumPeak = tags.trackPeak
                    }
                    self.tracks[pos].replayGain = tags
                    if self.currentTrack?.id == t.id {
                        self.currentTrack?.replayGain = tags
                        self.updateRenderFlags()
                    }
                    updated += 1
                }
                self.lastStatusMessage = "Scanning LUFS (\(idx + 1)/\(targets.count))…"
            }
            guard let self else { return }
            // Apply true EBU R128 Album Gain & Album Peak across each complete album group
            var albumsComputed = 0
            for (_, items) in albumResults {
                guard let albumRG = EBU128Scanner.computeAlbumReplayGain(results: items.map(\.res), targetLUFS: targetLUFS) else {
                    continue
                }
                albumsComputed += 1
                for item in items {
                    if let pos = self.tracks.firstIndex(where: { $0.id == item.id }) {
                        self.tracks[pos].replayGain?.albumGainDB = albumRG.albumGainDB
                        self.tracks[pos].replayGain?.albumPeak = albumRG.albumPeak
                        if self.currentTrack?.id == item.id {
                            self.currentTrack?.replayGain?.albumGainDB = albumRG.albumGainDB
                            self.currentTrack?.replayGain?.albumPeak = albumRG.albumPeak
                        }
                    }
                }
            }
            self.updateRenderFlags()
            self.isScanningReplayGain = false
            self.saveLibrary()
            self.lastStatusMessage = "Scanned \(updated) track\(updated == 1 ? "" : "s") · \(albumsComputed) album gain\(albumsComputed == 1 ? "" : "s")"
        }
    }

    private func rebuildLibraryStats() {
        var hiRes = 0
        var has24 = false
        var hasDSD = false
        var hasMQA = false
        var hasFav = false
        var totalDur: Double = 0
        var codecCounts: [String: Int] = [:]
        for t in tracks {
            if t.isHiRes { hiRes += 1 }
            if t.bitDepth >= 24 { has24 = true }
            if t.isDSD == true { hasDSD = true }
            if t.isMQA == true { hasMQA = true }
            if favoriteKeys.contains(t.dedupKey) { hasFav = true }
            if t.duration > 0 { totalDur += t.duration }
            codecCounts[t.codecLabel.uppercased(), default: 0] += 1
        }
        cachedHiResCount = hiRes
        cachedTotalDuration = totalDur

        var filters = ["All"]
        if hasFav { filters.append("Favorites") }
        if hiRes > 0 { filters.append("Hi-Res") }
        if has24 { filters.append("24-bit+") }
        if hasDSD { filters.append("DSD") }
        if hasMQA { filters.append("MQA") }
        let sortedCodecs = codecCounts.keys.sorted()
        filters.append(contentsOf: sortedCodecs)
        cachedFormatFilters = filters

        let total = max(1, tracks.count)
        cachedFormatBreakdown = codecCounts
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .map { (codec: $0.key, count: $0.value, percent: Int(round(Double($0.value) / Double(total) * 100.0))) }
        rebuildAlbumCache()
    }

    func revealTrackInFinder(_ track: LocalAudioTrack) {
        NSWorkspace.shared.activateFileViewerSelecting([track.url])
    }

    var currentTrackTitle: String {
        currentTrack?.title ?? ""
    }

    var currentTrackMetadata: LiveTrackMetadata {
        guard let t = currentTrack else { return .empty }
        return LiveTrackMetadata(
            videoId: "local:\(t.filePath)",
            title: t.title,
            artist: t.artist,
            album: t.album,
            artworkURL: currentArtworkURLString,
            duration: t.duration
        )
    }

    init(playbackState: PlaybackState, dspService: NativeAudioDSPService, storageURL: URL? = nil) {
        self.playbackState = playbackState
        self.dspService = dspService
        if let storageURL {
            self.storageURL = storageURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            let dir = appSupport?.appendingPathComponent("Auralis", isDirectory: true)
            if let dir { try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
            self.storageURL = dir?.appendingPathComponent("local-library.json")
        }
        self.bitPerfectEnabled = UserDefaults.standard.bool(forKey: "localPlayer.bitPerfect")
        if UserDefaults.standard.object(forKey: "localPlayer.autoSampleRate") != nil {
            self.autoSampleRateEnabled = UserDefaults.standard.bool(forKey: "localPlayer.autoSampleRate")
        }
        if UserDefaults.standard.object(forKey: "localPlayer.gapless") != nil {
            self.gaplessEnabled = UserDefaults.standard.bool(forKey: "localPlayer.gapless")
        }
        if let rgRaw = UserDefaults.standard.string(forKey: "localPlayer.replayGainMode"),
           let rg = ReplayGainMode(rawValue: rgRaw) {
            self.replayGainMode = rg
        }
        if let dsdRaw = UserDefaults.standard.string(forKey: "localPlayer.dsdGainMode"),
           let dg = DSDGainMode(rawValue: dsdRaw) {
            self.dsdGainMode = dg
        }
        self.exclusiveHogModeEnabled = UserDefaults.standard.bool(forKey: "localPlayer.hogMode")
        self.favoriteKeys = Set(UserDefaults.standard.stringArray(forKey: "localPlayer.favoriteKeys") ?? [])
        let hogRef = self.hogController
        self.terminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: nil
        ) { _ in
            hogRef.releaseHogMode()
        }
        loadLibrary()
        loadPlaylists()
        loadWatchedFolders()
        updateRenderFlags()
    }

    deinit {
        folderScanWorkItem?.cancel()
        if let stream = fsEventStream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            fsEventStream = nil
        }
        if let obs = terminateObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        hogController.releaseHogMode()
    }

    // MARK: - Watched Music Folders (Recursive FSEvents Auto-Scan)

    private final class FSEventBox {
        weak var owner: LocalLosslessPlayerService?
        init(owner: LocalLosslessPlayerService) { self.owner = owner }
    }

    private func loadWatchedFolders() {
        let saved = UserDefaults.standard.stringArray(forKey: "localPlayer.watchedFolders") ?? []
        let fm = FileManager.default
        watchedFolders = saved.filter { path in
            var isDir: ObjCBool = false
            return fm.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
        }
        rebuildFSEventStream()
        if !watchedFolders.isEmpty {
            rescanWatchedFolders(silent: true)
        }
    }

    private func saveWatchedFolders() {
        UserDefaults.standard.set(watchedFolders, forKey: "localPlayer.watchedFolders")
    }

    func pickAndAddWatchedFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Watch Folder"
        panel.message = "Auralis will automatically scan and import new FLAC, DSD, WAV, ALAC, and .cue files."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        addWatchedFolder(url: url)
    }

    func addWatchedFolder(url: URL) {
        let path = url.standardizedFileURL.path
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { return }
        guard !watchedFolders.contains(path) else {
            rescanWatchedFolders(silent: false)
            return
        }
        watchedFolders.append(path)
        watchedFolders.sort { $0.localizedStandardCompare($1) == .orderedAscending }
        saveWatchedFolders()
        rebuildFSEventStream()
        rescanWatchedFolders(silent: false)
    }

    func removeWatchedFolder(_ path: String) {
        watchedFolders.removeAll { $0 == path }
        saveWatchedFolders()
        rebuildFSEventStream()
    }

    private func rebuildFSEventStream() {
        if let existing = fsEventStream {
            FSEventStreamStop(existing)
            FSEventStreamInvalidate(existing)
            FSEventStreamRelease(existing)
            fsEventStream = nil
        }
        guard !watchedFolders.isEmpty else { return }

        let box = FSEventBox(owner: self)
        var ctx = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passRetained(box).toOpaque(),
            retain: nil,
            release: { info in
                if let info { Unmanaged<FSEventBox>.fromOpaque(info).release() }
            },
            copyDescription: nil
        )
        let callback: FSEventStreamCallback = { _, info, _, eventPaths, _, _ in
            guard let info else { return }
            let box = Unmanaged<FSEventBox>.fromOpaque(info).takeUnretainedValue()
            let cfArr = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue()
            let paths = (cfArr as? [String]) ?? []
            Task { @MainActor in
                box.owner?.scheduleDebouncedWatchedScan(changedPaths: paths)
            }
        }
        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagFileEvents
            | kFSEventStreamCreateFlagUseCFTypes
            | kFSEventStreamCreateFlagNoDefer
        )
        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &ctx,
            watchedFolders as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            1.0,
            flags
        ) else {
            if let info = ctx.info { Unmanaged<FSEventBox>.fromOpaque(info).release() }
            return
        }
        FSEventStreamSetDispatchQueue(stream, watchQueue)
        FSEventStreamStart(stream)
        fsEventStream = stream
    }

    private func scheduleDebouncedWatchedScan(changedPaths: [String] = []) {
        if pendingChangedPaths.count <= 512 {
            pendingChangedPaths.formUnion(changedPaths)
        }
        folderScanWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let captured = self.pendingChangedPaths
                self.pendingChangedPaths.removeAll()
                guard !captured.isEmpty, captured.count <= 512 else {
                    self.rescanWatchedFolders(silent: true)
                    return
                }
                let fm = FileManager.default
                let existingURLs = captured.compactMap { p -> URL? in
                    guard fm.fileExists(atPath: p) else { return nil }
                    return URL(fileURLWithPath: p)
                }
                guard !existingURLs.isEmpty else { return }
                self.addURLs(existingURLs, autoPlayFirst: false, silentIfEmpty: true)
            }
        }
        folderScanWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
    }

    func rescanWatchedFolders(silent: Bool = false) {
        guard !watchedFolders.isEmpty else { return }
        let urls = watchedFolders.map { URL(fileURLWithPath: $0, isDirectory: true) }
        if !silent {
            lastStatusMessage = "Scanning watched folders…"
        }
        addURLs(urls, autoPlayFirst: false, silentIfEmpty: silent)
    }

    // MARK: - Exclusive DAC Hog Mode & M3U8 Playlists

    private func reconcileHogMode() {
        if exclusiveHogModeEnabled && isPlaying && isActiveSource {
            let devID = dspService.currentDefaultOutputDeviceID()
            let acquired = hogController.acquireHogMode(deviceID: devID)
            if isHogModeActive != acquired { isHogModeActive = acquired }
            if !acquired {
                lastStatusMessage = "Exclusive DAC mode unavailable for this output device"
            }
        } else {
            releaseHogModeIfActive()
        }
    }

    private func releaseHogModeIfActive() {
        if hogController.isActive {
            hogController.releaseHogMode()
        }
        if isHogModeActive { isHogModeActive = false }
    }

    func importM3U8(from playlistURL: URL) {
        let fm = FileManager.default
        guard let attrs = try? fm.attributesOfItem(atPath: playlistURL.path),
              (attrs[.type] as? FileAttributeType) == .typeRegular,
              let size = (attrs[.size] as? NSNumber)?.int64Value,
              size >= 0 && size <= 5 * 1024 * 1024,
              let content = try? String(contentsOf: playlistURL, encoding: .utf8) else {
            lastStatusMessage = "Could not read playlist file (max 5 MB)"
            return
        }
        let baseDir = playlistURL.deletingLastPathComponent()
        let urls = LocalPlaylistIO.parseM3U8(content, baseDirectory: baseDir)
            .filter { Self.supportedExtensions.contains($0.pathExtension.lowercased()) }
        guard !urls.isEmpty else {
            lastStatusMessage = "No supported audio tracks found in playlist"
            return
        }
        addURLs(urls)
    }

    func exportM3U8(to destinationURL: URL, onlyActiveView: Bool = false) -> Bool {
        let sourceTracks = onlyActiveView ? filteredTracks : tracks
        guard !sourceTracks.isEmpty else {
            lastStatusMessage = "No tracks to export"
            return false
        }
        let text = LocalPlaylistIO.exportM3U8(tracks: sourceTracks)
        do {
            try text.write(to: destinationURL, atomically: true, encoding: .utf8)
            lastStatusMessage = "Exported \(sourceTracks.count) track\(sourceTracks.count == 1 ? "" : "s") to \(destinationURL.lastPathComponent)"
            return true
        } catch {
            lastStatusMessage = "Failed to export playlist"
            return false
        }
    }

    func replaceAllPlaylists(_ restored: [LocalPlaylist]) {
        playlists = restored.prefix(200).map { pl in
            LocalPlaylist(
                id: pl.id,
                name: String(pl.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(64)),
                trackKeys: Array(pl.trackKeys.prefix(10_000))
            )
        }.filter { !$0.name.isEmpty }
        if let sel = selectedPlaylistID, !playlists.contains(where: { $0.id == sel }) {
            selectedPlaylistID = nil
        }
        savePlaylists()
    }

    func moveTrack(from sourceIndex: Int, to destinationIndex: Int) {
        guard tracks.indices.contains(sourceIndex),
              destinationIndex >= 0, destinationIndex <= tracks.count else { return }
        let moving = tracks.remove(at: sourceIndex)
        let target = min(destinationIndex, tracks.count)
        tracks.insert(moving, at: target)
        if let cur = currentTrack {
            activeTrackIndex = tracks.firstIndex(where: { $0.id == cur.id })
        }
        saveLibrary()
    }

    // MARK: - Library Management

    nonisolated static func collectSupportedAudioURLs(from urls: [URL]) -> [URL] {
        let fm = FileManager.default
        var results: [URL] = []
        for url in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                if let enumerator = fm.enumerator(
                    at: url,
                    includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles]
                ) {
                    for case let fileURL as URL in enumerator {
                        if supportedExtensions.contains(fileURL.pathExtension.lowercased()) {
                            results.append(fileURL)
                        }
                    }
                }
            } else if supportedExtensions.contains(url.pathExtension.lowercased()) {
                results.append(url)
            }
        }
        return results.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    func pickAndAddFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Add to Local Library"
        panel.message = "Select FLAC, ALAC, WAV, AIFF, M4A, or MP3 files or folders."
        guard panel.runModal() == .OK else { return }
        addURLs(panel.urls, autoPlayFirst: currentTrack == nil)
    }

    func addURLs(_ urls: [URL], autoPlayFirst: Bool = false, silentIfEmpty: Bool = false) {
        let initialKeys = Set(tracks.map(\.dedupKey))
        if !silentIfEmpty {
            lastStatusMessage = "Scanning…"
        }
        Task { [weak self] in
            // Move recursive directory enumeration & .cue sheet parsing off MainActor.
            let scanResult = await Task.detached(priority: .utility) { () -> (audioURLs: [URL], newURLs: [URL], newCueTracks: [(cueURL: URL, track: CueSheetTrack)], cueCount: Int) in
                let collected = Self.collectSupportedAudioURLs(from: urls)
                guard !collected.isEmpty else { return ([], [], [], 0) }
                let cueURLs = collected.filter { $0.pathExtension.lowercased() == "cue" }
                var cueBackedFiles = Set<String>()
                var parsedCueTracks: [(cueURL: URL, track: CueSheetTrack)] = []
                for cueURL in cueURLs {
                    let items = CueSheetParser.readAndParse(from: cueURL)
                    for item in items where FileManager.default.fileExists(atPath: item.audioFileURL.path) {
                        cueBackedFiles.insert(item.audioFileURL.standardizedFileURL.path)
                        parsedCueTracks.append((cueURL, item))
                    }
                }
                let newCueTracks = parsedCueTracks.filter { entry in
                    guard entry.track.startSeconds.isFinite, entry.track.startSeconds >= 0 else { return false }
                    let key = "\(entry.track.audioFileURL.standardizedFileURL.path)#cue-\(Int(round(entry.track.startSeconds * 75.0)))"
                    return !initialKeys.contains(key)
                }
                let audioURLs = collected.filter {
                    $0.pathExtension.lowercased() != "cue" && !cueBackedFiles.contains($0.standardizedFileURL.path)
                }
                let newURLs = audioURLs.filter { !initialKeys.contains($0.path) }
                return (audioURLs, newURLs, newCueTracks, cueURLs.count)
            }.value

            guard let self else { return }
            guard !scanResult.newURLs.isEmpty || !scanResult.newCueTracks.isEmpty else {
                if autoPlayFirst, let firstAudio = scanResult.audioURLs.first,
                   let idx = self.tracks.firstIndex(where: { $0.filePath == firstAudio.path }) {
                    self.playTrack(at: idx)
                } else if !silentIfEmpty {
                    self.lastStatusMessage = scanResult.cueCount == 0 ? "Library is already up to date" : "No new .cue tracks found"
                }
                return
            }

            let totalNew = scanResult.newURLs.count + scanResult.newCueTracks.count
            self.lastStatusMessage = "Scanning \(totalNew) track\(totalNew == 1 ? "" : "s")…"

            var parsed: [LocalAudioTrack] = []
            parsed.reserveCapacity(totalNew)
            var cueBaseCache: [String: LocalAudioTrack] = [:]
            for entry in scanResult.newCueTracks {
                let item = entry.track
                let path = item.audioFileURL.standardizedFileURL.path
                let base: LocalAudioTrack?
                if let cached = cueBaseCache[path] {
                    base = cached
                } else {
                    let extracted = await Self.extractMetadata(from: item.audioFileURL)
                    if let extracted { cueBaseCache[path] = extracted }
                    base = extracted
                }
                guard var track = base, track.duration.isFinite, track.duration > 0,
                      item.startSeconds.isFinite, item.startSeconds >= 0,
                      item.startSeconds < track.duration else { continue }
                let effectiveEnd = min(item.endSeconds ?? track.duration, track.duration)
                guard effectiveEnd > item.startSeconds else { continue }
                track.id = UUID()
                track.title = item.title
                track.artist = item.performer
                if !item.album.isEmpty { track.album = item.album }
                track.cueStartSeconds = item.startSeconds
                track.cueEndSeconds = (item.endSeconds != nil) ? effectiveEnd : nil
                track.cueTrackNumber = item.trackNumber
                track.cueSheetPath = entry.cueURL.path
                track.duration = max(0.0, effectiveEnd - item.startSeconds)
                parsed.append(track)
            }
            for u in scanResult.newURLs {
                if let track = await Self.extractMetadata(from: u) {
                    parsed.append(track)
                }
            }

            // Re-deduplicate at commit time so overlapping scans never append duplicate tracks.
            var liveKeys = Set(self.tracks.map(\.dedupKey))
            let uniqueParsed = parsed.filter { liveKeys.insert($0.dedupKey).inserted }
            guard !uniqueParsed.isEmpty else {
                if !silentIfEmpty { self.lastStatusMessage = "Library is already up to date" }
                return
            }
            let startIdx = self.tracks.count
            self.tracks.append(contentsOf: uniqueParsed)
            self.saveLibrary()
            self.lastStatusMessage = "Added \(uniqueParsed.count) track\(uniqueParsed.count == 1 ? "" : "s")"
            if autoPlayFirst {
                self.playTrack(at: startIdx)
            }
        }
    }

    func importCueSheet(from cueURL: URL) {
        addURLs([cueURL], autoPlayFirst: currentTrack == nil)
    }

    func removeTrack(id: UUID) {
        guard let idx = tracks.firstIndex(where: { $0.id == id }) else { return }
        let removedKey = tracks[idx].dedupKey
        let removedCover = tracks[idx].customArtworkPath
        let removedCurrent = (currentTrack?.id == id)
        tracks.remove(at: idx)
        if let removedCover, !tracks.contains(where: { $0.customArtworkPath == removedCover }) {
            try? FileManager.default.removeItem(atPath: removedCover)
        }
        if !tracks.contains(where: { $0.dedupKey == removedKey }) {
            var playlistsChanged = false
            for pIdx in playlists.indices {
                let before = playlists[pIdx].trackKeys.count
                playlists[pIdx].trackKeys.removeAll { $0 == removedKey }
                if playlists[pIdx].trackKeys.count != before { playlistsChanged = true }
            }
            if playlistsChanged { savePlaylists() }
        }
        if removedCurrent {
            stopPlayback()
            currentTrack = nil
            currentArtwork = nil
            activeTrackIndex = nil
            syncToPlaybackStateIfActive()
        } else if let curIdx = activeTrackIndex, idx < curIdx {
            activeTrackIndex = curIdx - 1
        }
        saveLibrary()
    }

    func clearLibrary() {
        stopPlayback()
        for t in tracks {
            if let c = t.customArtworkPath { try? FileManager.default.removeItem(atPath: c) }
        }
        tracks.removeAll()
        var playlistsChanged = false
        for pIdx in playlists.indices where !playlists[pIdx].trackKeys.isEmpty {
            playlists[pIdx].trackKeys.removeAll()
            playlistsChanged = true
        }
        if playlistsChanged { savePlaylists() }
        currentTrack = nil
        currentArtwork = nil
        activeTrackIndex = nil
        lastStatusMessage = nil
        saveLibrary()
        syncToPlaybackStateIfActive()
    }

    // MARK: - Playback Controls

    func playTrack(at index: Int) {
        guard tracks.indices.contains(index) else { return }
        let track = tracks[index]
        guard FileManager.default.fileExists(atPath: track.filePath) else {
            lastStatusMessage = "File missing: \(track.url.lastPathComponent)"
            return
        }

        activeTrackIndex = index
        currentTrack = track
        currentTrackStartFrame = 0
        lastReportedPosition = 0
        currentArtworkURLString = ""

        onPlaybackStarted?()
        loadArtworkAsync(for: track.url)

        if autoSampleRateEnabled {
            _ = dspService.matchOutputSampleRateIfNeeded(targetSampleRate: track.sampleRate)
        }
        dspService.updateDirectKernelSampleRate(track.sampleRate)
        let dk = dspService.makeDirectKernel(sampleRate: track.sampleRate)
        renderBox.setKernel(dk)

        ensureEngine(sampleRate: track.sampleRate)
        let rawStartSec = max(0.0, (track.cueStartSeconds ?? 0.0).isFinite ? (track.cueStartSeconds ?? 0.0) : 0.0)
        let clampedStartSec = min(rawStartSec, Double(CueSheetParser.maxMinutes * 60 + 60))
        let cueStartFrame = Int64(clampedStartSec * max(8_000.0, track.sampleRate))
        startDecoding(track: track, startFrame: cueStartFrame)
        isPlaying = true
        updateRenderFlags()
        reconcileHogMode()
        try? engine?.start()
        startPositionTimer()
        syncToPlaybackStateIfActive()
        onStateChanged?()
    }

    /// Pure helper for Cross-App Song Jump: finds the best matching track index (exact title+artist, exact title, then partial title).
    nonisolated static func findBestMatchIndex(in tracks: [LocalAudioTrack], title: String, artist: String) -> Int? {
        let normTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normArtist = artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normTitle.isEmpty else { return nil }

        if !normArtist.isEmpty,
           let exactBoth = tracks.firstIndex(where: {
               $0.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == normTitle &&
               $0.artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().contains(normArtist)
           }) {
            return exactBoth
        }
        if let exactTitle = tracks.firstIndex(where: {
            $0.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == normTitle
        }) {
            return exactTitle
        }
        return tracks.firstIndex(where: {
            $0.title.lowercased().contains(normTitle)
        })
    }

    /// Finds and immediately plays a matching local track when jumping from another app.
    @discardableResult
    func playMatchingTrack(title: String, artist: String) -> Bool {
        guard let idx = Self.findBestMatchIndex(in: tracks, title: title, artist: artist) else {
            return false
        }
        searchQuery = ""
        playTrack(at: idx)
        return true
    }

    func playTrack(id: UUID) {
        if let idx = tracks.firstIndex(where: { $0.id == id }) {
            playTrack(at: idx)
        }
    }

    func playPause() {
        if isPlaying {
            pause()
        } else {
            play()
        }
    }

    func play() {
        if currentTrack == nil {
            if !tracks.isEmpty { playTrack(at: 0) }
            return
        }
        onPlaybackStarted?()
        isPlaying = true
        updateRenderFlags()
        reconcileHogMode()
        if engine?.isRunning != true {
            try? engine?.start()
        }
        startPositionTimer()
        syncToPlaybackStateIfActive()
        onStateChanged?()
    }

    func pause() {
        guard isPlaying else { return }
        isPlaying = false
        updateRenderFlags()
        releaseHogModeIfActive()
        stopPositionTimer()
        syncToPlaybackStateIfActive()
        onStateChanged?()
    }

    func stopPlayback() {
        _ = generationBox.bump()
        gaplessBox.reset()
        isPlaying = false
        updateRenderFlags()
        releaseHogModeIfActive()
        stopPositionTimer()
        engine?.pause()
        ring.reset(startFrame: 0)
        currentTrackStartFrame = 0
        lastReportedPosition = 0
        onStateChanged?()
    }

    private var activePlayQueueTracks: [LocalAudioTrack] {
        if activePlaylist != nil || selectedSmartPlaylist != nil {
            let scoped = filteredTracks
            if !scoped.isEmpty { return scoped }
        }
        return tracks
    }

    func nextTrack() {
        let queue = activePlayQueueTracks
        guard !queue.isEmpty else { return }
        if repeatMode == .one, let idx = activeTrackIndex {
            playTrack(at: idx)
            return
        }
        let curQueueIdx = currentTrack.flatMap { cur in queue.firstIndex(where: { $0.id == cur.id }) }
        if shuffleEnabled && queue.count > 1 {
            let candidates = queue.indices.filter { $0 != curQueueIdx }
            if let pick = candidates.randomElement() {
                playTrack(id: queue[pick].id)
                return
            }
        }
        let nextIdx = (curQueueIdx ?? -1) + 1
        if nextIdx < queue.count {
            playTrack(id: queue[nextIdx].id)
        } else if repeatMode == .all {
            playTrack(id: queue[0].id)
        } else {
            pause()
        }
    }

    func previousTrack() {
        let queue = activePlayQueueTracks
        guard !queue.isEmpty else { return }
        if lastReportedPosition > 3.0, let idx = activeTrackIndex {
            seek(to: 0)
            _ = idx
            return
        }
        let curQueueIdx = currentTrack.flatMap { cur in queue.firstIndex(where: { $0.id == cur.id }) }
        let prevIdx = (curQueueIdx ?? 0) - 1
        if prevIdx >= 0 {
            playTrack(id: queue[prevIdx].id)
        } else if repeatMode == .all {
            playTrack(id: queue[queue.count - 1].id)
        } else {
            seek(to: 0)
        }
    }

    func seek(to seconds: Double) {
        guard let track = currentTrack, seconds.isFinite else { return }
        let clamped = max(0, min(seconds, max(0, track.duration)))
        let safeCueStart = min(max(0.0, (track.cueStartSeconds ?? 0.0).isFinite ? (track.cueStartSeconds ?? 0.0) : 0.0), Double(CueSheetParser.maxMinutes * 60 + 60))
        let targetFrame = Int64((safeCueStart + clamped) * max(8_000.0, track.sampleRate))
        lastReportedPosition = clamped
        playbackState.clock.currentTime = clamped
        startDecoding(track: track, startFrame: targetFrame)
        syncToPlaybackStateIfActive()
    }

    func setVolume(_ percent: Double) {
        volume = max(0, min(100, percent))
        isMuted = volume <= 0.5
        updateRenderFlags()
        syncToPlaybackStateIfActive()
        onStateChanged?()
    }

    func toggleMute() {
        isMuted.toggle()
        updateRenderFlags()
        syncToPlaybackStateIfActive()
        onStateChanged?()
    }

    func toggleShuffle() { shuffleEnabled.toggle() }
    func cycleRepeatMode() { repeatMode = repeatMode.next }

    func estimatedPosition() -> Double {
        lastReportedPosition
    }

    func syncToPlaybackStateIfActive() {
        guard isActiveSource else { return }
        let track = currentTrack
        let pos = lastReportedPosition
        let hasTrack = (track != nil)
        let compactFormatLabel: String = {
            guard let t = track else { return "" }
            var parts: [String] = []
            if t.bitDepth > 0 && t.sampleRate > 0 {
                let sr = abs(t.sampleRate.truncatingRemainder(dividingBy: 1000)) < 1.0
                    ? "\(Int(t.sampleRate / 1000))"
                    : String(format: "%.1f", t.sampleRate / 1000.0)
                parts.append("\(t.codecLabel) \(t.bitDepth)/\(sr)")
            } else {
                parts.append(t.codecLabel)
            }
            let est = t.estimatedBitrateLabel
            if est != "—" {
                parts.append(est.replacingOccurrences(of: " kbps", with: "k"))
            }
            return parts.joined(separator: " · ")
        }()
        playbackState.update(from: [
            "hasTrack": hasTrack,
            "videoId": track.map { "local:\($0.filePath)" } ?? "",
            "title": track?.title ?? "Local Lossless",
            "artist": track?.artist ?? "Drop FLAC / ALAC / WAV files to play",
            "album": track?.album ?? "",
            "artworkURL": currentArtworkURLString,
            "isPlaying": isPlaying,
            "currentTime": pos,
            "duration": track?.duration ?? 0,
            "volume": bitPerfectEnabled ? 100.0 : volume,
            "isMuted": bitPerfectEnabled ? false : isMuted,
            "likeStatus": "INDIFFERENT",
            "audioFormatLabel": compactFormatLabel
        ])
        if let art = currentArtwork {
            playbackState.artworkImage = art
        }
    }

    // MARK: - AVAudioEngine + SourceNode

    private func ensureEngine(sampleRate: Double) {
        let sr = max(8_000, sampleRate)
        if engine != nil && abs(activeFormatSR - sr) <= 1.0 { return }
        engine?.stop()
        engine = nil
        sourceNode = nil

        let eng = AVAudioEngine()
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2) else { return }

        let ringRef = self.ring
        let stateBox = self.renderBox
        let node = AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList -> OSStatus in
            let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
            let frames = Int(frameCount)
            guard abl.count >= 2,
                  let ptrL = abl[0].mData?.assumingMemoryBound(to: Float.self),
                  let ptrR = abl[1].mData?.assumingMemoryBound(to: Float.self) else {
                return noErr
            }

            guard let snap = stateBox.snapshot(), snap.isPlaying else {
                memset(ptrL, 0, frames * MemoryLayout<Float>.size)
                memset(ptrR, 0, frames * MemoryLayout<Float>.size)
                return noErr
            }

            _ = ringRef.readInto(dstL: ptrL, dstR: ptrR, frameCount: frames)

            if snap.bitPerfect {
                // Read-only monitor copy so live spectrum stays active without altering a single output bit.
                snap.kernel?.captureMonitorOnly(bufferList: audioBufferList)
            } else {
                if abs(snap.gain - 1.0) > 0.001 {
                    let g = snap.gain
                    for i in 0..<frames {
                        ptrL[i] *= g
                        ptrR[i] *= g
                    }
                }
                snap.kernel?.process(input: audioBufferList, output: audioBufferList)
            }
            return noErr
        }

        eng.attach(node)
        eng.connect(node, to: eng.mainMixerNode, format: format)
        eng.prepare()
        self.engine = eng
        self.sourceNode = node
        self.activeFormatSR = sr
    }

    private func updateRenderFlags() {
        var g: Float = isMuted ? 0.0 : Float(max(0, min(100, volume)) / 100.0)
        if !bitPerfectEnabled, replayGainMode != .off, let rg = currentTrack?.replayGain {
            g *= rg.linearGain(mode: replayGainMode)
        }
        renderBox.update(isPlaying: isPlaying, gain: g, bitPerfect: bitPerfectEnabled)
    }

    private func startDecoding(track: LocalAudioTrack, startFrame: Int64) {
        let gen = generationBox.bump()
        let genBox = self.generationBox
        let ringRef = self.ring
        let gapBox = self.gaplessBox
        gapBox.reset()
        currentTrackStartFrame = 0
        ringRef.reset(startFrame: startFrame)

        // Snapshot tracks for safe lock-free Gapless chaining on decodeQueue
        let snapshotTracks = tracks
        let initialIndex = activeTrackIndex
        let allowGapless = gaplessEnabled && !track.isCueTrack
        let repMode = repeatMode
        let shuf = shuffleEnabled
        let expectedSR = track.sampleRate
        let dsdLinearGain = dsdGainMode.linearGain
        let cueEndFrame: Int64? = track.cueEndSeconds.flatMap { sec in
            guard sec.isFinite, sec > 0, sec <= Double(CueSheetParser.maxMinutes * 60 + 60) else { return nil }
            return Int64(sec * max(8_000.0, track.sampleRate))
        }

        decodeQueue.async {
            if track.isDSD == true || DSDDecoder.supportedExtensions.contains(track.url.pathExtension.lowercased()),
               let dsdInfo = DSDDecoder.parseInfo(from: track.url) {
                DSDDecoder.decodeStream(
                    url: track.url,
                    info: dsdInfo,
                    startPCMFrame: startFrame,
                    gainLinear: dsdLinearGain,
                    lpfCutoffHz: 30_000,
                    shouldContinue: { genBox.current() == gen },
                    emit: { ptrL, ptrR, frameCount in
                        var written = 0
                        while written < frameCount && genBox.current() == gen {
                            let w = ringRef.write(srcL: ptrL.advanced(by: written), srcR: ptrR.advanced(by: written), frameCount: frameCount - written)
                            written += w
                            if w == 0 { Thread.sleep(forTimeInterval: 0.010) }
                        }
                    }
                )
                ringRef.markEOF()
                return
            }

            var currentIndex = initialIndex
            var currentURL = track.url
            var currentStartFrame = startFrame
            var cumulativeEnqueuedFrames = startFrame
            var chainedCount = 0

            while chainedCount < 500 {
                guard genBox.current() == gen else { return }
                guard let file = try? AVAudioFile(forReading: currentURL) else {
                    ringRef.markEOF()
                    return
                }
                let fmt = file.processingFormat
                guard abs(fmt.sampleRate - expectedSR) <= 1.0 else {
                    ringRef.markEOF()
                    return
                }
                let chunkFrames: AVAudioFrameCount = 4096
                guard let buffer = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: chunkFrames) else {
                    ringRef.markEOF()
                    return
                }
                file.framePosition = max(0, min(currentStartFrame, file.length))

                var readCleanlyToEOF = false
                while true {
                    guard genBox.current() == gen else { return }
                    var readLimit = chunkFrames
                    if let endF = cueEndFrame, chainedCount == 0 {
                        let rem = endF - file.framePosition
                        if rem <= 0 {
                            readCleanlyToEOF = true
                            break
                        }
                        if rem < Int64(readLimit) {
                            readLimit = AVAudioFrameCount(rem)
                        }
                    }
                    if ringRef.availableToWrite() < Int(readLimit) {
                        Thread.sleep(forTimeInterval: 0.010)
                        continue
                    }
                    do {
                        try file.read(into: buffer, frameCount: readLimit)
                    } catch {
                        readCleanlyToEOF = true
                        break
                    }
                    let n = Int(buffer.frameLength)
                    if n == 0 {
                        readCleanlyToEOF = true
                        break
                    }
                    guard let chData = buffer.floatChannelData else {
                        ringRef.markEOF()
                        return
                    }
                    let ptrL = chData[0]
                    let ptrR = fmt.channelCount > 1 ? chData[1] : ptrL
                    var written = 0
                    while written < n {
                        guard genBox.current() == gen else { return }
                        let w = ringRef.write(srcL: ptrL.advanced(by: written), srcR: ptrR.advanced(by: written), frameCount: n - written)
                        written += w
                        cumulativeEnqueuedFrames += Int64(w)
                        if w == 0 {
                            Thread.sleep(forTimeInterval: 0.010)
                        }
                    }
                }

                // Chain seamlessly into the next same-sample-rate track for true 0 ms Gapless Playback
                if readCleanlyToEOF, allowGapless, !shuf, let idx = currentIndex {
                    let nextIdx: Int?
                    if repMode == .one {
                        nextIdx = idx
                    } else if idx + 1 < snapshotTracks.count {
                        nextIdx = idx + 1
                    } else if repMode == .all, !snapshotTracks.isEmpty {
                        nextIdx = 0
                    } else {
                        nextIdx = nil
                    }
                    if let ni = nextIdx,
                       snapshotTracks.indices.contains(ni),
                       !snapshotTracks[ni].isCueTrack,
                       abs(snapshotTracks[ni].sampleRate - expectedSR) <= 1.0,
                       FileManager.default.fileExists(atPath: snapshotTracks[ni].filePath) {
                        gapBox.enqueue(startPlayedFrames: cumulativeEnqueuedFrames, nextTrackIndex: ni)
                        currentIndex = ni
                        currentURL = snapshotTracks[ni].url
                        currentStartFrame = 0
                        chainedCount += 1
                        continue
                    }
                }
                ringRef.markEOF()
                return
            }
            ringRef.markEOF()
        }
    }

    private func startPositionTimer() {
        stopPositionTimer()
        let t = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.tickPosition()
            }
        }
        t.tolerance = 0.05
        positionTimer = t
    }

    private func stopPositionTimer() {
        positionTimer?.invalidate()
        positionTimer = nil
    }

    private func tickPosition() {
        guard isPlaying, let track = currentTrack else { return }
        let (frames, finished) = ring.currentPlayedFrames()

        // Seamlessly flip track metadata/artwork on the exact Gapless sample boundary
        if let handoff = gaplessBox.popReached(playedFrames: frames),
           tracks.indices.contains(handoff.nextTrackIndex) {
            currentTrackStartFrame = handoff.startPlayedFrames
            let nextTrack = tracks[handoff.nextTrackIndex]
            activeTrackIndex = handoff.nextTrackIndex
            currentTrack = nextTrack
            lastReportedPosition = 0
            loadArtworkAsync(for: nextTrack.url)
            updateRenderFlags()
            syncToPlaybackStateIfActive()
            onStateChanged?()
        }

        let activeTrack = currentTrack ?? track
        let cueOffsetFrames = Int64((activeTrack.cueStartSeconds ?? 0.0) * activeTrack.sampleRate)
        let trackFrames = max(0, frames - currentTrackStartFrame - cueOffsetFrames)
        let pos = min(
            activeTrack.duration > 0 ? activeTrack.duration : Double.greatestFiniteMagnitude,
            Double(trackFrames) / max(1, activeTrack.sampleRate)
        )
        if abs(pos - lastReportedPosition) >= 0.05 || finished {
            lastReportedPosition = pos
            if isActiveSource {
                playbackState.clock.currentTime = pos
            }
        }
        if finished {
            nextTrack()
        }
    }

    // MARK: - Metadata & Artwork Extraction

    nonisolated static func codecLabel(for url: URL, fileFormat: AVAudioFormat?) -> String {
        let ext = url.pathExtension.uppercased()
        if ext == "WAVE" { return "WAV" }
        if ext == "AIF" { return "AIFF" }
        if ext == "M4A", let desc = fileFormat?.streamDescription.pointee {
            if desc.mFormatID == kAudioFormatAppleLossless { return "ALAC" }
            if desc.mFormatID == kAudioFormatMPEG4AAC { return "AAC" }
        }
        return ext
    }

    nonisolated static func extractMetadata(from url: URL) async -> LocalAudioTrack? {
        if DSDDecoder.supportedExtensions.contains(url.pathExtension.lowercased()),
           let dsdInfo = DSDDecoder.parseInfo(from: url) {
            let fileSizeBytes = ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? NSNumber)?.int64Value
            return LocalAudioTrack(
                filePath: url.path,
                title: url.deletingPathExtension().lastPathComponent,
                artist: "DSD Audio",
                album: "\(dsdInfo.badgeLabel) · \(dsdInfo.format.rawValue) → PCM",
                duration: dsdInfo.durationSeconds,
                sampleRate: dsdInfo.outputPCMSampleRate,
                bitDepth: 1,
                channels: dsdInfo.channels,
                codecLabel: dsdInfo.badgeLabel,
                fileSizeBytes: fileSizeBytes,
                replayGain: nil,
                isMQA: false,
                isDSD: true
            )
        }
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let fmt = file.fileFormat
        let procFmt = file.processingFormat
        let sr = procFmt.sampleRate
        let channels = Int(procFmt.channelCount)
        let duration = sr > 0 ? Double(file.length) / sr : 0
        var bitDepth = 0
        if let bd = fmt.settings[AVLinearPCMBitDepthKey] as? Int {
            bitDepth = bd
        } else {
            // Query native AudioFile bit depth for FLAC/ALAC
            var afID: AudioFileID?
            if AudioFileOpenURL(url as CFURL, .readPermission, 0, &afID) == noErr, let af = afID {
                var bd: UInt32 = 0
                var sz = UInt32(MemoryLayout<UInt32>.size)
                if AudioFileGetProperty(af, kAudioFilePropertySourceBitDepth, &sz, &bd) == noErr {
                    bitDepth = Int(bd)
                }
                AudioFileClose(af)
            }
        }
        let codec = codecLabel(for: url, fileFormat: fmt)

        var title = url.deletingPathExtension().lastPathComponent
        var artist = "Unknown Artist"
        var album = ""

        let asset = AVURLAsset(url: url)
        if let items = try? await asset.load(.commonMetadata) {
            for item in items {
                guard let key = item.commonKey else { continue }
                if let str = try? await item.load(.stringValue)?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !str.isEmpty {
                    switch key {
                    case .commonKeyTitle: title = str
                    case .commonKeyArtist: artist = str
                    case .commonKeyAlbumName: album = str
                    default: break
                    }
                }
            }
        }

        let fileSizeBytes = ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? NSNumber)?.int64Value
        let replayGain = ReplayGainTags.read(from: url)
        let isMQA = ReplayGainTags.detectMQAMarker(from: url)

        return LocalAudioTrack(
            filePath: url.path,
            title: title,
            artist: artist,
            album: album,
            duration: duration,
            sampleRate: sr,
            bitDepth: bitDepth,
            channels: channels,
            codecLabel: codec,
            fileSizeBytes: fileSizeBytes,
            replayGain: replayGain,
            isMQA: isMQA ? true : nil,
            isDSD: nil
        )
    }

    private func loadArtworkAsync(for url: URL) {
        currentArtwork = nil
        let customPath = currentTrack?.url == url ? currentTrack?.customArtworkPath : nil
        Task { [weak self] in
            var foundImage: NSImage? = nil
            if let customPath, FileManager.default.fileExists(atPath: customPath) {
                foundImage = await Task.detached(priority: .utility) { () -> NSImage? in
                    guard let cg = LocalArtworkFallback.loadBoundedCGImage(at: URL(fileURLWithPath: customPath), maxPixelDimension: 1024) else {
                        return nil
                    }
                    return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
                }.value
            }
            if foundImage == nil {
                let asset = AVURLAsset(url: url)
                if let items = try? await asset.load(.commonMetadata) {
                    for item in items where item.commonKey == .commonKeyArtwork {
                        if let data = try? await item.load(.dataValue), let img = NSImage(data: data) {
                            foundImage = img
                            break
                        }
                    }
                }
            }
            if foundImage == nil {
                foundImage = await Task.detached(priority: .utility) {
                    LocalArtworkFallback.loadFolderArtwork(for: url)
                }.value
            }
            guard let self, self.currentTrack?.url == url else { return }
            self.currentArtwork = foundImage
            if self.isActiveSource {
                self.playbackState.artworkImage = foundImage
            }
        }
    }

    // MARK: - Persistence

    private func loadLibrary() {
        guard let url = storageURL,
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([LocalAudioTrack].self, from: data) else { return }
        self.tracks = decoded.compactMap { track in
            guard FileManager.default.fileExists(atPath: track.filePath) else { return nil }
            var copy = track
            if copy.fileSizeBytes == nil {
                copy.fileSizeBytes = ((try? FileManager.default.attributesOfItem(atPath: copy.filePath)[.size]) as? NSNumber)?.int64Value
            }
            return copy
        }
    }

    private func saveLibrary() {
        guard let url = storageURL else { return }
        let snap = tracks
        Task.detached(priority: .utility) {
            if let data = try? JSONEncoder().encode(snap) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }
}
