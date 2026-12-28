import Foundation
import Combine

/// Ear safety & listening comfort monitor:
/// 1. Optional headphone/Bluetooth maximum volume cap (soft clamp + brief notice).
/// 2. Continuous loud listening exposure guard (reminds after 60 minutes >= 80%).
@MainActor
final class SafeListeningService: ObservableObject {
    @Published private(set) var loudExposureSeconds: Double = 0
    @Published private(set) var lastAlertAt: Date = .distantPast

    private let settings: AppSettings
    private let playbackState: PlaybackState
    private let dspService: NativeAudioDSPService
    private weak var router: PlaybackRouter?
    private let onHUDNotice: (_ icon: String, _ title: String, _ subtitle: String) -> Void

    private var timer: Timer?
    private var lastClampNoticeAt: Date = .distantPast
    private var coolDownSeconds: Double = 0
    private var cancellables = Set<AnyCancellable>()

    static let defaultExposureMinutes: Int = 60

    var exposureThresholdSeconds: Double {
        Double(min(max(settings.safeExposureMinutes, 15), 120)) * 60.0
    }

    nonisolated static func isLikelyHeadphoneDevice(name: String) -> Bool {
        let lower = name.lowercased()
        let keywords = [
            "airpods", "headphone", "headset", "earbud", "earphone", "iem",
            "beats", "sony wh", "sony wf", "wh-1000", "wf-1000", "bose", "qc",
            "sennheiser", "hd ", "jabra", "momentum", "fiio", "moondrop", "dac"
        ]
        return keywords.contains { lower.contains($0) }
    }

    init(
        settings: AppSettings,
        playbackState: PlaybackState,
        dspService: NativeAudioDSPService,
        router: PlaybackRouter,
        onHUDNotice: @escaping (_ icon: String, _ title: String, _ subtitle: String) -> Void
    ) {
        self.settings = settings
        self.playbackState = playbackState
        self.dspService = dspService
        self.router = router
        self.onHUDNotice = onHUDNotice

        playbackState.$volume
            .receive(on: DispatchQueue.main)
            .sink { [weak self] vol in
                self?.enforceCapIfNeeded(volume: vol)
            }
            .store(in: &cancellables)

        Publishers.CombineLatest(settings.$safeListeningEnabled, settings.$safeVolumeCapEnabled)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] guardOn, capOn in
                guard let self else { return }
                if guardOn || capOn {
                    self.startTimer()
                    self.enforceCapIfNeeded(volume: self.playbackState.volume)
                } else {
                    self.stopTimer()
                }
            }
            .store(in: &cancellables)
    }

    var exposureMinutes: Int {
        Int(loudExposureSeconds / 60.0)
    }

    var isHeadphoneOutputActive: Bool {
        dspService.currentOutputIsLikelyHeadphone()
    }

    func resetExposureCounter() {
        loudExposureSeconds = 0
        coolDownSeconds = 0
    }

    private func enforceCapIfNeeded(volume: Double) {
        guard settings.safeVolumeCapEnabled,
              !playbackState.isMuted,
              isHeadphoneOutputActive else { return }
        let cap = min(max(settings.safeMaxVolumePercent, 40), 100)
        if volume > cap + 0.5 {
            router?.setVolume(cap)
            let now = Date()
            if now.timeIntervalSince(lastClampNoticeAt) > 6.0 {
                lastClampNoticeAt = now
                onHUDNotice("ear.badge.checkmark", "Safe Volume Cap", "Limited to \(Int(round(cap)))% on \(dspService.currentOutputDeviceName)")
            }
        }
    }

    private func startTimer() {
        guard timer == nil else { return }
        let t = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.sampleExposure(deltaSeconds: 5.0)
            }
        }
        t.tolerance = 1.0
        timer = t
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func sampleExposure(deltaSeconds: Double) {
        if settings.safeVolumeCapEnabled {
            enforceCapIfNeeded(volume: playbackState.volume)
        }
        guard settings.safeListeningEnabled else { return }
        let loudNow = playbackState.isPlaying && !playbackState.isMuted && playbackState.volume >= 80 && isHeadphoneOutputActive
        if loudNow {
            loudExposureSeconds += deltaSeconds
            coolDownSeconds = 0
            if loudExposureSeconds >= exposureThresholdSeconds,
               Date().timeIntervalSince(lastAlertAt) >= 1800 {
                lastAlertAt = Date()
                onHUDNotice("ear.trianglebadge.exclamationmark", "Safe Listening Reminder", "\(exposureMinutes) min at ≥80% (limit \(settings.safeExposureMinutes)m) — consider lowering volume or resting ears")
            }
        } else {
            coolDownSeconds += deltaSeconds
            if coolDownSeconds >= 300 {
                loudExposureSeconds = max(0, loudExposureSeconds - deltaSeconds * 2)
            }
        }
    }
}
