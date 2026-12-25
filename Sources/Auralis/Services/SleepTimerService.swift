import Foundation
import Combine

enum SleepTimerMode: Equatable {
    case off
    case countdown(endDate: Date)
    case endOfTrack(trackIdentifier: String)
    case afterTracks(remaining: Int, lastTrackKey: String)
}

@MainActor
final class SleepTimerService: ObservableObject {
    @Published private(set) var mode: SleepTimerMode = .off
    @Published private(set) var remainingSeconds: Int = 0
    @Published var sleepMacWhenDone: Bool = false

    private let playbackState: PlaybackState
    private weak var router: PlaybackRouter?
    private var tickTimer: Timer?
    private var lastTriggerStamp: Date = .distantPast
    private var trackObserver: AnyCancellable?

    var isActive: Bool {
        mode != .off
    }

    var isEndOfTrack: Bool {
        if case .endOfTrack = mode { return true }
        return false
    }

    var remainingTrackCount: Int? {
        if case let .afterTracks(remaining, _) = mode { return remaining }
        return nil
    }

    var statusLabel: String? {
        switch mode {
        case .off:
            return nil
        case .endOfTrack:
            return "End of track"
        case let .afterTracks(remaining, _):
            return remaining == 1 ? "After 1 track" : "After \(remaining) tracks"
        case .countdown:
            let mins = remainingSeconds / 60
            let secs = remainingSeconds % 60
            return String(format: "%d:%02d", mins, secs)
        }
    }

    init(playbackState: PlaybackState, router: PlaybackRouter) {
        self.playbackState = playbackState
        self.router = router
    }

    func startCountdown(minutes: Int) {
        guard minutes > 0 else {
            cancel()
            return
        }
        stopTrackObserver()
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
        startTrackObserverIfNeeded()
    }

    func startAfterTracks(_ count: Int) {
        guard count > 0 else {
            cancel()
            return
        }
        if count == 1 {
            startEndOfTrack()
            return
        }
        mode = .afterTracks(remaining: count, lastTrackKey: currentTrackKey())
        remainingSeconds = 0
        stopTicking()
        startTrackObserverIfNeeded()
    }

    func cancel() {
        mode = .off
        remainingSeconds = 0
        stopTicking()
        stopTrackObserver()
    }

    private func currentTrackKey() -> String {
        playbackState.videoId.isEmpty ? "\(playbackState.title)|\(playbackState.artist)" : playbackState.videoId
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

    private func stopTrackObserver() {
        trackObserver?.cancel()
        trackObserver = nil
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

    /// Only subscribes to playback clock ticks when a track-based sleep timer is actually armed.
    private func startTrackObserverIfNeeded() {
        guard trackObserver == nil else { return }
        trackObserver = Publishers.CombineLatest4(
            playbackState.$videoId,
            playbackState.$title,
            playbackState.clock.$currentTime,
            playbackState.clock.$duration
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _, _, currentTime, duration in
            guard let self else { return }
            let newKey = self.currentTrackKey()

            switch self.mode {
            case let .endOfTrack(initialKey):
                if !initialKey.isEmpty && !newKey.isEmpty && newKey != initialKey {
                    self.triggerSleep()
                    return
                }
                if duration > 3 && currentTime >= duration - 1.2 && self.playbackState.isPlaying {
                    self.triggerSleep()
                }
            case let .afterTracks(remaining, lastKey):
                guard !lastKey.isEmpty, !newKey.isEmpty, newKey != lastKey else { return }
                guard Date().timeIntervalSince(self.lastTriggerStamp) > 2.0 else { return }
                self.lastTriggerStamp = Date()
                let nextRemaining = remaining - 1
                if nextRemaining <= 1 {
                    self.mode = .endOfTrack(trackIdentifier: newKey)
                } else {
                    self.mode = .afterTracks(remaining: nextRemaining, lastTrackKey: newKey)
                }
            case .off, .countdown:
                self.stopTrackObserver()
            }
        }
    }

    private func triggerSleep() {
        let shouldSleepMac = sleepMacWhenDone
        cancel()
        router?.fadeOutAndPause(durationMs: 4500)
        if shouldSleepMac {
            Task {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
                proc.arguments = ["sleepnow"]
                try? proc.run()
            }
        }
    }
}
