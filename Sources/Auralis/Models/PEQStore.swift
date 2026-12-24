import Foundation
import Combine

struct DevicePEQBinding: Codable, Equatable, Identifiable {
    var deviceUID: String
    var deviceName: String
    /// nil means explicit Bypass (PEQ OFF) for this output device
    var profileID: UUID?
    /// Stored display name fallback in case a custom profile is ever renamed/deleted
    var profileName: String? = nil

    var id: String { deviceUID }
}

enum PEQSlot: String, CaseIterable, Identifiable {
    case a = "A"
    case b = "B"
    var id: String { rawValue }
    var other: PEQSlot { self == .a ? .b : .a }
}

struct BulkImportResult {
    let imported: Int
    let updated: Int
    let skipped: Int
    let lastImported: PEQProfile?
}

@MainActor
final class PEQStore: ObservableObject {
    private enum Keys {
        static let enabled = "peq.enabled"
        static let profiles = "peq.customProfiles"
        static let activeProfileID = "peq.activeProfileID"
        static let activeProfileSnapshot = "peq.activeProfileSnapshot"
        static let slotBSnapshot = "peq.slotBSnapshot"
        static let deviceBindings = "peq.deviceBindings"
    }

    private let defaults = UserDefaults.standard
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private var saveSnapshotTask: Task<Void, Never>?
    private var saveCustomProfilesTask: Task<Void, Never>?
    private var pendingSnapshotSave = false
    private var pendingCustomProfilesSave = false

    @Published var isEnabled: Bool {
        didSet { defaults.set(isEnabled, forKey: Keys.enabled) }
    }

    @Published var customProfiles: [PEQProfile] {
        didSet {
            rebuildProfileLookupCache()
            if !isBulkUpdating { scheduleSaveCustomProfiles() }
        }
    }

    @Published var activeSlot: PEQSlot = .a
    @Published var slotAProfile: PEQProfile
    @Published var slotBProfile: PEQProfile

    @Published var activeProfile: PEQProfile {
        didSet {
            if !isSwitchingSlot {
                if activeSlot == .a {
                    slotAProfile = activeProfile
                } else {
                    slotBProfile = activeProfile
                }
            }
            scheduleSaveActiveSnapshot()
        }
    }

    @Published var deviceBindings: [String: DevicePEQBinding] {
        didSet { saveDeviceBindings() }
    }

    private var isBulkUpdating = false
    private var isSwitchingSlot = false

    private(set) var allProfiles: [PEQProfile] = PEQProfile.builtInProfiles
    private var profileByID: [UUID: PEQProfile] = [:]

    private func rebuildProfileLookupCache() {
        var combined = PEQProfile.builtInProfiles
        combined.reserveCapacity(combined.count + customProfiles.count)
        combined.append(contentsOf: customProfiles)
        allProfiles = combined

        var map: [UUID: PEQProfile] = [:]
        map.reserveCapacity(combined.count)
        for p in combined {
            map[p.id] = p
        }
        profileByID = map
    }

    init() {
        self.isEnabled = defaults.bool(forKey: Keys.enabled)

        if let data = defaults.data(forKey: Keys.profiles),
           let decoded = try? decoder.decode([PEQProfile].self, from: data) {
            self.customProfiles = decoded
        } else {
            self.customProfiles = []
        }

        let loadedA: PEQProfile
        if let snapData = defaults.data(forKey: Keys.activeProfileSnapshot),
           let snap = try? decoder.decode(PEQProfile.self, from: snapData) {
            loadedA = snap
        } else {
            loadedA = PEQProfile.builtInProfiles[0]
        }

        let loadedB: PEQProfile
        if let bData = defaults.data(forKey: Keys.slotBSnapshot),
           let snapB = try? decoder.decode(PEQProfile.self, from: bData) {
            loadedB = snapB
        } else {
            loadedB = PEQProfile.builtInProfiles[1]
        }

        self.slotAProfile = loadedA
        self.slotBProfile = loadedB
        self.activeProfile = loadedA

        if let bindData = defaults.data(forKey: Keys.deviceBindings),
           let decoded = try? decoder.decode([String: DevicePEQBinding].self, from: bindData) {
            self.deviceBindings = decoded
        } else {
            self.deviceBindings = [:]
        }

        // Self-heal orphaned custom active snapshot (e.g., if app terminated before debounced customProfiles save)
        if !loadedA.isBuiltIn && !customProfiles.contains(where: { $0.id == loadedA.id }) {
            if let sameNameIdx = customProfiles.firstIndex(where: { $0.name.caseInsensitiveCompare(loadedA.name) == .orderedSame }) {
                // Re-link any device binding pointing to the old snapshot ID to the saved profile ID
                let canonical = customProfiles[sameNameIdx]
                for (uid, var b) in deviceBindings where b.profileID == loadedA.id {
                    b.profileID = canonical.id
                    b.profileName = canonical.name
                    deviceBindings[uid] = b
                }
                self.slotAProfile = canonical
                self.activeProfile = canonical
            } else {
                customProfiles.append(loadedA)
                saveCustomProfilesNow()
            }
        }
        rebuildProfileLookupCache()
    }

    // MARK: - A/B Profile Compare Slots

    func switchSlot(_ slot: PEQSlot) {
        guard slot != activeSlot else { return }
        isSwitchingSlot = true
        activeSlot = slot
        activeProfile = (slot == .a) ? slotAProfile : slotBProfile
        isSwitchingSlot = false
    }

    func toggleSlot() {
        switchSlot(activeSlot.other)
    }

    func copyActiveSlotToOther() {
        if activeSlot == .a {
            slotBProfile = activeProfile
        } else {
            slotAProfile = activeProfile
        }
        scheduleSaveActiveSnapshot()
    }

    var otherSlotProfileName: String {
        activeSlot == .a ? slotBProfile.name : slotAProfile.name
    }

    // MARK: - Per-Device Auto-PEQ Bindings

    func binding(forDeviceUID uid: String) -> DevicePEQBinding? {
        deviceBindings[uid]
    }

    func bindCurrentState(toDeviceUID uid: String, deviceName: String) {
        guard !uid.isEmpty else { return }
        if isEnabled {
            // Guarantee the bound profile exists in allProfiles so Auto-Switch & labels always resolve
            if !activeProfile.isBuiltIn && !customProfiles.contains(where: { $0.id == activeProfile.id }) {
                if let existingIdx = customProfiles.firstIndex(where: { $0.name.caseInsensitiveCompare(activeProfile.name) == .orderedSame }) {
                    var updated = activeProfile
                    updated.id = customProfiles[existingIdx].id
                    customProfiles[existingIdx] = updated
                    activeProfile = updated
                } else {
                    customProfiles.append(activeProfile)
                }
                saveCustomProfilesNow()
                saveActiveSnapshotNow()
            }
            deviceBindings[uid] = DevicePEQBinding(
                deviceUID: uid,
                deviceName: deviceName,
                profileID: activeProfile.id,
                profileName: activeProfile.name
            )
        } else {
            deviceBindings[uid] = DevicePEQBinding(
                deviceUID: uid,
                deviceName: deviceName,
                profileID: nil,
                profileName: nil
            )
        }
    }

    func bindProfile(_ profileID: UUID?, toDeviceUID uid: String, deviceName: String) {
        guard !uid.isEmpty else { return }
        let name = profileID.map { profileName(for: $0) }
        deviceBindings[uid] = DevicePEQBinding(
            deviceUID: uid,
            deviceName: deviceName,
            profileID: profileID,
            profileName: name
        )
    }

    func unbindDevice(uid: String) {
        deviceBindings.removeValue(forKey: uid)
    }

    func profileName(for profileID: UUID?, fallbackName: String? = nil) -> String {
        guard let pid = profileID else { return "Bypass (PEQ OFF)" }
        if let found = profileByID[pid] {
            return found.name
        }
        if activeProfile.id == pid { return activeProfile.name }
        if slotAProfile.id == pid { return slotAProfile.name }
        if slotBProfile.id == pid { return slotBProfile.name }
        if let fb = fallbackName, !fb.isEmpty { return fb }
        return "Custom Profile"
    }

    func profileName(for binding: DevicePEQBinding) -> String {
        profileName(for: binding.profileID, fallbackName: binding.profileName)
    }

    /// Applies any saved device binding and returns a short description if switched.
    func applyBindingIfPresent(forDeviceUID uid: String) -> String? {
        guard let binding = deviceBindings[uid] else { return nil }
        if let pid = binding.profileID {
            if let profile = profileByID[pid] {
                selectProfile(profile)
                isEnabled = true
                return profile.name
            }
            return nil
        } else {
            isEnabled = false
            return "Bypass (PEQ OFF)"
        }
    }

    func selectProfile(_ profile: PEQProfile) {
        activeProfile = profile
        defaults.set(profile.id.uuidString, forKey: Keys.activeProfileID)
    }

    func addBand() {
        guard activeProfile.bands.count < 20 else { return }
        let newBand = PEQBand(type: .peaking, frequency: 1000, gain: 0, q: 1.0)
        activeProfile.bands.append(newBand)
        syncToCustomProfileIfOwned()
    }

    func removeBand(id: UUID) {
        activeProfile.bands.removeAll { $0.id == id }
        syncToCustomProfileIfOwned()
    }

    func applyAutoPreamp() {
        activeProfile.preamp = activeProfile.recommendedPreamp()
        syncToCustomProfileIfOwned()
    }

    func resetToFlat() {
        activeProfile.preamp = 0.0
        for i in activeProfile.bands.indices {
            activeProfile.bands[i].gain = 0.0
        }
        syncToCustomProfileIfOwned()
    }

    func saveAsCustomProfile(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var copy = activeProfile
        copy.id = UUID()
        copy.name = trimmed
        copy.isBuiltIn = false
        customProfiles.append(copy)
        activeProfile = copy
    }

    func deleteCustomProfile(id: UUID) {
        customProfiles.removeAll { $0.id == id }
        if activeProfile.id == id {
            activeProfile = PEQProfile.builtInProfiles[0]
        }
    }

    /// Directly upserts an already-parsed profile without re-serializing/re-parsing EqualizerAPO text.
    func upsertAndActivateImportedProfile(_ imported: PEQProfile) {
        if let idx = customProfiles.firstIndex(where: { $0.name.caseInsensitiveCompare(imported.name) == .orderedSame }) {
            var updated = imported
            updated.id = customProfiles[idx].id
            customProfiles[idx] = updated
            activeProfile = updated
        } else {
            customProfiles.append(imported)
            activeProfile = imported
        }
        isEnabled = true
        saveCustomProfilesNow()
        saveActiveSnapshotNow()
    }

    @discardableResult
    func importEqualizerAPO(_ text: String, name: String) -> Bool {
        guard let imported = PEQProfile.parseEqualizerAPO(text, name: name) else { return false }
        upsertAndActivateImportedProfile(imported)
        return true
    }

    /// Recursively scans & parses a folder of AutoEQ / EqualizerAPO `.txt` files off the main thread.
    func importEqualizerAPOFolderAsync(at folderURL: URL) async -> BulkImportResult {
        let parsedResult = await Task.detached(priority: .userInitiated) {
            Self.scanAndParseFolder(at: folderURL)
        }.value

        var importedCount = 0
        var updatedCount = 0
        var lastProfile: PEQProfile? = nil

        isBulkUpdating = true
        defer {
            isBulkUpdating = false
            saveCustomProfilesNow()
        }

        // Index existing custom profiles by lowercased name for O(1) dedup
        var existingByName: [String: Int] = [:]
        existingByName.reserveCapacity(customProfiles.count)
        for (idx, p) in customProfiles.enumerated() {
            existingByName[p.name.lowercased()] = idx
        }

        for parsed in parsedResult.profiles {
            let key = parsed.name.lowercased()
            if let existingIdx = existingByName[key] {
                var updated = parsed
                updated.id = customProfiles[existingIdx].id
                customProfiles[existingIdx] = updated
                updatedCount += 1
                lastProfile = updated
            } else {
                existingByName[key] = customProfiles.count
                customProfiles.append(parsed)
                importedCount += 1
                lastProfile = parsed
            }
        }

        customProfiles.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

        if let firstOrLast = lastProfile, (importedCount + updatedCount) == 1 {
            activeProfile = firstOrLast
            isEnabled = true
        }

        return BulkImportResult(
            imported: importedCount,
            updated: updatedCount,
            skipped: parsedResult.skipped,
            lastImported: lastProfile
        )
    }

    nonisolated private static func scanAndParseFolder(at folderURL: URL) -> (profiles: [PEQProfile], skipped: Int) {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: folderURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else {
            return ([], 0)
        }

        var txtURLs: [URL] = []
        for case let fileURL as URL in enumerator {
            guard fileURL.pathExtension.lowercased() == "txt" else { continue }
            if let isFile = try? fileURL.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile, isFile {
                txtURLs.append(fileURL)
            }
        }
        txtURLs.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }

        var parsedProfiles: [PEQProfile] = []
        parsedProfiles.reserveCapacity(txtURLs.count)
        var skipped = 0

        for fileURL in txtURLs {
            guard let content = try? String(contentsOf: fileURL, encoding: .utf8) else {
                skipped += 1
                continue
            }
            let profileName = Self.cleanImportedProfileName(fileURL: fileURL, rootFolder: folderURL)
            if let parsed = PEQProfile.parseEqualizerAPO(content, name: profileName) {
                parsedProfiles.append(parsed)
            } else {
                skipped += 1
            }
        }
        return (parsedProfiles, skipped)
    }

    func clearAllCustomProfiles() {
        customProfiles.removeAll()
        if !activeProfile.isBuiltIn {
            activeProfile = PEQProfile.builtInProfiles[0]
        }
    }

    func restoreFromBackup(
        isEnabled: Bool,
        customProfiles: [PEQProfile],
        slotA: PEQProfile,
        slotB: PEQProfile,
        bindings: [String: DevicePEQBinding]
    ) {
        isBulkUpdating = true
        self.customProfiles = customProfiles
        isBulkUpdating = false
        self.isEnabled = isEnabled
        self.slotAProfile = slotA
        self.slotBProfile = slotB
        self.activeSlot = .a
        self.activeProfile = slotA
        self.deviceBindings = bindings
        saveCustomProfilesNow()
        saveActiveSnapshotNow()
    }

    nonisolated private static func cleanImportedProfileName(fileURL: URL, rootFolder: URL) -> String {
        var base = fileURL.deletingPathExtension().lastPathComponent
            .replacingOccurrences(of: " ParametricEQ", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "_ParametricEQ", with: "", options: .caseInsensitive)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let genericNames: Set<String> = ["parametriceq", "eq", "peq", "config", "filters", "autoeq"]
        if base.isEmpty || genericNames.contains(base.lowercased()) {
            let parentName = fileURL.deletingLastPathComponent().lastPathComponent
            if !parentName.isEmpty && fileURL.deletingLastPathComponent() != rootFolder {
                base = parentName
            }
        }
        return base.isEmpty ? fileURL.deletingPathExtension().lastPathComponent : base
    }

    func notifyBandChanged() {
        syncToCustomProfileIfOwned()
    }

    private func syncToCustomProfileIfOwned() {
        if let idx = customProfiles.firstIndex(where: { $0.id == activeProfile.id }) {
            customProfiles[idx] = activeProfile
        }
    }

    func flushPendingSaves() {
        saveSnapshotTask?.cancel()
        saveSnapshotTask = nil
        saveCustomProfilesTask?.cancel()
        saveCustomProfilesTask = nil
        if pendingSnapshotSave { saveActiveSnapshotNow() }
        if pendingCustomProfilesSave { saveCustomProfilesNow() }
    }

    private func scheduleSaveCustomProfiles() {
        pendingCustomProfilesSave = true
        saveCustomProfilesTask?.cancel()
        saveCustomProfilesTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            self?.saveCustomProfilesNow()
        }
    }

    private func scheduleSaveActiveSnapshot() {
        pendingSnapshotSave = true
        saveSnapshotTask?.cancel()
        saveSnapshotTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            self?.saveActiveSnapshotNow()
        }
    }

    private func saveCustomProfilesNow() {
        pendingCustomProfilesSave = false
        if let data = try? encoder.encode(customProfiles) {
            defaults.set(data, forKey: Keys.profiles)
        }
    }

    private func saveActiveSnapshotNow() {
        pendingSnapshotSave = false
        if let dataA = try? encoder.encode(slotAProfile) {
            defaults.set(dataA, forKey: Keys.activeProfileSnapshot)
        }
        if let dataB = try? encoder.encode(slotBProfile) {
            defaults.set(dataB, forKey: Keys.slotBSnapshot)
        }
    }

    private func saveDeviceBindings() {
        if let data = try? encoder.encode(deviceBindings) {
            defaults.set(data, forKey: Keys.deviceBindings)
        }
    }
}
