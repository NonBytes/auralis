import Foundation
import Combine
import NaturalLanguage

struct LyricLine: Codable, Identifiable, Equatable {
    let id: Int
    let time: Double
    let text: String
}

enum LyricsContent: Codable, Equatable {
    case idle
    case loading
    case synced([LyricLine])
    case plain(String)
    case instrumental
    case notFound

    private enum CodingKeys: String, CodingKey { case kind, lines, text }
    private enum Kind: String, Codable { case idle, loading, synced, plain, instrumental, notFound }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(Kind.self, forKey: .kind) {
        case .synced: self = .synced(try c.decode([LyricLine].self, forKey: .lines))
        case .plain: self = .plain(try c.decode(String.self, forKey: .text))
        case .instrumental: self = .instrumental
        case .notFound: self = .notFound
        case .loading: self = .loading
        case .idle: self = .idle
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .synced(let lines): try c.encode(Kind.synced, forKey: .kind); try c.encode(lines, forKey: .lines)
        case .plain(let text): try c.encode(Kind.plain, forKey: .kind); try c.encode(text, forKey: .text)
        case .instrumental: try c.encode(Kind.instrumental, forKey: .kind)
        case .notFound: try c.encode(Kind.notFound, forKey: .kind)
        case .loading: try c.encode(Kind.loading, forKey: .kind)
        case .idle: try c.encode(Kind.idle, forKey: .kind)
        }
    }
}

private struct DiskLyricEntry: Codable {
    var content: LyricsContent
    var savedAt: Date
}

@MainActor
final class LyricsService: ObservableObject {
    @Published private(set) var content: LyricsContent = .idle
    @Published private(set) var currentTrackTitle: String = ""
    @Published private(set) var currentTrackArtist: String = ""
    @Published private(set) var currentOffset: Double = 0.0
    @Published private(set) var romanizedLines: [Int: String] = [:]
    @Published private(set) var translatedLines: [Int: String] = [:]
    @Published private(set) var isTranslating: Bool = false
    @Published private(set) var translationError: String? = nil

    private static let offsetsDefaultsKey = "lyrics.trackOffsets"
    nonisolated private static let maxDiskCacheEntries = 500
    nonisolated private static let diskCacheURL: URL? = {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let dir = caches.appendingPathComponent("com.nonbytes.auralis", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("lyrics-cache-v1.json")
    }()

    nonisolated private static let cleanTitleRegexes: [NSRegularExpression] = [
        #"\s*\((?:Official\s+)?(?:Music\s+)?(?:Video|Audio|Lyric\s+Video|MV|HD|4K|Visualizer|Remastered[^)]*)\)"#,
        #"\s*\[(?:Official\s+)?(?:Music\s+)?(?:Video|Audio|Lyric\s+Video|MV|HD|4K|Visualizer)\]"#,
        #"\s*\(feat\.[^)]*\)"#,
        #"\s*\[feat\.[^\]]*\]"#
    ].compactMap { try? NSRegularExpression(pattern: $0, options: .caseInsensitive) }

    nonisolated private static let lrcTimestampRegex: NSRegularExpression? =
        try? NSRegularExpression(pattern: #"\[(\d{1,2}):(\d{2})(?:\.(\d{1,3}))?\]"#)

    private let playbackState: PlaybackState
    private weak var router: PlaybackRouter?
    private let jsonEncoder = JSONEncoder()
    private var cache: [String: LyricsContent] = [:]
    private var diskCache: [String: DiskLyricEntry] = [:]
    private var diskSaveTask: Task<Void, Never>?
    private var romanCache: [String: [Int: String]] = [:]
    private var transCache: [String: [Int: String]] = [:]
    private var trackOffsets: [String: Double] = [:]
    private let maxCacheEntries = 80
    private var activeTask: Task<Void, Never>?
    private var bilingualTask: Task<Void, Never>?
    private var lastQueriedKey: String = ""
    private var activeConsumerCount: Int = 0
    private var wantRomanization: Bool = false
    private var wantTranslation: Bool = false
    private var translationLang: String = "th"
    private var fallbackTrackSub: AnyCancellable?
    private var cancellables = Set<AnyCancellable>()

    init(playbackState: PlaybackState) {
        self.playbackState = playbackState

        if let data = UserDefaults.standard.data(forKey: Self.offsetsDefaultsKey),
           let decoded = try? JSONDecoder().decode([String: Double].self, from: data) {
            self.trackOffsets = decoded
        }

        // Load persistent offline lyrics cache lazily off the main thread
        if let url = Self.diskCacheURL {
            Task.detached(priority: .utility) { [weak self] in
                guard let data = try? Data(contentsOf: url),
                      let decoded = try? JSONDecoder().decode([String: DiskLyricEntry].self, from: data) else { return }
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    // Merge so entries fetched during startup are never overwritten
                    for (k, v) in decoded where self.diskCache[k] == nil {
                        self.diskCache[k] = v
                    }
                }
            }
        }

        fallbackTrackSub = Publishers.CombineLatest3(
            playbackState.$hasTrack,
            playbackState.$title,
            playbackState.$artist
        )
        .debounce(for: .milliseconds(350), scheduler: DispatchQueue.main)
        .sink { [weak self] hasTrack, title, _ in
            guard let self = self else { return }
            if !hasTrack || title.isEmpty || title == "YouTube Music" {
                self.content = .idle
                self.lastQueriedKey = ""
                self.currentOffset = 0.0
                self.romanizedLines = [:]
                self.translatedLines = [:]
                return
            }
            guard self.activeConsumerCount > 0 else { return }
            self.loadForCurrentTrackIfNeeded()
        }
    }

    /// Connects `LyricsService` to `PlaybackRouter` so lyrics follow whichever app is actively playing
    /// across tabs (e.g. Apple Music playing while viewing the Spotify tab).
    func attachRouter(_ router: PlaybackRouter) {
        self.router = router
        // Replace the tab-scoped subscription so there is a single debounced source of truth
        fallbackTrackSub?.cancel()
        fallbackTrackSub = nil
        router.$liveTrack
            .removeDuplicates()
            .debounce(for: .milliseconds(350), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.activeConsumerCount > 0 else { return }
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
                bilingualTask?.cancel()
                bilingualTask = nil
                isTranslating = false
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

    func setTranslation(enabled: Bool, targetLang: String) {
        let changed = (wantTranslation != enabled || translationLang != targetLang)
        wantTranslation = enabled
        translationLang = targetLang
        if !enabled {
            bilingualTask?.cancel()
            translatedLines = [:]
            translationError = nil
        } else if changed {
            translationError = nil
            prepareBilingualTranslationIfNeeded()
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

    private func currentTrackInfo() -> (title: String, artist: String, album: String, duration: Double)? {
        let liveTrack = router?.liveTrack
        let useLive = (liveTrack?.isValid == true)
        let title = useLive ? liveTrack!.title : playbackState.title
        let artist = useLive ? liveTrack!.artist : playbackState.artist
        let album = useLive ? liveTrack!.album : playbackState.album
        let duration = useLive ? liveTrack!.duration : playbackState.duration
        let hasValidTrack = useLive || (playbackState.hasTrack && !title.isEmpty && title != "YouTube Music")
        guard hasValidTrack, !title.isEmpty, title != "YouTube Music" else { return nil }
        return (title, artist, album, duration)
    }

    private func loadForCurrentTrackIfNeeded() {
        guard let info = currentTrackInfo() else {
            activeTask?.cancel()
            bilingualTask?.cancel()
            isTranslating = false
            translationError = nil
            content = .idle
            lastQueriedKey = ""
            currentOffset = 0.0
            romanizedLines = [:]
            translatedLines = [:]
            return
        }
        let key = "\(info.title)|\(info.artist)"
        guard key != lastQueriedKey else {
            prepareLanguageOverlaysIfNeeded()
            prepareBilingualTranslationIfNeeded()
            return
        }
        lastQueriedKey = key
        currentTrackTitle = info.title
        currentTrackArtist = info.artist
        currentOffset = trackOffsets[key] ?? 0.0
        romanizedLines = romanCache[key] ?? [:]
        translatedLines = transCache["\(key)::\(translationLang)"] ?? [:]
        translationError = nil
        fetchLyrics(title: info.title, artist: info.artist, album: info.album, duration: info.duration, key: key)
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
        guard let info = currentTrackInfo() else { return }
        let key = "\(info.title)|\(info.artist)"
        lastQueriedKey = key
        currentTrackTitle = info.title
        currentTrackArtist = info.artist
        cache.removeValue(forKey: key)
        diskCache.removeValue(forKey: key)
        fetchLyrics(title: info.title, artist: info.artist, album: info.album, duration: info.duration, key: key)
    }

    private func storeInCache(_ value: LyricsContent, forKey key: String) {
        if cache.count >= maxCacheEntries {
            cache.removeAll(keepingCapacity: true)
        }
        cache[key] = value

        // Persist valid lyrics (synced/plain/instrumental) to offline disk cache
        switch value {
        case .synced, .plain, .instrumental:
            diskCache[key] = DiskLyricEntry(content: value, savedAt: Date())
            if diskCache.count > Self.maxDiskCacheEntries {
                let oldestKeys = diskCache.sorted { $0.value.savedAt < $1.value.savedAt }
                    .prefix(diskCache.count - Self.maxDiskCacheEntries)
                    .map(\.key)
                for k in oldestKeys { diskCache.removeValue(forKey: k) }
            }
            scheduleDiskCacheSave()
        case .idle, .loading, .notFound:
            break
        }
    }

    private func scheduleDiskCacheSave() {
        diskSaveTask?.cancel()
        guard let url = Self.diskCacheURL else { return }
        diskSaveTask = Task { [weak self] in
            // Debounce before snapshotting so rapid track skips never copy the full cache
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled, let self else { return }
            let snapshot = self.diskCache
            Task.detached(priority: .utility) {
                if let data = try? JSONEncoder().encode(snapshot) {
                    try? data.write(to: url, options: .atomic)
                }
            }
        }
    }

    private func fetchLyrics(title: String, artist: String, album: String, duration: Double, key: String) {
        if let cached = cache[key] {
            content = cached
            prepareLanguageOverlaysIfNeeded()
            prepareBilingualTranslationIfNeeded()
            return
        }
        if let diskHit = diskCache[key] {
            cache[key] = diskHit.content
            content = diskHit.content
            prepareLanguageOverlaysIfNeeded()
            prepareBilingualTranslationIfNeeded()
            return
        }

        activeTask?.cancel()
        bilingualTask?.cancel()
        isTranslating = false
        translationError = nil
        content = .loading
        romanizedLines = [:]
        translatedLines = [:]

        let cleanTitle = Self.cleanTrackTitle(title)
        let cleanArtist = artist.components(separatedBy: ",").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? artist

        activeTask = Task { [weak self] in
            if let result = await Self.queryLRCLIBExact(title: cleanTitle, artist: cleanArtist, album: album, duration: duration) {
                guard !Task.isCancelled else { return }
                self?.storeInCache(result, forKey: key)
                self?.content = result
                self?.prepareLanguageOverlaysIfNeeded()
                self?.prepareBilingualTranslationIfNeeded()
                return
            }

            if let result = await Self.queryLRCLIBSearch(title: cleanTitle, artist: cleanArtist) {
                guard !Task.isCancelled else { return }
                self?.storeInCache(result, forKey: key)
                self?.content = result
                self?.prepareLanguageOverlaysIfNeeded()
                self?.prepareBilingualTranslationIfNeeded()
                return
            }

            guard !Task.isCancelled else { return }
            self?.storeInCache(.notFound, forKey: key)
            self?.content = .notFound
        }
    }

    // MARK: - Bilingual Translation (MyMemory Public API, Language-Aware, Deduplicated & Cached)

    private func prepareBilingualTranslationIfNeeded() {
        guard wantTranslation else { return }
        let key = lastQueriedKey
        let lang = translationLang
        guard !key.isEmpty, !lang.isEmpty else { return }
        guard case let .synced(lines) = content, !lines.isEmpty else { return }

        let cacheKey = "\(key)::\(lang)"
        if let cached = transCache[cacheKey] {
            translatedLines = cached
            translationError = nil
            return
        }

        bilingualTask?.cancel()
        isTranslating = true
        translationError = nil
        let linePairs = lines.map { ($0.id, $0.text) }
        bilingualTask = Task { [weak self] in
            let result = await Self.fetchBatchTranslation(lines: linePairs, targetLang: lang)
            guard !Task.isCancelled, let self = self else { return }
            self.isTranslating = false
            if !result.translations.isEmpty {
                if self.transCache.count >= self.maxCacheEntries { self.transCache.removeAll(keepingCapacity: true) }
                self.transCache[cacheKey] = result.translations
                if self.lastQueriedKey == key && self.translationLang == lang {
                    self.translatedLines = result.translations
                    self.translationError = result.error
                }
            } else if self.lastQueriedKey == key && self.translationLang == lang {
                self.translationError = result.error ?? "Translation unavailable"
            }
        }
    }

    nonisolated static func detectSourceLanguage(
        for text: String,
        songHint: String? = nil,
        recognizer sharedRecognizer: NLLanguageRecognizer? = nil
    ) -> String {
        var hasHangul = false
        var hasKana = false
        var hasThai = false
        var hasCJK = false
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0xAC00...0xD7A3).contains(v) || (0x3130...0x318F).contains(v) {
                hasHangul = true
            } else if (0x3040...0x30FF).contains(v) {
                hasKana = true
            } else if (0x0E00...0x0E7F).contains(v) {
                hasThai = true
            } else if (0x4E00...0x9FFF).contains(v) {
                hasCJK = true
            }
        }
        if hasKana { return "ja" }
        if hasHangul { return "ko" }
        if hasThai { return "th" }
        if hasCJK { return (songHint == "ja") ? "ja" : "zh-CN" }

        let recognizer = sharedRecognizer ?? NLLanguageRecognizer()
        recognizer.reset()
        recognizer.processString(text)
        if let dominant = recognizer.dominantLanguage,
           let hyp = recognizer.languageHypotheses(withMaximum: 1)[dominant],
           hyp >= 0.65 {
            switch dominant {
            case .english: return "en"
            case .korean: return "ko"
            case .japanese: return "ja"
            case .thai: return "th"
            case .simplifiedChinese, .traditionalChinese: return "zh-CN"
            case .spanish: return "es"
            case .french: return "fr"
            case .german: return "de"
            case .italian: return "it"
            case .portuguese: return "pt"
            case .russian: return "ru"
            case .vietnamese: return "vi"
            case .indonesian: return "id"
            default: break
            }
        }
        return songHint ?? "en"
    }

    nonisolated private static func isSameLanguage(_ a: String, _ b: String) -> Bool {
        a.prefix(2).lowercased() == b.prefix(2).lowercased()
    }

    /// Groups unique non-empty lyric lines into UTF-8 byte-safe chunks (<= 380 bytes, <= 8 lines)
    /// so MyMemory GET requests stay well under its 500-byte limit and chorus repeats aren't billed twice.
    nonisolated static func buildMyMemoryChunks(from uniqueLines: [String], maxBytes: Int = 380, maxLines: Int = 8) -> [[String]] {
        var chunks: [[String]] = []
        var cur: [String] = []
        var curBytes = 0
        for raw in uniqueLines {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed != "♪" else { continue }
            let byteLen = trimmed.utf8.count
            if !cur.isEmpty && (curBytes + 1 + byteLen > maxBytes || cur.count >= maxLines) {
                chunks.append(cur)
                cur = []
                curBytes = 0
            }
            cur.append(trimmed)
            curBytes += (cur.count == 1 ? byteLen : byteLen + 1)
        }
        if !cur.isEmpty { chunks.append(cur) }
        return chunks
    }

    nonisolated static func parseMyMemoryResponse(_ data: Data) -> (text: String?, quotaFinished: Bool, status: Int) {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return (nil, false, 0)
        }
        let quotaFinished = (root["quotaFinished"] as? Bool) ?? false
        let status: Int
        if let s = root["responseStatus"] as? Int {
            status = s
        } else if let str = root["responseStatus"] as? String, let parsed = Int(str) {
            status = parsed
        } else {
            status = 0
        }
        let respData = root["responseData"] as? [String: Any]
        let translated = respData?["translatedText"] as? String
        return (translated, quotaFinished, status)
    }

    nonisolated private static func requestMyMemory(text: String, sourceLang: String, targetLang: String) async -> (text: String?, error: String?) {
        guard var comps = URLComponents(string: "https://api.mymemory.translated.net/get") else {
            return (nil, "Invalid translation URL")
        }
        comps.queryItems = [
            URLQueryItem(name: "q", value: text),
            URLQueryItem(name: "langpair", value: "\(sourceLang)|\(targetLang)")
        ]
        guard let url = comps.url else { return (nil, "Invalid translation URL") }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        req.setValue("Auralis-macOS/1.7", forHTTPHeaderField: "User-Agent")

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse else {
            return (nil, "Network error")
        }
        if http.statusCode == 429 {
            return (nil, "Rate limited — try again later")
        }
        guard http.statusCode == 200 else {
            return (nil, "Translation failed (HTTP \(http.statusCode))")
        }
        guard data.count <= 1_048_576 else {
            return (nil, "Translation response too large")
        }
        let parsed = parseMyMemoryResponse(data)
        if parsed.quotaFinished {
            return (nil, "Daily translation quota reached")
        }
        guard parsed.status == 200, let translated = parsed.text, !translated.isEmpty else {
            return (nil, "Translation unavailable")
        }
        return (translated, nil)
    }

    nonisolated private static func fetchBatchTranslation(
        lines: [(id: Int, text: String)],
        targetLang: String
    ) async -> (translations: [Int: String], error: String?) {
        let joinedAll = lines.map(\.text).joined(separator: " ")
        let songHint: String? = {
            if joinedAll.unicodeScalars.contains(where: { (0x3040...0x30FF).contains($0.value) }) { return "ja" }
            if joinedAll.unicodeScalars.contains(where: { (0xAC00...0xD7A3).contains($0.value) }) { return "ko" }
            return nil
        }()

        // Deduplicate unique lyric lines per detected source language to preserve chorus consistency & quota
        var uniqueByLang: [String: [String]] = [:]
        var seenText = Set<String>()
        let recognizer = NLLanguageRecognizer()
        for item in lines {
            let trimmed = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed != "♪" else { continue }
            let srcLang = detectSourceLanguage(for: trimmed, songHint: songHint, recognizer: recognizer)
            if isSameLanguage(srcLang, targetLang) { continue }
            if seenText.insert(trimmed).inserted {
                uniqueByLang[srcLang, default: []].append(trimmed)
            }
        }

        var dictBySourceText: [String: String] = [:]
        var firstError: String?

        for (srcLang, uniqueLines) in uniqueByLang {
            for chunk in buildMyMemoryChunks(from: uniqueLines) {
                guard !Task.isCancelled else { break }
                let joined = chunk.joined(separator: "\n")
                let resp = await requestMyMemory(text: joined, sourceLang: srcLang, targetLang: targetLang)
                if let err = resp.error {
                    if firstError == nil { firstError = err }
                    if err.contains("quota") || err.contains("Rate limited") {
                        break
                    }
                    continue
                }
                guard let translatedJoined = resp.text else { continue }
                let transLines = translatedJoined.components(separatedBy: "\n")
                if transLines.count == chunk.count {
                    for (src, tr) in zip(chunk, transLines) {
                        let clean = tr.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !clean.isEmpty && clean.caseInsensitiveCompare(src) != .orderedSame {
                            dictBySourceText[src] = clean
                        }
                    }
                } else {
                    // Fallback per-line only if line count diverged, avoiding misaligned subtitles
                    for src in chunk {
                        guard !Task.isCancelled else { break }
                        let single = await requestMyMemory(text: src, sourceLang: srcLang, targetLang: targetLang)
                        if let clean = single.text?.trimmingCharacters(in: .whitespacesAndNewlines),
                           !clean.isEmpty && clean.caseInsensitiveCompare(src) != .orderedSame {
                            dictBySourceText[src] = clean
                        }
                    }
                }
            }
        }

        var out: [Int: String] = [:]
        for item in lines {
            let trimmed = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if let tr = dictBySourceText[trimmed] {
                out[item.id] = tr
            }
        }
        return (out, out.isEmpty ? firstError : nil)
    }

    // MARK: - Romanization (Instant Offline Hangul/Kana/CJK)

    private func prepareLanguageOverlaysIfNeeded() {
        guard wantRomanization else { return }
        let key = lastQueriedKey
        guard !key.isEmpty else { return }
        guard case let .synced(lines) = content, !lines.isEmpty else { return }

        if let cached = romanCache[key] {
            romanizedLines = cached
            return
        }

        // Instant offline romanization: Revised Romanization for Korean Hangul, ICU Latin transform for Kana/CJK
        var offlineMap: [Int: String] = [:]
        for line in lines {
            if let rom = Self.romanizeOfflineIfNeeded(line.text) {
                offlineMap[line.id] = rom
            } else if Self.containsCJKOrNonLatin(line.text),
                      let latin = line.text.applyingTransform(.toLatin, reverse: false)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !latin.isEmpty,
                      latin != line.text {
                offlineMap[line.id] = latin
            }
        }
        if self.romanCache.count >= self.maxCacheEntries { self.romanCache.removeAll(keepingCapacity: true) }
        self.romanCache[key] = offlineMap
        self.romanizedLines = offlineMap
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

    nonisolated static func exportLRC(
        title: String,
        artist: String,
        album: String,
        lines: [LyricLine],
        translatedLines: [Int: String] = [:]
    ) -> String {
        var out: [String] = []
        if !title.isEmpty { out.append("[ti:\(title)]") }
        if !artist.isEmpty { out.append("[ar:\(artist)]") }
        if !album.isEmpty { out.append("[al:\(album)]") }
        out.append("[by:Auralis]")
        out.append("")
        for line in lines {
            let safeTime = max(0, line.time)
            let mins = Int(safeTime) / 60
            let secs = safeTime - Double(mins * 60)
            let stamp = String(format: "[%02d:%05.2f]", mins, secs)
            out.append("\(stamp)\(line.text)")
            if let tr = translatedLines[line.id]?.trimmingCharacters(in: .whitespacesAndNewlines), !tr.isEmpty {
                out.append("\(stamp)\(tr)")
            }
        }
        return out.joined(separator: "\n")
    }
}
