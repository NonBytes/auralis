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

struct AppPEQBinding: Codable, Equatable, Identifiable {
    /// MusicSource.rawValue ("youtubeMusic", "spotify", "appleMusic") OR external macOS bundleID (e.g. "com.google.Chrome").
    var sourceID: String
    var appName: String
    /// nil means explicit Bypass (PEQ OFF) for this app/source
    var profileID: UUID?
    var profileName: String? = nil

    var id: String { sourceID }
    var isExternalBundle: Bool { MusicSource(rawValue: sourceID) == nil }
}

enum PEQSlot: String, CaseIterable, Identifiable {
    case a = "A"
    case b = "B"
    case c = "C"
    var id: String { rawValue }
    var other: PEQSlot {
        switch self {
        case .a: return .b
        case .b: return .c
        case .c: return .a
        }
    }
}

struct PEQSnapshotEntry: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var label: String
    var createdAt: Date = Date()
    var isEnabled: Bool
    var slotA: PEQProfile
    var slotB: PEQProfile
    var slotC: PEQProfile
    var customProfiles: [PEQProfile]?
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
        static let slotCSnapshot = "peq.slotCSnapshot"
        static let autoSnapshots = "peq.autoSnapshots"
        static let deviceBindings = "peq.deviceBindings"
        static let appBindings = "peq.appBindings"
    }

    private let defaults = UserDefaults.standard
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private var saveSnapshotTask: Task<Void, Never>?
    private var saveCustomProfilesTask: Task<Void, Never>?
    private var pendingSnapshotSave = false
    private var pendingCustomProfilesSave = false
    private static let maxUndoDepth = 60
    private var undoStack: [PEQProfile] = []
    private var redoStack: [PEQProfile] = []
    private var lastEditCheckpointAt: Date = .distantPast
    private var isRestoringUndo: Bool = false

    @Published private(set) var canUndo: Bool = false
    @Published private(set) var canRedo: Bool = false
    @Published private(set) var snapshots: [PEQSnapshotEntry] = []
    private static let maxSnapshots = 10
    /// Active Solo Band audition ID (runtime only; never persisted).
    @Published var soloBandID: UUID? = nil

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
    @Published var slotCProfile: PEQProfile

    @Published var activeProfile: PEQProfile {
        didSet {
            if !isSwitchingSlot {
                switch activeSlot {
                case .a: slotAProfile = activeProfile
                case .b: slotBProfile = activeProfile
                case .c: slotCProfile = activeProfile
                }
            }
            scheduleSaveActiveSnapshot()
        }
    }

    @Published var deviceBindings: [String: DevicePEQBinding] {
        didSet { saveDeviceBindings() }
    }

    @Published var appBindings: [String: AppPEQBinding] {
        didSet { saveAppBindings() }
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

        let loadedC: PEQProfile
        if let cData = defaults.data(forKey: Keys.slotCSnapshot),
           let snapC = try? decoder.decode(PEQProfile.self, from: cData) {
            loadedC = snapC
        } else {
            loadedC = PEQProfile.builtInProfiles.count > 2 ? PEQProfile.builtInProfiles[2] : PEQProfile.builtInProfiles[0]
        }

        self.slotAProfile = loadedA
        self.slotBProfile = loadedB
        self.slotCProfile = loadedC
        self.activeProfile = loadedA

        if let bindData = defaults.data(forKey: Keys.deviceBindings),
           let decoded = try? decoder.decode([String: DevicePEQBinding].self, from: bindData) {
            self.deviceBindings = decoded
        } else {
            self.deviceBindings = [:]
        }

        if let appData = defaults.data(forKey: Keys.appBindings),
           let decoded = try? decoder.decode([String: AppPEQBinding].self, from: appData) {
            self.appBindings = decoded
        } else {
            self.appBindings = [:]
        }

        if let snapHistoryData = defaults.data(forKey: Keys.autoSnapshots),
           let decoded = try? decoder.decode([PEQSnapshotEntry].self, from: snapHistoryData) {
            self.snapshots = decoded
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

    // MARK: - Undo / Redo & Built-In Modified Detection

    var isActiveProfileModified: Bool {
        guard activeProfile.isBuiltIn,
              let canonical = PEQProfile.builtInProfiles.first(where: { $0.id == activeProfile.id }) else {
            return false
        }
        return activeProfile != canonical
    }

    func recordUndoCheckpoint(force: Bool = false) {
        guard !isRestoringUndo && !isSwitchingSlot else { return }
        let now = Date()
        if !force && now.timeIntervalSince(lastEditCheckpointAt) < 0.45 && !undoStack.isEmpty {
            return
        }
        lastEditCheckpointAt = now
        if undoStack.last == activeProfile { return }
        undoStack.append(activeProfile)
        if undoStack.count > Self.maxUndoDepth {
            undoStack.removeFirst(undoStack.count - Self.maxUndoDepth)
        }
        redoStack.removeAll()
        canUndo = !undoStack.isEmpty
        canRedo = false
    }

    @discardableResult
    func undo() -> Bool {
        guard let prev = undoStack.popLast() else { return false }
        isRestoringUndo = true
        redoStack.append(activeProfile)
        activeProfile = prev
        syncToCustomProfileIfOwned()
        isRestoringUndo = false
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
        return true
    }

    @discardableResult
    func redo() -> Bool {
        guard let next = redoStack.popLast() else { return false }
        isRestoringUndo = true
        undoStack.append(activeProfile)
        activeProfile = next
        syncToCustomProfileIfOwned()
        isRestoringUndo = false
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
        return true
    }

    func clearUndoHistory() {
        undoStack.removeAll()
        redoStack.removeAll()
        canUndo = false
        canRedo = false
        lastEditCheckpointAt = .distantPast
    }

    func clearSolo() {
        if soloBandID != nil { soloBandID = nil }
    }

    func toggleSolo(bandID: UUID) {
        soloBandID = (soloBandID == bandID) ? nil : bandID
    }

    // MARK: - Cached Curve Metrics (Equal-Loudness & Headroom)

    private var cachedLoudnessKey: (a: PEQProfile, b: PEQProfile, c: PEQProfile, cur: PEQProfile, sr: Int)?
    private var cachedLoudnessTrim: Double = 0.0
    private var cachedOvershootKey: (cur: PEQProfile, sr: Int)?
    private var cachedOvershoot: Double = 0.0

    /// Cached headroom overshoot (dB > 0 means preamp is too hot for the active EQ curve).
    func headroomOvershootDB(sampleRate: Double = 48_000) -> Double {
        let srKey = Int(round(sampleRate))
        if let key = cachedOvershootKey, key.sr == srKey, key.cur == activeProfile {
            return cachedOvershoot
        }
        let val = activeProfile.headroomOvershootDB(sampleRate: sampleRate)
        cachedOvershootKey = (activeProfile, srKey)
        cachedOvershoot = val
        return val
    }

    /// Returns cached gain trim (dB) so Slots A, B, and C play at matched perceived loudness.
    func loudnessMatchTrimDB(sampleRate: Double = 48_000) -> Double {
        let srKey = Int(round(sampleRate))
        if let key = cachedLoudnessKey,
           key.sr == srKey,
           key.a == slotAProfile,
           key.b == slotBProfile,
           key.c == slotCProfile,
           key.cur == activeProfile {
            return cachedLoudnessTrim
        }
        let ref = min(
            slotAProfile.estimatedLoudnessDB(sampleRate: sampleRate),
            min(
                slotBProfile.estimatedLoudnessDB(sampleRate: sampleRate),
                slotCProfile.estimatedLoudnessDB(sampleRate: sampleRate)
            )
        )
        let current = activeProfile.estimatedLoudnessDB(sampleRate: sampleRate)
        let delta = min(max(ref - current, -12.0), 6.0)
        cachedLoudnessKey = (slotAProfile, slotBProfile, slotCProfile, activeProfile, srKey)
        cachedLoudnessTrim = delta
        return delta
    }

    // MARK: - A/B/C Profile Compare Slots

    func profile(for slot: PEQSlot) -> PEQProfile {
        switch slot {
        case .a: return slotAProfile
        case .b: return slotBProfile
        case .c: return slotCProfile
        }
    }

    func switchSlot(_ slot: PEQSlot) {
        guard slot != activeSlot else { return }
        clearSolo()
        isSwitchingSlot = true
        activeSlot = slot
        activeProfile = profile(for: slot)
        isSwitchingSlot = false
        clearUndoHistory()
    }

    func toggleSlot() {
        switchSlot(activeSlot.other)
    }

    func copyActiveSlotToOther() {
        switch activeSlot.other {
        case .a: slotAProfile = activeProfile
        case .b: slotBProfile = activeProfile
        case .c: slotCProfile = activeProfile
        }
        scheduleSaveActiveSnapshot()
    }

    var otherSlotProfileName: String {
        profile(for: activeSlot.other).name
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
        if slotCProfile.id == pid { return slotCProfile.name }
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

    // MARK: - Per-App Auto-PEQ Bindings

    func appBinding(for source: MusicSource) -> AppPEQBinding? {
        appBindings[source.rawValue]
    }

    func bindProfile(_ profileID: UUID?, toSource source: MusicSource) {
        let name = profileID.map { profileName(for: $0) }
        appBindings[source.rawValue] = AppPEQBinding(
            sourceID: source.rawValue,
            appName: source.displayName,
            profileID: profileID,
            profileName: name
        )
    }

    func unbindSource(_ source: MusicSource) {
        appBindings.removeValue(forKey: source.rawValue)
    }

    func applyAppBindingIfPresent(for source: MusicSource) -> String? {
        applyAppBindingIfPresent(forID: source.rawValue)
    }

    func externalAppBinding(forBundleID bundleID: String) -> AppPEQBinding? {
        appBindings[bundleID]
    }

    func bindProfile(_ profileID: UUID?, toExternalBundleID bundleID: String, appName: String) {
        guard !bundleID.isEmpty else { return }
        let name = profileID.map { profileName(for: $0) }
        appBindings[bundleID] = AppPEQBinding(
            sourceID: bundleID,
            appName: appName,
            profileID: profileID,
            profileName: name
        )
    }

    func unbindAppID(_ id: String) {
        appBindings.removeValue(forKey: id)
    }

    var externalAppBindings: [AppPEQBinding] {
        appBindings.values.filter(\.isExternalBundle).sorted { $0.appName.localizedStandardCompare($1.appName) == .orderedAscending }
    }

    func applyAppBindingIfPresent(forID id: String) -> String? {
        guard let binding = appBindings[id] else { return nil }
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
        clearSolo()
        clearUndoHistory()
        activeProfile = profile
        defaults.set(profile.id.uuidString, forKey: Keys.activeProfileID)
    }

    func addBand(type: PEQFilterType = .peaking, frequency: Double = 1000, gain: Double = 0, q: Double = 1.0) {
        guard activeProfile.bands.count < 20 else { return }
        recordUndoCheckpoint(force: true)
        let newBand = PEQBand(type: type, frequency: frequency, gain: gain, q: q)
        activeProfile.bands.append(newBand)
        syncToCustomProfileIfOwned()
    }

    func removeBand(id: UUID) {
        recordUndoCheckpoint(force: true)
        if soloBandID == id { soloBandID = nil }
        activeProfile.bands.removeAll { $0.id == id }
        syncToCustomProfileIfOwned()
    }

    func applyAutoPreamp(sampleRate: Double = 48_000) {
        recordUndoCheckpoint(force: true)
        activeProfile.preamp = activeProfile.recommendedPreamp(sampleRate: sampleRate)
        syncToCustomProfileIfOwned()
    }

    func resetToFlat() {
        recordUndoCheckpoint(force: true)
        clearSolo()
        activeProfile.preamp = 0.0
        for i in activeProfile.bands.indices {
            activeProfile.bands[i].gain = 0.0
        }
        syncToCustomProfileIfOwned()
    }

    func restoreBuiltInPreset() {
        guard activeProfile.isBuiltIn,
              let canonical = PEQProfile.builtInProfiles.first(where: { $0.id == activeProfile.id }) else { return }
        recordUndoCheckpoint(force: true)
        clearSolo()
        activeProfile = canonical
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
        clearUndoHistory()
    }

    func duplicateActiveProfile() -> PEQProfile {
        var copy = activeProfile
        copy.id = UUID()
        copy.isBuiltIn = false
        let baseName = copy.name
        var candidate = "\(baseName) Copy"
        var n = 2
        while customProfiles.contains(where: { $0.name.caseInsensitiveCompare(candidate) == .orderedSame }) {
            candidate = "\(baseName) Copy \(n)"
            n += 1
        }
        copy.name = candidate
        customProfiles.append(copy)
        activeProfile = copy
        clearUndoHistory()
        return copy
    }

    func renameCustomProfile(id: UUID, newName: String) -> Bool {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let idx = customProfiles.firstIndex(where: { $0.id == id }) else { return false }
        customProfiles[idx].name = trimmed
        if activeProfile.id == id { activeProfile.name = trimmed }
        if slotAProfile.id == id { slotAProfile.name = trimmed }
        if slotBProfile.id == id { slotBProfile.name = trimmed }
        if slotCProfile.id == id { slotCProfile.name = trimmed }
        for (uid, var binding) in deviceBindings where binding.profileID == id {
            binding.profileName = trimmed
            deviceBindings[uid] = binding
        }
        for (sid, var binding) in appBindings where binding.profileID == id {
            binding.profileName = trimmed
            appBindings[sid] = binding
        }
        saveCustomProfilesNow()
        saveActiveSnapshotNow()
        return true
    }

    /// Deletes a custom profile and returns any device/app names whose bindings were unbound because of it.
    @discardableResult
    func deleteCustomProfile(id: UUID) -> [String] {
        var affected: [String] = []
        for (uid, binding) in deviceBindings where binding.profileID == id {
            affected.append(binding.deviceName)
            deviceBindings.removeValue(forKey: uid)
        }
        for (sid, binding) in appBindings where binding.profileID == id {
            affected.append(binding.appName)
            appBindings.removeValue(forKey: sid)
        }
        clearSolo()
        customProfiles.removeAll { $0.id == id }
        if activeProfile.id == id {
            activeProfile = PEQProfile.builtInProfiles[0]
        }
        return affected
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

    // MARK: - PEQ Auto-Backup Snapshots (1-Click Rollback History)

    func saveSnapshot(label: String, includeCustomProfiles: Bool = true) {
        let clean = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let entry = PEQSnapshotEntry(
            label: clean.isEmpty ? activeProfile.name : String(clean.prefix(48)),
            createdAt: Date(),
            isEnabled: isEnabled,
            slotA: slotAProfile,
            slotB: slotBProfile,
            slotC: slotCProfile,
            customProfiles: includeCustomProfiles ? customProfiles : nil
        )
        snapshots.insert(entry, at: 0)
        if snapshots.count > Self.maxSnapshots {
            snapshots.removeLast(snapshots.count - Self.maxSnapshots)
        }
        saveSnapshotsNow()
    }

    func restoreSnapshot(_ entry: PEQSnapshotEntry) {
        saveSnapshot(label: "Before restore: \(entry.label)", includeCustomProfiles: false)
        if let savedProfiles = entry.customProfiles {
            isBulkUpdating = true
            customProfiles = savedProfiles
            isBulkUpdating = false
            saveCustomProfilesNow()
        }
        isEnabled = entry.isEnabled
        slotAProfile = entry.slotA
        slotBProfile = entry.slotB
        slotCProfile = entry.slotC
        activeProfile = profile(for: activeSlot)
        clearUndoHistory()
        saveActiveSnapshotNow()
    }

    func deleteSnapshot(id: UUID) {
        snapshots.removeAll { $0.id == id }
        saveSnapshotsNow()
    }

    private func saveSnapshotsNow() {
        if let data = try? encoder.encode(snapshots) {
            defaults.set(data, forKey: Keys.autoSnapshots)
        }
    }

    func restoreFromBackup(
        isEnabled: Bool,
        customProfiles: [PEQProfile],
        slotA: PEQProfile,
        slotB: PEQProfile,
        slotC: PEQProfile? = nil,
        bindings: [String: DevicePEQBinding],
        appBindings: [String: AppPEQBinding]? = nil
    ) {
        saveSnapshot(label: "Before backup/sync restore", includeCustomProfiles: false)
        isBulkUpdating = true
        self.customProfiles = customProfiles
        isBulkUpdating = false
        self.isEnabled = isEnabled
        self.slotAProfile = slotA
        self.slotBProfile = slotB
        if let slotC { self.slotCProfile = slotC }
        self.activeSlot = .a
        self.activeProfile = slotA
        self.deviceBindings = bindings
        if let ab = appBindings {
            self.appBindings = ab
        }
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
        if let dataC = try? encoder.encode(slotCProfile) {
            defaults.set(dataC, forKey: Keys.slotCSnapshot)
        }
    }

    private func saveDeviceBindings() {
        if let data = try? encoder.encode(deviceBindings) {
            defaults.set(data, forKey: Keys.deviceBindings)
        }
    }

    private func saveAppBindings() {
        if let data = try? encoder.encode(appBindings) {
            defaults.set(data, forKey: Keys.appBindings)
        }
    }
}
