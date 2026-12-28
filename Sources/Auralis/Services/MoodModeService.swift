import Foundation
import Combine

/// 1-click macro combining EQ preset, Night Mode, Spatial Audio, Crossfeed, and Ambient scene.
struct MoodMode: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var icon: String
    var eqPresetName: String?
    var nightModeEnabled: Bool
    var spatialMode: SpatialAudioMode
    var crossfeedMode: CrossfeedMode
    var ambientSceneID: String?
    var ambientLevels: [String: Double]? = nil
    var roomCondition: RoomCondition? = nil
    var safeExposureMinutes: Int? = nil
    var iso226VolumeLinked: Bool? = nil
    var isBuiltIn: Bool = false

    static let builtIns: [MoodMode] = [
        MoodMode(
            id: "coding",
            name: "Coding",
            icon: "chevron.left.forwardslash.chevron.right",
            eqPresetName: "Warm",
            nightModeEnabled: false,
            spatialMode: .off,
            crossfeedMode: .light,
            ambientSceneID: "focus-rain",
            isBuiltIn: true
        ),
        MoodMode(
            id: "late-night",
            name: "Late Night",
            icon: "moon.stars.fill",
            eqPresetName: "Vocal",
            nightModeEnabled: true,
            spatialMode: .off,
            crossfeedMode: .light,
            ambientSceneID: "cozy-night",
            roomCondition: .quietNight,
            iso226VolumeLinked: true,
            isBuiltIn: true
        ),
        MoodMode(
            id: "anti-fatigue",
            name: "Anti-Fatigue",
            icon: "ear.badge.checkmark",
            eqPresetName: "Warm",
            nightModeEnabled: false,
            spatialMode: .off,
            crossfeedMode: .light,
            ambientSceneID: nil,
            roomCondition: .warmRelax,
            safeExposureMinutes: 35,
            isBuiltIn: true
        ),
        MoodMode(
            id: "voice",
            name: "Podcast",
            icon: "mic.fill",
            eqPresetName: "Vocal",
            nightModeEnabled: true,
            spatialMode: .off,
            crossfeedMode: .off,
            ambientSceneID: nil,
            isBuiltIn: true
        ),
        MoodMode(
            id: "cinema",
            name: "Cinema",
            icon: "sparkles.tv",
            eqPresetName: "Bass Boost",
            nightModeEnabled: false,
            spatialMode: .cinema,
            crossfeedMode: .off,
            ambientSceneID: nil,
            isBuiltIn: true
        )
    ]
}

@MainActor
final class MoodModeService: ObservableObject {
    @Published private(set) var activeMoodID: String? = nil
    @Published private(set) var customMoods: [MoodMode] = []

    private let fileURL: URL?
    private weak var settings: AppSettings?
    private weak var peqStore: PEQStore?
    private weak var dspService: NativeAudioDSPService?
    private weak var ambientService: AmbientSoundService?
    private var onHUDNotice: ((_ icon: String, _ title: String, _ subtitle: String) -> Void)?

    var allMoods: [MoodMode] {
        MoodMode.builtIns + customMoods
    }

    init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            let dir = appSupport?.appendingPathComponent("Auralis", isDirectory: true)
            if let dir {
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            }
            self.fileURL = dir?.appendingPathComponent("moodModes.json")
        }
        loadCustomMoods()
    }

    func attach(
        settings: AppSettings,
        peqStore: PEQStore,
        dspService: NativeAudioDSPService,
        ambientService: AmbientSoundService,
        onHUDNotice: @escaping (_ icon: String, _ title: String, _ subtitle: String) -> Void
    ) {
        self.settings = settings
        self.peqStore = peqStore
        self.dspService = dspService
        self.ambientService = ambientService
        self.onHUDNotice = onHUDNotice
    }

    func apply(_ mood: MoodMode) {
        guard let settings, let peqStore else { return }
        settings.nightModeEnabled = mood.nightModeEnabled
        settings.spatialAudioMode = mood.spatialMode
        settings.crossfeedMode = mood.crossfeedMode
        settings.roomCondition = mood.roomCondition ?? .neutral
        if let mins = mood.safeExposureMinutes {
            settings.safeExposureMinutes = min(max(mins, 15), 120)
        }
        if let linked = mood.iso226VolumeLinked {
            settings.iso226VolumeLinked = linked
            if linked { settings.iso226Enabled = true }
        }

        if let presetName = mood.eqPresetName {
            if let simple = SimpleEQPreset.all.first(where: { $0.name.localizedCaseInsensitiveContains(presetName) }) {
                let sr = dspService?.liveSampleRate ?? 48_000
                peqStore.activeProfile = simple.makeProfile(sampleRate: sr)
                peqStore.isEnabled = true
            } else if let custom = peqStore.allProfiles.first(where: { $0.name.localizedCaseInsensitiveContains(presetName) }) {
                peqStore.selectProfile(custom)
                peqStore.isEnabled = true
            }
        }

        if let ambientService {
            if let customLevels = mood.ambientLevels, !customLevels.isEmpty {
                for ch in AmbientChannel.allCases {
                    ambientService.setLevel(customLevels[ch.rawValue] ?? 0, for: ch)
                }
            } else if let sid = mood.ambientSceneID {
                if let scene = AmbientScene.presets.first(where: { $0.id == sid || $0.name.localizedCaseInsensitiveContains(sid) }) {
                    ambientService.applyScene(scene)
                } else if let custom = ambientService.customPresets.first(where: { $0.id.uuidString == sid || $0.name.localizedCaseInsensitiveContains(sid) }) {
                    ambientService.applyCustomPreset(custom)
                }
            } else {
                ambientService.stopAll()
            }
        }

        activeMoodID = mood.id
        var summary: [String] = []
        if let eq = mood.eqPresetName { summary.append(eq) }
        if mood.nightModeEnabled { summary.append("Night Mode") }
        if let rc = mood.roomCondition, rc != .neutral { summary.append(rc.shortLabel) }
        if mood.iso226VolumeLinked == true { summary.append("Auto ISO-226") }
        if let mins = mood.safeExposureMinutes { summary.append("Rest \(mins)m") }
        if mood.spatialMode != .off { summary.append(mood.spatialMode.displayName) }
        if let sid = mood.ambientSceneID,
           let sName = AmbientScene.presets.first(where: { $0.id == sid })?.name {
            summary.append(sName)
        }
        onHUDNotice?(mood.icon, "Mood → \(mood.name)", summary.isEmpty ? "Applied" : summary.joined(separator: " • "))
    }

    func apply(query: String) -> MoodMode? {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return nil }
        guard let match = allMoods.first(where: { $0.id.lowercased() == q || $0.name.lowercased().contains(q) }) else {
            return nil
        }
        apply(match)
        return match
    }

    @discardableResult
    func saveCurrentAsCustomMood(name: String, icon: String = "sparkles") -> MoodMode? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let settings, let peqStore else { return nil }
        var capturedLevels: [String: Double]? = nil
        if let ambientService, ambientService.isPlaying, ambientService.activeCount > 0 {
            var map: [String: Double] = [:]
            for ch in AmbientChannel.allCases {
                let v = ambientService.level(for: ch)
                if v > 0.01 { map[ch.rawValue] = v }
            }
            if !map.isEmpty { capturedLevels = map }
        }
        let mood = MoodMode(
            id: "custom-\(UUID().uuidString)",
            name: trimmed,
            icon: icon,
            eqPresetName: peqStore.isEnabled ? peqStore.activeProfile.name : nil,
            nightModeEnabled: settings.nightModeEnabled,
            spatialMode: settings.spatialAudioMode,
            crossfeedMode: settings.crossfeedMode,
            ambientSceneID: nil,
            ambientLevels: capturedLevels,
            roomCondition: settings.roomCondition,
            safeExposureMinutes: settings.safeExposureMinutes,
            iso226VolumeLinked: settings.iso226VolumeLinked,
            isBuiltIn: false
        )
        customMoods.append(mood)
        activeMoodID = mood.id
        saveCustomMoods()
        return mood
    }

    func deleteCustomMood(id: String) {
        customMoods.removeAll { $0.id == id }
        if activeMoodID == id { activeMoodID = nil }
        saveCustomMoods()
    }

    private func loadCustomMoods() {
        guard let url = fileURL,
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([MoodMode].self, from: data) else { return }
        customMoods = decoded
    }

    private func saveCustomMoods() {
        guard let url = fileURL else { return }
        if let data = try? JSONEncoder().encode(customMoods) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
