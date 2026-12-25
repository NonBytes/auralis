import Foundation
import AppKit
import Combine

enum LikeStatus: String, Equatable {
    case like = "LIKE"
    case dislike = "DISLIKE"
    case indifferent = "INDIFFERENT"
}

/// Isolated high-frequency playback clock (~3 Hz) so observing `PlaybackState`
/// for track metadata never triggers full-window SwiftUI re-renders on every tick.
@MainActor
final class PlaybackClock: ObservableObject {
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0

    var progress: Double {
        guard duration > 0 else { return 0 }
        return min(max(currentTime / duration, 0), 1)
    }
}

@MainActor
final class PlaybackState: ObservableObject {
    let clock = PlaybackClock()

    @Published var hasTrack: Bool = false
    @Published var videoId: String = ""
    @Published var title: String = "YouTube Music"
    @Published var artist: String = "Not Playing"
    @Published var album: String = ""
    @Published var artworkURL: String = ""
    @Published var artworkImage: NSImage? = nil
    @Published var isPlaying: Bool = false
    @Published var volume: Double = 100
    @Published var isMuted: Bool = false
    @Published var likeStatus: LikeStatus = .indifferent
    @Published var isLoading: Bool = true
    @Published var canGoBack: Bool = false
    @Published var canGoForward: Bool = false
    @Published var skipNotice: String? = nil
    @Published var audioFormatLabel: String = ""

    var currentTime: Double { clock.currentTime }
    var duration: Double { clock.duration }

    private var lastLoadedArtworkURL: String = ""
    private var artworkTask: URLSessionDataTask?
    private let artworkCache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 32
        return c
    }()

    var progress: Double { clock.progress }

    /// Updates only properties whose values actually changed, preventing unnecessary SwiftUI & Combine cascades.
    func update(from payload: [String: Any]) {
        if let newHasTrack = payload["hasTrack"] as? Bool, newHasTrack != hasTrack {
            hasTrack = newHasTrack
        }
        if let newVideoId = payload["videoId"] as? String, newVideoId != videoId {
            videoId = newVideoId
        }

        let resolvedTitle: String
        if let rawTitle = payload["title"] as? String, !rawTitle.isEmpty {
            resolvedTitle = rawTitle
        } else {
            resolvedTitle = hasTrack ? title : "YouTube Music"
        }
        if resolvedTitle != title {
            title = resolvedTitle
        }

        let resolvedArtist: String
        if let rawArtist = payload["artist"] as? String, !rawArtist.isEmpty {
            resolvedArtist = rawArtist
        } else {
            resolvedArtist = hasTrack ? artist : "Not Playing"
        }
        if resolvedArtist != artist {
            artist = resolvedArtist
        }

        if let newFormat = payload["audioFormatLabel"] as? String {
            if newFormat != audioFormatLabel { audioFormatLabel = newFormat }
        } else if !hasTrack && !audioFormatLabel.isEmpty {
            audioFormatLabel = ""
        }
        if let newAlbum = payload["album"] as? String, newAlbum != album {
            album = newAlbum
        }
        if let newPlaying = payload["isPlaying"] as? Bool, newPlaying != isPlaying {
            isPlaying = newPlaying
        }
        if let newTime = payload["currentTime"] as? Double, newTime.isFinite {
            let clamped = max(0, newTime)
            if abs(clamped - clock.currentTime) >= 0.2 {
                clock.currentTime = clamped
            }
        }
        if let newDuration = payload["duration"] as? Double, newDuration.isFinite {
            let clamped = max(0, newDuration)
            if abs(clamped - clock.duration) >= 0.5 {
                clock.duration = clamped
            }
        }
        if let newVolume = payload["volume"] as? Double, newVolume.isFinite {
            let clamped = min(max(newVolume, 0), 100)
            if abs(clamped - volume) >= 0.5 {
                volume = clamped
            }
        }
        if let newMuted = payload["isMuted"] as? Bool, newMuted != isMuted {
            isMuted = newMuted
        }
        if let likeRaw = payload["likeStatus"] as? String,
           let newStatus = LikeStatus(rawValue: likeRaw),
           newStatus != likeStatus {
            likeStatus = newStatus
        }
        if let urlStr = payload["artworkURL"] as? String {
            if urlStr != artworkURL {
                artworkURL = urlStr
            }
            fetchArtworkIfNeeded(urlStr)
        }
    }

    private func fetchArtworkIfNeeded(_ urlString: String) {
        guard !urlString.isEmpty else {
            if !lastLoadedArtworkURL.isEmpty {
                lastLoadedArtworkURL = ""
                if artworkImage != nil { artworkImage = nil }
            }
            return
        }
        guard urlString != lastLoadedArtworkURL else { return }
        lastLoadedArtworkURL = urlString

        if let cached = artworkCache.object(forKey: urlString as NSString) {
            artworkImage = cached
            return
        }

        artworkTask?.cancel()
        guard let url = URL(string: urlString) else { return }

        artworkTask = URLSession.shared.dataTask(with: url) { [weak self] data, _, error in
            guard error == nil, let data = data, let image = NSImage(data: data) else { return }
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.artworkCache.setObject(image, forKey: urlString as NSString)
                if self.artworkURL == urlString {
                    self.artworkImage = image
                }
            }
        }
        artworkTask?.resume()
    }

    static func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "0:00" }
        let totalSeconds = Int(seconds)
        let hours = totalSeconds / 3600
        let mins = (totalSeconds % 3600) / 60
        let secs = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, mins, secs)
        }
        return String(format: "%d:%02d", mins, secs)
    }
}
