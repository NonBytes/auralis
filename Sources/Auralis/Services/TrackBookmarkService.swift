import Foundation
import Combine

struct TrackBookmark: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var trackKey: String
    var title: String
    var artist: String
    var timestamp: Double
    var note: String
    var createdAt: Date = Date()
}

/// Persistent local timestamped bookmarks for favorite song moments (e.g. "1:42 — Guitar solo").
@MainActor
final class TrackBookmarkService: ObservableObject {
    @Published private(set) var bookmarks: [TrackBookmark] = []
    private var bookmarksByTrack: [String: [TrackBookmark]] = [:]
    private var saveTask: Task<Void, Never>?

    nonisolated private static let storageURL: URL? = {
        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let dir = appSupport.appendingPathComponent("Auralis", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("bookmarks.json")
    }()

    init() {
        if let url = Self.storageURL,
           let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode([TrackBookmark].self, from: data) {
            self.bookmarks = decoded
            rebuildIndex()
        }
    }

    private func rebuildIndex() {
        var index: [String: [TrackBookmark]] = [:]
        for bm in bookmarks {
            index[bm.trackKey, default: []].append(bm)
        }
        for key in index.keys {
            index[key]?.sort { $0.timestamp < $1.timestamp }
        }
        bookmarksByTrack = index
    }

    nonisolated static func trackKey(title: String, artist: String) -> String {
        "\(title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())|\(artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
    }

    nonisolated static func formatTimestamp(_ seconds: Double) -> String {
        let clamped = max(0, Int(seconds.rounded(.down)))
        return String(format: "%d:%02d", clamped / 60, clamped % 60)
    }

    func bookmarks(forTitle title: String, artist: String) -> [TrackBookmark] {
        bookmarksByTrack[Self.trackKey(title: title, artist: artist)] ?? []
    }

    @discardableResult
    func addBookmark(title: String, artist: String, timestamp: Double, note: String = "") -> TrackBookmark? {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else { return nil }
        let cleanNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = Self.trackKey(title: trimmedTitle, artist: artist)
        let entry = TrackBookmark(
            trackKey: key,
            title: trimmedTitle,
            artist: artist.trimmingCharacters(in: .whitespacesAndNewlines),
            timestamp: max(0, timestamp),
            note: cleanNote.isEmpty ? "Moment at \(Self.formatTimestamp(timestamp))" : cleanNote
        )
        bookmarks.insert(entry, at: 0)
        var bucket = bookmarksByTrack[key] ?? []
        bucket.append(entry)
        bucket.sort { $0.timestamp < $1.timestamp }
        bookmarksByTrack[key] = bucket
        scheduleSave()
        return entry
    }

    func removeBookmark(id: UUID) {
        guard let idx = bookmarks.firstIndex(where: { $0.id == id }) else { return }
        let key = bookmarks[idx].trackKey
        bookmarks.remove(at: idx)
        bookmarksByTrack[key]?.removeAll { $0.id == id }
        if bookmarksByTrack[key]?.isEmpty == true {
            bookmarksByTrack.removeValue(forKey: key)
        }
        scheduleSave()
    }

    func replaceAllBookmarks(_ list: [TrackBookmark]) {
        bookmarks = list.sorted { $0.createdAt > $1.createdAt }
        rebuildIndex()
        scheduleSave()
    }

    private func scheduleSave() {
        saveTask?.cancel()
        guard let url = Self.storageURL else { return }
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled, let self else { return }
            let snapshot = self.bookmarks
            Task.detached(priority: .utility) {
                if let data = try? JSONEncoder().encode(snapshot) {
                    try? data.write(to: url, options: .atomic)
                }
            }
        }
    }
}
