import Foundation
import Combine

/// Lets users mark an A–B section on the current track and loop it seamlessly (great with Speed 0.75x).
@MainActor
final class ABLoopService: ObservableObject {
    @Published var pointA: Double? = nil
    @Published var pointB: Double? = nil

    var isLooping: Bool {
        guard let a = pointA, let b = pointB else { return false }
        return b > a + 0.5
    }

    var statusLabel: String? {
        if let a = pointA, let b = pointB, b > a + 0.5 {
            return "\(PlaybackState.formatTime(a)) → \(PlaybackState.formatTime(b))"
        }
        if let a = pointA {
            return "A: \(PlaybackState.formatTime(a)) → …"
        }
        return nil
    }

    private let playbackState: PlaybackState
    private weak var router: PlaybackRouter?
    private var lastTrackKey: String = ""
    private var lastSeekAt: Date = .distantPast
    private var cancellables = Set<AnyCancellable>()

    init(playbackState: PlaybackState, router: PlaybackRouter) {
        self.playbackState = playbackState
        self.router = router
        observePlayback()
    }

    func setPointA() {
        guard playbackState.hasTrack, playbackState.duration > 1 else { return }
        let now = playbackState.currentTime
        pointA = now
        if let b = pointB, b <= now + 0.5 {
            pointB = nil
        }
    }

    func setPointB() {
        guard playbackState.hasTrack, playbackState.duration > 1 else { return }
        let now = playbackState.currentTime
        if let a = pointA {
            if now > a + 0.5 {
                pointB = now
                router?.seek(to: a)
                lastSeekAt = Date()
            } else if a > 0.5 {
                // If user marked B earlier than A, swap cleanly
                pointB = a
                pointA = now
                router?.seek(to: now)
                lastSeekAt = Date()
            }
        } else {
            pointA = 0
            if now > 0.5 {
                pointB = now
                router?.seek(to: 0)
                lastSeekAt = Date()
            }
        }
    }

    func toggleOrAdvance() {
        if pointA == nil {
            setPointA()
        } else if pointB == nil {
            setPointB()
        } else {
            clear()
        }
    }

    func clear() {
        pointA = nil
        pointB = nil
    }

    private func observePlayback() {
        Publishers.CombineLatest(playbackState.$videoId, playbackState.$title)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] vid, title in
                guard let self = self else { return }
                let key = vid.isEmpty ? title : vid
                if !self.lastTrackKey.isEmpty && key != self.lastTrackKey {
                    self.clear()
                }
                self.lastTrackKey = key
            }
            .store(in: &cancellables)

        playbackState.clock.$currentTime
            .receive(on: DispatchQueue.main)
            .sink { [weak self] currentTime in
                guard let self = self,
                      self.playbackState.isPlaying,
                      let a = self.pointA,
                      let b = self.pointB,
                      b > a + 0.5 else { return }

                if currentTime >= b && Date().timeIntervalSince(self.lastSeekAt) > 0.6 {
                    self.lastSeekAt = Date()
                    self.router?.seek(to: a)
                }
            }
            .store(in: &cancellables)
    }
}
