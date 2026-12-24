import Foundation
import Combine

struct AutoEQEntry: Codable, Identifiable, Equatable {
    let id: String
    let name: String
    let source: String
    let formFactor: String
    let relativePath: String // e.g. "oratory1990/over-ear/Sennheiser%20HD%20800%20S"

    /// Precomputed lowercased search string (avoids 5,200 String allocations per keystroke).
    let searchKey: String
    let sourceLower: String

    private enum CodingKeys: String, CodingKey {
        case id, name, source, formFactor, relativePath
    }

    init(id: String, name: String, source: String, formFactor: String, relativePath: String) {
        self.id = id
        self.name = name
        self.source = source
        self.formFactor = formFactor
        self.relativePath = relativePath
        self.sourceLower = source.lowercased()
        self.searchKey = "\(name) \(source) \(formFactor)".lowercased()
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let id = try c.decode(String.self, forKey: .id)
        let name = try c.decode(String.self, forKey: .name)
        let source = try c.decode(String.self, forKey: .source)
        let formFactor = try c.decode(String.self, forKey: .formFactor)
        let relativePath = try c.decode(String.self, forKey: .relativePath)
        self.init(id: id, name: name, source: source, formFactor: formFactor, relativePath: relativePath)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(source, forKey: .source)
        try c.encode(formFactor, forKey: .formFactor)
        try c.encode(relativePath, forKey: .relativePath)
    }

    var parametricEQURL: URL? {
        let lastSeg = relativePath.split(separator: "/").last.map(String.init) ?? ""
        guard !lastSeg.isEmpty else { return nil }
        let full = "https://raw.githubusercontent.com/jaakkopasanen/AutoEq/master/results/\(relativePath)/\(lastSeg)%20ParametricEQ.txt"
        return URL(string: full)
    }

    var displayProfileName: String {
        "\(name) (\(source))"
    }
}

@MainActor
final class AutoEQCloudService: ObservableObject {
    private static let indexURL = URL(string: "https://raw.githubusercontent.com/jaakkopasanen/AutoEq/master/results/INDEX.md")!

    @Published private(set) var entries: [AutoEQEntry] = []
    @Published private(set) var isLoadingIndex: Bool = false
    @Published private(set) var downloadingEntryID: String? = nil
    @Published private(set) var errorMessage: String? = nil

    private var cacheFileURL: URL? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let dir = caches.appendingPathComponent("com.nonbytes.auralis", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("autoeq-index-v1.json")
    }

    func loadIndexIfNeeded(forceRefresh: Bool = false) {
        if !forceRefresh && !entries.isEmpty { return }
        guard !isLoadingIndex else { return }

        isLoadingIndex = true
        errorMessage = nil
        let cacheURL = cacheFileURL

        Task {
            // Try cached index off the main thread first
            if !forceRefresh, let url = cacheURL {
                let cached = await Task.detached(priority: .userInitiated) {
                    Self.readCachedIndex(at: url)
                }.value
                if let cached, !cached.isEmpty {
                    self.entries = cached
                    self.isLoadingIndex = false
                    return
                }
            }

            do {
                var req = URLRequest(url: Self.indexURL)
                req.timeoutInterval = 15
                req.setValue("Auralis-macOS/1.0", forHTTPHeaderField: "User-Agent")
                let (data, resp) = try await URLSession.shared.data(for: req)
                guard let http = resp as? HTTPURLResponse, http.statusCode == 200,
                      let markdown = String(data: data, encoding: .utf8) else {
                    self.errorMessage = "Could not load AutoEQ index from GitHub"
                    self.isLoadingIndex = false
                    return
                }

                let parsed = await Task.detached(priority: .userInitiated) {
                    let list = Self.parseIndexMarkdown(markdown)
                    if let url = cacheURL {
                        Self.writeCachedIndex(list, to: url)
                    }
                    return list
                }.value

                self.entries = parsed
                self.isLoadingIndex = false
            } catch {
                self.errorMessage = error.localizedDescription
                self.isLoadingIndex = false
            }
        }
    }

    func downloadProfile(for entry: AutoEQEntry) async -> PEQProfile? {
        guard let url = entry.parametricEQURL else { return nil }
        downloadingEntryID = entry.id
        errorMessage = nil
        defer { downloadingEntryID = nil }

        do {
            var req = URLRequest(url: url)
            req.timeoutInterval = 12
            req.setValue("Auralis-macOS/1.0", forHTTPHeaderField: "User-Agent")
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200,
                  let text = String(data: data, encoding: .utf8) else {
                errorMessage = "ParametricEQ file not available for \(entry.name)"
                return nil
            }
            guard let profile = PEQProfile.parseEqualizerAPO(text, name: entry.displayProfileName) else {
                errorMessage = "Could not parse AutoEQ file for \(entry.name)"
                return nil
            }
            return profile
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    // MARK: - Cache & Parsing

    nonisolated private static func readCachedIndex(at url: URL) -> [AutoEQEntry]? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let modDate = attrs[.modificationDate] as? Date,
              Date().timeIntervalSince(modDate) < 7 * 24 * 3600,
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([AutoEQEntry].self, from: data) else {
            return nil
        }
        return decoded
    }

    nonisolated private static func writeCachedIndex(_ list: [AutoEQEntry], to url: URL) {
        guard let data = try? JSONEncoder().encode(list) else { return }
        try? data.write(to: url, options: .atomic)
    }

    nonisolated private static func parseIndexMarkdown(_ markdown: String) -> [AutoEQEntry] {
        // Format: - [Headphone Name](./source/form-factor/EncodedName) by SourceName
        var results: [AutoEQEntry] = []
        results.reserveCapacity(9000)

        for rawLine in markdown.split(separator: "\n", omittingEmptySubsequences: true) {
            guard rawLine.hasPrefix("- [") else { continue }
            guard let midRange = rawLine.range(of: "](./") else { continue }

            let name = String(rawLine[rawLine.index(rawLine.startIndex, offsetBy: 3)..<midRange.lowerBound])
            let afterPathStart = midRange.upperBound
            guard let closeRange = rawLine.range(of: ") by ", range: afterPathStart..<rawLine.endIndex) else { continue }

            let relPath = String(rawLine[afterPathStart..<closeRange.lowerBound])
            let sourceRaw = rawLine[closeRange.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)

            let lowerPath = relPath.lowercased()
            let form: String
            if lowerPath.contains("over-ear") {
                form = "Over-Ear"
            } else if lowerPath.contains("in-ear") {
                form = "In-Ear"
            } else if lowerPath.contains("earbud") {
                form = "Earbud"
            } else {
                form = "Headphone"
            }

            // Extract clean short source name (before " on ")
            let shortSource = sourceRaw.range(of: " on ").map { String(sourceRaw[..<$0.lowerBound]) } ?? sourceRaw
            results.append(AutoEQEntry(
                id: relPath,
                name: name,
                source: shortSource,
                formFactor: form,
                relativePath: relPath
            ))
        }
        return results
    }
}
