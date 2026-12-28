import Foundation
import AppKit
import Combine

enum AppTheme: String, CaseIterable, Identifiable {
    case system = "system"
    case light = "light"
    case dark = "dark"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

enum AppAccentColor: String, CaseIterable, Identifiable {
    case crimson = "crimson"
    case ocean = "ocean"
    case emerald = "emerald"
    case amber = "amber"
    case violet = "violet"
    case rose = "rose"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .crimson: return "Crimson"
        case .ocean: return "Ocean"
        case .emerald: return "Emerald"
        case .amber: return "Amber"
        case .violet: return "Violet"
        case .rose: return "Rose"
        }
    }

    var rgb: (r: Double, g: Double, b: Double) {
        switch self {
        case .crimson: return (1.0, 0.0, 0.2)
        case .ocean: return (0.04, 0.52, 1.0)
        case .emerald: return (0.06, 0.73, 0.51)
        case .amber: return (0.96, 0.62, 0.04)
        case .violet: return (0.55, 0.36, 0.96)
        case .rose: return (0.96, 0.25, 0.45)
        }
    }

    var softRGB: (r: Double, g: Double, b: Double) {
        let base = rgb
        return (min(1.0, base.r + 0.14), min(1.0, base.g + 0.16), min(1.0, base.b + 0.14))
    }
}

enum PEQStudioMode: String, CaseIterable, Identifiable {
    case simple = "simple"
    case pro = "pro"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .simple: return "Simple"
        case .pro: return "Pro"
        }
    }
}

@MainActor
final class AppSettings: ObservableObject {
    private enum Keys {
        static let appTheme = "appTheme"
        static let appAccentColor = "appAccentColor"
        static let activeMusicSource = "activeMusicSource"
        static let hiddenMusicSources = "hiddenMusicSources"
        static let tidalPreferredSampleRate = "tidalPreferredSampleRate"
        static let dspAudioScope = "dspAudioScope"
        static let customAudioApps = "customAudioApps"
        static let excludedSystemAudioApps = "excludedSystemAudioApps"
        static let alwaysOnTop = "alwaysOnTop"
        static let miniPlayerOnAllSpaces = "miniPlayerOnAllSpaces"
        static let confirmQuitWhenPlaying = "confirmQuitWhenPlaying"
        static let showTrackInMenuBar = "showTrackInMenuBar"
        static let showAlbumArtDockIcon = "showAlbumArtDockIcon"
        static let startHiddenInMenuBar = "startHiddenInMenuBar"
        static let globalShortcutsEnabled = "globalShortcutsEnabled"
        static let songNotificationsEnabled = "songNotificationsEnabled"
        static let sponsorBlockEnabled = "sponsorBlockEnabled"
        static let autoSwitchPEQByDevice = "autoSwitchPEQByDevice"
        static let autoPauseOnLock = "autoPauseOnLock"
        static let autoPauseOnDeviceChange = "autoPauseOnDeviceChange"
        static let dynamicHUDEnabled = "dynamicHUDEnabled"
        static let loudnessNormalizationEnabled = "loudnessNormalizationEnabled"
        static let crossfeedMode = "crossfeedMode"
        static let stereoBalance = "stereoBalance"
        static let monoAudioEnabled = "monoAudioEnabled"
        static let channelSwapEnabled = "channelSwapEnabled"
        static let monoMakerEnabled = "monoMakerEnabled"
        static let monoMakerCutoffHz = "monoMakerCutoffHz"
        static let polarityInvertMode = "polarityInvertMode"
        static let tpdfDitherMode = "tpdfDitherMode"
        static let msebEnabled = "msebEnabled"
        static let msebSettings = "msebSettings"
        static let aaFilterMode = "aaFilterMode"
        static let dsdGainMode = "dsdGainMode"
        static let limiterCeilingMode = "limiterCeilingMode"
        static let iso226Enabled = "iso226Enabled"
        static let iso226LevelPhon = "iso226LevelPhon"
        static let iso226VolumeLinked = "iso226VolumeLinked"
        static let roomCondition = "roomCondition"
        static let dayNightScheduleEnabled = "dayNightScheduleEnabled"
        static let dayNightStartHour = "dayNightStartHour"
        static let dayNightEndHour = "dayNightEndHour"
        static let dayNightMoodID = "dayNightMoodID"
        static let daytimeMoodID = "daytimeMoodID"
        static let safeExposureMinutes = "safeExposureMinutes"
        static let deEsserAmount = "deEsserAmount"
        static let subBassExciterAmount = "subBassExciterAmount"
        static let tiltEQDB = "tiltEQDB"
        static let imagerLowWidth = "imagerLowWidth"
        static let imagerMidWidth = "imagerMidWidth"
        static let imagerHighWidth = "imagerHighWidth"
        static let transientAttack = "transientAttack"
        static let transientSustain = "transientSustain"
        static let loudnessTargetLUFS = "loudnessTargetLUFS"
        static let stereoWidth = "stereoWidth"
        static let tubeWarmth = "tubeWarmth"
        static let spatialAudioMode = "spatialAudioMode"
        static let spatialAudioDepth = "spatialAudioDepth"
        static let spatialRoomSize = "spatialRoomSize"
        static let spatialWidth = "spatialWidth"
        static let spatialDecay = "spatialDecay"
        static let spatialBrightness = "spatialBrightness"
        static let spatialVocalFocus = "spatialVocalFocus"
        static let toneBassDB = "toneBassDB"
        static let toneTrebleDB = "toneTrebleDB"
        static let peqStudioMode = "peqStudioMode"
        static let showSpectrumAnalyzer = "showSpectrumAnalyzer"
        static let showPreEQSpectrum = "showPreEQSpectrum"
        static let showSpectrumPeakHold = "showSpectrumPeakHold"
        static let showTargetCurve = "showTargetCurve"
        static let showPhaseResponse = "showPhaseResponse"
        static let showABGhostCurve = "showABGhostCurve"
        static let abEqualLoudnessMatch = "abEqualLoudnessMatch"
        static let firConvolutionEnabled = "firConvolutionEnabled"
        static let firConvolutionPath = "firConvolutionPath"
        static let firConvolutionMix = "firConvolutionMix"
        static let cloudSyncEnabled = "cloudSyncEnabled"
        static let cloudSyncFolderPath = "cloudSyncFolderPath"
        static let cloudSyncFolderBookmark = "cloudSyncFolderBookmark"
        static let smoothFadeEnabled = "smoothFadeEnabled"
        static let localAPIEnabled = "localAPIEnabled"
        static let localAPIPort = "localAPIPort"
        static let localAPIToken = "localAPIToken"
        static let perDeviceVolumeEnabled = "perDeviceVolumeEnabled"
        static let savedDeviceVolumes = "savedDeviceVolumes"
        static let skipSilenceEnabled = "skipSilenceEnabled"
        static let globalHotKeyMap = "globalHotKeyMap"
        static let audioOnlyMode = "audioOnlyMode"
        static let playbackRate = "playbackRate"
        static let preservesPitch = "preservesPitch"
        static let discordRPCEnabled = "discordRPCEnabled"
        static let discordClientID = "discordClientID"
        static let lyricsAlwaysOnTop = "lyricsAlwaysOnTop"
        static let lyricsFontSize = "lyricsFontSize"
        static let lyricsShowRomanization = "lyricsShowRomanization"
        static let lyricsShowTranslation = "lyricsShowTranslation"
        static let lyricsTranslationLang = "lyricsTranslationLang"
        static let desktopLyricsLocked = "desktopLyricsLocked"
        static let desktopLyricsFontSize = "desktopLyricsFontSize"
        static let desktopLyricsOpacity = "desktopLyricsOpacity"
        static let desktopLyricsOrigin = "desktopLyricsOrigin"
        static let desktopLyricsShowSecondLine = "desktopLyricsShowSecondLine"
        static let menuBarShowAudioBars = "menuBarShowAudioBars"
        static let nightModeEnabled = "nightModeEnabled"
        static let safeListeningEnabled = "safeListeningEnabled"
        static let safeVolumeCapEnabled = "safeVolumeCapEnabled"
        static let safeMaxVolumePercent = "safeMaxVolumePercent"
        static let focusAutoAmbientEnabled = "focusAutoAmbientEnabled"
        static let focusAmbientSceneID = "focusAmbientSceneID"
        static let focusWarmEQEnabled = "focusWarmEQEnabled"
        static let listenBrainzEnabled = "listenBrainzEnabled"
        static let listenBrainzToken = "listenBrainzToken"
        static let lastFmEnabled = "lastFmEnabled"
        static let lastFmApiKey = "lastFmApiKey"
        static let lastFmApiSecret = "lastFmApiSecret"
        static let lastFmSessionKey = "lastFmSessionKey"
        static let mainWindowFrame = "mainWindowFrame"
        static let miniPlayerOrigin = "miniPlayerOrigin"
        static let audioCapturePermissionFingerprint = "audioCapturePermissionFingerprint"
        static let autoCheckUpdates = "autoCheckUpdates"
        static let skippedUpdateVersion = "skippedUpdateVersion"
        static let lastUpdateCheckAt = "lastUpdateCheckAt"
    }

    private let defaults = UserDefaults.standard
    private let jsonEncoder = JSONEncoder()
    private let jsonDecoder = JSONDecoder()

    @Published var appTheme: AppTheme { didSet { defaults.set(appTheme.rawValue, forKey: Keys.appTheme) } }
    @Published var accentColor: AppAccentColor {
        didSet {
            defaults.set(accentColor.rawValue, forKey: Keys.appAccentColor)
            YTMTheme.applyAccent(accentColor)
        }
    }
    @Published var activeMusicSource: MusicSource { didSet { defaults.set(activeMusicSource.rawValue, forKey: Keys.activeMusicSource) } }
    @Published var hiddenMusicSources: Set<String> { didSet { defaults.set(Array(hiddenMusicSources).sorted(), forKey: Keys.hiddenMusicSources) } }
    @Published var tidalPreferredSampleRate: Double { didSet { defaults.set(tidalPreferredSampleRate, forKey: Keys.tidalPreferredSampleRate) } }

    var orderedVisibleSources: [MusicSource] {
        let visible = MusicSource.allCases.filter { !hiddenMusicSources.contains($0.rawValue) }
        return visible.isEmpty ? [.youtubeMusic] : visible
    }

    func isSourceVisible(_ source: MusicSource) -> Bool {
        !hiddenMusicSources.contains(source.rawValue)
    }

    /// Shows or hides a Music Hub tab in the top toolbar (always keeps at least 1 tab visible).
    func setSourceVisible(_ source: MusicSource, _ visible: Bool) {
        if visible {
            hiddenMusicSources.remove(source.rawValue)
        } else {
            guard orderedVisibleSources.count > 1 else { return }
            hiddenMusicSources.insert(source.rawValue)
            if activeMusicSource == source, let fallback = orderedVisibleSources.first {
                activeMusicSource = fallback
            }
        }
    }
    @Published var dspAudioScope: DSPAudioScope { didSet { defaults.set(dspAudioScope.rawValue, forKey: Keys.dspAudioScope) } }
    @Published var customAudioApps: [CustomAudioApp] { didSet { saveCustomAudioApps() } }
    @Published var excludedSystemAudioApps: [CustomAudioApp] { didSet { saveExcludedSystemAudioApps() } }
    @Published var isEffectiveDarkMode: Bool = true
    @Published var alwaysOnTop: Bool { didSet { defaults.set(alwaysOnTop, forKey: Keys.alwaysOnTop) } }
    @Published var miniPlayerOnAllSpaces: Bool { didSet { defaults.set(miniPlayerOnAllSpaces, forKey: Keys.miniPlayerOnAllSpaces) } }
    @Published var confirmQuitWhenPlaying: Bool { didSet { defaults.set(confirmQuitWhenPlaying, forKey: Keys.confirmQuitWhenPlaying) } }
    @Published var showTrackInMenuBar: Bool { didSet { defaults.set(showTrackInMenuBar, forKey: Keys.showTrackInMenuBar) } }
    @Published var showAlbumArtDockIcon: Bool { didSet { defaults.set(showAlbumArtDockIcon, forKey: Keys.showAlbumArtDockIcon) } }
    @Published var startHiddenInMenuBar: Bool { didSet { defaults.set(startHiddenInMenuBar, forKey: Keys.startHiddenInMenuBar) } }
    @Published var globalShortcutsEnabled: Bool { didSet { defaults.set(globalShortcutsEnabled, forKey: Keys.globalShortcutsEnabled) } }
    @Published var songNotificationsEnabled: Bool { didSet { defaults.set(songNotificationsEnabled, forKey: Keys.songNotificationsEnabled) } }
    @Published var sponsorBlockEnabled: Bool { didSet { defaults.set(sponsorBlockEnabled, forKey: Keys.sponsorBlockEnabled) } }
    @Published var autoSwitchPEQByDevice: Bool { didSet { defaults.set(autoSwitchPEQByDevice, forKey: Keys.autoSwitchPEQByDevice) } }
    @Published var autoPauseOnLock: Bool { didSet { defaults.set(autoPauseOnLock, forKey: Keys.autoPauseOnLock) } }
    @Published var autoPauseOnDeviceChange: Bool { didSet { defaults.set(autoPauseOnDeviceChange, forKey: Keys.autoPauseOnDeviceChange) } }
    @Published var dynamicHUDEnabled: Bool { didSet { defaults.set(dynamicHUDEnabled, forKey: Keys.dynamicHUDEnabled) } }

    // Audio & Playback
    @Published var loudnessNormalizationEnabled: Bool { didSet { defaults.set(loudnessNormalizationEnabled, forKey: Keys.loudnessNormalizationEnabled) } }
    @Published var crossfeedMode: CrossfeedMode { didSet { defaults.set(crossfeedMode.rawValue, forKey: Keys.crossfeedMode) } }
    @Published var stereoBalance: Double { didSet { defaults.set(stereoBalance, forKey: Keys.stereoBalance) } }
    @Published var monoAudioEnabled: Bool { didSet { defaults.set(monoAudioEnabled, forKey: Keys.monoAudioEnabled) } }
    @Published var channelSwapEnabled: Bool { didSet { defaults.set(channelSwapEnabled, forKey: Keys.channelSwapEnabled) } }
    @Published var monoMakerEnabled: Bool { didSet { defaults.set(monoMakerEnabled, forKey: Keys.monoMakerEnabled) } }
    @Published var monoMakerCutoffHz: Double { didSet { defaults.set(monoMakerCutoffHz, forKey: Keys.monoMakerCutoffHz) } }
    @Published var polarityInvertMode: PolarityInvertMode { didSet { defaults.set(polarityInvertMode.rawValue, forKey: Keys.polarityInvertMode) } }
    @Published var tpdfDitherMode: TPDFDitherMode { didSet { defaults.set(tpdfDitherMode.rawValue, forKey: Keys.tpdfDitherMode) } }
    @Published var msebEnabled: Bool { didSet { defaults.set(msebEnabled, forKey: Keys.msebEnabled) } }
    @Published var msebSettings: MSEBSettings {
        didSet {
            if let data = try? jsonEncoder.encode(msebSettings) {
                defaults.set(data, forKey: Keys.msebSettings)
            }
        }
    }
    @Published var aaFilterMode: AntialiasingFilterMode { didSet { defaults.set(aaFilterMode.rawValue, forKey: Keys.aaFilterMode) } }
    @Published var dsdGainMode: DSDGainMode { didSet { defaults.set(dsdGainMode.rawValue, forKey: Keys.dsdGainMode) } }
    @Published var limiterCeilingMode: LimiterCeilingMode { didSet { defaults.set(limiterCeilingMode.rawValue, forKey: Keys.limiterCeilingMode) } }
    @Published var iso226Enabled: Bool { didSet { defaults.set(iso226Enabled, forKey: Keys.iso226Enabled) } }
    @Published var iso226LevelPhon: Double { didSet { defaults.set(iso226LevelPhon, forKey: Keys.iso226LevelPhon) } }
    @Published var iso226VolumeLinked: Bool { didSet { defaults.set(iso226VolumeLinked, forKey: Keys.iso226VolumeLinked) } }
    @Published var roomCondition: RoomCondition { didSet { defaults.set(roomCondition.rawValue, forKey: Keys.roomCondition) } }
    @Published var dayNightScheduleEnabled: Bool { didSet { defaults.set(dayNightScheduleEnabled, forKey: Keys.dayNightScheduleEnabled) } }
    @Published var dayNightStartHour: Int { didSet { defaults.set(min(max(dayNightStartHour, 0), 23), forKey: Keys.dayNightStartHour) } }
    @Published var dayNightEndHour: Int { didSet { defaults.set(min(max(dayNightEndHour, 0), 23), forKey: Keys.dayNightEndHour) } }
    @Published var dayNightMoodID: String { didSet { defaults.set(dayNightMoodID, forKey: Keys.dayNightMoodID) } }
    @Published var daytimeMoodID: String { didSet { defaults.set(daytimeMoodID, forKey: Keys.daytimeMoodID) } }
    @Published var deEsserAmount: Double { didSet { defaults.set(deEsserAmount, forKey: Keys.deEsserAmount) } }
    @Published var subBassExciterAmount: Double { didSet { defaults.set(subBassExciterAmount, forKey: Keys.subBassExciterAmount) } }
    @Published var tiltEQDB: Double { didSet { defaults.set(tiltEQDB, forKey: Keys.tiltEQDB) } }
    @Published var imagerLowWidth: Double { didSet { defaults.set(imagerLowWidth, forKey: Keys.imagerLowWidth) } }
    @Published var imagerMidWidth: Double { didSet { defaults.set(imagerMidWidth, forKey: Keys.imagerMidWidth) } }
    @Published var imagerHighWidth: Double { didSet { defaults.set(imagerHighWidth, forKey: Keys.imagerHighWidth) } }
    @Published var transientAttack: Double { didSet { defaults.set(transientAttack, forKey: Keys.transientAttack) } }
    @Published var transientSustain: Double { didSet { defaults.set(transientSustain, forKey: Keys.transientSustain) } }
    @Published var loudnessTargetLUFS: LoudnessTargetLUFS { didSet { defaults.set(loudnessTargetLUFS.rawValue, forKey: Keys.loudnessTargetLUFS) } }
    @Published var stereoWidth: Double { didSet { defaults.set(stereoWidth, forKey: Keys.stereoWidth) } }
    @Published var tubeWarmth: Double { didSet { defaults.set(tubeWarmth, forKey: Keys.tubeWarmth) } }
    @Published var spatialAudioMode: SpatialAudioMode { didSet { defaults.set(spatialAudioMode.rawValue, forKey: Keys.spatialAudioMode) } }
    @Published var spatialAudioDepth: Double { didSet { defaults.set(spatialAudioDepth, forKey: Keys.spatialAudioDepth) } }
    @Published var spatialRoomSize: Double { didSet { defaults.set(spatialRoomSize, forKey: Keys.spatialRoomSize) } }
    @Published var spatialWidth: Double { didSet { defaults.set(spatialWidth, forKey: Keys.spatialWidth) } }
    @Published var spatialDecay: Double { didSet { defaults.set(spatialDecay, forKey: Keys.spatialDecay) } }
    @Published var spatialBrightness: Double { didSet { defaults.set(spatialBrightness, forKey: Keys.spatialBrightness) } }
    @Published var spatialVocalFocus: Double { didSet { defaults.set(spatialVocalFocus, forKey: Keys.spatialVocalFocus) } }
    @Published var toneBassDB: Double { didSet { defaults.set(toneBassDB, forKey: Keys.toneBassDB) } }
    @Published var toneTrebleDB: Double { didSet { defaults.set(toneTrebleDB, forKey: Keys.toneTrebleDB) } }
    @Published var peqStudioMode: PEQStudioMode { didSet { defaults.set(peqStudioMode.rawValue, forKey: Keys.peqStudioMode) } }
    @Published var showSpectrumAnalyzer: Bool { didSet { defaults.set(showSpectrumAnalyzer, forKey: Keys.showSpectrumAnalyzer) } }
    @Published var showPreEQSpectrum: Bool { didSet { defaults.set(showPreEQSpectrum, forKey: Keys.showPreEQSpectrum) } }
    @Published var showSpectrumPeakHold: Bool { didSet { defaults.set(showSpectrumPeakHold, forKey: Keys.showSpectrumPeakHold) } }
    @Published var showTargetCurve: Bool { didSet { defaults.set(showTargetCurve, forKey: Keys.showTargetCurve) } }
    @Published var showPhaseResponse: Bool { didSet { defaults.set(showPhaseResponse, forKey: Keys.showPhaseResponse) } }
    @Published var showABGhostCurve: Bool { didSet { defaults.set(showABGhostCurve, forKey: Keys.showABGhostCurve) } }
    @Published var abEqualLoudnessMatch: Bool { didSet { defaults.set(abEqualLoudnessMatch, forKey: Keys.abEqualLoudnessMatch) } }
    @Published var firConvolutionEnabled: Bool { didSet { defaults.set(firConvolutionEnabled, forKey: Keys.firConvolutionEnabled) } }
    @Published var firConvolutionPath: String { didSet { defaults.set(firConvolutionPath, forKey: Keys.firConvolutionPath) } }
    @Published var firConvolutionMix: Double { didSet { defaults.set(firConvolutionMix, forKey: Keys.firConvolutionMix) } }
    @Published var cloudSyncEnabled: Bool { didSet { defaults.set(cloudSyncEnabled, forKey: Keys.cloudSyncEnabled) } }
    @Published var cloudSyncFolderPath: String { didSet { defaults.set(cloudSyncFolderPath, forKey: Keys.cloudSyncFolderPath) } }
    var cloudSyncFolderBookmark: Data {
        get { defaults.data(forKey: Keys.cloudSyncFolderBookmark) ?? Data() }
        set { defaults.set(newValue, forKey: Keys.cloudSyncFolderBookmark) }
    }
    @Published var smoothFadeEnabled: Bool { didSet { defaults.set(smoothFadeEnabled, forKey: Keys.smoothFadeEnabled) } }
    private var isBootstrappingSecrets: Bool = true
    private var localAPITokenLoaded: Bool = false
    private var listenBrainzTokenLoaded: Bool = false
    private var lastFmSecretsLoaded: Bool = false

    @Published var localAPIEnabled: Bool {
        didSet {
            defaults.set(localAPIEnabled, forKey: Keys.localAPIEnabled)
            if localAPIEnabled && !isBootstrappingSecrets { ensureLocalAPITokenLoaded() }
        }
    }
    @Published var localAPIPort: Int { didSet { defaults.set(localAPIPort, forKey: Keys.localAPIPort) } }
    @Published var localAPIToken: String {
        didSet {
            guard !isBootstrappingSecrets, localAPITokenLoaded else { return }
            KeychainStore.write(localAPIToken, account: Keys.localAPIToken)
        }
    }

    func ensureLocalAPITokenLoaded() {
        guard !localAPITokenLoaded else { return }
        localAPITokenLoaded = true
        let migrated = KeychainStore.loadOrMigrate(account: Keys.localAPIToken, defaults: defaults, key: Keys.localAPIToken)
        if migrated.count >= 32 {
            localAPIToken = migrated
        } else {
            let fresh = Self.generateLocalAPIToken()
            localAPIToken = fresh
        }
    }

    /// Generates a 256-bit cryptographically random hex token for Localhost API authentication.
    /// Never exported in backups or Cloud Sync snapshots.
    nonisolated static func generateLocalAPIToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        if status == errSecSuccess {
            return bytes.map { String(format: "%02x", $0) }.joined()
        }
        return (UUID().uuidString + UUID().uuidString).replacingOccurrences(of: "-", with: "").lowercased()
    }

    func regenerateLocalAPIToken() {
        localAPITokenLoaded = true
        localAPIToken = Self.generateLocalAPIToken()
    }
    @Published var perDeviceVolumeEnabled: Bool { didSet { defaults.set(perDeviceVolumeEnabled, forKey: Keys.perDeviceVolumeEnabled) } }
    @Published var savedDeviceVolumes: [String: Double] { didSet { saveDeviceVolumes() } }
    @Published var skipSilenceEnabled: Bool { didSet { defaults.set(skipSilenceEnabled, forKey: Keys.skipSilenceEnabled) } }
    @Published var globalHotKeys: GlobalHotKeyMap { didSet { saveHotKeys() } }
    @Published var audioOnlyMode: Bool { didSet { defaults.set(audioOnlyMode, forKey: Keys.audioOnlyMode) } }
    @Published var playbackRate: Double { didSet { defaults.set(playbackRate, forKey: Keys.playbackRate) } }
    @Published var preservesPitch: Bool { didSet { defaults.set(preservesPitch, forKey: Keys.preservesPitch) } }

    // Lyrics
    @Published var lyricsAlwaysOnTop: Bool { didSet { defaults.set(lyricsAlwaysOnTop, forKey: Keys.lyricsAlwaysOnTop) } }
    @Published var lyricsFontSize: Double { didSet { defaults.set(lyricsFontSize, forKey: Keys.lyricsFontSize) } }
    @Published var lyricsShowRomanization: Bool { didSet { defaults.set(lyricsShowRomanization, forKey: Keys.lyricsShowRomanization) } }
    @Published var lyricsShowTranslation: Bool { didSet { defaults.set(lyricsShowTranslation, forKey: Keys.lyricsShowTranslation) } }
    @Published var lyricsTranslationLang: String { didSet { defaults.set(lyricsTranslationLang, forKey: Keys.lyricsTranslationLang) } }
    @Published var desktopLyricsLocked: Bool { didSet { defaults.set(desktopLyricsLocked, forKey: Keys.desktopLyricsLocked) } }
    @Published var desktopLyricsFontSize: Double { didSet { defaults.set(desktopLyricsFontSize, forKey: Keys.desktopLyricsFontSize) } }
    @Published var desktopLyricsOpacity: Double { didSet { defaults.set(desktopLyricsOpacity, forKey: Keys.desktopLyricsOpacity) } }
    @Published var desktopLyricsShowSecondLine: Bool { didSet { defaults.set(desktopLyricsShowSecondLine, forKey: Keys.desktopLyricsShowSecondLine) } }
    @Published var menuBarShowAudioBars: Bool { didSet { defaults.set(menuBarShowAudioBars, forKey: Keys.menuBarShowAudioBars) } }
    @Published var nightModeEnabled: Bool { didSet { defaults.set(nightModeEnabled, forKey: Keys.nightModeEnabled) } }
    @Published var safeListeningEnabled: Bool { didSet { defaults.set(safeListeningEnabled, forKey: Keys.safeListeningEnabled) } }
    @Published var safeExposureMinutes: Int { didSet { defaults.set(min(max(safeExposureMinutes, 15), 120), forKey: Keys.safeExposureMinutes) } }
    @Published var safeVolumeCapEnabled: Bool { didSet { defaults.set(safeVolumeCapEnabled, forKey: Keys.safeVolumeCapEnabled) } }
    @Published var safeMaxVolumePercent: Double { didSet { defaults.set(safeMaxVolumePercent, forKey: Keys.safeMaxVolumePercent) } }
    @Published var focusAutoAmbientEnabled: Bool { didSet { defaults.set(focusAutoAmbientEnabled, forKey: Keys.focusAutoAmbientEnabled) } }
    @Published var focusAmbientSceneID: String { didSet { defaults.set(focusAmbientSceneID, forKey: Keys.focusAmbientSceneID) } }
    @Published var focusWarmEQEnabled: Bool { didSet { defaults.set(focusWarmEQEnabled, forKey: Keys.focusWarmEQEnabled) } }

    // Scrobbling (ListenBrainz & Last.fm) — tokens are lazy-loaded from Keychain only when enabled.
    @Published var listenBrainzEnabled: Bool {
        didSet {
            defaults.set(listenBrainzEnabled, forKey: Keys.listenBrainzEnabled)
            if listenBrainzEnabled && !isBootstrappingSecrets { ensureListenBrainzTokenLoaded() }
        }
    }
    @Published var listenBrainzToken: String {
        didSet {
            guard !isBootstrappingSecrets else { return }
            listenBrainzTokenLoaded = true
            KeychainStore.write(listenBrainzToken, account: Keys.listenBrainzToken)
        }
    }
    @Published var lastFmEnabled: Bool {
        didSet {
            defaults.set(lastFmEnabled, forKey: Keys.lastFmEnabled)
            if lastFmEnabled && !isBootstrappingSecrets { ensureLastFmSecretsLoaded() }
        }
    }
    @Published var lastFmApiKey: String { didSet { defaults.set(lastFmApiKey, forKey: Keys.lastFmApiKey) } }
    @Published var lastFmApiSecret: String {
        didSet {
            guard !isBootstrappingSecrets else { return }
            lastFmSecretsLoaded = true
            KeychainStore.write(lastFmApiSecret, account: Keys.lastFmApiSecret)
        }
    }
    @Published var lastFmSessionKey: String {
        didSet {
            guard !isBootstrappingSecrets else { return }
            lastFmSecretsLoaded = true
            KeychainStore.write(lastFmSessionKey, account: Keys.lastFmSessionKey)
        }
    }

    func ensureListenBrainzTokenLoaded() {
        guard !listenBrainzTokenLoaded else { return }
        listenBrainzTokenLoaded = true
        let wasBoot = isBootstrappingSecrets
        isBootstrappingSecrets = true
        listenBrainzToken = KeychainStore.loadOrMigrate(account: Keys.listenBrainzToken, defaults: defaults, key: Keys.listenBrainzToken)
        isBootstrappingSecrets = wasBoot
    }

    func ensureLastFmSecretsLoaded() {
        guard !lastFmSecretsLoaded else { return }
        lastFmSecretsLoaded = true
        let wasBoot = isBootstrappingSecrets
        isBootstrappingSecrets = true
        lastFmApiSecret = KeychainStore.loadOrMigrate(account: Keys.lastFmApiSecret, defaults: defaults, key: Keys.lastFmApiSecret)
        lastFmSessionKey = KeychainStore.loadOrMigrate(account: Keys.lastFmSessionKey, defaults: defaults, key: Keys.lastFmSessionKey)
        isBootstrappingSecrets = wasBoot
    }

    // Discord RPC
    @Published var discordRPCEnabled: Bool { didSet { defaults.set(discordRPCEnabled, forKey: Keys.discordRPCEnabled) } }
    @Published var discordClientID: String { didSet { defaults.set(discordClientID, forKey: Keys.discordClientID) } }

    @Published var isMiniPlayerActive: Bool = false
    @Published var isLyricsActive: Bool = false
    @Published var isDesktopLyricsActive: Bool = false
    @Published var isCinemaActive: Bool = false
    /// Stable fingerprint of the current app binary (version + executable mtime + size).
    /// Because ad-hoc signed macOS builds get a new CDHash on rebuild/brew-upgrade, keying permission
    /// confirmation to the binary fingerprint guarantees our Permissions explanation screen always
    /// appears BEFORE macOS re-prompts for System Audio Recording access, while staying silent on normal relaunches.
    static let currentBinaryFingerprint: String = {
        let ver = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.0"
        guard let execURL = Bundle.main.executableURL,
              let attrs = try? FileManager.default.attributesOfItem(atPath: execURL.path) else {
            return ver
        }
        let mtime = Int((attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        return "\(ver)|\(mtime)|\(size)"
    }()

    @Published var audioCapturePermissionFingerprint: String {
        didSet { defaults.set(audioCapturePermissionFingerprint, forKey: Keys.audioCapturePermissionFingerprint) }
    }

    var audioCapturePermissionConfirmed: Bool {
        get { audioCapturePermissionFingerprint == Self.currentBinaryFingerprint }
        set { audioCapturePermissionFingerprint = newValue ? Self.currentBinaryFingerprint : "" }
    }

    var hadPreviouslyConfirmedAudioPermission: Bool {
        !audioCapturePermissionFingerprint.isEmpty && !audioCapturePermissionConfirmed
    }
    @Published var autoCheckUpdates: Bool {
        didSet { defaults.set(autoCheckUpdates, forKey: Keys.autoCheckUpdates) }
    }
    var skippedUpdateVersion: String {
        get { defaults.string(forKey: Keys.skippedUpdateVersion) ?? "" }
        set { defaults.set(newValue, forKey: Keys.skippedUpdateVersion) }
    }
    var lastUpdateCheckAt: Date? {
        get {
            let t = defaults.double(forKey: Keys.lastUpdateCheckAt)
            return t > 0 ? Date(timeIntervalSince1970: t) : nil
        }
        set {
            defaults.set(newValue?.timeIntervalSince1970 ?? 0, forKey: Keys.lastUpdateCheckAt)
        }
    }

    init() {
        defaults.register(defaults: [
            Keys.appTheme: AppTheme.system.rawValue,
            Keys.activeMusicSource: MusicSource.youtubeMusic.rawValue,
            Keys.dspAudioScope: DSPAudioScope.selectedApps.rawValue,
            Keys.alwaysOnTop: false,
            Keys.miniPlayerOnAllSpaces: true,
            Keys.confirmQuitWhenPlaying: true,
            Keys.showTrackInMenuBar: false,
            Keys.showAlbumArtDockIcon: true,
            Keys.startHiddenInMenuBar: false,
            Keys.globalShortcutsEnabled: true,
            Keys.songNotificationsEnabled: true,
            Keys.sponsorBlockEnabled: true,
            Keys.autoSwitchPEQByDevice: true,
            Keys.autoPauseOnLock: true,
            Keys.autoPauseOnDeviceChange: true,
            Keys.dynamicHUDEnabled: true,
            Keys.loudnessNormalizationEnabled: false,
            Keys.nightModeEnabled: false,
            Keys.safeListeningEnabled: false,
            Keys.safeExposureMinutes: 60,
            Keys.safeVolumeCapEnabled: false,
            Keys.safeMaxVolumePercent: 80.0,
            Keys.focusAutoAmbientEnabled: false,
            Keys.focusAmbientSceneID: "focus-rain",
            Keys.focusWarmEQEnabled: false,
            Keys.desktopLyricsShowSecondLine: true,
            Keys.menuBarShowAudioBars: true,
            Keys.crossfeedMode: CrossfeedMode.off.rawValue,
            Keys.stereoBalance: 0.0,
            Keys.monoAudioEnabled: false,
            Keys.channelSwapEnabled: false,
            Keys.monoMakerEnabled: false,
            Keys.monoMakerCutoffHz: 100.0,
            Keys.polarityInvertMode: PolarityInvertMode.off.rawValue,
            Keys.tpdfDitherMode: TPDFDitherMode.off.rawValue,
            Keys.msebEnabled: false,
            Keys.aaFilterMode: AntialiasingFilterMode.off.rawValue,
            Keys.dsdGainMode: DSDGainMode.db6.rawValue,
            Keys.limiterCeilingMode: LimiterCeilingMode.db05.rawValue,
            Keys.iso226Enabled: false,
            Keys.iso226LevelPhon: 65.0,
            Keys.iso226VolumeLinked: false,
            Keys.roomCondition: RoomCondition.neutral.rawValue,
            Keys.dayNightScheduleEnabled: false,
            Keys.dayNightStartHour: 22,
            Keys.dayNightEndHour: 7,
            Keys.dayNightMoodID: "late-night",
            Keys.daytimeMoodID: "",
            Keys.deEsserAmount: 0.0,
            Keys.subBassExciterAmount: 0.0,
            Keys.tiltEQDB: 0.0,
            Keys.imagerLowWidth: 1.0,
            Keys.imagerMidWidth: 1.0,
            Keys.imagerHighWidth: 1.0,
            Keys.transientAttack: 0.0,
            Keys.transientSustain: 0.0,
            Keys.loudnessTargetLUFS: LoudnessTargetLUFS.db14.rawValue,
            Keys.stereoWidth: 1.0,
            Keys.tubeWarmth: 0.0,
            Keys.spatialAudioMode: SpatialAudioMode.off.rawValue,
            Keys.spatialAudioDepth: 0.65,
            Keys.spatialRoomSize: 1.0,
            Keys.spatialWidth: 0.65,
            Keys.spatialDecay: 0.55,
            Keys.spatialBrightness: 0.55,
            Keys.spatialVocalFocus: 0.50,
            Keys.toneBassDB: 0.0,
            Keys.toneTrebleDB: 0.0,
            Keys.peqStudioMode: PEQStudioMode.simple.rawValue,
            Keys.showSpectrumAnalyzer: true,
            Keys.showPreEQSpectrum: false,
            Keys.showSpectrumPeakHold: true,
            Keys.showTargetCurve: false,
            Keys.showPhaseResponse: false,
            Keys.showABGhostCurve: true,
            Keys.abEqualLoudnessMatch: true,
            Keys.firConvolutionEnabled: false,
            Keys.firConvolutionPath: "",
            Keys.firConvolutionMix: 1.0,
            Keys.cloudSyncEnabled: false,
            Keys.cloudSyncFolderPath: "",
            Keys.smoothFadeEnabled: true,
            Keys.localAPIEnabled: false,
            Keys.localAPIPort: 26538,
            Keys.perDeviceVolumeEnabled: true,
            Keys.skipSilenceEnabled: false,
            Keys.audioOnlyMode: false,
            Keys.playbackRate: 1.0,
            Keys.preservesPitch: true,
            Keys.lyricsAlwaysOnTop: true,
            Keys.lyricsFontSize: 18.0,
            Keys.lyricsShowRomanization: false,
            Keys.lyricsShowTranslation: false,
            Keys.lyricsTranslationLang: "th",
            Keys.desktopLyricsLocked: true,
            Keys.desktopLyricsFontSize: 18.0,
            Keys.desktopLyricsOpacity: 0.62,
            Keys.listenBrainzEnabled: false,
            Keys.lastFmEnabled: false,
            Keys.lastFmApiKey: "",
            Keys.discordRPCEnabled: false,
            Keys.discordClientID: "463151177836658699",
            Keys.audioCapturePermissionFingerprint: "",
            Keys.autoCheckUpdates: true
        ])

        let themeRaw = defaults.string(forKey: Keys.appTheme) ?? AppTheme.system.rawValue
        self.appTheme = AppTheme(rawValue: themeRaw) ?? .system
        let accentRaw = defaults.string(forKey: Keys.appAccentColor) ?? AppAccentColor.crimson.rawValue
        let resolvedAccent = AppAccentColor(rawValue: accentRaw) ?? .crimson
        self.accentColor = resolvedAccent
        YTMTheme.applyAccent(resolvedAccent)
        let srcRaw = defaults.string(forKey: Keys.activeMusicSource) ?? MusicSource.youtubeMusic.rawValue
        self.activeMusicSource = MusicSource(rawValue: srcRaw) ?? .youtubeMusic
        let hiddenRaw = defaults.stringArray(forKey: Keys.hiddenMusicSources) ?? []
        var hiddenSet = Set(hiddenRaw.filter { MusicSource(rawValue: $0) != nil })
        if hiddenSet.count >= MusicSource.allCases.count {
            hiddenSet.remove(MusicSource.youtubeMusic.rawValue)
        }
        self.hiddenMusicSources = hiddenSet
        let savedTidalRate = defaults.double(forKey: Keys.tidalPreferredSampleRate)
        self.tidalPreferredSampleRate = (savedTidalRate.isFinite && savedTidalRate >= 44_100) ? savedTidalRate : 0
        let scopeRaw = defaults.string(forKey: Keys.dspAudioScope) ?? DSPAudioScope.selectedApps.rawValue
        self.dspAudioScope = DSPAudioScope(rawValue: scopeRaw) ?? .selectedApps
        if let customData = defaults.data(forKey: Keys.customAudioApps),
           let decoded = try? jsonDecoder.decode([CustomAudioApp].self, from: customData) {
            self.customAudioApps = decoded
        } else {
            self.customAudioApps = []
        }
        if let exclData = defaults.data(forKey: Keys.excludedSystemAudioApps),
           let decoded = try? jsonDecoder.decode([CustomAudioApp].self, from: exclData) {
            self.excludedSystemAudioApps = decoded
        } else {
            self.excludedSystemAudioApps = []
        }
        self.alwaysOnTop = defaults.bool(forKey: Keys.alwaysOnTop)
        self.miniPlayerOnAllSpaces = defaults.bool(forKey: Keys.miniPlayerOnAllSpaces)
        self.confirmQuitWhenPlaying = defaults.bool(forKey: Keys.confirmQuitWhenPlaying)
        self.showTrackInMenuBar = defaults.bool(forKey: Keys.showTrackInMenuBar)
        self.showAlbumArtDockIcon = defaults.bool(forKey: Keys.showAlbumArtDockIcon)
        self.startHiddenInMenuBar = defaults.bool(forKey: Keys.startHiddenInMenuBar)
        self.globalShortcutsEnabled = defaults.bool(forKey: Keys.globalShortcutsEnabled)
        self.songNotificationsEnabled = defaults.bool(forKey: Keys.songNotificationsEnabled)
        self.sponsorBlockEnabled = defaults.bool(forKey: Keys.sponsorBlockEnabled)
        self.autoSwitchPEQByDevice = defaults.bool(forKey: Keys.autoSwitchPEQByDevice)
        self.autoPauseOnLock = defaults.bool(forKey: Keys.autoPauseOnLock)
        self.autoPauseOnDeviceChange = defaults.bool(forKey: Keys.autoPauseOnDeviceChange)
        self.dynamicHUDEnabled = defaults.bool(forKey: Keys.dynamicHUDEnabled)
        self.loudnessNormalizationEnabled = defaults.bool(forKey: Keys.loudnessNormalizationEnabled)
        self.crossfeedMode = CrossfeedMode(rawValue: defaults.string(forKey: Keys.crossfeedMode) ?? "off") ?? .off
        self.stereoBalance = min(max(defaults.double(forKey: Keys.stereoBalance), -1.0), 1.0)
        self.monoAudioEnabled = defaults.bool(forKey: Keys.monoAudioEnabled)
        self.channelSwapEnabled = defaults.bool(forKey: Keys.channelSwapEnabled)
        self.monoMakerEnabled = defaults.bool(forKey: Keys.monoMakerEnabled)
        let savedCutoff = defaults.double(forKey: Keys.monoMakerCutoffHz)
        self.monoMakerCutoffHz = savedCutoff.isFinite ? min(max(savedCutoff, 60.0), 150.0) : 100.0
        self.polarityInvertMode = PolarityInvertMode(rawValue: defaults.string(forKey: Keys.polarityInvertMode) ?? "") ?? .off
        self.tpdfDitherMode = TPDFDitherMode(rawValue: defaults.string(forKey: Keys.tpdfDitherMode) ?? "") ?? .off
        self.msebEnabled = defaults.bool(forKey: Keys.msebEnabled)
        if let msebData = defaults.data(forKey: Keys.msebSettings),
           let decoded = try? jsonDecoder.decode(MSEBSettings.self, from: msebData) {
            self.msebSettings = decoded
        } else {
            self.msebSettings = .neutral
        }
        self.aaFilterMode = AntialiasingFilterMode(rawValue: defaults.string(forKey: Keys.aaFilterMode) ?? "") ?? .off
        self.dsdGainMode = DSDGainMode(rawValue: defaults.string(forKey: Keys.dsdGainMode) ?? "") ?? .db6
        self.limiterCeilingMode = LimiterCeilingMode(rawValue: defaults.string(forKey: Keys.limiterCeilingMode) ?? "") ?? .db05
        self.iso226Enabled = defaults.bool(forKey: Keys.iso226Enabled)
        let savedPhon = defaults.double(forKey: Keys.iso226LevelPhon)
        self.iso226LevelPhon = savedPhon.isFinite ? min(max(savedPhon, ISO226LoudnessContour.minPhon), ISO226LoudnessContour.maxPhon) : 65.0
        self.iso226VolumeLinked = defaults.bool(forKey: Keys.iso226VolumeLinked)
        self.roomCondition = RoomCondition(rawValue: defaults.string(forKey: Keys.roomCondition) ?? "") ?? .neutral
        self.dayNightScheduleEnabled = defaults.bool(forKey: Keys.dayNightScheduleEnabled)
        let dnStart = defaults.integer(forKey: Keys.dayNightStartHour)
        let dnEnd = defaults.integer(forKey: Keys.dayNightEndHour)
        self.dayNightStartHour = (dnStart >= 0 && dnStart <= 23) ? dnStart : 22
        self.dayNightEndHour = (dnEnd >= 0 && dnEnd <= 23) ? dnEnd : 7
        self.dayNightMoodID = defaults.string(forKey: Keys.dayNightMoodID) ?? "late-night"
        self.daytimeMoodID = defaults.string(forKey: Keys.daytimeMoodID) ?? ""
        self.deEsserAmount = min(max(defaults.double(forKey: Keys.deEsserAmount), 0.0), 1.0)
        self.subBassExciterAmount = min(max(defaults.double(forKey: Keys.subBassExciterAmount), 0.0), 1.0)
        let savedTilt = defaults.double(forKey: Keys.tiltEQDB)
        self.tiltEQDB = savedTilt.isFinite ? min(max(savedTilt, -6.0), 6.0) : 0.0
        let imL = defaults.double(forKey: Keys.imagerLowWidth)
        let imM = defaults.double(forKey: Keys.imagerMidWidth)
        let imH = defaults.double(forKey: Keys.imagerHighWidth)
        self.imagerLowWidth = (imL.isFinite && imL >= 0.0 && imL <= 2.0) ? imL : 1.0
        self.imagerMidWidth = (imM.isFinite && imM >= 0.0 && imM <= 2.0) ? imM : 1.0
        self.imagerHighWidth = (imH.isFinite && imH >= 0.0 && imH <= 2.0) ? imH : 1.0
        let trAtk = defaults.double(forKey: Keys.transientAttack)
        let trSus = defaults.double(forKey: Keys.transientSustain)
        self.transientAttack = trAtk.isFinite ? min(max(trAtk, -1.0), 1.0) : 0.0
        self.transientSustain = trSus.isFinite ? min(max(trSus, -1.0), 1.0) : 0.0
        let lufsRaw = defaults.integer(forKey: Keys.loudnessTargetLUFS)
        self.loudnessTargetLUFS = LoudnessTargetLUFS(rawValue: lufsRaw) ?? .db14
        let w = defaults.double(forKey: Keys.stereoWidth)
        self.stereoWidth = (w >= 0.5 && w <= 1.5) ? w : 1.0
        self.tubeWarmth = min(max(defaults.double(forKey: Keys.tubeWarmth), 0.0), 1.0)
        self.spatialAudioMode = SpatialAudioMode(rawValue: defaults.string(forKey: Keys.spatialAudioMode) ?? "off") ?? .off
        let spDepth = defaults.double(forKey: Keys.spatialAudioDepth)
        self.spatialAudioDepth = (spDepth >= 0.0 && spDepth <= 1.0) ? spDepth : 0.65
        let spRoom = defaults.double(forKey: Keys.spatialRoomSize)
        self.spatialRoomSize = (spRoom >= 0.5 && spRoom <= 2.0) ? spRoom : 1.0
        let spW = defaults.double(forKey: Keys.spatialWidth)
        self.spatialWidth = (spW >= 0.0 && spW <= 1.0) ? spW : 0.65
        let spDec = defaults.double(forKey: Keys.spatialDecay)
        self.spatialDecay = (spDec >= 0.0 && spDec <= 1.0) ? spDec : 0.55
        let spBr = defaults.double(forKey: Keys.spatialBrightness)
        self.spatialBrightness = (spBr >= 0.0 && spBr <= 1.0) ? spBr : 0.55
        let spVoc = defaults.double(forKey: Keys.spatialVocalFocus)
        self.spatialVocalFocus = (spVoc >= 0.0 && spVoc <= 1.0) ? spVoc : 0.50
        self.toneBassDB = min(max(defaults.double(forKey: Keys.toneBassDB), -6.0), 6.0)
        self.toneTrebleDB = min(max(defaults.double(forKey: Keys.toneTrebleDB), -6.0), 6.0)
        self.peqStudioMode = PEQStudioMode(rawValue: defaults.string(forKey: Keys.peqStudioMode) ?? PEQStudioMode.simple.rawValue) ?? .simple
        self.showSpectrumAnalyzer = defaults.bool(forKey: Keys.showSpectrumAnalyzer)
        self.showPreEQSpectrum = defaults.bool(forKey: Keys.showPreEQSpectrum)
        self.showSpectrumPeakHold = defaults.bool(forKey: Keys.showSpectrumPeakHold)
        self.showTargetCurve = defaults.bool(forKey: Keys.showTargetCurve)
        self.showPhaseResponse = defaults.bool(forKey: Keys.showPhaseResponse)
        self.showABGhostCurve = defaults.bool(forKey: Keys.showABGhostCurve)
        self.abEqualLoudnessMatch = defaults.bool(forKey: Keys.abEqualLoudnessMatch)
        self.firConvolutionEnabled = defaults.bool(forKey: Keys.firConvolutionEnabled)
        self.firConvolutionPath = defaults.string(forKey: Keys.firConvolutionPath) ?? ""
        let firMix = defaults.double(forKey: Keys.firConvolutionMix)
        self.firConvolutionMix = (firMix >= 0.0 && firMix <= 1.0) ? firMix : 1.0
        self.cloudSyncEnabled = defaults.bool(forKey: Keys.cloudSyncEnabled)
        self.cloudSyncFolderPath = defaults.string(forKey: Keys.cloudSyncFolderPath) ?? ""
        self.smoothFadeEnabled = defaults.bool(forKey: Keys.smoothFadeEnabled)
        self.localAPIEnabled = defaults.bool(forKey: Keys.localAPIEnabled)
        let p = defaults.integer(forKey: Keys.localAPIPort)
        self.localAPIPort = (p >= 1024 && p <= 65535) ? p : 26538
        self.localAPIToken = ""
        self.perDeviceVolumeEnabled = defaults.bool(forKey: Keys.perDeviceVolumeEnabled)
        if let volData = defaults.data(forKey: Keys.savedDeviceVolumes),
           let decodedVols = try? jsonDecoder.decode([String: Double].self, from: volData) {
            self.savedDeviceVolumes = decodedVols
        } else {
            self.savedDeviceVolumes = [:]
        }
        self.skipSilenceEnabled = defaults.bool(forKey: Keys.skipSilenceEnabled)
        if let hkData = defaults.data(forKey: Keys.globalHotKeyMap),
           let decoded = try? jsonDecoder.decode(GlobalHotKeyMap.self, from: hkData) {
            self.globalHotKeys = decoded
        } else {
            self.globalHotKeys = .defaults
        }
        self.audioOnlyMode = defaults.bool(forKey: Keys.audioOnlyMode)
        let rate = defaults.double(forKey: Keys.playbackRate)
        self.playbackRate = (rate >= 0.5 && rate <= 2.0) ? rate : 1.0
        self.preservesPitch = defaults.bool(forKey: Keys.preservesPitch)
        self.lyricsAlwaysOnTop = defaults.bool(forKey: Keys.lyricsAlwaysOnTop)
        let fSize = defaults.double(forKey: Keys.lyricsFontSize)
        self.lyricsFontSize = (fSize >= 12 && fSize <= 32) ? fSize : 18.0
        self.lyricsShowRomanization = defaults.bool(forKey: Keys.lyricsShowRomanization)
        self.lyricsShowTranslation = defaults.bool(forKey: Keys.lyricsShowTranslation)
        self.lyricsTranslationLang = defaults.string(forKey: Keys.lyricsTranslationLang) ?? "th"
        self.desktopLyricsLocked = defaults.bool(forKey: Keys.desktopLyricsLocked)
        let dlFont = defaults.double(forKey: Keys.desktopLyricsFontSize)
        self.desktopLyricsFontSize = (dlFont >= 13 && dlFont <= 34) ? dlFont : 18.0
        let dlOpacity = defaults.double(forKey: Keys.desktopLyricsOpacity)
        self.desktopLyricsOpacity = (dlOpacity >= 0.15 && dlOpacity <= 0.95) ? dlOpacity : 0.62
        self.desktopLyricsShowSecondLine = defaults.bool(forKey: Keys.desktopLyricsShowSecondLine)
        self.menuBarShowAudioBars = defaults.bool(forKey: Keys.menuBarShowAudioBars)
        self.nightModeEnabled = defaults.bool(forKey: Keys.nightModeEnabled)
        self.safeListeningEnabled = defaults.bool(forKey: Keys.safeListeningEnabled)
        let safeMins = defaults.integer(forKey: Keys.safeExposureMinutes)
        self.safeExposureMinutes = (safeMins >= 15 && safeMins <= 120) ? safeMins : 60
        self.safeVolumeCapEnabled = defaults.bool(forKey: Keys.safeVolumeCapEnabled)
        let capVol = defaults.double(forKey: Keys.safeMaxVolumePercent)
        self.safeMaxVolumePercent = (capVol >= 40 && capVol <= 100) ? capVol : 80.0
        self.focusAutoAmbientEnabled = defaults.bool(forKey: Keys.focusAutoAmbientEnabled)
        self.focusAmbientSceneID = defaults.string(forKey: Keys.focusAmbientSceneID) ?? "focus-rain"
        self.focusWarmEQEnabled = defaults.bool(forKey: Keys.focusWarmEQEnabled)
        self.listenBrainzEnabled = defaults.bool(forKey: Keys.listenBrainzEnabled)
        self.listenBrainzToken = ""
        self.lastFmEnabled = defaults.bool(forKey: Keys.lastFmEnabled)
        self.lastFmApiKey = defaults.string(forKey: Keys.lastFmApiKey) ?? ""
        self.lastFmApiSecret = ""
        self.lastFmSessionKey = ""
        self.discordRPCEnabled = defaults.bool(forKey: Keys.discordRPCEnabled)
        let storedClientID = defaults.string(forKey: Keys.discordClientID) ?? "463151177836658699"
        if storedClientID == "1177081016455200848" || storedClientID == "886578863147192350" || storedClientID.isEmpty {
            self.discordClientID = "463151177836658699"
            defaults.set("463151177836658699", forKey: Keys.discordClientID)
        } else {
            self.discordClientID = storedClientID
        }
        self.audioCapturePermissionFingerprint = defaults.string(forKey: Keys.audioCapturePermissionFingerprint) ?? ""
        self.autoCheckUpdates = defaults.bool(forKey: Keys.autoCheckUpdates)
        self.isBootstrappingSecrets = false
        if self.localAPIEnabled { ensureLocalAPITokenLoaded() }
        if self.listenBrainzEnabled { ensureListenBrainzTokenLoaded() }
        if self.lastFmEnabled { ensureLastFmSecretsLoaded() }
    }

    func resetSpatialTuning() {
        spatialRoomSize = 1.0
        spatialWidth = 0.65
        spatialDecay = 0.55
        spatialBrightness = 0.55
        spatialVocalFocus = 0.50
    }

    var isSpatialTuningCustomized: Bool {
        abs(spatialRoomSize - 1.0) > 0.02
            || abs(spatialWidth - 0.65) > 0.02
            || abs(spatialDecay - 0.55) > 0.02
            || abs(spatialBrightness - 0.55) > 0.02
            || abs(spatialVocalFocus - 0.50) > 0.02
    }

    private func saveHotKeys() {
        if let data = try? jsonEncoder.encode(globalHotKeys) {
            defaults.set(data, forKey: Keys.globalHotKeyMap)
        }
    }

    private func saveCustomAudioApps() {
        if let data = try? jsonEncoder.encode(customAudioApps) {
            defaults.set(data, forKey: Keys.customAudioApps)
        }
    }

    private func saveExcludedSystemAudioApps() {
        if let data = try? jsonEncoder.encode(excludedSystemAudioApps) {
            defaults.set(data, forKey: Keys.excludedSystemAudioApps)
        }
    }

    func isCustomAudioApp(_ bundleID: String) -> Bool {
        customAudioApps.contains { $0.bundleID == bundleID }
    }

    func toggleCustomAudioApp(bundleID: String, name: String) {
        if let idx = customAudioApps.firstIndex(where: { $0.bundleID == bundleID }) {
            customAudioApps.remove(at: idx)
        } else {
            customAudioApps.append(CustomAudioApp(bundleID: bundleID, name: name))
            customAudioApps.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }

    func isExcludedSystemApp(_ bundleID: String) -> Bool {
        excludedSystemAudioApps.contains { $0.bundleID == bundleID }
    }

    func toggleExcludedSystemApp(bundleID: String, name: String) {
        if let idx = excludedSystemAudioApps.firstIndex(where: { $0.bundleID == bundleID }) {
            excludedSystemAudioApps.remove(at: idx)
        } else {
            excludedSystemAudioApps.append(CustomAudioApp(bundleID: bundleID, name: name))
            excludedSystemAudioApps.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }

    private func saveDeviceVolumes() {
        if let data = try? jsonEncoder.encode(savedDeviceVolumes) {
            defaults.set(data, forKey: Keys.savedDeviceVolumes)
        }
    }

    func saveVolume(_ volume: Double, forDeviceUID uid: String) {
        guard !uid.isEmpty, volume.isFinite else { return }
        let clamped = round(min(max(volume, 0), 100))
        if savedDeviceVolumes[uid] != clamped {
            savedDeviceVolumes[uid] = clamped
        }
    }

    func savedVolume(forDeviceUID uid: String) -> Double? {
        guard !uid.isEmpty else { return nil }
        return savedDeviceVolumes[uid]
    }

    var savedMainWindowFrame: NSRect? {
        get {
            guard let str = defaults.string(forKey: Keys.mainWindowFrame) else { return nil }
            let rect = NSRectFromString(str)
            return rect.width > 200 && rect.height > 200 ? rect : nil
        }
        set {
            if let rect = newValue {
                defaults.set(NSStringFromRect(rect), forKey: Keys.mainWindowFrame)
            }
        }
    }

    var savedMiniPlayerOrigin: NSPoint? {
        get {
            guard let str = defaults.string(forKey: Keys.miniPlayerOrigin) else { return nil }
            return NSPointFromString(str)
        }
        set {
            if let pt = newValue {
                defaults.set(NSStringFromPoint(pt), forKey: Keys.miniPlayerOrigin)
            }
        }
    }

    var savedDesktopLyricsOrigin: NSPoint? {
        get {
            guard let str = defaults.string(forKey: Keys.desktopLyricsOrigin) else { return nil }
            return NSPointFromString(str)
        }
        set {
            if let pt = newValue {
                defaults.set(NSStringFromPoint(pt), forKey: Keys.desktopLyricsOrigin)
            } else {
                defaults.removeObject(forKey: Keys.desktopLyricsOrigin)
            }
        }
    }
}
