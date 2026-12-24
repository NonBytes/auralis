import Foundation
import CryptoKit
import Combine

struct SponsorSegment: Equatable {
    let uuid: String
    let category: String
    let startTime: Double
    let endTime: Double

    var displayLabel: String {
        switch category {
        case "music_offtopic": return "Skipped non-music section"
        case "sponsor": return "Skipped sponsor"
        case "selfpromo": return "Skipped self-promotion"
        case "interaction": return "Skipped reminder"
        default: return "Skipped segment"
        }
    }
}

/// Queries SponsorBlock's privacy-preserving hash-prefix API to automatically skip
/// non-music sections (e.g. MV talking intros/outros/credits) and sponsor segments.
@MainActor
final class SponsorBlockService {
    private static let categories = ["music_offtopic", "sponsor", "selfpromo", "interaction"]

    private let playbackState: PlaybackState
    private let settings: AppSettings
    private weak var webViewController: WebViewController?

    private var segmentCache: [String: [SponsorSegment]] = [:]
    private let maxCacheEntries = 100
    private var inFlightVideoIds: Set<String> = []
    private var skippedSegmentIDsForCurrentTrack: Set<String> = []
    private var currentTrackVideoId: String = ""
    private var noticeClearTask: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()

    init(playbackState: PlaybackState, settings: AppSettings, webViewController: WebViewController) {
        self.playbackState = playbackState
        self.settings = settings
        self.webViewController = webViewController

        observePlayback()
    }

    private func observePlayback() {
        playbackState.$videoId
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] videoId in
                self?.handleVideoChanged(videoId)
            }
            .store(in: &cancellables)

        playbackState.clock.$currentTime
            .receive(on: DispatchQueue.main)
            .sink { [weak self] currentTime in
                self?.evaluateSkip(at: currentTime)
            }
            .store(in: &cancellables)
    }

    private func handleVideoChanged(_ videoId: String) {
        currentTrackVideoId = videoId
        skippedSegmentIDsForCurrentTrack.removeAll()

        guard settings.activeMusicSource == .youtubeMusic,
              settings.sponsorBlockEnabled, !videoId.isEmpty else { return }
        if segmentCache[videoId] == nil && !inFlightVideoIds.contains(videoId) {
            fetchSegments(for: videoId)
        }
    }

    private func fetchSegments(for videoId: String) {
        inFlightVideoIds.insert(videoId)

        let digest = SHA256.hash(data: Data(videoId.utf8))
        let hexHash = digest.map { String(format: "%02x", $0) }.joined()
        let hashPrefix = String(hexHash.prefix(4))

        var components = URLComponents(string: "https://sponsor.ajay.app/api/skipSegments/\(hashPrefix)")!
        components.queryItems = Self.categories.map { URLQueryItem(name: "category", value: $0) }

        guard let url = components.url else {
            inFlightVideoIds.remove(videoId)
            return
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.setValue("Auralis-macOS/1.0", forHTTPHeaderField: "User-Agent")

        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            let segments: [SponsorSegment]
            if error == nil,
               let http = response as? HTTPURLResponse,
               http.statusCode == 200,
               let data = data {
                segments = Self.parseSegments(from: data, matchingVideoId: videoId)
            } else {
                // 404 simply means no SponsorBlock segments exist for this video
                segments = []
            }

            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.inFlightVideoIds.remove(videoId)
                if self.segmentCache.count >= self.maxCacheEntries {
                    self.segmentCache.removeAll(keepingCapacity: true)
                }
                self.segmentCache[videoId] = segments
                if self.currentTrackVideoId == videoId {
                    self.evaluateSkip(at: self.playbackState.currentTime)
                }
            }
        }.resume()
    }

    private func evaluateSkip(at currentTime: Double) {
        guard settings.sponsorBlockEnabled,
              playbackState.isPlaying,
              !currentTrackVideoId.isEmpty,
              let segments = segmentCache[currentTrackVideoId],
              !segments.isEmpty else { return }

        for segment in segments {
            guard !skippedSegmentIDsForCurrentTrack.contains(segment.uuid) else { continue }
            if currentTime >= segment.startTime && currentTime < segment.endTime - 0.5 {
                skippedSegmentIDsForCurrentTrack.insert(segment.uuid)

                // If segment goes essentially to the end of the track, jump cleanly to next track or near end
                if playbackState.duration > 0 && segment.endTime >= playbackState.duration - 1.0 {
                    webViewController?.seek(to: max(0, playbackState.duration - 0.2))
                } else {
                    webViewController?.seek(to: segment.endTime)
                }

                showSkipNotice(segment.displayLabel)
                break
            }
        }
    }

    private func showSkipNotice(_ text: String) {
        noticeClearTask?.cancel()
        playbackState.skipNotice = text
        noticeClearTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            self?.playbackState.skipNotice = nil
        }
    }

    nonisolated private static func parseSegments(from data: Data, matchingVideoId: String) -> [SponsorSegment] {
        guard let jsonArray = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }

        for entry in jsonArray {
            guard let vid = entry["videoID"] as? String, vid == matchingVideoId,
                  let rawSegments = entry["segments"] as? [[String: Any]] else {
                continue
            }

            var parsed: [SponsorSegment] = []
            for seg in rawSegments {
                guard let uuid = seg["UUID"] as? String,
                      let category = seg["category"] as? String,
                      let times = seg["segment"] as? [Double],
                      times.count == 2,
                      times[1] > times[0] else {
                    continue
                }
                parsed.append(SponsorSegment(
                    uuid: uuid,
                    category: category,
                    startTime: times[0],
                    endTime: times[1]
                ))
            }
            return parsed.sorted { $0.startTime < $1.startTime }
        }

        return []
    }
}
