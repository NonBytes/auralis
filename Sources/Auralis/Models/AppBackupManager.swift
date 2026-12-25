import Foundation
import AppKit
import UniformTypeIdentifiers

struct AppBackupPayload: Codable {
    var version: Int = 1
    var exportedAt: Date = Date()

    // Appearance & Behavior
    var appTheme: String
    var alwaysOnTop: Bool
    var miniPlayerOnAllSpaces: Bool
    var confirmQuitWhenPlaying: Bool
    var showTrackInMenuBar: Bool
    var startHiddenInMenuBar: Bool
    var globalShortcutsEnabled: Bool
    var songNotificationsEnabled: Bool
    var sponsorBlockEnabled: Bool
    var autoSwitchPEQByDevice: Bool
    var autoPauseOnLock: Bool
    var autoPauseOnDeviceChange: Bool
    var dynamicHUDEnabled: Bool
    var perDeviceVolumeEnabled: Bool
    var savedDeviceVolumes: [String: Double]
    var skipSilenceEnabled: Bool

    // Audio & DSP
    var dspAudioScope: String?
    var customAudioApps: [CustomAudioApp]?
    var excludedSystemAudioApps: [CustomAudioApp]?
    var loudnessNormalizationEnabled: Bool
    var crossfeedMode: String
    var stereoBalance: Double
    var monoAudioEnabled: Bool
    var channelSwapEnabled: Bool?
    var stereoWidth: Double
    var tubeWarmth: Double
    var spatialAudioMode: String?
    var spatialAudioDepth: Double?
    var spatialRoomSize: Double?
    var spatialWidth: Double?
    var spatialDecay: Double?
    var spatialBrightness: Double?
    var spatialVocalFocus: Double?
    var toneBassDB: Double
    var toneTrebleDB: Double
    var showSpectrumAnalyzer: Bool
    var showPreEQSpectrum: Bool?
    var showSpectrumPeakHold: Bool?
    var showTargetCurve: Bool?
    var showPhaseResponse: Bool?
    var showABGhostCurve: Bool?
    var abEqualLoudnessMatch: Bool?
    var firConvolutionEnabled: Bool?
    var firConvolutionPath: String?
    var firConvolutionMix: Double?
    var smoothFadeEnabled: Bool?
    var localAPIEnabled: Bool?
    var localAPIPort: Int?
    var globalHotKeys: GlobalHotKeyMap
    var audioOnlyMode: Bool
    var playbackRate: Double
    var preservesPitch: Bool

    // Lyrics & Discord
    var lyricsAlwaysOnTop: Bool
    var lyricsFontSize: Double
    var lyricsShowRomanization: Bool
    var lyricsShowThaiTranslation: Bool?
    var lyricsTrackOffsets: [String: Double]
    var discordRPCEnabled: Bool
    var discordClientID: String

    // PEQ Store
    var peqEnabled: Bool
    var customProfiles: [PEQProfile]
    var slotAProfile: PEQProfile
    var slotBProfile: PEQProfile
    var slotCProfile: PEQProfile?
    var deviceBindings: [String: DevicePEQBinding]
    var appBindings: [String: AppPEQBinding]?

    // Listening History
    var listeningEvents: [ListeningPlayEvent]

    // Personal Library & Comfort (optional for backward compatibility)
    var nightModeEnabled: Bool?
    var hiddenMusicSources: [String]?
    var trackMemories: [TrackMemoryEntry]?
    var bookmarks: [TrackBookmark]?
    var customAmbientPresets: [CustomAmbientPreset]?
    var localPlaylists: [LocalPlaylist]?
    var appAccentColor: String?
}

@MainActor
enum AppBackupManager {
    private static let backupDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func exportBackupInteractive(
        settings: AppSettings,
        peqStore: PEQStore,
        lyricsService: LyricsService,
        statsService: ListeningStatsService,
        trackMemory: TrackMemoryService? = nil,
        bookmarkService: TrackBookmarkService? = nil,
        ambientService: AmbientSoundService? = nil,
        localPlayer: LocalLosslessPlayerService? = nil
    ) -> String? {
        let defaultName = "Auralis-Backup-\(backupDateFormatter.string(from: Date())).json"

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = defaultName
        panel.title = "Export Auralis Backup"
        panel.message = "Saves all PEQ profiles, device bindings, shortcuts, settings, lyrics offsets, and listening stats."

        guard panel.runModal() == .OK, let url = panel.url else { return nil }

        let payload = AppBackupPayload(
            appTheme: settings.appTheme.rawValue,
            alwaysOnTop: settings.alwaysOnTop,
            miniPlayerOnAllSpaces: settings.miniPlayerOnAllSpaces,
            confirmQuitWhenPlaying: settings.confirmQuitWhenPlaying,
            showTrackInMenuBar: settings.showTrackInMenuBar,
            startHiddenInMenuBar: settings.startHiddenInMenuBar,
            globalShortcutsEnabled: settings.globalShortcutsEnabled,
            songNotificationsEnabled: settings.songNotificationsEnabled,
            sponsorBlockEnabled: settings.sponsorBlockEnabled,
            autoSwitchPEQByDevice: settings.autoSwitchPEQByDevice,
            autoPauseOnLock: settings.autoPauseOnLock,
            autoPauseOnDeviceChange: settings.autoPauseOnDeviceChange,
            dynamicHUDEnabled: settings.dynamicHUDEnabled,
            perDeviceVolumeEnabled: settings.perDeviceVolumeEnabled,
            savedDeviceVolumes: settings.savedDeviceVolumes,
            skipSilenceEnabled: settings.skipSilenceEnabled,
            dspAudioScope: settings.dspAudioScope.rawValue,
            customAudioApps: settings.customAudioApps,
            excludedSystemAudioApps: settings.excludedSystemAudioApps,
            loudnessNormalizationEnabled: settings.loudnessNormalizationEnabled,
            crossfeedMode: settings.crossfeedMode.rawValue,
            stereoBalance: settings.stereoBalance,
            monoAudioEnabled: settings.monoAudioEnabled,
            channelSwapEnabled: settings.channelSwapEnabled,
            stereoWidth: settings.stereoWidth,
            tubeWarmth: settings.tubeWarmth,
            spatialAudioMode: settings.spatialAudioMode.rawValue,
            spatialAudioDepth: settings.spatialAudioDepth,
            spatialRoomSize: settings.spatialRoomSize,
            spatialWidth: settings.spatialWidth,
            spatialDecay: settings.spatialDecay,
            spatialBrightness: settings.spatialBrightness,
            spatialVocalFocus: settings.spatialVocalFocus,
            toneBassDB: settings.toneBassDB,
            toneTrebleDB: settings.toneTrebleDB,
            showSpectrumAnalyzer: settings.showSpectrumAnalyzer,
            showPreEQSpectrum: settings.showPreEQSpectrum,
            showSpectrumPeakHold: settings.showSpectrumPeakHold,
            showTargetCurve: settings.showTargetCurve,
            showPhaseResponse: settings.showPhaseResponse,
            showABGhostCurve: settings.showABGhostCurve,
            abEqualLoudnessMatch: settings.abEqualLoudnessMatch,
            firConvolutionEnabled: settings.firConvolutionEnabled,
            firConvolutionPath: settings.firConvolutionPath,
            firConvolutionMix: settings.firConvolutionMix,
            smoothFadeEnabled: settings.smoothFadeEnabled,
            localAPIEnabled: settings.localAPIEnabled,
            localAPIPort: settings.localAPIPort,
            globalHotKeys: settings.globalHotKeys,
            audioOnlyMode: settings.audioOnlyMode,
            playbackRate: settings.playbackRate,
            preservesPitch: settings.preservesPitch,
            lyricsAlwaysOnTop: settings.lyricsAlwaysOnTop,
            lyricsFontSize: settings.lyricsFontSize,
            lyricsShowRomanization: settings.lyricsShowRomanization,
            lyricsShowThaiTranslation: false,
            lyricsTrackOffsets: lyricsService.exportTrackOffsets(),
            discordRPCEnabled: settings.discordRPCEnabled,
            discordClientID: settings.discordClientID,
            peqEnabled: peqStore.isEnabled,
            customProfiles: peqStore.customProfiles,
            slotAProfile: peqStore.slotAProfile,
            slotBProfile: peqStore.slotBProfile,
            slotCProfile: peqStore.slotCProfile,
            deviceBindings: peqStore.deviceBindings,
            appBindings: peqStore.appBindings,
            listeningEvents: statsService.events,
            nightModeEnabled: settings.nightModeEnabled,
            hiddenMusicSources: Array(settings.hiddenMusicSources).sorted(),
            trackMemories: trackMemory?.allEntriesSorted,
            bookmarks: bookmarkService?.bookmarks,
            customAmbientPresets: ambientService?.customPresets,
            localPlaylists: localPlayer?.playlists,
            appAccentColor: settings.accentColor.rawValue
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            let data = try encoder.encode(payload)
            try data.write(to: url, options: .atomic)
            return "Exported \(payload.customProfiles.count) PEQ profiles & settings"
        } catch {
            return "Backup failed: \(error.localizedDescription)"
        }
    }

    static func importBackupInteractive(
        settings: AppSettings,
        peqStore: PEQStore,
        lyricsService: LyricsService,
        statsService: ListeningStatsService,
        trackMemory: TrackMemoryService? = nil,
        bookmarkService: TrackBookmarkService? = nil,
        ambientService: AmbientSoundService? = nil,
        localPlayer: LocalLosslessPlayerService? = nil
    ) -> String? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.title = "Restore Auralis Backup"
        panel.message = "Select a previously exported Auralis or YouTube Music backup .json file."

        guard panel.runModal() == .OK, let url = panel.url else { return nil }

        let maxBackupBytes = 25 * 1024 * 1024
        func clampFinite(_ value: Double, min lo: Double, max hi: Double, fallback: Double) -> Double {
            guard value.isFinite else { return fallback }
            return min(max(value, lo), hi)
        }
        let allowedFIRExtensions: Set<String> = ["wav", "aif", "aiff", "flac"]

        do {
            let rv = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard rv.isSymbolicLink != true, rv.isRegularFile == true else {
                return "Restore failed: backup must be a regular file"
            }
            if let size = rv.fileSize, size > maxBackupBytes {
                return "Restore failed: backup file exceeds 25 MB limit"
            }
            let data = try Data(contentsOf: url)
            guard data.count <= maxBackupBytes else {
                return "Restore failed: backup file exceeds 25 MB limit"
            }
            let payload = try JSONDecoder().decode(AppBackupPayload.self, from: data)

            if let theme = AppTheme(rawValue: payload.appTheme) { settings.appTheme = theme }
            settings.alwaysOnTop = payload.alwaysOnTop
            settings.miniPlayerOnAllSpaces = payload.miniPlayerOnAllSpaces
            settings.confirmQuitWhenPlaying = payload.confirmQuitWhenPlaying
            settings.showTrackInMenuBar = payload.showTrackInMenuBar
            settings.startHiddenInMenuBar = payload.startHiddenInMenuBar
            settings.globalShortcutsEnabled = payload.globalShortcutsEnabled
            settings.songNotificationsEnabled = payload.songNotificationsEnabled
            settings.sponsorBlockEnabled = payload.sponsorBlockEnabled
            settings.autoSwitchPEQByDevice = payload.autoSwitchPEQByDevice
            settings.autoPauseOnLock = payload.autoPauseOnLock
            settings.autoPauseOnDeviceChange = payload.autoPauseOnDeviceChange
            settings.dynamicHUDEnabled = payload.dynamicHUDEnabled
            settings.perDeviceVolumeEnabled = payload.perDeviceVolumeEnabled
            settings.savedDeviceVolumes = payload.savedDeviceVolumes
            settings.skipSilenceEnabled = payload.skipSilenceEnabled

            if let scopeRaw = payload.dspAudioScope, let scope = DSPAudioScope(rawValue: scopeRaw) {
                settings.dspAudioScope = scope
            }
            if let custom = payload.customAudioApps {
                settings.customAudioApps = custom
            }
            if let excluded = payload.excludedSystemAudioApps {
                settings.excludedSystemAudioApps = excluded
            }
            settings.loudnessNormalizationEnabled = payload.loudnessNormalizationEnabled
            if let cf = CrossfeedMode(rawValue: payload.crossfeedMode) { settings.crossfeedMode = cf }
            settings.stereoBalance = clampFinite(payload.stereoBalance, min: -1.0, max: 1.0, fallback: 0.0)
            settings.monoAudioEnabled = payload.monoAudioEnabled
            if let swap = payload.channelSwapEnabled { settings.channelSwapEnabled = swap }
            settings.stereoWidth = clampFinite(payload.stereoWidth, min: 0.0, max: 2.0, fallback: 1.0)
            settings.tubeWarmth = clampFinite(payload.tubeWarmth, min: 0.0, max: 1.0, fallback: 0.0)
            if let spRaw = payload.spatialAudioMode, let sp = SpatialAudioMode(rawValue: spRaw) {
                settings.spatialAudioMode = sp
            }
            if let spDepth = payload.spatialAudioDepth {
                settings.spatialAudioDepth = clampFinite(spDepth, min: 0.0, max: 1.0, fallback: 0.5)
            }
            if let v = payload.spatialRoomSize { settings.spatialRoomSize = clampFinite(v, min: 0.5, max: 2.0, fallback: 1.0) }
            if let v = payload.spatialWidth { settings.spatialWidth = clampFinite(v, min: 0.0, max: 1.0, fallback: 0.5) }
            if let v = payload.spatialDecay { settings.spatialDecay = clampFinite(v, min: 0.0, max: 1.0, fallback: 0.5) }
            if let v = payload.spatialBrightness { settings.spatialBrightness = clampFinite(v, min: 0.0, max: 1.0, fallback: 0.5) }
            if let v = payload.spatialVocalFocus { settings.spatialVocalFocus = clampFinite(v, min: 0.0, max: 1.0, fallback: 0.5) }
            settings.toneBassDB = clampFinite(payload.toneBassDB, min: -12.0, max: 12.0, fallback: 0.0)
            settings.toneTrebleDB = clampFinite(payload.toneTrebleDB, min: -12.0, max: 12.0, fallback: 0.0)
            settings.showSpectrumAnalyzer = payload.showSpectrumAnalyzer
            if let v = payload.showPreEQSpectrum { settings.showPreEQSpectrum = v }
            if let v = payload.showSpectrumPeakHold { settings.showSpectrumPeakHold = v }
            if let v = payload.showTargetCurve { settings.showTargetCurve = v }
            if let v = payload.showPhaseResponse { settings.showPhaseResponse = v }
            if let ghost = payload.showABGhostCurve { settings.showABGhostCurve = ghost }
            if let v = payload.abEqualLoudnessMatch { settings.abEqualLoudnessMatch = v }
            if let v = payload.firConvolutionEnabled { settings.firConvolutionEnabled = v }
            if let v = payload.firConvolutionPath {
                if v.isEmpty {
                    settings.firConvolutionPath = ""
                } else {
                    let firURL = URL(fileURLWithPath: v)
                    let ext = firURL.pathExtension.lowercased()
                    let firRV = try? firURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                    if allowedFIRExtensions.contains(ext), firRV?.isSymbolicLink != true, firRV?.isRegularFile == true {
                        settings.firConvolutionPath = v
                    }
                }
            }
            if let v = payload.firConvolutionMix { settings.firConvolutionMix = clampFinite(v, min: 0.0, max: 1.0, fallback: 1.0) }
            if let fade = payload.smoothFadeEnabled { settings.smoothFadeEnabled = fade }
            if let api = payload.localAPIEnabled { settings.localAPIEnabled = api }
            if let port = payload.localAPIPort, port >= 1024 && port <= 65535 { settings.localAPIPort = port }
            settings.globalHotKeys = payload.globalHotKeys
            settings.audioOnlyMode = payload.audioOnlyMode
            settings.playbackRate = clampFinite(payload.playbackRate, min: 0.5, max: 2.0, fallback: 1.0)
            settings.preservesPitch = payload.preservesPitch

            settings.lyricsAlwaysOnTop = payload.lyricsAlwaysOnTop
            settings.lyricsFontSize = clampFinite(payload.lyricsFontSize, min: 10.0, max: 40.0, fallback: 18.0)
            settings.lyricsShowRomanization = payload.lyricsShowRomanization
            lyricsService.importTrackOffsets(payload.lyricsTrackOffsets)
            settings.discordRPCEnabled = payload.discordRPCEnabled
            settings.discordClientID = payload.discordClientID

            peqStore.restoreFromBackup(
                isEnabled: payload.peqEnabled,
                customProfiles: payload.customProfiles,
                slotA: payload.slotAProfile,
                slotB: payload.slotBProfile,
                slotC: payload.slotCProfile,
                bindings: payload.deviceBindings,
                appBindings: payload.appBindings
            )
            statsService.replaceAllEvents(payload.listeningEvents)
            if let night = payload.nightModeEnabled { settings.nightModeEnabled = night }
            if let hidden = payload.hiddenMusicSources {
                var filtered = Set(hidden.filter { MusicSource(rawValue: $0) != nil })
                if filtered.count >= MusicSource.allCases.count {
                    filtered.remove(MusicSource.youtubeMusic.rawValue)
                }
                settings.hiddenMusicSources = filtered
                if !settings.isSourceVisible(settings.activeMusicSource), let fallback = settings.orderedVisibleSources.first {
                    settings.activeMusicSource = fallback
                }
            }
            if let mems = payload.trackMemories { trackMemory?.replaceAllEntries(mems) }
            if let bms = payload.bookmarks { bookmarkService?.replaceAllBookmarks(bms) }
            if let amb = payload.customAmbientPresets { ambientService?.replaceCustomPresets(amb) }
            if let pls = payload.localPlaylists { localPlayer?.replaceAllPlaylists(pls) }
            if let accRaw = payload.appAccentColor, let acc = AppAccentColor(rawValue: accRaw) {
                settings.accentColor = acc
            }

            return "Restored \(payload.customProfiles.count) PEQ profiles & settings"
        } catch {
            return "Restore failed: \(error.localizedDescription)"
        }
    }
}
