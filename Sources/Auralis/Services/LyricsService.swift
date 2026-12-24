import Foundation
import Combine

struct LyricLine: Identifiable, Equatable {
    let id: Int
    let time: Double
    let text: String
}

enum LyricsContent: Equatable {
    case idle
    case loading
    case synced([LyricLine])
    case plain(String)
    case instrumental
    case notFound
}

@MainActor
final class LyricsService: ObservableObject {
    @Published private(set) var content: LyricsContent = .idle
    @Published private(set) var currentTrackTitle: String = ""
    @Published private(set) var currentTrackArtist: String = ""
    @Published private(set) var currentOffset: Double = 0.0
    @Published private(set) var romanizedLines: [Int: String] = [:]
    @Published private(set) var isTranslating: Bool = false

    private static let offsetsDefaultsKey = "lyrics.trackOffsets"

    nonisolated private static let cleanTitleRegexes: [NSRegularExpression] = [
        #"\s*\((?:Official\s+)?(?:Music\s+)?(?:Video|Audio|Lyric\s+Video|MV|HD|4K|Visualizer|Remastered[^)]*)\)"#,
        #"\s*\[(?:Official\s+)?(?:Music\s+)?(?:Video|Audio|Lyric\s+Video|MV|HD|4K|Visualizer)\]"#,
        #"\s*\(feat\.[^)]*\)"#,
        #"\s*\[feat\.[^\]]*\]"#
    ].compactMap { try? NSRegularExpression(pattern: $0, options: .caseInsensitive) }

    nonisolated private static let lrcTimestampRegex: NSRegularExpression? =
        try? NSRegularExpression(pattern: #"\[(\d{1,2}):(\d{2})(?:\.(\d{1,3}))?\]"#)

    private let playbackState: PlaybackState
    private let jsonEncoder = JSONEncoder()
    private var cache: [String: LyricsContent] = [:]
    private var romanCache: [String: [Int: String]] = [:]
    private var trackOffsets: [String: Double] = [:]
    private let maxCacheEntries = 80
    private var activeTask: Task<Void, Never>?
    private var translationTask: Task<Void, Never>?
    private var lastQueriedKey: String = ""
    private var activeConsumerCount: Int = 0
    private var wantRomanization: Bool = false
    private var cancellables = Set<AnyCancellable>()

    init(playbackState: PlaybackState) {
        self.playbackState = playbackState

        if let data = UserDefaults.standard.data(forKey: Self.offsetsDefaultsKey),
           let decoded = try? JSONDecoder().decode([String: Double].self, from: data) {
            self.trackOffsets = decoded
        }

        Publishers.CombineLatest3(
            playbackState.$hasTrack,
            playbackState.$title,
            playbackState.$artist
        )
        .debounce(for: .milliseconds(350), scheduler: DispatchQueue.main)
        .sink { [weak self] hasTrack, title, artist in
            guard let self = self else { return }
            if !hasTrack || title.isEmpty || title == "YouTube Music" {
                self.content = .idle
                self.lastQueriedKey = ""
                self.currentOffset = 0.0
                self.romanizedLines = [:]
                return
            }
            guard self.activeConsumerCount > 0 else { return }
            self.loadForCurrentTrackIfNeeded()
        }
        .store(in: &cancellables)
    }

    /// Ref-counted consumer registration (Lyrics window + Cinema Mode) so lrclib.net is ONLY queried when visible.
    func setActiveConsumer(_ active: Bool) {
        if active {
            activeConsumerCount += 1
            if activeConsumerCount == 1 {
                loadForCurrentTrackIfNeeded()
            }
        } else {
            activeConsumerCount = max(0, activeConsumerCount - 1)
            if activeConsumerCount == 0 {
                activeTask?.cancel()
                activeTask = nil
                translationTask?.cancel()
                translationTask = nil
            }
        }
    }

    func setRomanizationEnabled(_ enabled: Bool) {
        let changed = (wantRomanization != enabled)
        wantRomanization = enabled
        if changed {
            prepareLanguageOverlaysIfNeeded()
        }
    }

    // MARK: - Per-Track Sync Offset

    func adjustOffset(by delta: Double) {
        guard !lastQueriedKey.isEmpty else { return }
        let next = round(min(max(currentOffset + delta, -15.0), 15.0) * 10.0) / 10.0
        currentOffset = next
        if abs(next) < 0.05 {
            trackOffsets.removeValue(forKey: lastQueriedKey)
            currentOffset = 0.0
        } else {
            if trackOffsets.count > 300 {
                trackOffsets.removeAll(keepingCapacity: true)
            }
            trackOffsets[lastQueriedKey] = next
        }
        saveTrackOffsets()
    }

    func resetOffset() {
        guard !lastQueriedKey.isEmpty else { return }
        currentOffset = 0.0
        trackOffsets.removeValue(forKey: lastQueriedKey)
        saveTrackOffsets()
    }

    func exportTrackOffsets() -> [String: Double] {
        trackOffsets
    }

    func importTrackOffsets(_ offsets: [String: Double]) {
        trackOffsets = offsets
        if !lastQueriedKey.isEmpty {
            currentOffset = trackOffsets[lastQueriedKey] ?? 0.0
        }
        saveTrackOffsets()
    }

    private func saveTrackOffsets() {
        if let data = try? jsonEncoder.encode(trackOffsets) {
            UserDefaults.standard.set(data, forKey: Self.offsetsDefaultsKey)
        }
    }

    private func loadForCurrentTrackIfNeeded() {
        let title = playbackState.title
        let artist = playbackState.artist
        guard playbackState.hasTrack, !title.isEmpty, title != "YouTube Music" else {
            content = .idle
            lastQueriedKey = ""
            currentOffset = 0.0
            romanizedLines = [:]
            return
        }
        let key = "\(title)|\(artist)"
        guard key != lastQueriedKey else {
            prepareLanguageOverlaysIfNeeded()
            return
        }
        lastQueriedKey = key
        currentTrackTitle = title
        currentTrackArtist = artist
        currentOffset = trackOffsets[key] ?? 0.0
        romanizedLines = romanCache[key] ?? [:]
        fetchLyrics(title: title, artist: artist, album: playbackState.album, duration: playbackState.duration, key: key)
    }

    /// O(log n) binary search for the active synced lyric line (respecting per-track sync offset).
    func activeLineIndex(at currentTime: Double) -> Int? {
        guard case let .synced(lines) = content, !lines.isEmpty else { return nil }
        let target = currentTime + currentOffset + 0.25
        if lines[0].time > target { return nil }
        var lo = 0
        var hi = lines.count - 1
        var best = 0
        while lo <= hi {
            let mid = (lo + hi) >> 1
            if lines[mid].time <= target {
                best = mid
                lo = mid + 1
            } else {
                hi = mid - 1
            }
        }
        return best
    }

    func refreshCurrentTrack() {
        let title = playbackState.title
        let artist = playbackState.artist
        guard playbackState.hasTrack, !title.isEmpty, title != "YouTube Music" else { return }
        let key = "\(title)|\(artist)"
        cache.removeValue(forKey: key)
        fetchLyrics(title: title, artist: artist, album: playbackState.album, duration: playbackState.duration, key: key)
    }

    private func storeInCache(_ value: LyricsContent, forKey key: String) {
        if cache.count >= maxCacheEntries {
            cache.removeAll(keepingCapacity: true)
        }
        cache[key] = value
    }

    private func fetchLyrics(title: String, artist: String, album: String, duration: Double, key: String) {
        if let cached = cache[key] {
            content = cached
            prepareLanguageOverlaysIfNeeded()
            return
        }

        activeTask?.cancel()
        translationTask?.cancel()
        content = .loading
        romanizedLines = [:]

        let cleanTitle = Self.cleanTrackTitle(title)
        let cleanArtist = artist.components(separatedBy: ",").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? artist

        activeTask = Task { [weak self] in
            if let result = await Self.queryLRCLIBExact(title: cleanTitle, artist: cleanArtist, album: album, duration: duration) {
                guard !Task.isCancelled else { return }
                self?.storeInCache(result, forKey: key)
                self?.content = result
                self?.prepareLanguageOverlaysIfNeeded()
                return
            }

            if let result = await Self.queryLRCLIBSearch(title: cleanTitle, artist: cleanArtist) {
                guard !Task.isCancelled else { return }
                self?.storeInCache(result, forKey: key)
                self?.content = result
                self?.prepareLanguageOverlaysIfNeeded()
                return
            }

            guard !Task.isCancelled else { return }
            self?.storeInCache(.notFound, forKey: key)
            self?.content = .notFound
        }
    }

    // MARK: - Romanization (Instant Offline Hangul/Kana + Cloud Kanji)

    private func prepareLanguageOverlaysIfNeeded() {
        guard wantRomanization else { return }
        let key = lastQueriedKey
        guard !key.isEmpty else { return }
        guard case let .synced(lines) = content, !lines.isEmpty else { return }

        // 1. Instant offline Korean Hangul / Japanese Kana romanization right away
        if romanCache[key] == nil {
            var offlineMap: [Int: String] = [:]
            for line in lines {
                if let rom = Self.romanizeOfflineIfNeeded(line.text) {
                    offlineMap[line.id] = rom
                }
            }
            if !offlineMap.isEmpty {
                romanizedLines = offlineMap
            }
        } else if let cached = romanCache[key] {
            romanizedLines = cached
            return
        }

        let needKanjiRomNet = lines.contains(where: { Self.containsCJKOrNonLatin($0.text) })
        guard needKanjiRomNet else { return }

        translationTask?.cancel()
        isTranslating = true

        let linePairs = lines.map { ($0.id, $0.text) }
        translationTask = Task { [weak self] in
            let romResult = await Self.fetchBatchRomanization(lines: linePairs)
            guard !Task.isCancelled, let self = self else { return }
            self.isTranslating = false

            if !romResult.isEmpty {
                var merged = self.romanizedLines
                for (k, v) in romResult { merged[k] = v }
                if self.romanCache.count >= self.maxCacheEntries { self.romanCache.removeAll(keepingCapacity: true) }
                self.romanCache[key] = merged
                if self.lastQueriedKey == key { self.romanizedLines = merged }
            }
        }
    }

    nonisolated private static func fetchBatchRomanization(
        lines: [(id: Int, text: String)]
    ) async -> [Int: String] {
        var romanOut: [Int: String] = [:]

        // Filter non-empty musical lines and batch into ~900-char chunks
        let valid = lines.filter { !$0.text.isEmpty && $0.text != "♪" }
        var chunks: [[(id: Int, text: String)]] = []
        var curChunk: [(id: Int, text: String)] = []
        var curLen = 0
        for item in valid {
            if !curChunk.isEmpty && (curLen + item.text.count > 900 || curChunk.count >= 25) {
                chunks.append(curChunk)
                curChunk = []
                curLen = 0
            }
            curChunk.append(item)
            curLen += item.text.count + 1
        }
        if !curChunk.isEmpty { chunks.append(curChunk) }

        for chunk in chunks {
            guard !Task.isCancelled else { break }
            let joined = chunk.map(\.text).joined(separator: "\n")
            guard var comps = URLComponents(string: "https://translate.googleapis.com/translate_a/single") else { continue }
            comps.queryItems = [
                URLQueryItem(name: "client", value: "gtx"),
                URLQueryItem(name: "sl", value: "auto"),
                URLQueryItem(name: "tl", value: "en"),
                URLQueryItem(name: "dt", value: "rm"),
                URLQueryItem(name: "q", value: joined)
            ]
            guard let url = comps.url else { continue }
            var req = URLRequest(url: url)
            req.timeoutInterval = 10
            req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")

            guard let (data, resp) = try? await URLSession.shared.data(for: req),
                  let http = resp as? HTTPURLResponse,
                  http.statusCode == 200,
                  let root = try? JSONSerialization.jsonObject(with: data) as? [Any],
                  let segments = root.first as? [[Any]] else { continue }

            var romanJoined = ""
            for seg in segments {
                if seg.count > 3, let rm = seg[3] as? String, !rm.isEmpty {
                    romanJoined += rm
                }
            }

            if !romanJoined.isEmpty {
                let romLines = romanJoined.components(separatedBy: "\n")
                for (idx, item) in chunk.enumerated() where idx < romLines.count {
                    let r = romLines[idx].trimmingCharacters(in: .whitespacesAndNewlines)
                    if !r.isEmpty && Self.containsNonLatin(item.text) {
                        romanOut[item.id] = r
                    }
                }
            }
        }

        return romanOut
    }

    nonisolated private static func containsNonLatin(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0xAC00...0xD7A3).contains(v) || (0x3040...0x30FF).contains(v) || (0x4E00...0x9FFF).contains(v) || (0x0E00...0x0E7F).contains(v) {
                return true
            }
        }
        return false
    }

    nonisolated private static func containsCJKOrNonLatin(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0x4E00...0x9FFF).contains(v) || (0x3040...0x30FF).contains(v) || (0xAC00...0xD7A3).contains(v) {
                return true
            }
        }
        return false
    }

    /// Instant offline Revised Romanization for Korean Hangul syllables (works with zero network delay).
    nonisolated private static func romanizeOfflineIfNeeded(_ text: String) -> String? {
        var hasHangul = false
        for s in text.unicodeScalars {
            if (0xAC00...0xD7A3).contains(s.value) { hasHangul = true; break }
        }
        guard hasHangul else { return nil }

        let initials = ["g","kk","n","d","tt","r","m","b","pp","s","ss","","j","jj","ch","k","t","p","h"]
        let medials = ["a","ae","ya","yae","eo","e","yeo","ye","o","wa","wae","oe","yo","u","wo","we","wi","yu","eu","ui","i"]
        let finals = ["","k","k","k","n","n","n","t","l","l","l","l","l","l","l","l","m","p","p","t","t","ng","t","t","k","t","p","t"]

        var out = ""
        out.reserveCapacity(text.count * 2)
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0xAC00...0xD7A3).contains(v) {
                let idx = Int(v - 0xAC00)
                let i = idx / 588
                let m = (idx % 588) / 28
                let f = idx % 28
                out += initials[i] + medials[m] + finals[f]
            } else {
                out.unicodeScalars.append(scalar)
            }
        }
        return out
    }

    nonisolated private static func cleanTrackTitle(_ title: String) -> String {
        var cleaned = title
        for regex in cleanTitleRegexes {
            cleaned = regex.stringByReplacingMatches(in: cleaned, range: NSRange(cleaned.startIndex..., in: cleaned), withTemplate: "")
        }
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    nonisolated private static func queryLRCLIBExact(title: String, artist: String, album: String, duration: Double) async -> LyricsContent? {
        var components = URLComponents(string: "https://lrclib.net/api/get")!
        var items: [URLQueryItem] = [
            URLQueryItem(name: "track_name", value: title),
            URLQueryItem(name: "artist_name", value: artist)
        ]
        if !album.isEmpty {
            items.append(URLQueryItem(name: "album_name", value: album))
        }
        if duration > 10 {
            items.append(URLQueryItem(name: "duration", value: String(Int(round(duration)))))
        }
        components.queryItems = items

        guard let url = components.url else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        req.setValue("Auralis-macOS/1.0", forHTTPHeaderField: "User-Agent")

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              http.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        return parseLRCLIBItem(json)
    }

    nonisolated private static func queryLRCLIBSearch(title: String, artist: String) async -> LyricsContent? {
        var components = URLComponents(string: "https://lrclib.net/api/search")!
        components.queryItems = [
            URLQueryItem(name: "q", value: "\(title) \(artist)")
        ]
        guard let url = components.url else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        req.setValue("Auralis-macOS/1.0", forHTTPHeaderField: "User-Agent")

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              http.statusCode == 200,
              let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              !list.isEmpty else {
            return nil
        }

        // Prefer first item with syncedLyrics
        if let syncedItem = list.first(where: { ($0["syncedLyrics"] as? String)?.isEmpty == false }),
           let parsed = parseLRCLIBItem(syncedItem) {
            return parsed
        }
        return parseLRCLIBItem(list[0])
    }

    nonisolated private static func parseLRCLIBItem(_ item: [String: Any]) -> LyricsContent? {
        if let instrumental = item["instrumental"] as? Bool, instrumental {
            return .instrumental
        }
        if let synced = item["syncedLyrics"] as? String, !synced.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let lines = parseLRC(synced)
            if !lines.isEmpty {
                return .synced(lines)
            }
        }
        if let plain = item["plainLyrics"] as? String, !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .plain(plain)
        }
        return nil
    }

    nonisolated private static func parseLRC(_ lrc: String) -> [LyricLine] {
        guard let regex = lrcTimestampRegex else { return [] }

        var rawEntries: [(Double, String)] = []
        for rawLine in lrc.components(separatedBy: .newlines) {
            let nsLine = rawLine as NSString
            let matches = regex.matches(in: rawLine, range: NSRange(location: 0, length: nsLine.length))
            guard !matches.isEmpty else { continue }

            let lastEnd = matches.last!.range.location + matches.last!.range.length
            let text = nsLine.substring(from: lastEnd).trimmingCharacters(in: .whitespacesAndNewlines)

            for match in matches {
                let minStr = nsLine.substring(with: match.range(at: 1))
                let secStr = nsLine.substring(with: match.range(at: 2))
                var frac: Double = 0
                if match.range(at: 3).location != NSNotFound {
                    let fracStr = nsLine.substring(with: match.range(at: 3))
                    let divisor = pow(10.0, Double(fracStr.count))
                    frac = (Double(fracStr) ?? 0) / divisor
                }
                let time = (Double(minStr) ?? 0) * 60.0 + (Double(secStr) ?? 0) + frac
                rawEntries.append((time, text.isEmpty ? "♪" : text))
            }
        }

        rawEntries.sort { $0.0 < $1.0 }
        return rawEntries.enumerated().map { idx, entry in
            LyricLine(id: idx, time: entry.0, text: entry.1)
        }
    }
}
