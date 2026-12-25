import Foundation
import Combine

enum FocusPhase: Equatable {
    case idle
    case focus(endDate: Date, breakMinutes: Int)
    case shortBreak(endDate: Date, focusMinutes: Int)
}

enum FocusPreset: String, CaseIterable, Identifiable {
    case classic = "25 / 5"
    case deepWork = "50 / 10"
    case sprint = "15 / 3"

    var id: String { rawValue }

    var focusMinutes: Int {
        switch self {
        case .classic: return 25
        case .deepWork: return 50
        case .sprint: return 15
        }
    }

    var breakMinutes: Int {
        switch self {
        case .classic: return 5
        case .deepWork: return 10
        case .sprint: return 3
        }
    }
}

/// Focus / Pomodoro music timer with smooth Hi-Fi fade-out on Focus completion and Notch HUD alerts.
@MainActor
final class FocusTimerService: ObservableObject {
    @Published private(set) var phase: FocusPhase = .idle
    @Published private(set) var remainingSeconds: Int = 0
    @Published private(set) var completedSessionsToday: Int = 0
    @Published var autoResumeAfterBreak: Bool = true

    private weak var router: PlaybackRouter?
    private weak var settings: AppSettings?
    private weak var ambientService: AmbientSoundService?
    private weak var peqStore: PEQStore?
    private weak var dspService: NativeAudioDSPService?
    private let onHUDNotice: (_ icon: String, _ title: String, _ subtitle: String) -> Void
    private var tickTimer: Timer?
    private var didAutoStartAmbient: Bool = false
    private var savedPEQBeforeFocus: (profile: PEQProfile, wasEnabled: Bool)?

    var isActive: Bool { phase != .idle }

    var isFocusing: Bool {
        if case .focus = phase { return true }
        return false
    }

    var shortLabel: String? {
        switch phase {
        case .idle: return nil
        case .focus:
            return "Focus \(formattedRemaining)"
        case .shortBreak:
            return "Break \(formattedRemaining)"
        }
    }

    var formattedRemaining: String {
        let mins = remainingSeconds / 60
        let secs = remainingSeconds % 60
        return String(format: "%d:%02d", mins, secs)
    }

    init(
        router: PlaybackRouter,
        onHUDNotice: @escaping (_ icon: String, _ title: String, _ subtitle: String) -> Void
    ) {
        self.router = router
        self.onHUDNotice = onHUDNotice
    }

    func attachAutoFocusHooks(
        settings: AppSettings,
        ambientService: AmbientSoundService,
        peqStore: PEQStore,
        dspService: NativeAudioDSPService
    ) {
        self.settings = settings
        self.ambientService = ambientService
        self.peqStore = peqStore
        self.dspService = dspService
    }

    func startFocus(preset: FocusPreset) {
        startFocus(focusMinutes: preset.focusMinutes, breakMinutes: preset.breakMinutes)
    }

    func startFocus(focusMinutes: Int, breakMinutes: Int) {
        let end = Date().addingTimeInterval(TimeInterval(focusMinutes * 60))
        phase = .focus(endDate: end, breakMinutes: breakMinutes)
        remainingSeconds = focusMinutes * 60
        applyAutoFocusEffects()
        startTicking()
        onHUDNotice("timer", "Focus Started (\(focusMinutes)m)", "Music will gently fade out when complete")
    }

    func startBreak(minutes: Int, nextFocusMinutes: Int) {
        restoreAutoFocusEffects()
        let end = Date().addingTimeInterval(TimeInterval(minutes * 60))
        phase = .shortBreak(endDate: end, focusMinutes: nextFocusMinutes)
        remainingSeconds = minutes * 60
        startTicking()
    }

    func cancel() {
        restoreAutoFocusEffects()
        phase = .idle
        remainingSeconds = 0
        stopTicking()
    }

    private func applyAutoFocusEffects() {
        guard let settings else { return }
        if settings.focusAutoAmbientEnabled, let ambientService {
            let sceneID = settings.focusAmbientSceneID
            if let scene = AmbientScene.presets.first(where: { $0.id == sceneID }) {
                ambientService.applyScene(scene)
                didAutoStartAmbient = true
            } else if let custom = ambientService.customPresets.first(where: { $0.id.uuidString == sceneID }) {
                ambientService.applyCustomPreset(custom)
                didAutoStartAmbient = true
            } else if let fallback = AmbientScene.presets.first {
                ambientService.applyScene(fallback)
                didAutoStartAmbient = true
            }
        }
        if settings.focusWarmEQEnabled, let peqStore {
            if savedPEQBeforeFocus == nil {
                savedPEQBeforeFocus = (peqStore.activeProfile, peqStore.isEnabled)
            }
            if let warm = SimpleEQPreset.all.first(where: { $0.name.localizedCaseInsensitiveContains("Warm") }) {
                let sr = dspService?.liveSampleRate ?? 48_000
                peqStore.activeProfile = warm.makeProfile(sampleRate: sr)
                peqStore.isEnabled = true
            }
        }
    }

    private func restoreAutoFocusEffects() {
        if didAutoStartAmbient {
            didAutoStartAmbient = false
            ambientService?.stopAll()
        }
        if let saved = savedPEQBeforeFocus, let peqStore {
            savedPEQBeforeFocus = nil
            peqStore.activeProfile = saved.profile
            peqStore.isEnabled = saved.wasEnabled
        }
    }

    private func startTicking() {
        stopTicking()
        let t = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.handleTick()
            }
        }
        t.tolerance = 0.15
        tickTimer = t
    }

    private func stopTicking() {
        tickTimer?.invalidate()
        tickTimer = nil
    }

    private func handleTick() {
        switch phase {
        case .idle:
            stopTicking()

        case .focus(let endDate, let breakMins):
            let rem = Int(ceil(endDate.timeIntervalSinceNow))
            if rem <= 0 {
                completedSessionsToday += 1
                router?.fadeOutAndPause(durationMs: 4500)
                onHUDNotice("checkmark.seal.fill", "Focus Complete!", "Session #\(completedSessionsToday) done — \(breakMins)m break started")
                startBreak(minutes: breakMins, nextFocusMinutes: breakMins * 5)
            } else {
                remainingSeconds = rem
            }

        case .shortBreak(let endDate, _):
            let rem = Int(ceil(endDate.timeIntervalSinceNow))
            if rem <= 0 {
                cancel()
                if autoResumeAfterBreak {
                    router?.play()
                }
                onHUDNotice("sparkles", "Break Over — Ready to Focus!", autoResumeAfterBreak ? "Resumed playback" : "Start next session anytime")
            } else {
                remainingSeconds = rem
            }
        }
    }
}
