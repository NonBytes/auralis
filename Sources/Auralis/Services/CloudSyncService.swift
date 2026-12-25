import Foundation
import AppKit
import Combine

/// Snapshot format written to `auralis-sync-v1.json` inside the user's iCloud Drive or chosen sync folder.
struct CloudSyncPayload: Codable, Equatable {
    var schemaVersion: Int = 1
    var updatedAt: Date = Date()
    var customProfiles: [PEQProfile]
    var deviceBindings: [String: DevicePEQBinding]
    var appBindings: [String: AppPEQBinding]
    var listeningEvents: [ListeningPlayEvent]
    var trackMemories: [TrackMemoryEntry]? = nil
    var bookmarks: [TrackBookmark]? = nil
    var customAmbientPresets: [CustomAmbientPreset]? = nil
}

/// Zero-entitlement cross-Mac sync service using iCloud Drive (`~/Library/Mobile Documents/com~apple~CloudDocs/Auralis`)
/// or any user-selected cloud folder (Dropbox, Google Drive, OneDrive, NAS) with `NSFileCoordinator`.
/// Syncs custom PEQ profiles, per-device/per-app bindings, and listening stats using conflict-free merge.
@MainActor
final class CloudSyncService: ObservableObject {
    static let syncFileName = "auralis-sync-v1.json"

    static var defaultICloudDriveFolderURL: URL? {
        let base = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        guard FileManager.default.fileExists(atPath: base.path) else { return nil }
        return base.appendingPathComponent("Auralis", isDirectory: true)
    }

    @Published private(set) var isSyncing: Bool = false
    @Published private(set) var statusMessage: String = "Off"
    @Published private(set) var lastSyncAt: Date? = nil
    @Published private(set) var folderDisplayPath: String = ""

    private let settings: AppSettings
    private let peqStore: PEQStore
    private let statsService: ListeningStatsService
    private weak var trackMemoryService: TrackMemoryService?
    private weak var bookmarkService: TrackBookmarkService?
    private weak var ambientService: AmbientSoundService?
    private var cancellables = Set<AnyCancellable>()
    private var autoSyncTask: Task<Void, Never>? = nil
    private var isApplyingMerge = false
    private var lastLocalMutationAt: Date = Date()

    init(settings: AppSettings, peqStore: PEQStore, statsService: ListeningStatsService) {
        self.settings = settings
        self.peqStore = peqStore
        self.statsService = statsService

        refreshFolderDisplay()
        bindAutoSync()

        if settings.cloudSyncEnabled && resolveSyncFolderURL() != nil {
            statusMessage = "Ready"
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                await self?.syncNow()
            }
        }
    }

    func attachPersonalData(
        trackMemory: TrackMemoryService,
        bookmarks: TrackBookmarkService,
        ambientService: AmbientSoundService
    ) {
        self.trackMemoryService = trackMemory
        self.bookmarkService = bookmarks
        self.ambientService = ambientService

        trackMemory.$entries
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, !self.isApplyingMerge else { return }
                self.lastLocalMutationAt = Date()
                self.scheduleAutoSync()
            }
            .store(in: &cancellables)

        bookmarks.$bookmarks
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, !self.isApplyingMerge else { return }
                self.lastLocalMutationAt = Date()
                self.scheduleAutoSync()
            }
            .store(in: &cancellables)

        ambientService.$customPresets
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, !self.isApplyingMerge else { return }
                self.lastLocalMutationAt = Date()
                self.scheduleAutoSync()
            }
            .store(in: &cancellables)
    }

    var isEnabled: Bool {
        settings.cloudSyncEnabled && !settings.cloudSyncFolderPath.isEmpty
    }

    func useDefaultICloudDriveFolder() {
        guard let url = Self.defaultICloudDriveFolderURL else {
            statusMessage = "iCloud Drive folder not found on this Mac"
            return
        }
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        settings.cloudSyncFolderBookmark = (try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)) ?? Data()
        settings.cloudSyncFolderPath = url.path
        settings.cloudSyncEnabled = true
        refreshFolderDisplay()
        Task { await syncNow() }
    }

    func chooseSyncFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Use Folder"
        panel.message = "Choose an iCloud Drive, Dropbox, Google Drive, or local folder to sync PEQ profiles, bindings, and listening stats across Macs."
        if let icloud = Self.defaultICloudDriveFolderURL {
            panel.directoryURL = icloud.deletingLastPathComponent()
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }

        settings.cloudSyncFolderBookmark = (try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)) ?? Data()
        settings.cloudSyncFolderPath = url.path
        settings.cloudSyncEnabled = true
        refreshFolderDisplay()
        Task { await syncNow() }
    }

    func disable() {
        autoSyncTask?.cancel()
        autoSyncTask = nil
        settings.cloudSyncEnabled = false
        statusMessage = "Disabled"
    }

    nonisolated private static let isoEncoder: JSONEncoder = {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        return enc
    }()

    nonisolated private static let isoDecoder: JSONDecoder = {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return dec
    }()

    func syncNow() async {
        guard settings.cloudSyncEnabled else { return }
        guard !isSyncing else { return }
        guard let folderURL = resolveSyncFolderURL() else {
            statusMessage = "Sync folder unavailable"
            return
        }

        isSyncing = true
        statusMessage = "Syncing…"
        let localPayload = CloudSyncPayload(
            updatedAt: lastLocalMutationAt,
            customProfiles: peqStore.customProfiles,
            deviceBindings: peqStore.deviceBindings,
            appBindings: peqStore.appBindings,
            listeningEvents: statsService.events,
            trackMemories: trackMemoryService?.allEntriesSorted,
            bookmarks: bookmarkService?.bookmarks,
            customAmbientPresets: ambientService?.customPresets
        )
        let fileURL = folderURL.appendingPathComponent(Self.syncFileName)

        let outcome = await Task.detached(priority: .utility) { () -> Result<CloudSyncPayload, Error> in
            let didAccess = folderURL.startAccessingSecurityScopedResource()
            defer {
                if didAccess { folderURL.stopAccessingSecurityScopedResource() }
            }
            do {
                try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
                var coordError: NSError?
                var innerError: Error?
                var mergedResult = localPayload

                let coordinator = NSFileCoordinator()
                coordinator.coordinate(writingItemAt: fileURL, options: .forMerging, error: &coordError) { url in
                    do {
                        let maxSyncBytes = 20 * 1024 * 1024
                        let remote: CloudSyncPayload?
                        if FileManager.default.fileExists(atPath: url.path),
                           let rv = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
                           rv.isSymbolicLink != true,
                           rv.isRegularFile == true,
                           (rv.fileSize ?? 0) <= maxSyncBytes,
                           let data = try? Data(contentsOf: url),
                           data.count <= maxSyncBytes {
                            remote = try? Self.isoDecoder.decode(CloudSyncPayload.self, from: data)
                        } else {
                            remote = nil
                        }

                        let remoteMatchesMerged: Bool
                        if let remote = remote {
                            mergedResult = Self.merge(local: localPayload, remote: remote)
                            remoteMatchesMerged = (
                                mergedResult.customProfiles == remote.customProfiles &&
                                mergedResult.deviceBindings == remote.deviceBindings &&
                                mergedResult.appBindings == remote.appBindings &&
                                mergedResult.listeningEvents == remote.listeningEvents &&
                                mergedResult.trackMemories == remote.trackMemories &&
                                mergedResult.bookmarks == remote.bookmarks &&
                                mergedResult.customAmbientPresets == remote.customAmbientPresets
                            )
                        } else {
                            mergedResult = localPayload
                            remoteMatchesMerged = false
                        }

                        // Skip disk write when iCloud file is already up to date (prevents unnecessary iCloud churn)
                        if !remoteMatchesMerged {
                            let outData = try Self.isoEncoder.encode(mergedResult)
                            try outData.write(to: url, options: .atomic)
                        }
                    } catch {
                        innerError = error
                    }
                }

                if let e = coordError { return .failure(e) }
                if let e = innerError { return .failure(e) }
                return .success(mergedResult)
            } catch {
                return .failure(error)
            }
        }.value

        isSyncing = false
        switch outcome {
        case .success(let merged):
            isApplyingMerge = true
            let profilesChanged = merged.customProfiles != peqStore.customProfiles
            let devChanged = merged.deviceBindings != peqStore.deviceBindings
            let appChanged = merged.appBindings != peqStore.appBindings
            if profilesChanged || devChanged || appChanged {
                peqStore.restoreFromBackup(
                    isEnabled: peqStore.isEnabled,
                    customProfiles: merged.customProfiles,
                    slotA: peqStore.slotAProfile,
                    slotB: peqStore.slotBProfile,
                    slotC: peqStore.slotCProfile,
                    bindings: merged.deviceBindings,
                    appBindings: merged.appBindings
                )
            }
            if merged.listeningEvents.count != statsService.events.count || merged.listeningEvents != statsService.events {
                statsService.replaceAllEvents(merged.listeningEvents)
            }
            if let mems = merged.trackMemories, let memSvc = trackMemoryService, mems != memSvc.allEntriesSorted {
                memSvc.replaceAllEntries(mems)
            }
            if let bms = merged.bookmarks, let bmSvc = bookmarkService, bms != bmSvc.bookmarks {
                bmSvc.replaceAllBookmarks(bms)
            }
            if let amb = merged.customAmbientPresets, let ambSvc = ambientService, amb != ambSvc.customPresets {
                ambSvc.replaceCustomPresets(amb)
            }
            isApplyingMerge = false

            lastSyncAt = Date()
            statusMessage = "Synced \(merged.customProfiles.count) profiles • \(merged.listeningEvents.count) plays"

        case .failure(let error):
            statusMessage = "Sync failed: \(error.localizedDescription)"
        }
    }

    // MARK: - Conflict-Free Merge (pure & unit-testable)

    nonisolated static func merge(local: CloudSyncPayload, remote: CloudSyncPayload) -> CloudSyncPayload {
        let remoteIsNewer = remote.updatedAt > local.updatedAt

        // 1. Custom PEQ profiles: union by ID (dedup by case-insensitive name), newer payload wins on conflict
        var profilesByKey: [String: PEQProfile] = [:]
        let primary = remoteIsNewer ? remote.customProfiles : local.customProfiles
        let secondary = remoteIsNewer ? local.customProfiles : remote.customProfiles

        for p in primary {
            profilesByKey[p.name.lowercased()] = p
        }
        for p in secondary {
            let key = p.name.lowercased()
            if profilesByKey[key] == nil {
                profilesByKey[key] = p
            }
        }
        let mergedProfiles = profilesByKey.values.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }

        // 2. Device & App bindings: union, newer snapshot wins on key conflict
        var mergedDevices = remoteIsNewer ? local.deviceBindings : remote.deviceBindings
        for (k, v) in (remoteIsNewer ? remote.deviceBindings : local.deviceBindings) {
            mergedDevices[k] = v
        }

        var mergedApps = remoteIsNewer ? local.appBindings : remote.appBindings
        for (k, v) in (remoteIsNewer ? remote.appBindings : local.appBindings) {
            mergedApps[k] = v
        }

        // 3. Listening events: O(N log N) union deduplicated by event UUID & 5s time-bucket signature
        var eventsByID: [UUID: ListeningPlayEvent] = [:]
        eventsByID.reserveCapacity(local.listeningEvents.count + remote.listeningEvents.count)
        var seenBuckets = Set<String>()
        seenBuckets.reserveCapacity(local.listeningEvents.count + remote.listeningEvents.count)
        for ev in (local.listeningEvents + remote.listeningEvents) {
            if eventsByID[ev.id] != nil { continue }
            let bucket = Int64(floor(ev.playedAt.timeIntervalSince1970 / 5.0))
            let base = "\(ev.title.lowercased())|\(ev.artist.lowercased())|"
            if seenBuckets.contains("\(base)\(bucket)")
                || seenBuckets.contains("\(base)\(bucket - 1)")
                || seenBuckets.contains("\(base)\(bucket + 1)") {
                continue
            }
            eventsByID[ev.id] = ev
            seenBuckets.insert("\(base)\(bucket)")
        }
        let mergedEvents = Array(eventsByID.values.sorted { $0.playedAt > $1.playedAt }.prefix(5000))

        // 4. Track memories: union by normalized key, newer updatedAt wins
        var memMap: [String: TrackMemoryEntry] = [:]
        for item in (local.trackMemories ?? []) + (remote.trackMemories ?? []) {
            if let existing = memMap[item.key] {
                if item.updatedAt > existing.updatedAt { memMap[item.key] = item }
            } else {
                memMap[item.key] = item
            }
        }
        let mergedMemories = memMap.isEmpty ? nil : memMap.values.sorted { $0.updatedAt > $1.updatedAt }

        // 5. Song Moment Bookmarks: union by UUID
        var bmMap: [UUID: TrackBookmark] = [:]
        for bm in (local.bookmarks ?? []) + (remote.bookmarks ?? []) {
            bmMap[bm.id] = bm
        }
        let mergedBookmarks = bmMap.isEmpty ? nil : bmMap.values.sorted { $0.createdAt > $1.createdAt }

        // 6. Custom Ambient Presets: union by lowercase name (newer payload wins)
        var ambMap: [String: CustomAmbientPreset] = [:]
        let ambPrimary = remoteIsNewer ? (remote.customAmbientPresets ?? []) : (local.customAmbientPresets ?? [])
        let ambSecondary = remoteIsNewer ? (local.customAmbientPresets ?? []) : (remote.customAmbientPresets ?? [])
        for p in ambPrimary { ambMap[p.name.lowercased()] = p }
        for p in ambSecondary {
            let k = p.name.lowercased()
            if ambMap[k] == nil { ambMap[k] = p }
        }
        let mergedAmbient = ambMap.isEmpty ? nil : ambMap.values.sorted { $0.name < $1.name }

        return CloudSyncPayload(
            schemaVersion: 2,
            updatedAt: max(local.updatedAt, remote.updatedAt),
            customProfiles: mergedProfiles,
            deviceBindings: mergedDevices,
            appBindings: mergedApps,
            listeningEvents: mergedEvents,
            trackMemories: mergedMemories,
            bookmarks: mergedBookmarks,
            customAmbientPresets: mergedAmbient
        )
    }

    // MARK: - Internals

    private func resolveSyncFolderURL() -> URL? {
        let bm = settings.cloudSyncFolderBookmark
        if !bm.isEmpty {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: bm, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) {
                return url
            }
        }
        let path = settings.cloudSyncFolderPath
        guard !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    private func refreshFolderDisplay() {
        let path = settings.cloudSyncFolderPath
        if path.isEmpty {
            folderDisplayPath = "Not configured"
        } else if path.contains("com~apple~CloudDocs") {
            folderDisplayPath = "iCloud Drive / " + URL(fileURLWithPath: path).lastPathComponent
        } else {
            folderDisplayPath = (path as NSString).abbreviatingWithTildeInPath
        }
    }

    private func bindAutoSync() {
        Publishers.CombineLatest3(
            peqStore.$customProfiles.dropFirst(),
            peqStore.$deviceBindings.dropFirst(),
            peqStore.$appBindings.dropFirst()
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _, _, _ in
            guard let self, !self.isApplyingMerge else { return }
            self.lastLocalMutationAt = Date()
            self.scheduleAutoSync()
        }
        .store(in: &cancellables)

        statsService.$events
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, !self.isApplyingMerge else { return }
                self.lastLocalMutationAt = Date()
                self.scheduleAutoSync()
            }
            .store(in: &cancellables)
    }

    private func scheduleAutoSync() {
        guard settings.cloudSyncEnabled else { return }
        autoSyncTask?.cancel()
        autoSyncTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            await self?.syncNow()
        }
    }
}
