import Foundation
import Combine

struct TrackMemoryEntry: Codable, Identifiable, Equatable {
    var key: String
    var title: String
    var artist: String
    var volumeOverride: Double?
    var playbackRate: Double?
    var introSkipSeconds: Double = 0
    var outroSkipSeconds: Double = 0
    var peqProfileID: UUID?
    var updatedAt: Date = Date()

    var id: String { key }

    var hasAnySetting: Bool {
        volumeOverride != nil
            || playbackRate != nil
            || introSkipSeconds > 0.25
            || outroSkipSeconds > 0.25
            || peqProfileID != nil
    }

    var summaryBadges: [String] {
        var badges: [String] = []
        if let v = volumeOverride { badges.append("Vol \(Int(round(v)))%") }
        if let r = playbackRate { badges.append(String(format: "%.2gx", r)) }
        if introSkipSeconds > 0.25 { badges.append("Skip +\(Int(round(introSkipSeconds)))s") }
        if outroSkipSeconds > 0.25 { badges.append("End -\(Int(round(outroSkipSeconds)))s") }
        if peqProfileID != nil { badges.append("Custom EQ") }
        return badges
    }
}

/// Persists per-track auto-memory (volume, playback speed, intro/outro skip, EQ profile)
/// in `~/Library/Application Support/Auralis/trackMemory.json` and applies it automatically
/// whenever that track plays across YouTube Music, Spotify, or Apple Music.
@MainActor
final class TrackMemoryService: ObservableObject {
    @Published private(set) var entries: [String: TrackMemoryEntry] = [:]

    private let fileURL: URL?
    private weak var playbackState: PlaybackState?
    private weak var router: PlaybackRouter?
    private weak var settings: AppSettings?
    private weak var peqStore: PEQStore?
    private var onHUDNotice: ((_ icon: String, _ title: String, _ subtitle: String) -> Void)?

    private var lastAppliedTrackKey: String = ""
    private var introSkippedForKey: String = ""
    private var outroSkippedForKey: String = ""
    private var savedDefaultRate: Double?
    private var savedDefaultPEQID: UUID?
    private var saveTask: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()

    init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            let dir = appSupport?.appendingPathComponent("Auralis", isDirectory: true)
            if let dir {
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            }
            self.fileURL = dir?.appendingPathComponent("trackMemory.json")
        }
        load()
    }

    nonisolated static func trackKey(title: String, artist: String) -> String {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let a = artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return "\(t)|\(a)"
    }

    func attach(
        playbackState: PlaybackState,
        router: PlaybackRouter,
        settings: AppSettings,
        peqStore: PEQStore,
        onHUDNotice: @escaping (_ icon: String, _ title: String, _ subtitle: String) -> Void
    ) {
        self.playbackState = playbackState
        self.router = router
        self.settings = settings
        self.peqStore = peqStore
        self.onHUDNotice = onHUDNotice

        Publishers.CombineLatest3(playbackState.$hasTrack, playbackState.$title, playbackState.$artist)
            .removeDuplicates { $0.0 == $1.0 && $0.1 == $1.1 && $0.2 == $1.2 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] hasTrack, title, artist in
                guard let self, hasTrack, !title.isEmpty else { return }
                self.handleTrackChanged(title: title, artist: artist)
            }
            .store(in: &cancellables)

        playbackState.clock.$currentTime
            .receive(on: DispatchQueue.main)
            .sink { [weak self] currentTime in
                self?.evaluateAutoSkip(at: currentTime)
            }
            .store(in: &cancellables)
    }

    func entry(forTitle title: String, artist: String) -> TrackMemoryEntry? {
        let key = Self.trackKey(title: title, artist: artist)
        return entries[key]
    }

    func currentEntry() -> TrackMemoryEntry? {
        guard let ps = playbackState, ps.hasTrack, !ps.title.isEmpty else { return nil }
        return entry(forTitle: ps.title, artist: ps.artist)
    }

    func upsert(_ entry: TrackMemoryEntry) {
        var copy = entry
        copy.key = Self.trackKey(title: entry.title, artist: entry.artist)
        copy.updatedAt = Date()
        if copy.hasAnySetting {
            entries[copy.key] = copy
        } else {
            entries.removeValue(forKey: copy.key)
        }
        scheduleSave()
    }

    func setIntroSkip(_ seconds: Double, title: String, artist: String) {
        let clamped = max(0, min(120, seconds))
        var e = entry(forTitle: title, artist: artist) ?? TrackMemoryEntry(key: Self.trackKey(title: title, artist: artist), title: title, artist: artist)
        e.introSkipSeconds = clamped
        upsert(e)
    }

    func setOutroSkip(_ seconds: Double, title: String, artist: String) {
        let clamped = max(0, min(120, seconds))
        var e = entry(forTitle: title, artist: artist) ?? TrackMemoryEntry(key: Self.trackKey(title: title, artist: artist), title: title, artist: artist)
        e.outroSkipSeconds = clamped
        upsert(e)
    }

    func saveCurrentVolumeAndSpeed(title: String, artist: String, volume: Double?, rate: Double?, peqProfileID: UUID?) {
        var e = entry(forTitle: title, artist: artist) ?? TrackMemoryEntry(key: Self.trackKey(title: title, artist: artist), title: title, artist: artist)
        if let v = volume { e.volumeOverride = max(0, min(100, v)) }
        if let r = rate { e.playbackRate = max(0.5, min(2.0, r)) }
        if let pid = peqProfileID { e.peqProfileID = pid }
        upsert(e)
    }

    func remove(forTitle title: String, artist: String) {
        let key = Self.trackKey(title: title, artist: artist)
        entries.removeValue(forKey: key)
        scheduleSave()
    }

    var allEntriesSorted: [TrackMemoryEntry] {
        entries.values.sorted { $0.updatedAt > $1.updatedAt }
    }

    func replaceAllEntries(_ list: [TrackMemoryEntry]) {
        var next: [String: TrackMemoryEntry] = [:]
        for item in list where item.hasAnySetting {
            let key = Self.trackKey(title: item.title, artist: item.artist)
            var copy = item
            copy.key = key
            next[key] = copy
        }
        entries = next
        scheduleSave()
    }

    private func handleTrackChanged(title: String, artist: String) {
        let key = Self.trackKey(title: title, artist: artist)
        guard key != lastAppliedTrackKey else { return }
        lastAppliedTrackKey = key
        introSkippedForKey = ""
        outroSkippedForKey = ""

        if let mem = entries[key] {
            var appliedParts: [String] = []
            if let vol = mem.volumeOverride {
                router?.setVolume(vol)
                appliedParts.append("Vol \(Int(round(vol)))%")
            }
            if let rate = mem.playbackRate, let settings {
                if savedDefaultRate == nil { savedDefaultRate = settings.playbackRate }
                settings.playbackRate = rate
                appliedParts.append(String(format: "%.2gx", rate))
            }
            if let pid = mem.peqProfileID, let peqStore,
               let match = peqStore.allProfiles.first(where: { $0.id == pid }) {
                if savedDefaultPEQID == nil { savedDefaultPEQID = peqStore.activeProfile.id }
                peqStore.selectProfile(match)
                peqStore.isEnabled = true
                appliedParts.append(match.name)
            }
            if !appliedParts.isEmpty {
                onHUDNotice?("memorychip", "Track Memory Applied", appliedParts.joined(separator: " • "))
            }
        } else {
            // Restore defaults saved before a memory-overridden track
            if let prevRate = savedDefaultRate, let settings {
                settings.playbackRate = prevRate
                savedDefaultRate = nil
            }
            if let prevPEQ = savedDefaultPEQID, let peqStore,
               let match = peqStore.allProfiles.first(where: { $0.id == prevPEQ }) {
                peqStore.selectProfile(match)
                savedDefaultPEQID = nil
            }
        }
    }

    private func evaluateAutoSkip(at currentTime: Double) {
        guard !entries.isEmpty,
              let ps = playbackState,
              ps.hasTrack,
              ps.isPlaying,
              !lastAppliedTrackKey.isEmpty,
              let mem = entries[lastAppliedTrackKey] else { return }
        let key = lastAppliedTrackKey

        if mem.introSkipSeconds > 0.5,
           introSkippedForKey != key,
           currentTime < mem.introSkipSeconds - 0.8 {
            introSkippedForKey = key
            router?.seek(to: mem.introSkipSeconds)
            onHUDNotice?("forward.end.fill", "Skipped Intro", "Jumped to \(TrackBookmarkService.formatTimestamp(mem.introSkipSeconds))")
            return
        }

        let dur = ps.duration
        if mem.outroSkipSeconds > 0.5,
           outroSkippedForKey != key,
           dur > mem.outroSkipSeconds + 8.0,
           currentTime >= dur - mem.outroSkipSeconds {
            outroSkippedForKey = key
            router?.nextTrack()
            onHUDNotice?("forward.fill", "Skipped Outro", "Next track (\(Int(round(mem.outroSkipSeconds)))s trimmed)")
        }
    }

    private func load() {
        guard let url = fileURL,
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([TrackMemoryEntry].self, from: data) else { return }
        entries = Dictionary(uniqueKeysWithValues: decoded.map { ($0.key, $0) })
    }

    private func scheduleSave() {
        saveTask?.cancel()
        guard let url = fileURL else { return }
        let snapshot = Array(entries.values)
        saveTask = Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            let enc = JSONEncoder()
            enc.outputFormatting = [.sortedKeys]
            if let data = try? enc.encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }
}
