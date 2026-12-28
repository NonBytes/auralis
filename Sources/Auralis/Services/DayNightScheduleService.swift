import Foundation
import Combine

/// Automatically switches between Night and Day listening profiles on a user-configured hourly schedule.
/// Runs a lightweight 60s check with zero network access and zero background CPU overhead.
@MainActor
final class DayNightScheduleService: ObservableObject {
    @Published private(set) var isCurrentlyNightWindow: Bool = false

    private weak var settings: AppSettings?
    private weak var moodModeService: MoodModeService?
    private var onHUDNotice: ((_ icon: String, _ title: String, _ subtitle: String) -> Void)?
    private var timer: Timer?
    private var cancellables = Set<AnyCancellable>()
    private var hasEvaluatedSinceEnable = false
    private var previousNightState: Bool = false
    private var wasScheduleEnabled: Bool = false

    /// Returns true if `hour` (0...23) falls inside the `[startHour, endHour)` window.
    /// Correctly handles overnight wrap-around (e.g., 22 -> 7) and same-day windows (e.g., 13 -> 17).
    nonisolated static func isNightWindow(hour: Int, startHour: Int, endHour: Int) -> Bool {
        let h = ((hour % 24) + 24) % 24
        let start = ((startHour % 24) + 24) % 24
        let end = ((endHour % 24) + 24) % 24
        guard start != end else { return false }
        if start < end {
            return h >= start && h < end
        } else {
            return h >= start || h < end
        }
    }

    func attach(
        settings: AppSettings,
        moodModeService: MoodModeService,
        onHUDNotice: @escaping (_ icon: String, _ title: String, _ subtitle: String) -> Void
    ) {
        self.settings = settings
        self.moodModeService = moodModeService
        self.onHUDNotice = onHUDNotice

        cancellables.removeAll()
        wasScheduleEnabled = settings.dayNightScheduleEnabled

        Publishers.CombineLatest4(
            settings.$dayNightScheduleEnabled,
            settings.$dayNightStartHour,
            settings.$dayNightEndHour,
            Publishers.CombineLatest(settings.$dayNightMoodID, settings.$daytimeMoodID)
        )
        .dropFirst()
        .receive(on: DispatchQueue.main)
        .sink { [weak self] enabled, _, _, _ in
            guard let self else { return }
            let justEnabled = enabled && !self.wasScheduleEnabled
            self.wasScheduleEnabled = enabled
            if enabled {
                if justEnabled { self.hasEvaluatedSinceEnable = false }
                self.startTimer()
                self.evaluateNow(applyChanges: true)
            } else {
                self.stopTimer()
                self.hasEvaluatedSinceEnable = false
                self.updateWindowFlag()
            }
        }
        .store(in: &cancellables)

        updateWindowFlag()
        if settings.dayNightScheduleEnabled {
            startTimer()
            evaluateNow(applyChanges: true)
        }
    }

    private func updateWindowFlag(now: Date = Date()) {
        guard let settings else { return }
        let hour = Calendar.current.component(.hour, from: now)
        isCurrentlyNightWindow = Self.isNightWindow(
            hour: hour,
            startHour: settings.dayNightStartHour,
            endHour: settings.dayNightEndHour
        )
    }

    func evaluateNow(applyChanges: Bool, now: Date = Date()) {
        guard let settings else { return }
        updateWindowFlag(now: now)
        let inNight = isCurrentlyNightWindow

        guard applyChanges && settings.dayNightScheduleEnabled else { return }
        let transitioned = !hasEvaluatedSinceEnable || (inNight != previousNightState)
        hasEvaluatedSinceEnable = true
        previousNightState = inNight
        guard transitioned else { return }

        if inNight {
            applyNightProfile(settings: settings)
        } else {
            applyDayProfile(settings: settings)
        }
    }

    private func applyNightProfile(settings: AppSettings) {
        guard let moodModeService else { return }
        if let mood = moodModeService.allMoods.first(where: { $0.id == settings.dayNightMoodID }) {
            moodModeService.apply(mood)
        } else {
            settings.nightModeEnabled = true
            settings.roomCondition = .quietNight
            settings.iso226Enabled = true
            settings.iso226VolumeLinked = true
            onHUDNotice?("moon.stars.fill", "Auto Night Schedule", "Switched to quiet night listening")
        }
    }

    private func applyDayProfile(settings: AppSettings) {
        let dayID = settings.daytimeMoodID.trimmingCharacters(in: .whitespacesAndNewlines)
        if !dayID.isEmpty,
           let moodModeService,
           let mood = moodModeService.allMoods.first(where: { $0.id == dayID }) {
            moodModeService.apply(mood)
        } else {
            settings.nightModeEnabled = false
            if settings.roomCondition == .quietNight {
                settings.roomCondition = .neutral
            }
            settings.iso226VolumeLinked = false
            settings.safeExposureMinutes = SafeListeningService.defaultExposureMinutes
            onHUDNotice?("sun.max.fill", "Auto Day Schedule", "Returned to daytime listening profile")
        }
    }

    private func startTimer() {
        guard timer == nil else { return }
        let t = Timer.scheduledTimer(withTimeInterval: 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.evaluateNow(applyChanges: true)
            }
        }
        t.tolerance = 10.0
        timer = t
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }
}
