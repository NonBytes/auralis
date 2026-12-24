import Foundation
import Combine

enum SleepTimerMode: Equatable {
    case off
    case countdown(endDate: Date)
    case endOfTrack(trackIdentifier: String)
}

@MainActor
final class SleepTimerService: ObservableObject {
    @Published private(set) var mode: SleepTimerMode = .off
    @Published private(set) var remainingSeconds: Int = 0

    private let playbackState: PlaybackState
    private weak var router: PlaybackRouter?
    private var tickTimer: Timer?
    private var cancellables = Set<AnyCancellable>()

    var isActive: Bool {
        mode != .off
    }

    var isEndOfTrack: Bool {
        if case .endOfTrack = mode { return true }
        return false
    }

    var statusLabel: String? {
        switch mode {
        case .off:
            return nil
        case .endOfTrack:
            return "End of track"
        case .countdown:
            let mins = remainingSeconds / 60
            let secs = remainingSeconds % 60
            return String(format: "%d:%02d", mins, secs)
        }
    }

    init(playbackState: PlaybackState, router: PlaybackRouter) {
        self.playbackState = playbackState
        self.router = router
        observePlaybackForEndOfTrack()
    }

    func startCountdown(minutes: Int) {
        guard minutes > 0 else {
            cancel()
            return
        }
        let endDate = Date().addingTimeInterval(TimeInterval(minutes * 60))
        mode = .countdown(endDate: endDate)
        remainingSeconds = minutes * 60
        startTicking()
    }

    func startEndOfTrack() {
        let trackId = currentTrackKey()
        mode = .endOfTrack(trackIdentifier: trackId)
        remainingSeconds = 0
        stopTicking()
    }

    func cancel() {
        mode = .off
        remainingSeconds = 0
        stopTicking()
    }

    private func currentTrackKey() -> String {
        let id = playbackState.videoId.isEmpty ? "\(playbackState.title)|\(playbackState.artist)" : playbackState.videoId
        return id
    }

    private func startTicking() {
        stopTicking()
        tickTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.handleTick()
            }
        }
        tickTimer?.tolerance = 0.15
    }

    private func stopTicking() {
        tickTimer?.invalidate()
        tickTimer = nil
    }

    private func handleTick() {
        guard case let .countdown(endDate) = mode else {
            stopTicking()
            return
        }
        let remaining = Int(ceil(endDate.timeIntervalSinceNow))
        if remaining <= 0 {
            triggerSleep()
        } else {
            remainingSeconds = remaining
        }
    }

    private func observePlaybackForEndOfTrack() {
        Publishers.CombineLatest4(
            playbackState.$videoId,
            playbackState.$title,
            playbackState.clock.$currentTime,
            playbackState.clock.$duration
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _, _, currentTime, duration in
            guard let self = self,
                  case let .endOfTrack(initialKey) = self.mode else { return }

            let newKey = self.currentTrackKey()
            // 1. Track switched to next song
            if !initialKey.isEmpty && !newKey.isEmpty && newKey != initialKey {
                self.triggerSleep()
                return
            }
            // 2. Current track reached its final second
            if duration > 3 && currentTime >= duration - 1.2 && self.playbackState.isPlaying {
                self.triggerSleep()
            }
        }
        .store(in: &cancellables)
    }

    private func triggerSleep() {
        cancel()
        router?.fadeOutAndPause(durationMs: 4500)
    }
}
