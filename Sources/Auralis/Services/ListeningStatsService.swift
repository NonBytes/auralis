import Foundation
import Combine

struct ListeningPlayEvent: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var videoId: String
    var title: String
    var artist: String
    var album: String
    var artworkURL: String
    var durationSeconds: Double
    var listenedSeconds: Double
    var playedAt: Date
    var source: String? = nil
}

enum StatsPeriod: String, CaseIterable, Identifiable {
    case today = "Today"
    case week = "7 Days"
    case month = "30 Days"
    case allTime = "All Time"

    var id: String { rawValue }

    var startDate: Date? {
        let cal = Calendar.current
        switch self {
        case .today: return cal.startOfDay(for: Date())
        case .week: return cal.date(byAdding: .day, value: -7, to: Date())
        case .month: return cal.date(byAdding: .day, value: -30, to: Date())
        case .allTime: return nil
        }
    }
}

struct RankedTrackStat: Identifiable {
    let id: String
    let videoId: String
    let title: String
    let artist: String
    let artworkURL: String
    let playCount: Int
    let totalSeconds: Double
}

struct RankedArtistStat: Identifiable {
    let id: String
    let artist: String
    let playCount: Int
    let totalSeconds: Double
}

struct ActivityBucket: Identifiable, Equatable {
    let id: Int
    let shortLabel: String
    let detailLabel: String
    let minutes: Double
    let plays: Int
}

struct HourlyRhythmBucket: Identifiable, Equatable {
    let id: Int
    let hour: Int
    let minutes: Double
    let plays: Int

    var shortLabel: String {
        String(format: "%02d", hour)
    }

    var detailLabel: String {
        String(format: "%02d:00–%02d:59", hour, hour)
    }
}

struct ArtistShareSlice: Identifiable, Equatable {
    let id: String
    let artist: String
    let minutes: Double
    let plays: Int
    let share: Double
    let isOthers: Bool
}

struct TimeOfDaySummary: Equatable {
    let label: String
    let icon: String
    let minutes: Double
    let plays: Int
    let share: Double
}

struct StatsDashboardSnapshot {
    let playCount: Int
    let totalSeconds: Double
    let uniqueArtists: Int
    let streakDays: Int
    let activity: [ActivityBucket]
    let hourly: [HourlyRhythmBucket]
    let timeOfDay: [TimeOfDaySummary]
    let artistSlices: [ArtistShareSlice]
    let topTracks: [RankedTrackStat]
    let topArtists: [RankedArtistStat]
    let recent: [ListeningPlayEvent]
}

/// 100% private local listening history & personal "Wrapped" analytics stored in Application Support.
@MainActor
final class ListeningStatsService: ObservableObject {
    @Published private(set) var events: [ListeningPlayEvent] = []

    private let router: PlaybackRouter
    private var cancellables = Set<AnyCancellable>()
    private var saveTask: Task<Void, Never>?
    private var pendingSave = false
    private let maxStoredEvents = 5000
    private var eventsRevision: Int = 0
    private var snapshotCache: [StatsPeriod: (revision: Int, day: Date, snapshot: StatsDashboardSnapshot)] = [:]

    // Live track session accumulator
    private var activeTrackKey: String = ""
    var onQualifiedPlay: ((ListeningPlayEvent) -> Void)?

    private var activeTrackVideoId: String = ""
    private var activeTrackTitle: String = ""
    private var activeTrackArtist: String = ""
    private var activeTrackAlbum: String = ""
    private var activeTrackArtwork: String = ""
    private var activeTrackDuration: Double = 0
    private var activeTrackSource: String = ""
    private var accumulatedSeconds: Double = 0
    private var recordedCurrentSession: Bool = false
    private var lastTickDate: Date? = nil
    private var tickTimer: Timer?

    private static var storageURL: URL? {
        guard let appSup = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dir = appSup.appendingPathComponent("Auralis", isDirectory: true)
        let targetFile = dir.appendingPathComponent("listening-history-v1.json")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // Seamlessly migrate legacy Listening History on first launch after Auralis rename
        if !FileManager.default.fileExists(atPath: targetFile.path) {
            let legacyFile = appSup
                .appendingPathComponent("YouTubeMusicDesktop", isDirectory: true)
                .appendingPathComponent("listening-history-v1.json")
            if FileManager.default.fileExists(atPath: legacyFile.path) {
                try? FileManager.default.copyItem(at: legacyFile, to: targetFile)
            }
        }
        return targetFile
    }

    init(router: PlaybackRouter) {
        self.router = router
        loadFromDiskAsync()
        observePlayback()
    }

    // MARK: - Aggregations & Single-Pass Cached Dashboard Snapshot

    func dashboardSnapshot(for period: StatsPeriod, source: MusicSource? = nil) -> StatsDashboardSnapshot {
        let today = Calendar.current.startOfDay(for: Date())
        if source == nil,
           let cached = snapshotCache[period],
           cached.revision == eventsRevision,
           cached.day == today {
            return cached.snapshot
        }

        let cal = Calendar.current
        let now = Date()
        let filtered = filteredEvents(for: period, source: source)

        var totalSecs: Double = 0
        var uniqueArtistsSet = Set<String>()
        var hourlyMins = [Double](repeating: 0, count: 24)
        var hourlyPlays = [Int](repeating: 0, count: 24)
        var trackBucket: [String: (videoId: String, title: String, artist: String, artwork: String, count: Int, secs: Double)] = [:]
        var artistBucket: [String: (name: String, count: Int, secs: Double)] = [:]
        trackBucket.reserveCapacity(min(filtered.count, 128))
        artistBucket.reserveCapacity(min(filtered.count, 64))

        for ev in filtered {
            totalSecs += ev.listenedSeconds

            let h = cal.component(.hour, from: ev.playedAt)
            if h >= 0 && h < 24 {
                hourlyMins[h] += ev.listenedSeconds / 60.0
                hourlyPlays[h] += 1
            }

            let artistLower = ev.artist.lowercased()
            if !artistLower.isEmpty {
                uniqueArtistsSet.insert(artistLower)
            }

            let tKey = "\(ev.title.lowercased())|\(artistLower)"
            if var cur = trackBucket[tKey] {
                cur.count += 1
                cur.secs += ev.listenedSeconds
                if cur.videoId.isEmpty && !ev.videoId.isEmpty { cur.videoId = ev.videoId }
                if cur.artwork.isEmpty && !ev.artworkURL.isEmpty { cur.artwork = ev.artworkURL }
                trackBucket[tKey] = cur
            } else {
                trackBucket[tKey] = (ev.videoId, ev.title, ev.artist, ev.artworkURL, 1, ev.listenedSeconds)
            }

            let primaryArtist = ev.artist.components(separatedBy: ",").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ev.artist
            if !primaryArtist.isEmpty && primaryArtist != "Not Playing" {
                let aKey = primaryArtist.lowercased()
                if var cur = artistBucket[aKey] {
                    cur.count += 1
                    cur.secs += ev.listenedSeconds
                    artistBucket[aKey] = cur
                } else {
                    artistBucket[aKey] = (primaryArtist, 1, ev.listenedSeconds)
                }
            }
        }

        let topTracks = trackBucket.map { key, v in
            RankedTrackStat(id: key, videoId: v.videoId, title: v.title, artist: v.artist, artworkURL: v.artwork, playCount: v.count, totalSeconds: v.secs)
        }
        .sorted { $0.playCount != $1.playCount ? $0.playCount > $1.playCount : $0.totalSeconds > $1.totalSeconds }
        .prefix(10)
        .map { $0 }

        let allArtists = artistBucket.map { key, v in
            RankedArtistStat(id: key, artist: v.name, playCount: v.count, totalSeconds: v.secs)
        }
        let topArtists = allArtists
            .sorted { $0.playCount != $1.playCount ? $0.playCount > $1.playCount : $0.totalSeconds > $1.totalSeconds }
            .prefix(10)
            .map { $0 }

        let artistSlices = buildArtistSlices(from: allArtists, topCount: 5)
        let hourly = (0..<24).map { h in
            HourlyRhythmBucket(id: h, hour: h, minutes: hourlyMins[h], plays: hourlyPlays[h])
        }
        let timeOfDay = timeOfDayBreakdown(from: hourly)
        let activity = buildActivitySeries(from: filtered, period: period, now: now)

        let recentPool = source.map { src in events.filter { $0.source == src.rawValue } } ?? events
        let snap = StatsDashboardSnapshot(
            playCount: filtered.count,
            totalSeconds: totalSecs,
            uniqueArtists: uniqueArtistsSet.count,
            streakDays: currentStreakDays(),
            activity: activity,
            hourly: hourly,
            timeOfDay: timeOfDay,
            artistSlices: artistSlices,
            topTracks: topTracks,
            topArtists: topArtists,
            recent: Array(recentPool.prefix(25))
        )
        if source == nil {
            snapshotCache[period] = (revision: eventsRevision, day: today, snapshot: snap)
        }
        return snap
    }

    func filteredEvents(for period: StatsPeriod, source: MusicSource? = nil) -> [ListeningPlayEvent] {
        let start = period.startDate
        return events.filter { ev in
            if let start, ev.playedAt < start { return false }
            if let source, ev.source != source.rawValue { return false }
            return true
        }
    }

    func totalListeningSeconds(for period: StatsPeriod) -> Double {
        filteredEvents(for: period).reduce(0) { $0 + $1.listenedSeconds }
    }

    func uniqueArtistCount(for period: StatsPeriod) -> Int {
        Set(filteredEvents(for: period).map { $0.artist.lowercased() }.filter { !$0.isEmpty }).count
    }

    func currentStreakDays() -> Int {
        guard !events.isEmpty else { return 0 }
        let cal = Calendar.current
        let activeDays = Set(events.map { cal.startOfDay(for: $0.playedAt) })
        var day = cal.startOfDay(for: Date())
        if !activeDays.contains(day) {
            guard let yesterday = cal.date(byAdding: .day, value: -1, to: day),
                  activeDays.contains(yesterday) else { return 0 }
            day = yesterday
        }
        var streak = 0
        while activeDays.contains(day) {
            streak += 1
            guard let prev = cal.date(byAdding: .day, value: -1, to: day) else { break }
            day = prev
        }
        return streak
    }

    func topTracks(for period: StatsPeriod, limit: Int = 10) -> [RankedTrackStat] {
        var bucket: [String: (videoId: String, title: String, artist: String, artwork: String, count: Int, secs: Double)] = [:]
        for ev in filteredEvents(for: period) {
            let key = "\(ev.title.lowercased())|\(ev.artist.lowercased())"
            if var cur = bucket[key] {
                cur.count += 1
                cur.secs += ev.listenedSeconds
                if cur.videoId.isEmpty && !ev.videoId.isEmpty { cur.videoId = ev.videoId }
                if cur.artwork.isEmpty && !ev.artworkURL.isEmpty { cur.artwork = ev.artworkURL }
                bucket[key] = cur
            } else {
                bucket[key] = (ev.videoId, ev.title, ev.artist, ev.artworkURL, 1, ev.listenedSeconds)
            }
        }
        return bucket.map { key, v in
            RankedTrackStat(id: key, videoId: v.videoId, title: v.title, artist: v.artist, artworkURL: v.artwork, playCount: v.count, totalSeconds: v.secs)
        }
        .sorted { $0.playCount != $1.playCount ? $0.playCount > $1.playCount : $0.totalSeconds > $1.totalSeconds }
        .prefix(limit)
        .map { $0 }
    }

    func topArtists(for period: StatsPeriod, limit: Int = 10) -> [RankedArtistStat] {
        var bucket: [String: (name: String, count: Int, secs: Double)] = [:]
        for ev in filteredEvents(for: period) {
            let primaryArtist = ev.artist.components(separatedBy: ",").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ev.artist
            guard !primaryArtist.isEmpty, primaryArtist != "Not Playing" else { continue }
            let key = primaryArtist.lowercased()
            if var cur = bucket[key] {
                cur.count += 1
                cur.secs += ev.listenedSeconds
                bucket[key] = cur
            } else {
                bucket[key] = (primaryArtist, 1, ev.listenedSeconds)
            }
        }
        return bucket.map { key, v in
            RankedArtistStat(id: key, artist: v.name, playCount: v.count, totalSeconds: v.secs)
        }
        .sorted { $0.playCount != $1.playCount ? $0.playCount > $1.playCount : $0.totalSeconds > $1.totalSeconds }
        .prefix(limit)
        .map { $0 }
    }

    func recentEvents(limit: Int = 40) -> [ListeningPlayEvent] {
        Array(events.prefix(limit))
    }

    // MARK: - Chart Analytics

    private static let dayShortFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEE"
        return f
    }()

    private static let monthDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d"
        return f
    }()

    private static let monthShortFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM"
        return f
    }()

    private static let fullDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEE, MMM d"
        return f
    }()

    func activitySeries(for period: StatsPeriod) -> [ActivityBucket] {
        buildActivitySeries(from: filteredEvents(for: period), period: period, now: Date())
    }

    private func buildActivitySeries(
        from filtered: [ListeningPlayEvent],
        period: StatsPeriod,
        now: Date
    ) -> [ActivityBucket] {
        let cal = Calendar.current

        switch period {
        case .today:
            var mins = [Double](repeating: 0, count: 24)
            var plays = [Int](repeating: 0, count: 24)
            for ev in filtered {
                let h = cal.component(.hour, from: ev.playedAt)
                if h >= 0 && h < 24 {
                    mins[h] += ev.listenedSeconds / 60.0
                    plays[h] += 1
                }
            }
            return (0..<24).map { h in
                ActivityBucket(
                    id: h,
                    shortLabel: String(format: "%02d", h),
                    detailLabel: String(format: "Today %02d:00–%02d:59", h, h),
                    minutes: mins[h],
                    plays: plays[h]
                )
            }

        case .week:
            return dailyActivityBuckets(events: filtered, days: 7, now: now, shortFormat: Self.dayShortFormatter)

        case .month:
            return dailyActivityBuckets(events: filtered, days: 30, now: now, shortFormat: Self.monthDayFormatter)

        case .allTime:
            guard let earliest = filtered.map(\.playedAt).min() else {
                return dailyActivityBuckets(events: [], days: 7, now: now, shortFormat: Self.dayShortFormatter)
            }
            let startDay = cal.startOfDay(for: earliest)
            let today = cal.startOfDay(for: now)
            let spanDays = max(1, (cal.dateComponents([.day], from: startDay, to: today).day ?? 0) + 1)

            if spanDays <= 14 {
                return dailyActivityBuckets(
                    events: filtered,
                    days: max(7, spanDays),
                    now: now,
                    shortFormat: spanDays <= 7 ? Self.dayShortFormatter : Self.monthDayFormatter
                )
            } else if spanDays <= 120 {
                // O(N) weekly bucketing via direct week-start dictionary lookup
                let weekCount = min(18, max(4, Int(ceil(Double(spanDays) / 7.0))))
                guard let thisWeekStart = cal.dateInterval(of: .weekOfYear, for: now)?.start else {
                    return dailyActivityBuckets(events: filtered, days: 30, now: now, shortFormat: Self.monthDayFormatter)
                }
                var minsByWeek: [Date: Double] = [:]
                var playsByWeek: [Date: Int] = [:]
                for ev in filtered {
                    if let ws = cal.dateInterval(of: .weekOfYear, for: ev.playedAt)?.start {
                        minsByWeek[ws, default: 0] += ev.listenedSeconds / 60.0
                        playsByWeek[ws, default: 0] += 1
                    }
                }
                var buckets: [ActivityBucket] = []
                buckets.reserveCapacity(weekCount)
                for offset in stride(from: weekCount - 1, through: 0, by: -1) {
                    guard let wStart = cal.date(byAdding: .weekOfYear, value: -offset, to: thisWeekStart) else { continue }
                    let label = Self.monthDayFormatter.string(from: wStart)
                    buckets.append(ActivityBucket(
                        id: buckets.count,
                        shortLabel: label,
                        detailLabel: "Week of \(label)",
                        minutes: minsByWeek[wStart] ?? 0,
                        plays: playsByWeek[wStart] ?? 0
                    ))
                }
                return buckets
            } else {
                // O(N) monthly bucketing via direct year*12+month key lookup
                let monthCount = 12
                let comps = cal.dateComponents([.year, .month], from: now)
                guard let thisMonthStart = cal.date(from: comps) else { return [] }
                var minsByMonth: [Int: Double] = [:]
                var playsByMonth: [Int: Int] = [:]
                for ev in filtered {
                    let c = cal.dateComponents([.year, .month], from: ev.playedAt)
                    if let y = c.year, let m = c.month {
                        let key = y * 12 + m
                        minsByMonth[key, default: 0] += ev.listenedSeconds / 60.0
                        playsByMonth[key, default: 0] += 1
                    }
                }
                var buckets: [ActivityBucket] = []
                buckets.reserveCapacity(monthCount)
                for offset in stride(from: monthCount - 1, through: 0, by: -1) {
                    guard let mStart = cal.date(byAdding: .month, value: -offset, to: thisMonthStart) else { continue }
                    let c = cal.dateComponents([.year, .month], from: mStart)
                    let key = (c.year ?? 0) * 12 + (c.month ?? 0)
                    let label = Self.monthShortFormatter.string(from: mStart)
                    buckets.append(ActivityBucket(
                        id: buckets.count,
                        shortLabel: label,
                        detailLabel: label,
                        minutes: minsByMonth[key] ?? 0,
                        plays: playsByMonth[key] ?? 0
                    ))
                }
                return buckets
            }
        }
    }

    private func dailyActivityBuckets(
        events filtered: [ListeningPlayEvent],
        days: Int,
        now: Date,
        shortFormat: DateFormatter
    ) -> [ActivityBucket] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        var minsByDay: [Date: Double] = [:]
        var playsByDay: [Date: Int] = [:]
        for ev in filtered {
            let d = cal.startOfDay(for: ev.playedAt)
            minsByDay[d, default: 0] += ev.listenedSeconds / 60.0
            playsByDay[d, default: 0] += 1
        }
        var result: [ActivityBucket] = []
        result.reserveCapacity(days)
        for offset in stride(from: days - 1, through: 0, by: -1) {
            guard let day = cal.date(byAdding: .day, value: -offset, to: today) else { continue }
            result.append(ActivityBucket(
                id: result.count,
                shortLabel: shortFormat.string(from: day),
                detailLabel: Self.fullDayFormatter.string(from: day),
                minutes: minsByDay[day] ?? 0,
                plays: playsByDay[day] ?? 0
            ))
        }
        return result
    }

    func hourlyRhythm(for period: StatsPeriod) -> [HourlyRhythmBucket] {
        let cal = Calendar.current
        var mins = [Double](repeating: 0, count: 24)
        var plays = [Int](repeating: 0, count: 24)
        for ev in filteredEvents(for: period) {
            let h = cal.component(.hour, from: ev.playedAt)
            if h >= 0 && h < 24 {
                mins[h] += ev.listenedSeconds / 60.0
                plays[h] += 1
            }
        }
        return (0..<24).map { h in
            HourlyRhythmBucket(id: h, hour: h, minutes: mins[h], plays: plays[h])
        }
    }

    func timeOfDayBreakdown(from hourly: [HourlyRhythmBucket]) -> [TimeOfDaySummary] {
        let defs: [(String, String, Range<Int>)] = [
            ("Morning", "sunrise.fill", 6..<12),
            ("Afternoon", "sun.max.fill", 12..<18),
            ("Evening", "sunset.fill", 18..<24),
            ("Night", "moon.stars.fill", 0..<6)
        ]
        let totalMins = hourly.reduce(0.0) { $0 + $1.minutes }
        return defs.map { name, icon, range in
            let slice = hourly.filter { range.contains($0.hour) }
            let m = slice.reduce(0.0) { $0 + $1.minutes }
            let p = slice.reduce(0) { $0 + $1.plays }
            return TimeOfDaySummary(
                label: name,
                icon: icon,
                minutes: m,
                plays: p,
                share: totalMins > 0 ? m / totalMins : 0
            )
        }
    }

    func artistShare(for period: StatsPeriod, topCount: Int = 5) -> [ArtistShareSlice] {
        buildArtistSlices(from: topArtists(for: period, limit: 200), topCount: topCount)
    }

    private func buildArtistSlices(from all: [RankedArtistStat], topCount: Int = 5) -> [ArtistShareSlice] {
        guard !all.isEmpty else { return [] }
        let sorted = all.sorted {
            $0.totalSeconds != $1.totalSeconds ? $0.totalSeconds > $1.totalSeconds : $0.playCount > $1.playCount
        }
        let totalSecs = sorted.reduce(0.0) { $0 + max($1.totalSeconds, 1.0) }
        guard totalSecs > 0 else { return [] }

        var slices: [ArtistShareSlice] = []
        let primary = sorted.prefix(topCount)
        for item in primary {
            let weight = max(item.totalSeconds, 1.0)
            slices.append(ArtistShareSlice(
                id: item.id,
                artist: item.artist,
                minutes: item.totalSeconds / 60.0,
                plays: item.playCount,
                share: weight / totalSecs,
                isOthers: false
            ))
        }
        if sorted.count > topCount {
            let rest = sorted.dropFirst(topCount)
            let restSecs = rest.reduce(0.0) { $0 + $1.totalSeconds }
            let restWeight = rest.reduce(0.0) { $0 + max($1.totalSeconds, 1.0) }
            let restPlays = rest.reduce(0) { $0 + $1.playCount }
            slices.append(ArtistShareSlice(
                id: "__others__",
                artist: "Others (\(rest.count))",
                minutes: restSecs / 60.0,
                plays: restPlays,
                share: restWeight / totalSecs,
                isOthers: true
            ))
        }
        return slices
    }

    func clearAllHistory() {
        events.removeAll()
        accumulatedSeconds = 0
        recordedCurrentSession = false
        lastTickDate = router.liveIsPlaying ? Date() : nil
        invalidateAnalyticsCache()
        saveToDiskNow()
    }

    func replaceAllEvents(_ newEvents: [ListeningPlayEvent]) {
        events = Array(newEvents.sorted(by: { $0.playedAt > $1.playedAt }).prefix(maxStoredEvents))
        invalidateAnalyticsCache()
        saveToDiskNow()
    }

    private func invalidateAnalyticsCache() {
        eventsRevision &+= 1
        snapshotCache.removeAll(keepingCapacity: true)
    }

    func flushPendingSaves() {
        commitActiveTrackIfQualified()
        saveTask?.cancel()
        saveTask = nil
        if pendingSave { saveToDiskNow() }
    }

    // MARK: - Playback Tracking

    private func observePlayback() {
        router.$liveTrack
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] track in
                self?.handleLiveTrack(track)
            }
            .store(in: &cancellables)

        router.$liveIsPlaying
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isPlaying in
                self?.handlePlayingStateChanged(isPlaying)
            }
            .store(in: &cancellables)
    }

    private func handleLiveTrack(_ track: LiveTrackMetadata) {
        guard track.isValid else { return }
        let key = "\(track.title)|\(track.artist)"

        if key == activeTrackKey {
            if !track.videoId.isEmpty { activeTrackVideoId = track.videoId }
            if !track.album.isEmpty { activeTrackAlbum = track.album }
            if !track.artworkURL.isEmpty { activeTrackArtwork = track.artworkURL }
            if track.duration > 0 { activeTrackDuration = track.duration }
            if router.liveIsPlaying && tickTimer == nil {
                lastTickDate = Date()
                startAccumulationTimer()
            }
            return
        }

        // Track changed: finalize previous session
        commitActiveTrackIfQualified()

        activeTrackKey = key
        activeTrackVideoId = track.videoId
        activeTrackTitle = track.title
        activeTrackArtist = track.artist
        activeTrackAlbum = track.album
        activeTrackArtwork = track.artworkURL
        activeTrackDuration = track.duration
        activeTrackSource = router.liveControllingSource.rawValue
        accumulatedSeconds = 0
        recordedCurrentSession = false
        if router.liveIsPlaying {
            lastTickDate = Date()
            startAccumulationTimer()
        } else {
            lastTickDate = nil
        }
    }

    private func handlePlayingStateChanged(_ isPlaying: Bool) {
        if isPlaying {
            lastTickDate = Date()
            startAccumulationTimer()
        } else {
            accumulateElapsed()
            lastTickDate = nil
            stopAccumulationTimer()
            commitActiveTrackIfQualified()
        }
    }

    private func startAccumulationTimer() {
        guard tickTimer == nil else { return }
        let t = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.onAccumulationTick()
            }
        }
        t.tolerance = 1.0
        tickTimer = t
    }

    private func stopAccumulationTimer() {
        tickTimer?.invalidate()
        tickTimer = nil
    }

    private func onAccumulationTick() {
        accumulateElapsed()
        let threshold = activeTrackDuration > 0 ? min(20.0, max(10.0, activeTrackDuration * 0.45)) : 20.0
        if !recordedCurrentSession && accumulatedSeconds >= threshold {
            recordOrUpdateActiveEvent()
        } else if recordedCurrentSession {
            updateLatestEventDuration(force: false)
        }
    }

    private func accumulateElapsed() {
        guard let last = lastTickDate else { return }
        let now = Date()
        let delta = now.timeIntervalSince(last)
        if delta > 0 && delta < 30 {
            accumulatedSeconds += delta
        }
        lastTickDate = now
    }

    private func commitActiveTrackIfQualified() {
        accumulateElapsed()
        guard !activeTrackKey.isEmpty, !activeTrackTitle.isEmpty else { return }
        let threshold = activeTrackDuration > 0 ? min(20.0, max(10.0, activeTrackDuration * 0.45)) : 20.0
        if !recordedCurrentSession && accumulatedSeconds >= threshold {
            recordOrUpdateActiveEvent()
        } else if recordedCurrentSession {
            updateLatestEventDuration(force: true)
        }
    }

    private func recordOrUpdateActiveEvent() {
        guard !activeTrackTitle.isEmpty else { return }
        recordedCurrentSession = true
        let ev = ListeningPlayEvent(
            videoId: activeTrackVideoId,
            title: activeTrackTitle,
            artist: activeTrackArtist,
            album: activeTrackAlbum,
            artworkURL: activeTrackArtwork,
            durationSeconds: activeTrackDuration,
            listenedSeconds: accumulatedSeconds,
            playedAt: Date(),
            source: activeTrackSource.isEmpty ? nil : activeTrackSource
        )
        events.insert(ev, at: 0)
        if events.count > maxStoredEvents {
            events.removeLast(events.count - maxStoredEvents)
        }
        invalidateAnalyticsCache()
        scheduleSave()
        onQualifiedPlay?(ev)
    }

    private func updateLatestEventDuration(force: Bool) {
        guard !events.isEmpty,
              events[0].title == activeTrackTitle,
              events[0].artist == activeTrackArtist else { return }
        let newSecs = max(events[0].listenedSeconds, accumulatedSeconds)
        // Throttle periodic @Published updates to ~15s increments; always commit exact seconds on pause/track change.
        guard force ? (newSecs > events[0].listenedSeconds + 0.5) : (newSecs - events[0].listenedSeconds >= 15.0) else {
            return
        }
        events[0].listenedSeconds = newSecs
        invalidateAnalyticsCache()
        scheduleSave()
    }

    // MARK: - Persistence

    private func loadFromDiskAsync() {
        guard let url = Self.storageURL else { return }
        Task {
            let loaded: [ListeningPlayEvent] = await Task.detached(priority: .utility) {
                guard let data = try? Data(contentsOf: url),
                      let decoded = try? JSONDecoder().decode([ListeningPlayEvent].self, from: data) else {
                    return []
                }
                return decoded
            }.value
            if !loaded.isEmpty {
                self.events = loaded
                self.invalidateAnalyticsCache()
            }
        }
    }

    private func scheduleSave() {
        pendingSave = true
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            self?.saveToDiskNow()
        }
    }

    private func saveToDiskNow() {
        pendingSave = false
        guard let url = Self.storageURL else { return }
        let snapshot = events
        Task.detached(priority: .utility) {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    // MARK: - Recently Played (Unique across all 3 apps) & Export

    func recentUniqueTracks(limit: Int = 12) -> [ListeningPlayEvent] {
        Self.recentUniqueTracks(from: events, limit: limit)
    }

    nonisolated static func recentUniqueTracks(from events: [ListeningPlayEvent], limit: Int = 12) -> [ListeningPlayEvent] {
        guard limit > 0 else { return [] }
        var seen = Set<String>()
        var result: [ListeningPlayEvent] = []
        result.reserveCapacity(limit)
        for ev in events {
            let key = "\(ev.title.lowercased())|\(ev.artist.lowercased())"
            if seen.insert(key).inserted {
                result.append(ev)
                if result.count >= limit { break }
            }
        }
        return result
    }

    func exportCSV() -> String {
        Self.exportCSV(events: events)
    }

    nonisolated static func exportCSV(events: [ListeningPlayEvent]) -> String {
        let iso = ISO8601DateFormatter()
        var lines: [String] = ["played_at,source,title,artist,album,video_id,duration_seconds,listened_seconds"]
        lines.reserveCapacity(events.count + 1)
        for ev in events {
            let row = [
                csvEscape(iso.string(from: ev.playedAt)),
                csvEscape(ev.source ?? "youtubeMusic"),
                csvEscape(ev.title),
                csvEscape(ev.artist),
                csvEscape(ev.album),
                csvEscape(ev.videoId),
                String(format: "%.1f", ev.durationSeconds),
                String(format: "%.1f", ev.listenedSeconds)
            ].joined(separator: ",")
            lines.append(row)
        }
        return lines.joined(separator: "\n")
    }

    func exportJSON() -> Data? {
        Self.exportJSON(events: events)
    }

    nonisolated static func exportJSON(events: [ListeningPlayEvent]) -> Data? {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        return try? enc.encode(events)
    }

    nonisolated private static func csvEscape(_ value: String) -> String {
        if value.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) {
            return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return value
    }

    static func formatDurationLong(_ seconds: Double) -> String {
        let totalMins = Int(round(seconds / 60.0))
        if totalMins < 60 { return "\(max(0, totalMins))m" }
        let hrs = totalMins / 60
        let mins = totalMins % 60
        return mins > 0 ? "\(hrs)h \(mins)m" : "\(hrs)h"
    }

    private var habitsCache: (revision: Int, leaders: [(artist: String, playCount: Int)], peak: String?)?

    func cachedListeningHabits() -> (leaders: [(artist: String, playCount: Int)], peak: String?) {
        if let c = habitsCache, c.revision == eventsRevision {
            return (c.leaders, c.peak)
        }
        let leaders = Self.monthlyTopArtists(from: events, limit: 3)
        let peak = Self.peakTimeOfDayLabel(from: events)
        habitsCache = (eventsRevision, leaders, peak)
        return (leaders, peak)
    }

    // MARK: - Listening Habits Insights (30-Day Leaders & Peak Period)

    nonisolated static func monthlyTopArtists(
        from events: [ListeningPlayEvent],
        referenceDate: Date = Date(),
        limit: Int = 3
    ) -> [(artist: String, playCount: Int)] {
        guard limit > 0 else { return [] }
        let cutoff = Calendar.current.date(byAdding: .day, value: -30, to: referenceDate) ?? .distantPast
        var counts: [String: Int] = [:]
        var displayNames: [String: String] = [:]
        for ev in events where ev.playedAt >= cutoff {
            let trimmed = ev.artist.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = trimmed.lowercased()
            counts[key, default: 0] += 1
            if displayNames[key] == nil { displayNames[key] = trimmed }
        }
        var items: [(artist: String, playCount: Int)] = []
        items.reserveCapacity(counts.count)
        for (key, value) in counts {
            items.append((artist: displayNames[key] ?? key, playCount: value))
        }
        items.sort { lhs, rhs in
            if lhs.playCount != rhs.playCount { return lhs.playCount > rhs.playCount }
            return lhs.artist < rhs.artist
        }
        return Array(items.prefix(limit))
    }

    nonisolated static func peakTimeOfDayLabel(from events: [ListeningPlayEvent]) -> String? {
        guard !events.isEmpty else { return nil }
        let cal = Calendar.current
        var buckets: [String: Double] = [:]
        for ev in events {
            let hour = cal.component(.hour, from: ev.playedAt)
            let label: String
            switch hour {
            case 5..<12: label = "Morning (5–12)"
            case 12..<17: label = "Afternoon (12–17)"
            case 17..<22: label = "Evening (17–22)"
            default: label = "Late Night (22–5)"
            }
            buckets[label, default: 0] += max(ev.listenedSeconds, 1)
        }
        return buckets.max { $0.value < $1.value }?.key
    }
}
