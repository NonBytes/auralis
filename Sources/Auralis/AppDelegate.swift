import AppKit
import Combine

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let playbackState = PlaybackState()
    private let settings = AppSettings()
    private let peqStore = PEQStore()
    private let autoEQCloud = AutoEQCloudService()
    private let backgroundActivity = BackgroundActivityManager()
    private let launchAtLogin = LaunchAtLoginService()

    private var webViewController: WebViewController!
    private var mainWindowController: MainWindowController!
    private var miniPlayerController: MiniPlayerController!
    private var peqWindowController: PEQWindowController!
    private var lyricsWindowController: LyricsWindowController!
    private var desktopLyricsController: DesktopLyricsController!
    private var ambientMixerWindowController: AmbientMixerWindowController!
    private var cinemaWindowController: CinemaWindowController!
    private var statsWindowController: StatsWindowController!
    private var shareCardWindowController: ShareCardWindowController!
    private var preferencesWindowController: PreferencesWindowController!
    private var permissionsWindowController: PermissionsWindowController!
    private var updateWindowController: UpdateWindowController!
    private var helpGuideWindowController: HelpGuideWindowController!
    private var commandPaletteController: CommandPaletteController!
    private var dynamicHUDController: DynamicHUDController!
    private var menuBarController: MenuBarController!

    private var mediaKeyService: MediaKeyService!
    private var nativeAudioDSPService: NativeAudioDSPService!
    private var externalPlayerBridge: ExternalPlayerBridge!
    private var localPlayerService: LocalLosslessPlayerService!
    private var playbackRouter: PlaybackRouter!
    private var testToneGenerator = TestToneGeneratorService()
    private var ambientSoundService = AmbientSoundService()
    private var trackBookmarkService = TrackBookmarkService()
    private var trackMemoryService = TrackMemoryService()
    private var moodModeService = MoodModeService()
    private var dayNightScheduleService = DayNightScheduleService()
    private var ambientNoiseMeterService = AmbientNoiseMeterService()
    private var audioDuckService = AudioDuckService()
    private var libraryManagerWindowController: LibraryManagerWindowController!
    private var safeListeningService: SafeListeningService!
    private var dockIconService: DockIconService!
    private var autoPauseService: AutoPauseService!
    private var abLoopService: ABLoopService!
    private var listeningStatsService: ListeningStatsService!
    private var sleepTimerService: SleepTimerService!
    private var focusTimerService: FocusTimerService!
    private var localAPIServer: LocalAPIServer!
    private var cloudSyncService: CloudSyncService!
    private var scrobbleService: ScrobbleService!
    private var globalHotKeyService: GlobalHotKeyService!
    private var songNotificationService: SongNotificationService!
    private var sponsorBlockService: SponsorBlockService!
    private var lyricsService: LyricsService!
    private var discordRPCService: DiscordRPCService!
    private var updateCheckService: UpdateCheckService!
    private var menuBuilder: AppMenuBuilder!

    private var cancellables = Set<AnyCancellable>()
    private var appearanceObservation: NSKeyValueObservation?
    private var bypassQuitConfirmation = false

    private static func wasLaunchedAsLoginItem() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == kAEOpenApplication,
              let propData = event.paramDescriptor(forKeyword: keyAEPropData) else {
            return false
        }
        return propData.enumCodeValue == keyAELaunchedAsLogInItem
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppFonts.registerBundledFonts()
        let shouldStartHidden = settings.startHiddenInMenuBar && Self.wasLaunchedAsLoginItem()
        NSApp.setActivationPolicy(.regular)
        applyAppTheme(settings.appTheme)

        webViewController = WebViewController(playbackState: playbackState)
        webViewController.onPageReady = { [weak self] in
            self?.syncAllWebAudioAndViewSettings()
        }

        externalPlayerBridge = ExternalPlayerBridge(playbackState: playbackState)
        playbackRouter = PlaybackRouter(
            settings: settings,
            playbackState: playbackState,
            webViewController: webViewController,
            externalBridge: externalPlayerBridge
        )

        lyricsService = LyricsService(playbackState: playbackState)
        lyricsService.attachRouter(playbackRouter)
        discordRPCService = DiscordRPCService(playbackState: playbackState, settings: settings)
        updateCheckService = UpdateCheckService(settings: settings)
        abLoopService = ABLoopService(playbackState: playbackState, router: playbackRouter)
        listeningStatsService = ListeningStatsService(router: playbackRouter)
        nativeAudioDSPService = NativeAudioDSPService(
            peqStore: peqStore,
            settings: settings,
            playbackState: playbackState
        )

        localPlayerService = LocalLosslessPlayerService(
            playbackState: playbackState,
            dspService: nativeAudioDSPService
        )
        localPlayerService.onPlaybackStarted = { [weak self] in
            self?.handleExclusivePlaybackStarted(from: .localFiles, externalInfo: nil)
        }
        playbackRouter.attachLocalPlayer(localPlayerService)

        mainWindowController = MainWindowController(
            webViewController: webViewController,
            playbackState: playbackState,
            settings: settings,
            peqStore: peqStore,
            dspService: nativeAudioDSPService,
            externalBridge: externalPlayerBridge,
            router: playbackRouter,
            onToggleMiniPlayer: { [weak self] in self?.toggleMiniPlayer() },
            onTogglePEQ: { [weak self] in self?.togglePEQStudio() },
            onToggleLyrics: { [weak self] in self?.toggleLyrics() },
            onToggleCinema: { [weak self] in self?.toggleCinemaMode() },
            onToggleStats: { [weak self] in self?.toggleListeningStats() },
            onShareCard: { [weak self] in self?.openShareCard() },
            onOpenPreferences: { [weak self] in self?.openPreferences() },
            onOpenHelp: { [weak self] in self?.helpGuideWindowController.showAndFocus() },
            onOpenTidalPermissions: { [weak self] in self?.permissionsWindowController.showAndFocus(focusTidal: true) }
        )
        mainWindowController.attachLocalPlayer(localPlayerService)

        miniPlayerController = MiniPlayerController(
            playbackState: playbackState,
            settings: settings,
            router: playbackRouter,
            onToggleLyrics: { [weak self] in self?.toggleLyrics() },
            onExpandToMain: { [weak self] in self?.expandFromMiniPlayer() }
        )

        peqWindowController = PEQWindowController(
            peqStore: peqStore,
            settings: settings,
            dspService: nativeAudioDSPService,
            autoEQCloud: autoEQCloud,
            abLoop: abLoopService,
            testToneGenerator: testToneGenerator,
            onOpenPermissions: { [weak self] in self?.openPermissions() }
        )
        testToneGenerator.attachPEQStore(peqStore)

        permissionsWindowController = PermissionsWindowController(
            settings: settings,
            dspService: nativeAudioDSPService,
            externalBridge: externalPlayerBridge
        )

        updateWindowController = UpdateWindowController(
            updateService: updateCheckService
        )
        helpGuideWindowController = HelpGuideWindowController(
            version: updateCheckService.currentVersion
        )
        updateCheckService.onUpdateFoundInBackground = { [weak self] release in
            guard let self = self else { return }
            self.dynamicHUDController.showNotice(
                icon: "arrow.down.circle.fill",
                title: "Auralis v\(release.version) Available",
                subtitle: "Open Auralis → Check for Updates…"
            )
        }

        shareCardWindowController = ShareCardWindowController(
            playbackState: playbackState,
            lyricsService: lyricsService
        )

        lyricsWindowController = LyricsWindowController(
            playbackState: playbackState,
            lyricsService: lyricsService,
            bookmarkService: trackBookmarkService,
            settings: settings,
            router: playbackRouter,
            onShareCard: { [weak self] in self?.openShareCard() }
        )

        desktopLyricsController = DesktopLyricsController(
            playbackState: playbackState,
            lyricsService: lyricsService,
            router: playbackRouter,
            settings: settings
        )

        ambientMixerWindowController = AmbientMixerWindowController(
            ambientService: ambientSoundService
        )

        dockIconService = DockIconService(
            playbackState: playbackState,
            settings: settings
        )

        cinemaWindowController = CinemaWindowController(
            playbackState: playbackState,
            lyricsService: lyricsService,
            dspService: nativeAudioDSPService,
            abLoop: abLoopService,
            settings: settings,
            router: playbackRouter,
            onShareCard: { [weak self] in self?.openShareCard() }
        )

        statsWindowController = StatsWindowController(
            statsService: listeningStatsService,
            onPlayTrack: { [weak self] videoId, query in
                guard let self = self else { return }
                self.expandFromMiniPlayer()
                if self.settings.activeMusicSource == .youtubeMusic {
                    self.webViewController.openTrack(videoId: videoId, fallbackSearch: query)
                } else {
                    self.playbackRouter.search(query)
                }
            }
        )

        dynamicHUDController = DynamicHUDController(
            playbackState: playbackState,
            settings: settings,
            router: playbackRouter,
            onOpenMain: { [weak self] in self?.expandFromMiniPlayer() }
        )

        focusTimerService = FocusTimerService(
            router: playbackRouter,
            onHUDNotice: { [weak self] icon, title, subtitle in
                self?.dynamicHUDController.showNotice(icon: icon, title: title, subtitle: subtitle)
            }
        )
        focusTimerService.attachAutoFocusHooks(
            settings: settings,
            ambientService: ambientSoundService,
            peqStore: peqStore,
            dspService: nativeAudioDSPService
        )

        trackMemoryService.attach(
            playbackState: playbackState,
            router: playbackRouter,
            settings: settings,
            peqStore: peqStore,
            onHUDNotice: { [weak self] icon, title, subtitle in
                self?.dynamicHUDController.showNotice(icon: icon, title: title, subtitle: subtitle)
            }
        )

        safeListeningService = SafeListeningService(
            settings: settings,
            playbackState: playbackState,
            dspService: nativeAudioDSPService,
            router: playbackRouter,
            onHUDNotice: { [weak self] icon, title, subtitle in
                self?.dynamicHUDController.showNotice(icon: icon, title: title, subtitle: subtitle)
            }
        )

        localAPIServer = LocalAPIServer(
            playbackState: playbackState,
            settings: settings,
            peqStore: peqStore,
            dspService: nativeAudioDSPService,
            abLoop: abLoopService,
            focusTimer: focusTimerService,
            router: playbackRouter
        )
        localAPIServer.attachExtras(
            ambientService: ambientSoundService,
            statsService: listeningStatsService,
            trackMemory: trackMemoryService,
            moodModeService: moodModeService,
            audioDuckService: audioDuckService
        )

        moodModeService.attach(
            settings: settings,
            peqStore: peqStore,
            dspService: nativeAudioDSPService,
            ambientService: ambientSoundService,
            onHUDNotice: { [weak self] icon, title, subtitle in
                self?.dynamicHUDController.showNotice(icon: icon, title: title, subtitle: subtitle)
            }
        )

        dayNightScheduleService.attach(
            settings: settings,
            moodModeService: moodModeService,
            onHUDNotice: { [weak self] icon, title, subtitle in
                self?.dynamicHUDController.showNotice(icon: icon, title: title, subtitle: subtitle)
            }
        )

        audioDuckService.attach(
            playbackState: playbackState,
            router: playbackRouter,
            onHUDNotice: { [weak self] icon, title, subtitle in
                self?.dynamicHUDController.showNotice(icon: icon, title: title, subtitle: subtitle)
            }
        )

        libraryManagerWindowController = LibraryManagerWindowController(
            trackMemory: trackMemoryService,
            bookmarkService: trackBookmarkService,
            moodModeService: moodModeService,
            dayNightSchedule: dayNightScheduleService,
            noiseMeter: ambientNoiseMeterService,
            playbackState: playbackState,
            settings: settings,
            onJumpToBookmark: { [weak self] title, artist, timestamp in
                guard let self else { return }
                let query = PlaybackRouter.crossAppSearchQuery(title: title, artist: artist)
                let sameTrack = self.playbackState.title.lowercased() == title.lowercased()
                    && self.playbackState.artist.lowercased() == artist.lowercased()
                self.expandFromMiniPlayer()
                if sameTrack {
                    self.playbackRouter.seek(to: timestamp)
                } else {
                    self.playbackRouter.search(query)
                }
            }
        )

        cloudSyncService = CloudSyncService(
            settings: settings,
            peqStore: peqStore,
            statsService: listeningStatsService
        )
        cloudSyncService.attachPersonalData(
            trackMemory: trackMemoryService,
            bookmarks: trackBookmarkService,
            ambientService: ambientSoundService
        )

        scrobbleService = ScrobbleService(settings: settings)
        listeningStatsService.onQualifiedPlay = { [weak self] event in
            self?.scrobbleService.scrobble(event)
        }

        preferencesWindowController = PreferencesWindowController(
            settings: settings,
            launchAtLogin: launchAtLogin,
            discordRPC: discordRPCService,
            localAPI: localAPIServer,
            cloudSync: cloudSyncService,
            scrobbleService: scrobbleService,
            updateService: updateCheckService,
            onOpenPermissions: { [weak self] in self?.openPermissions() },
            onCheckForUpdates: { [weak self] in self?.checkForUpdates() },
            onExportBackup: { [weak self] in
                guard let self = self else { return nil }
                return AppBackupManager.exportBackupInteractive(
                    settings: self.settings,
                    peqStore: self.peqStore,
                    lyricsService: self.lyricsService,
                    statsService: self.listeningStatsService,
                    trackMemory: self.trackMemoryService,
                    bookmarkService: self.trackBookmarkService,
                    ambientService: self.ambientSoundService,
                    localPlayer: self.localPlayerService
                )
            },
            onImportBackup: { [weak self] in
                guard let self = self else { return nil }
                return AppBackupManager.importBackupInteractive(
                    settings: self.settings,
                    peqStore: self.peqStore,
                    lyricsService: self.lyricsService,
                    statsService: self.listeningStatsService,
                    trackMemory: self.trackMemoryService,
                    bookmarkService: self.trackBookmarkService,
                    ambientService: self.ambientSoundService,
                    localPlayer: self.localPlayerService
                )
            }
        )

        commandPaletteController = CommandPaletteController { [weak self] query in
            self?.buildPaletteCommands(query: query) ?? []
        }

        autoPauseService = AutoPauseService(
            playbackState: playbackState,
            settings: settings,
            peqStore: peqStore,
            router: playbackRouter,
            onHUDNotice: { [weak self] icon, title, subtitle in
                self?.dynamicHUDController.showNotice(icon: icon, title: title, subtitle: subtitle)
            }
        )

        nativeAudioDSPService.onOutputDeviceChanged = { [weak self] oldUID, newUID, newName in
            self?.autoPauseService.handleOutputDeviceChanged(oldUID: oldUID, newUID: newUID, newName: newName)
        }
        nativeAudioDSPService.onActiveCustomAppChanged = { [weak self] bundleID, appName in
            guard let self = self else { return }
            if let switched = self.peqStore.applyAppBindingIfPresent(forID: bundleID) {
                self.dynamicHUDController.showNotice(
                    icon: "app.badge.checkmark",
                    title: "\(appName) PEQ",
                    subtitle: switched
                )
            }
        }
        nativeAudioDSPService.onTrailingSilenceDetected = { [weak self] in
            guard let self = self else { return }
            self.playbackRouter.nextTrack()
            self.dynamicHUDController.showNotice(
                icon: "forward.frame.fill",
                title: "Skipped Trailing Silence",
                subtitle: self.playbackState.title
            )
        }
        externalPlayerBridge.onExternalTrackChanged = { [weak self] in
            self?.nativeAudioDSPService.handleExternalTrackChanged()
        }
        externalPlayerBridge.onExternalPlaybackStarted = { [weak self] source, info in
            self?.handleExclusivePlaybackStarted(from: source, externalInfo: info)
        }
        webViewController.onPlaybackStarted = { [weak self] in
            self?.handleExclusivePlaybackStarted(from: .youtubeMusic, externalInfo: nil)
        }
        playbackRouter.onBeforePlaySource = { [weak self] source in
            self?.pauseOtherSources(except: source)
        }
        nativeAudioDSPService.applyInitialDeviceBindingIfNeeded()

        sleepTimerService = SleepTimerService(
            playbackState: playbackState,
            router: playbackRouter
        )

        menuBarController = MenuBarController(
            playbackState: playbackState,
            settings: settings,
            peqStore: peqStore,
            dspService: nativeAudioDSPService,
            abLoop: abLoopService,
            sleepTimer: sleepTimerService,
            focusTimer: focusTimerService,
            launchAtLogin: launchAtLogin,
            moodModeService: moodModeService,
            audioDuckService: audioDuckService,
            router: playbackRouter,
            isMainWindowVisible: { [weak self] in self?.mainWindowController.isWindowVisible ?? false },
            onToggleMainWindow: { [weak self] in self?.toggleMainWindow() },
            onToggleMiniPlayer: { [weak self] in self?.toggleMiniPlayer() },
            onTogglePEQ: { [weak self] in self?.togglePEQStudio() },
            onToggleLyrics: { [weak self] in self?.toggleLyrics() },
            onToggleCinema: { [weak self] in self?.toggleCinemaMode() },
            onToggleStats: { [weak self] in self?.toggleListeningStats() },
            onToggleAmbient: { [weak self] in self?.ambientMixerWindowController.toggle() },
            onOpenLibraryManager: { [weak self] in self?.libraryManagerWindowController.show(tab: .memories) },
            onShareCard: { [weak self] in self?.openShareCard() },
            onOpenPreferences: { [weak self] in self?.openPreferences() },
            onQuit: { [weak self] in self?.forceQuit() }
        )

        mediaKeyService = MediaKeyService(
            playbackState: playbackState,
            router: playbackRouter
        )

        globalHotKeyService = GlobalHotKeyService(settings: settings) { [weak self] action in
            guard let self = self else { return }
            switch action {
            case .playPause:
                self.playbackRouter.playPause()
            case .nextTrack:
                self.playbackRouter.nextTrack()
            case .previousTrack:
                self.playbackRouter.previousTrack()
            case .toggleMiniPlayer:
                self.toggleMiniPlayer()
            case .toggleMainWindow:
                self.toggleMainWindow()
            case .togglePEQ:
                self.peqStore.isEnabled.toggle()
                self.dynamicHUDController.showNotice(
                    icon: "slider.horizontal.3",
                    title: self.peqStore.isEnabled ? "PEQ Enabled" : "PEQ Bypassed",
                    subtitle: self.peqStore.activeProfile.name
                )
            case .switchPEQSlot:
                self.peqStore.toggleSlot()
                self.dynamicHUDController.showNotice(
                    icon: "arrow.left.arrow.right",
                    title: "PEQ Slot \(self.peqStore.activeSlot.rawValue)",
                    subtitle: self.peqStore.activeProfile.name
                )
            case .toggleAmbientMixer:
                self.ambientMixerWindowController.toggle()
            case .toggleDesktopLyrics:
                self.desktopLyricsController.toggle()
            case .toggleDuck:
                self.audioDuckService.toggle()
                self.dynamicHUDController.showNotice(
                    icon: "captions.bubble.fill",
                    title: self.settings.isDesktopLyricsActive ? "Desktop Lyrics ON" : "Desktop Lyrics OFF",
                    subtitle: self.settings.desktopLyricsLocked ? "Click-through enabled" : "Unlocked (draggable)"
                )
            }
        }

        songNotificationService = SongNotificationService(
            playbackState: playbackState,
            settings: settings,
            isMainWindowVisible: { [weak self] in self?.mainWindowController.isWindowVisible ?? false },
            onActivateApp: { [weak self] in self?.expandFromMiniPlayer() }
        )
        songNotificationService.attachActionHandlers(
            onPlayPause: { [weak self] in self?.playbackRouter.playPause() },
            onNextTrack: { [weak self] in self?.playbackRouter.nextTrack() },
            onBookmark: { [weak self] in
                guard let self, self.playbackState.hasTrack, !self.playbackState.title.isEmpty else { return }
                let pos = self.playbackState.clock.currentTime
                _ = self.trackBookmarkService.addBookmark(
                    title: self.playbackState.title,
                    artist: self.playbackState.artist,
                    timestamp: pos
                )
                self.dynamicHUDController.showNotice(
                    icon: "bookmark.fill",
                    title: "Moment Bookmarked",
                    subtitle: "Saved \(TrackBookmarkService.formatTimestamp(pos)) in \(self.playbackState.title)"
                )
            }
        )

        sponsorBlockService = SponsorBlockService(
            playbackState: playbackState,
            settings: settings,
            webViewController: webViewController
        )

        bindAudioDSPSettings()
        bindAppearanceSettings()

        menuBuilder = AppMenuBuilder(appDelegate: self)
        NSApp.mainMenu = menuBuilder.buildMainMenu()

        if !shouldStartHidden {
            mainWindowController.showAndFocus(forceFront: true)
            // Re-assert frontmost focus once LaunchServices completes app startup on macOS 14+
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                if !self.mainWindowController.isWindowVisible || !NSApp.isActive {
                    self.mainWindowController.showAndFocus(forceFront: true)
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
                guard let self = self else { return }
                if self.settings.audioCapturePermissionConfirmed && (!self.mainWindowController.isWindowVisible || !NSApp.isActive) {
                    self.mainWindowController.showAndFocus(forceFront: true)
                }
            }
        }

        // Show clear permissions explanation before triggering macOS's System Audio Capture popup
        if !settings.audioCapturePermissionConfirmed {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                guard let self = self, !self.settings.audioCapturePermissionConfirmed else { return }
                self.permissionsWindowController.showAndFocus()
            }
        }

        // Daily silent GitHub Releases update check (if enabled in Settings)
        updateCheckService.scheduleStartupAutoCheckIfNeeded()
    }

    private func bindAudioDSPSettings() {
        Publishers.CombineLatest(settings.$playbackRate, settings.$preservesPitch)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] rate, pitch in
                self?.webViewController.setPlaybackRate(rate, preservesPitch: pitch)
            }
            .store(in: &cancellables)

        settings.$audioOnlyMode
            .receive(on: DispatchQueue.main)
            .sink { [weak self] enabled in
                self?.webViewController.setAudioOnly(enabled)
            }
            .store(in: &cancellables)

        settings.$smoothFadeEnabled
            .receive(on: DispatchQueue.main)
            .sink { [weak self] enabled in
                self?.webViewController.setSmoothFade(enabled)
            }
            .store(in: &cancellables)

        // Active Music Source Hub switching (YouTube Music <-> Spotify <-> Apple Music)
        settings.$activeMusicSource
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] newSource in
                self?.handleMusicSourceSwitch(to: newSource)
            }
            .store(in: &cancellables)
        applyMusicSourceState(settings.activeMusicSource, notifyHUD: false)

        // Hold App Nap prevention ONLY while audio is actively playing (saves battery when paused)
        playbackState.$isPlaying
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isPlaying in
                self?.backgroundActivity.setPlaybackActive(isPlaying)
            }
            .store(in: &cancellables)

        // Remember volume per audio output device (debounced)
        playbackState.$volume
            .debounce(for: .milliseconds(500), scheduler: DispatchQueue.main)
            .sink { [weak self] volume in
                guard let self = self,
                      self.settings.perDeviceVolumeEnabled,
                      !self.playbackState.isMuted,
                      !self.nativeAudioDSPService.currentOutputDeviceUID.isEmpty else { return }
                self.settings.saveVolume(volume, forDeviceUID: self.nativeAudioDSPService.currentOutputDeviceUID)
            }
            .store(in: &cancellables)
    }

    private var lastAppliedMusicSource: MusicSource?
    private var previousNonTidalSampleRate: Double = 0
    private var sourceSwitchHUDTask: Task<Void, Never>?

    private func handleMusicSourceSwitch(to source: MusicSource) {
        guard lastAppliedMusicSource != source else { return }
        applyMusicSourceState(source, notifyHUD: true)
    }

    private func handleExclusivePlaybackStarted(from source: MusicSource, externalInfo: [AnyHashable: Any]?) {
        pauseOtherSources(except: source)

        if settings.activeMusicSource != source {
            settings.activeMusicSource = source
            applyMusicSourceState(source, notifyHUD: true)
            if let info = externalInfo, source != .youtubeMusic {
                externalPlayerBridge.applyDistributedUserInfo(info, source: source)
            }
        }
    }

    private func pauseOtherSources(except active: MusicSource) {
        if active != .youtubeMusic {
            webViewController.pauseImmediate()
        }
        if active != .localFiles {
            localPlayerService?.pause()
        }
        if active != .spotify {
            externalPlayerBridge.pauseAppIfRunning(.spotify)
        }
        if active != .appleMusic {
            externalPlayerBridge.pauseAppIfRunning(.appleMusic)
        }
        if active != .tidal {
            externalPlayerBridge.pauseAppIfRunning(.tidal)
        }
    }

    private func applyMusicSourceState(_ source: MusicSource, notifyHUD: Bool) {
        let prevSource = lastAppliedMusicSource
        lastAppliedMusicSource = source
        webViewController.isActiveSource = (source == .youtubeMusic)
        localPlayerService?.isActiveSource = (source == .localFiles)
        externalPlayerBridge.setActiveSource(source)

        // Auto-switch DAC sample rate to user's pinned TIDAL clock, restoring default clock when leaving TIDAL.
        if source == .tidal && settings.tidalPreferredSampleRate >= 44_100 {
            let currentRate = nativeAudioDSPService.liveSampleRate
            if abs(currentRate - settings.tidalPreferredSampleRate) > 10.0 {
                if previousNonTidalSampleRate < 44_100 {
                    previousNonTidalSampleRate = currentRate
                }
                _ = nativeAudioDSPService.matchOutputSampleRateIfNeeded(targetSampleRate: settings.tidalPreferredSampleRate)
            }
        } else if prevSource == .tidal && source != .tidal && previousNonTidalSampleRate >= 44_100 {
            let restoreRate = previousNonTidalSampleRate
            previousNonTidalSampleRate = 0
            _ = nativeAudioDSPService.matchOutputSampleRateIfNeeded(targetSampleRate: restoreRate)
        }

        if source == .youtubeMusic {
            webViewController.forceSync()
        } else if source == .localFiles {
            localPlayerService?.syncToPlaybackStateIfActive()
        }

        // Apply per-app PEQ binding if configured for this music source
        let appliedAppEQ = peqStore.applyAppBindingIfPresent(for: source)

        sourceSwitchHUDTask?.cancel()
        if notifyHUD {
            sourceSwitchHUDTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 140_000_000)
                guard !Task.isCancelled, let self = self, self.settings.activeMusicSource == source else { return }
                let subtitle = appliedAppEQ.map { "PEQ → \($0)" } ?? "64-bit PEQ, Spatial Audio, Lyrics & HUD active"
                self.dynamicHUDController.showNotice(
                    icon: source.iconName,
                    title: "Source → \(source.displayName)",
                    subtitle: subtitle
                )
            }
        }
    }

    private func syncAllWebAudioAndViewSettings() {
        webViewController.setPlaybackRate(settings.playbackRate, preservesPitch: settings.preservesPitch)
        webViewController.setAudioOnly(settings.audioOnlyMode)
        webViewController.setSmoothFade(settings.smoothFadeEnabled)
        webViewController.applyTheme(isDark: settings.isEffectiveDarkMode)
    }

    private func bindAppearanceSettings() {
        settings.$appTheme
            .receive(on: DispatchQueue.main)
            .sink { [weak self] theme in
                self?.applyAppTheme(theme)
            }
            .store(in: &cancellables)

        appearanceObservation = NSApp.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in
                self?.refreshEffectiveAppearance()
            }
        }
        refreshEffectiveAppearance()
    }

    private func applyAppTheme(_ theme: AppTheme) {
        NSApp.appearance = theme.nsAppearance
        refreshEffectiveAppearance()
    }

    private func refreshEffectiveAppearance() {
        let isDark: Bool
        switch settings.appTheme {
        case .dark:
            isDark = true
        case .light:
            isDark = false
        case .system:
            let best = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua])
            isDark = (best == .darkAqua)
        }
        settings.isEffectiveDarkMode = isDark
        webViewController?.applyTheme(isDark: isDark)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        mainWindowController.showAndFocus()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if bypassQuitConfirmation || !settings.confirmQuitWhenPlaying || !playbackState.isPlaying {
            cleanupBeforeExit()
            return .terminateNow
        }

        let alert = NSAlert()
        alert.messageText = "Auralis is currently playing"
        alert.informativeText = "“\(playbackState.title)” is still playing. Would you like to hide the window to the Menu Bar instead of quitting?"
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Hide to Menu Bar")
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Cancel")

        let response = alert.runModal()
        switch response {
        case .alertFirstButtonReturn:
            mainWindowController.hideWindow()
            return .terminateCancel
        case .alertSecondButtonReturn:
            cleanupBeforeExit()
            return .terminateNow
        default:
            return .terminateCancel
        }
    }

    private func cleanupBeforeExit() {
        peqStore.flushPendingSaves()
        listeningStatsService?.flushPendingSaves()
        externalPlayerBridge?.stop()
        testToneGenerator.stop()
        ambientSoundService.stopAll()
        focusTimerService?.cancel()
        localAPIServer?.stop()
        autoPauseService?.stop()
        nativeAudioDSPService?.stopAndCleanup()
        sleepTimerService?.cancel()
        globalHotKeyService?.unregisterAll()
        discordRPCService?.stop()
        backgroundActivity.endPreventingAppNap()
    }

    // MARK: - Window & Mode Switching

    private func toggleMainWindow() {
        mainWindowController.toggleVisibility()
    }

    private func toggleMiniPlayer() {
        if miniPlayerController.isVisible {
            miniPlayerController.hide()
            mainWindowController.showAndFocus()
        } else {
            mainWindowController.hideWindow()
            miniPlayerController.show()
        }
    }

    private func expandFromMiniPlayer() {
        miniPlayerController.hide()
        mainWindowController.showAndFocus()
    }

    private func togglePEQStudio() {
        peqWindowController.toggle()
    }

    private func toggleLyrics() {
        lyricsWindowController.toggle()
    }

    private func toggleCinemaMode() {
        cinemaWindowController.toggle()
    }

    private func toggleListeningStats() {
        statsWindowController.toggle()
    }

    private func openShareCard() {
        shareCardWindowController.showAndFocus()
    }

    private func copyCleanSongLink() {
        if let url = playbackRouter.cleanShareURL() {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(url, forType: .string)
            dynamicHUDController.showNotice(icon: "link", title: "Copied Clean Link", subtitle: url)
        } else {
            dynamicHUDController.showNotice(icon: "link", title: "No Active Track", subtitle: "Play a song to copy its link")
        }
    }

    private func openPreferences() {
        preferencesWindowController.showAndFocus()
    }

    private func openPermissions() {
        permissionsWindowController.showAndFocus()
    }

    private func checkForUpdates() {
        updateWindowController.showAndCheck(triggerCheck: true)
    }

    private var cachedPaletteCommands: [PaletteCommand]? = nil

    private func toggleCommandPalette() {
        cachedPaletteCommands = nil
        commandPaletteController.toggle()
    }

    private func buildPaletteCommands(query: String) -> [PaletteCommand] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let all: [PaletteCommand]
        if let cached = cachedPaletteCommands {
            all = cached
        } else {
            all = buildBasePaletteCommands()
            cachedPaletteCommands = all
        }

        if trimmed.isEmpty {
            return Array(all.prefix(18))
        }

        let tokens = trimmed.lowercased().split(separator: " ").map(String.init)
        var filtered: [PaletteCommand] = []
        filtered.reserveCapacity(31)
        for cmd in all {
            if tokens.allSatisfy({ cmd.searchIndex.contains($0) }) {
                filtered.append(cmd)
                if filtered.count == 30 { break }
            }
        }

        // Always offer direct search in the active music app when the user types text
        filtered.append(PaletteCommand(
            id: "auralis.search.query",
            icon: "magnifyingglass",
            title: "Search \(settings.activeMusicSource.displayName) for “\(trimmed)”",
            subtitle: "Open search results",
            category: "Search",
            shortcutHint: "↩",
            keywords: "",
            run: { [weak self] in
                self?.expandFromMiniPlayer()
                self?.playbackRouter.search(trimmed)
            }
        ))
        return filtered
    }

    private func buildBasePaletteCommands() -> [PaletteCommand] {
        var all: [PaletteCommand] = []
        all.reserveCapacity(64 + peqStore.allProfiles.count)

        // 0. 3-App Music Source Switcher
        for src in MusicSource.allCases {
            let isCur = settings.activeMusicSource == src
            all.append(PaletteCommand(
                id: "source.\(src.rawValue)",
                icon: src.iconName,
                title: "Switch App: \(src.displayName)",
                subtitle: isCur ? "Currently active source" : "Route 64-bit DSP, Lyrics & HUD to \(src.displayName)",
                category: "Source",
                shortcutHint: src.shortcutHint,
                keywords: "source app switch youtube music spotify apple music local lossless flac \(src.rawValue)",
                run: { [weak self] in self?.settings.activeMusicSource = src }
            ))
        }

        // 0b. DSP Audio Scope (Selected Apps vs All Mac Audio System-Wide)
        all.append(PaletteCommand(
            id: "dsp.scope.toggle",
            icon: settings.dspAudioScope == .systemWide ? "app.badge.checkmark" : "speaker.wave.3.fill",
            title: settings.dspAudioScope == .systemWide
                ? "DSP Scope → Selected Apps Only"
                : "DSP Scope → All Mac Audio (System-Wide)",
            subtitle: settings.dspAudioScope == .systemWide
                ? "Currently processing all macOS audio — switch back to Music + Custom Apps"
                : "Route all macOS apps (browsers, movies, games, TIDAL) through 64-bit PEQ & Spatial",
            category: "Audio DSP",
            shortcutHint: nil,
            keywords: "system wide all mac audio custom apps dsp scope peq spatial global",
            run: { [weak self] in
                guard let self = self else { return }
                let next: DSPAudioScope = self.settings.dspAudioScope == .systemWide ? .selectedApps : .systemWide
                self.settings.dspAudioScope = next
                self.dynamicHUDController.showNotice(
                    icon: next.iconName,
                    title: "DSP → \(next.displayName)",
                    subtitle: next.subtitle
                )
            }
        ))

        // 1. Playback & Core Actions
        all.append(PaletteCommand(
            id: "act.playpause",
            icon: playbackState.isPlaying ? "pause.fill" : "play.fill",
            title: playbackState.isPlaying ? "Pause Playback" : "Resume Playback",
            subtitle: playbackState.hasTrack ? "\(playbackState.title) — \(playbackState.artist)" : settings.activeMusicSource.displayName,
            category: "Playback",
            shortcutHint: "⌥⌘P",
            keywords: "play pause toggle music",
            run: { [weak self] in self?.playbackRouter.playPause() }
        ))
        all.append(PaletteCommand(
            id: "act.next",
            icon: "forward.fill",
            title: "Next Track",
            subtitle: "Skip to the next song",
            category: "Playback",
            shortcutHint: "⌘→",
            keywords: "next skip forward track song",
            run: { [weak self] in self?.playbackRouter.nextTrack() }
        ))
        all.append(PaletteCommand(
            id: "act.prev",
            icon: "backward.fill",
            title: "Previous Track",
            subtitle: "Go back to previous song",
            category: "Playback",
            shortcutHint: "⌘←",
            keywords: "previous back track song",
            run: { [weak self] in self?.playbackRouter.previousTrack() }
        ))
        all.append(PaletteCommand(
            id: "act.like",
            icon: "hand.thumbsup.fill",
            title: "Like Current Song",
            subtitle: playbackState.title,
            category: "Playback",
            shortcutHint: "⇧⌘L",
            keywords: "like thumbs up heart favorite",
            run: { [weak self] in self?.playbackRouter.toggleLike() }
        ))

        // 2. PEQ & Audio DSP
        all.append(PaletteCommand(
            id: "dsp.peq.toggle",
            icon: "slider.horizontal.3",
            title: peqStore.isEnabled ? "Bypass PEQ (Turn OFF)" : "Enable PEQ (Turn ON)",
            subtitle: "Active: Slot \(peqStore.activeSlot.rawValue) — \(peqStore.activeProfile.name)",
            category: "DSP",
            shortcutHint: nil,
            keywords: "peq eq bypass toggle on off equalizer",
            run: { [weak self] in self?.peqStore.isEnabled.toggle() }
        ))
        all.append(PaletteCommand(
            id: "dsp.peq.ab",
            icon: "arrow.left.arrow.right",
            title: "Cycle PEQ Compare Slot (A → B → C)",
            subtitle: "Switch from Slot \(peqStore.activeSlot.rawValue) to Slot \(peqStore.activeSlot.other.rawValue) (\(peqStore.otherSlotProfileName))",
            category: "DSP",
            shortcutHint: "⌘B",
            keywords: "ab abc compare swap cycle slot peq eq",
            run: { [weak self] in
                guard let self = self else { return }
                self.peqStore.toggleSlot()
                self.dynamicHUDController.showNotice(
                    icon: "slider.horizontal.3",
                    title: "PEQ Slot \(self.peqStore.activeSlot.rawValue)",
                    subtitle: self.peqStore.activeProfile.name
                )
            }
        ))
        all.append(PaletteCommand(
            id: "dsp.peq.snapshot",
            icon: "clock.arrow.circlepath",
            title: "Save PEQ Snapshot",
            subtitle: "Save rollback checkpoint for \"\(peqStore.activeProfile.name)\"",
            category: "DSP",
            shortcutHint: nil,
            keywords: "peq snapshot backup save history rollback",
            run: { [weak self] in
                guard let self = self else { return }
                self.peqStore.saveSnapshot(label: self.peqStore.activeProfile.name)
                self.dynamicHUDController.showNotice(
                    icon: "clock.arrow.circlepath",
                    title: "PEQ Snapshot Saved",
                    subtitle: self.peqStore.activeProfile.name
                )
            }
        ))
        for accent in AppAccentColor.allCases {
            all.append(PaletteCommand(
                id: "theme.accent.\(accent.rawValue)",
                icon: "paintpalette.fill",
                title: "Accent Color: \(accent.displayName)",
                subtitle: "Switch app accent color theme",
                category: "Appearance",
                shortcutHint: nil,
                keywords: "theme color accent \(accent.rawValue) \(accent.displayName.lowercased())",
                run: { [weak self] in
                    self?.settings.accentColor = accent
                    self?.dynamicHUDController.showNotice(
                        icon: "paintpalette.fill",
                        title: "Accent → \(accent.displayName)",
                        subtitle: "Applied live to toolbar and controls"
                    )
                }
            ))
        }
        for smart in LocalSmartPlaylist.allCases {
            all.append(PaletteCommand(
                id: "local.smart.\(smart.rawValue)",
                icon: smart.iconName,
                title: "Local Smart Playlist: \(smart.label)",
                subtitle: "Open Local Lossless filtered by \(smart.label)",
                category: "Library",
                shortcutHint: nil,
                keywords: "local playlist smart \(smart.rawValue) \(smart.label.lowercased())",
                run: { [weak self] in
                    guard let self else { return }
                    self.settings.activeMusicSource = .localFiles
                    self.localPlayerService.selectedSmartPlaylist = smart
                }
            ))
        }
        all.append(PaletteCommand(
            id: "dsp.peq.studio",
            icon: "waveform.path.ecg",
            title: "Open Audio & PEQ Studio",
            subtitle: "64-bit Parametric EQ, RTA Spectrum, Crossfeed & Tube Warmth",
            category: "Window",
            shortcutHint: "⇧⌘E",
            keywords: "peq studio equalizer audio crossfeed tube width",
            run: { [weak self] in self?.peqWindowController.showAndFocus() }
        ))
        for cf in CrossfeedMode.allCases {
            all.append(PaletteCommand(
                id: "dsp.cf.\(cf.rawValue)",
                icon: "headphones",
                title: "Crossfeed: \(cf.displayName)",
                subtitle: "Headphone binaural soundstage mode",
                category: "DSP",
                shortcutHint: nil,
                keywords: "crossfeed headphone soundstage \(cf.rawValue)",
                run: { [weak self] in
                    self?.settings.crossfeedMode = cf
                    self?.dynamicHUDController.showNotice(icon: "headphones", title: "Crossfeed → \(cf.displayName)", subtitle: "64-bit CoreAudio DSP")
                }
            ))
        }
        for sp in SpatialAudioMode.allCases {
            all.append(PaletteCommand(
                id: "dsp.spatial.\(sp.rawValue)",
                icon: "person.spatialaudio.fill",
                title: "Spatial Audio: \(sp.displayName)",
                subtitle: sp.subtitle,
                category: "DSP",
                shortcutHint: nil,
                keywords: "spatial audio 3d surround atmos room studio cinema concert \(sp.rawValue)",
                run: { [weak self] in
                    self?.settings.spatialAudioMode = sp
                    self?.dynamicHUDController.showNotice(
                        icon: "person.spatialaudio.fill",
                        title: "Spatial Audio → \(sp.displayName)",
                        subtitle: sp.subtitle
                    )
                }
            ))
        }
        all.append(PaletteCommand(
            id: "dsp.loudness",
            icon: "waveform.badge.magnifyingglass",
            title: settings.loudnessNormalizationEnabled ? "Disable Loudness Normalization" : "Enable Loudness Normalization",
            subtitle: "Soft-knee dynamic volume leveling",
            category: "DSP",
            shortcutHint: nil,
            keywords: "loudness normalize compressor volume level",
            run: { [weak self] in self?.settings.loudnessNormalizationEnabled.toggle() }
        ))
        // Recently Played across all 3 apps (YouTube Music / Spotify / Apple Music)
        for ev in listeningStatsService.recentUniqueTracks(limit: 10) {
            let srcRaw = ev.source ?? MusicSource.youtubeMusic.rawValue
            let srcName = MusicSource(rawValue: srcRaw)?.displayName ?? "YouTube Music"
            let vid = ev.videoId
            let queryStr = "\(ev.title) \(ev.artist)"
            all.append(PaletteCommand(
                id: "recent.\(ev.id.uuidString)",
                icon: "clock.arrow.circlepath",
                title: ev.title,
                subtitle: "\(ev.artist) • \(srcName)",
                category: "Recent",
                shortcutHint: nil,
                keywords: "recent history replay \(ev.title) \(ev.artist) \(srcName)",
                run: { [weak self] in
                    guard let self = self else { return }
                    if srcRaw == MusicSource.spotify.rawValue,
                       self.isValidSpotifyTrackURI(vid),
                       let url = URL(string: vid) {
                        self.settings.activeMusicSource = .spotify
                        NSWorkspace.shared.open(url)
                    } else if srcRaw == MusicSource.appleMusic.rawValue {
                        self.settings.activeMusicSource = .appleMusic
                        self.externalPlayerBridge.searchInTargetApp(queryStr)
                    } else if srcRaw == MusicSource.tidal.rawValue {
                        self.settings.activeMusicSource = .tidal
                        self.externalPlayerBridge.searchInTargetApp(queryStr, for: .tidal)
                    } else if srcRaw == MusicSource.localFiles.rawValue {
                        self.settings.activeMusicSource = .localFiles
                        self.localPlayerService.searchQuery = ev.title
                    } else {
                        self.settings.activeMusicSource = .youtubeMusic
                        self.webViewController.openTrack(videoId: vid, fallbackSearch: queryStr)
                    }
                    self.expandFromMiniPlayer()
                }
            ))
        }

        all.append(PaletteCommand(
            id: "audio.duck",
            icon: audioDuckService.isDucked ? "speaker.wave.3.fill" : "speaker.wave.1.fill",
            title: audioDuckService.isDucked ? "Restore Ducked Volume" : "Duck Audio (15%)",
            subtitle: "Temporarily lower music volume for calls or quick conversations",
            category: "Playback",
            shortcutHint: nil,
            keywords: "duck quiet mute call meeting push volume",
            run: { [weak self] in self?.audioDuckService.toggle() }
        ))
        all.append(PaletteCommand(
            id: "library.memories",
            icon: "memorychip",
            title: "Open Track Memory Manager",
            subtitle: "View, edit or remove saved per-track volume, speed & skips",
            category: "Memory",
            shortcutHint: nil,
            keywords: "track memory manager edit list intro outro",
            run: { [weak self] in self?.libraryManagerWindowController.show(tab: .memories) }
        ))
        all.append(PaletteCommand(
            id: "library.bookmarks",
            icon: "bookmark.fill",
            title: "Browse All Bookmarks",
            subtitle: "Search timestamped song moments across every track",
            category: "Bookmark",
            shortcutHint: nil,
            keywords: "bookmarks browser search notes moments",
            run: { [weak self] in self?.libraryManagerWindowController.show(tab: .bookmarks) }
        ))
        all.append(PaletteCommand(
            id: "library.moods",
            icon: "sparkles",
            title: "Manage Mood Modes",
            subtitle: "1-click EQ + Night Mode + Spatial + Ambient macros",
            category: "Mood",
            shortcutHint: nil,
            keywords: "mood modes macros presets coding late night podcast cinema",
            run: { [weak self] in self?.libraryManagerWindowController.show(tab: .moods) }
        ))
        for mood in moodModeService.allMoods {
            all.append(PaletteCommand(
                id: "mood.\(mood.id)",
                icon: mood.icon,
                title: "Mood: \(mood.name)",
                subtitle: "Apply \(mood.name) macro (EQ, Night, Spatial & Ambient)",
                category: "Mood",
                shortcutHint: nil,
                keywords: "mood macro preset \(mood.name.lowercased())",
                run: { [weak self] in self?.moodModeService.apply(mood) }
            ))
        }
        all.append(PaletteCommand(
            id: "dsp.nightmode",
            icon: "moon.stars.fill",
            title: settings.nightModeEnabled ? "Disable Night Mode Compressor" : "Enable Night Mode Compressor",
            subtitle: "Gentle late-night dynamics for clear low-volume listening",
            category: "DSP",
            shortcutHint: nil,
            keywords: "night mode compressor late dynamic range quiet",
            run: { [weak self] in
                guard let self else { return }
                self.settings.nightModeEnabled.toggle()
                self.dynamicHUDController.showNotice(
                    icon: "moon.stars.fill",
                    title: self.settings.nightModeEnabled ? "Night Mode ON" : "Night Mode OFF",
                    subtitle: self.settings.nightModeEnabled ? "Late-Night soft compressor active" : "Full dynamic range restored"
                )
            }
        ))
        all.append(PaletteCommand(
            id: "safelistening.cap",
            icon: "ear.badge.checkmark",
            title: settings.safeVolumeCapEnabled ? "Disable Headphone Volume Cap" : "Enable Headphone Volume Cap (\(Int(round(settings.safeMaxVolumePercent)))%)",
            subtitle: "Limit maximum volume on headphones & Bluetooth devices",
            category: "Safety",
            shortcutHint: nil,
            keywords: "safe listening ear cap limit volume headphone",
            run: { [weak self] in
                guard let self else { return }
                self.settings.safeVolumeCapEnabled.toggle()
                self.dynamicHUDController.showNotice(
                    icon: "ear.badge.checkmark",
                    title: self.settings.safeVolumeCapEnabled ? "Volume Cap ON (\(Int(round(self.settings.safeMaxVolumePercent)))%)" : "Volume Cap OFF",
                    subtitle: "Applies to headphone / Bluetooth outputs"
                )
            }
        ))
        all.append(PaletteCommand(
            id: "menubar.audiobars",
            icon: "waveform",
            title: settings.menuBarShowAudioBars ? "Hide Menu Bar Audio Bars" : "Show Menu Bar Audio Bars",
            subtitle: "Lightweight animated equalizer bars next to track title",
            category: "Window",
            shortcutHint: nil,
            keywords: "menu bar audio bars spectrum equalizer icon",
            run: { [weak self] in self?.settings.menuBarShowAudioBars.toggle() }
        ))
        all.append(PaletteCommand(
            id: "lyrics.desktop.secondline",
            icon: "captions.bubble.fill",
            title: settings.desktopLyricsShowSecondLine ? "Desktop Lyrics: Single Line" : "Desktop Lyrics: Multi-Line (Romaji / Translation)",
            subtitle: "Show Romaji and translation below main lyric line",
            category: "Lyrics",
            shortcutHint: nil,
            keywords: "desktop lyrics dual multi line 3 line translation romaji",
            run: { [weak self] in self?.settings.desktopLyricsShowSecondLine.toggle() }
        ))
        if playbackState.hasTrack && !playbackState.title.isEmpty {
            let memTitle = playbackState.title
            let memArtist = playbackState.artist
            let memVol = playbackState.volume
            let memRate = settings.playbackRate
            let memPos = playbackState.clock.currentTime
            let memDur = playbackState.duration
            all.append(PaletteCommand(
                id: "memory.save.volspeed",
                icon: "memorychip",
                title: "Remember Volume & Speed for This Track",
                subtitle: "Vol \(Int(round(memVol)))% • \(String(format: "%.2gx", memRate)) — \(memTitle)",
                category: "Memory",
                shortcutHint: nil,
                keywords: "memory remember track volume speed auto",
                run: { [weak self] in
                    self?.trackMemoryService.saveCurrentVolumeAndSpeed(
                        title: memTitle,
                        artist: memArtist,
                        volume: memVol,
                        rate: memRate,
                        peqProfileID: nil
                    )
                    self?.dynamicHUDController.showNotice(
                        icon: "memorychip",
                        title: "Saved Track Memory",
                        subtitle: "Vol \(Int(round(memVol)))% • \(String(format: "%.2gx", memRate))"
                    )
                }
            ))
            if memPos >= 2 && memPos <= 120 {
                all.append(PaletteCommand(
                    id: "memory.skip.intro",
                    icon: "forward.end.fill",
                    title: "Skip Intro to \(TrackBookmarkService.formatTimestamp(memPos)) for This Track",
                    subtitle: "Automatically jump past intro next time \(memTitle) plays",
                    category: "Memory",
                    shortcutHint: nil,
                    keywords: "memory skip intro trim start",
                    run: { [weak self] in
                        self?.trackMemoryService.setIntroSkip(memPos, title: memTitle, artist: memArtist)
                        self?.dynamicHUDController.showNotice(
                            icon: "forward.end.fill",
                            title: "Intro Skip Saved",
                            subtitle: "Will jump to \(TrackBookmarkService.formatTimestamp(memPos))"
                        )
                    }
                ))
            }
            if memDur > 15, (memDur - memPos) >= 2, (memDur - memPos) <= 120 {
                let trim = memDur - memPos
                all.append(PaletteCommand(
                    id: "memory.skip.outro",
                    icon: "forward.fill",
                    title: "Skip Last \(Int(round(trim)))s (Outro) for This Track",
                    subtitle: "Auto-advance when \(Int(round(trim)))s remain in \(memTitle)",
                    category: "Memory",
                    shortcutHint: nil,
                    keywords: "memory skip outro trim end",
                    run: { [weak self] in
                        self?.trackMemoryService.setOutroSkip(trim, title: memTitle, artist: memArtist)
                        self?.dynamicHUDController.showNotice(
                            icon: "forward.fill",
                            title: "Outro Skip Saved",
                            subtitle: "Will advance \(Int(round(trim)))s early"
                        )
                    }
                ))
            }
            if trackMemoryService.entry(forTitle: memTitle, artist: memArtist) != nil {
                all.append(PaletteCommand(
                    id: "memory.clear",
                    icon: "trash",
                    title: "Clear Track Memory for This Track",
                    subtitle: "Remove saved volume, speed & skip settings",
                    category: "Memory",
                    shortcutHint: nil,
                    keywords: "memory clear reset remove track",
                    run: { [weak self] in
                        self?.trackMemoryService.remove(forTitle: memTitle, artist: memArtist)
                        self?.dynamicHUDController.showNotice(icon: "trash", title: "Track Memory Cleared", subtitle: memTitle)
                    }
                ))
            }
        }
        all.append(PaletteCommand(
            id: "dsp.audioonly",
            icon: "ear",
            title: settings.audioOnlyMode ? "Disable Audio-Only Mode" : "Enable Audio-Only Mode",
            subtitle: "Switch MV to Song mode",
            category: "View",
            shortcutHint: "⇧⌘A",
            keywords: "audio only song video mv headphones",
            run: { [weak self] in self?.settings.audioOnlyMode.toggle() }
        ))

        // 3. Sleep Timer
        for mins in [15, 30, 45, 60] {
            all.append(PaletteCommand(
                id: "sleep.\(mins)",
                icon: "moon.zzz.fill",
                title: "Sleep Timer: \(mins) Minutes",
                subtitle: "Automatically pause playback in \(mins)m",
                category: "Timer",
                shortcutHint: nil,
                keywords: "sleep timer pause \(mins) min minutes",
                run: { [weak self] in
                    self?.sleepTimerService.startCountdown(minutes: mins)
                    self?.dynamicHUDController.showNotice(icon: "moon.zzz.fill", title: "Sleep Timer: \(mins)m", subtitle: "Playback will pause automatically")
                }
            ))
        }
        all.append(PaletteCommand(
            id: "sleep.eot",
            icon: "moon.zzz",
            title: "Sleep Timer: End of Current Track",
            subtitle: "Pause after this song finishes",
            category: "Timer",
            shortcutHint: nil,
            keywords: "sleep timer end of track song",
            run: { [weak self] in
                self?.sleepTimerService.startEndOfTrack()
                self?.dynamicHUDController.showNotice(icon: "moon.zzz.fill", title: "Sleep Timer", subtitle: "Will pause at end of current track")
            }
        ))
        for count in [2, 3, 5] {
            all.append(PaletteCommand(
                id: "sleep.tracks.\(count)",
                icon: "moon.zzz",
                title: "Sleep Timer: After \(count) Tracks",
                subtitle: "Fade out & pause after \(count) songs",
                category: "Timer",
                shortcutHint: nil,
                keywords: "sleep timer tracks songs \(count)",
                run: { [weak self] in
                    self?.sleepTimerService.startAfterTracks(count)
                    self?.dynamicHUDController.showNotice(icon: "moon.zzz.fill", title: "Sleep Timer", subtitle: "Will pause after \(count) tracks")
                }
            ))
        }
        // Cross-App Song Jumper
        if playbackState.hasTrack && !playbackState.title.isEmpty {
            for target in MusicSource.allCases where target != settings.activeMusicSource {
                all.append(PaletteCommand(
                    id: "jump.\(target.rawValue)",
                    icon: target.iconName,
                    title: "Open Current Song in \(target.displayName)",
                    subtitle: "\(playbackState.title) — \(playbackState.artist)",
                    category: "Jump",
                    shortcutHint: nil,
                    keywords: "open jump switch cross app \(target.displayName) \(target.shortName)",
                    run: { [weak self] in
                        self?.expandFromMiniPlayer()
                        self?.playbackRouter.jumpCurrentTrack(to: target)
                    }
                ))
            }
            all.append(PaletteCommand(
                id: "bookmark.add",
                icon: "bookmark.fill",
                title: "Bookmark Current Moment",
                subtitle: "Save timestamp \(TrackBookmarkService.formatTimestamp(playbackState.clock.currentTime)) in \(playbackState.title)",
                category: "Bookmark",
                shortcutHint: nil,
                keywords: "bookmark save moment note timestamp",
                run: { [weak self] in
                    guard let self else { return }
                    let ts = self.playbackState.clock.currentTime
                    if let bm = self.trackBookmarkService.addBookmark(title: self.playbackState.title, artist: self.playbackState.artist, timestamp: ts) {
                        self.dynamicHUDController.showNotice(icon: "bookmark.fill", title: "Saved Bookmark", subtitle: bm.note)
                    }
                }
            ))
            for bm in trackBookmarkService.bookmarks(forTitle: playbackState.title, artist: playbackState.artist) {
                all.append(PaletteCommand(
                    id: "bookmark.jump.\(bm.id.uuidString)",
                    icon: "arrow.uturn.right.circle",
                    title: "Jump to \(TrackBookmarkService.formatTimestamp(bm.timestamp)) — \(bm.note)",
                    subtitle: bm.title,
                    category: "Bookmark",
                    shortcutHint: nil,
                    keywords: "bookmark jump moment \(bm.note)",
                    run: { [weak self] in
                        self?.playbackRouter.seek(to: bm.timestamp)
                    }
                ))
            }
        }
        // Ambient Soundscapes Mixer & Quick Scenes
        all.append(PaletteCommand(
            id: "ambient.toggle",
            icon: "cloud.rain.fill",
            title: "Ambient Soundscapes Mixer",
            subtitle: ambientSoundService.isPlaying ? "Playing (\(ambientSoundService.activeCount) layers)" : "Rain, Brown/Pink Noise, Wind, Ocean & Fireplace",
            category: "Ambient",
            shortcutHint: nil,
            keywords: "ambient rain brown pink noise wind ocean fireplace focus mixer",
            run: { [weak self] in self?.ambientMixerWindowController.toggle() }
        ))
        for scene in AmbientScene.presets {
            all.append(PaletteCommand(
                id: "ambient.scene.\(scene.id)",
                icon: scene.icon,
                title: "Ambient Scene: \(scene.name)",
                subtitle: "Start offline procedural soundscape",
                category: "Ambient",
                shortcutHint: nil,
                keywords: "ambient soundscape \(scene.name)",
                run: { [weak self] in
                    self?.ambientSoundService.applyScene(scene)
                    self?.dynamicHUDController.showNotice(icon: scene.icon, title: "Ambient: \(scene.name)", subtitle: "Playing in background")
                }
            ))
        }
        if ambientSoundService.isPlaying {
            all.append(PaletteCommand(
                id: "ambient.stop",
                icon: "stop.circle",
                title: "Stop Ambient Soundscapes",
                subtitle: "Silence all background ambient layers",
                category: "Ambient",
                shortcutHint: nil,
                keywords: "ambient stop mute clear off",
                run: { [weak self] in self?.ambientSoundService.stopAll() }
            ))
        }
        // Help & User Guide
        all.append(PaletteCommand(
            id: "win.help",
            icon: "questionmark.circle.fill",
            title: "User Guide & Features (?)",
            subtitle: "Manual, feature overview & keyboard shortcuts",
            category: "Help",
            shortcutHint: "⇧⌘/",
            keywords: "help guide manual docs features shortcuts about",
            run: { [weak self] in self?.helpGuideWindowController.showAndFocus() }
        ))
        // Click-Through Desktop Lyrics
        all.append(PaletteCommand(
            id: "win.desktopLyrics",
            icon: "captions.bubble.fill",
            title: settings.isDesktopLyricsActive ? "Hide Desktop Lyrics Overlay" : "Show Click-Through Desktop Lyrics",
            subtitle: "Transparent karaoke line floating above all apps",
            category: "Window",
            shortcutHint: nil,
            keywords: "desktop lyrics overlay karaoke click through transparent floating",
            run: { [weak self] in self?.desktopLyricsController.toggle() }
        ))
        if settings.isDesktopLyricsActive {
            all.append(PaletteCommand(
                id: "win.desktopLyrics.lock",
                icon: settings.desktopLyricsLocked ? "lock.open.fill" : "lock.fill",
                title: settings.desktopLyricsLocked ? "Unlock Desktop Lyrics Position" : "Lock Desktop Lyrics (Click-Through)",
                subtitle: settings.desktopLyricsLocked ? "Allow dragging the overlay anywhere on screen" : "Make the overlay ignore mouse clicks",
                category: "Window",
                shortcutHint: nil,
                keywords: "desktop lyrics lock unlock drag move position",
                run: { [weak self] in self?.settings.desktopLyricsLocked.toggle() }
            ))
            all.append(PaletteCommand(
                id: "win.desktopLyrics.reset",
                icon: "arrow.counterclockwise",
                title: "Reset Desktop Lyrics Position",
                subtitle: "Move back to bottom center",
                category: "Window",
                shortcutHint: nil,
                keywords: "desktop lyrics reset center position",
                run: { [weak self] in self?.desktopLyricsController.resetPosition() }
            ))
        }
        if sleepTimerService.isActive {
            all.append(PaletteCommand(
                id: "sleep.cancel",
                icon: "xmark.circle",
                title: "Cancel Sleep Timer",
                subtitle: "Currently active",
                category: "Timer",
                shortcutHint: nil,
                keywords: "sleep timer cancel stop off",
                run: { [weak self] in self?.sleepTimerService.cancel() }
            ))
        }

        // 4. Windows & Themes
        all.append(PaletteCommand(
            id: "win.mini",
            icon: "pip.enter",
            title: "Toggle Mini Player",
            subtitle: "Floating compact player across Spaces",
            category: "Window",
            shortcutHint: "⇧⌘M",
            keywords: "mini player floating pip compact",
            run: { [weak self] in self?.toggleMiniPlayer() }
        ))
        all.append(PaletteCommand(
            id: "win.lyrics",
            icon: "quote.bubble.fill",
            title: "Toggle Synced Lyrics",
            subtitle: "Floating karaoke lyrics with Romaji & offset sync",
            category: "Window",
            shortcutHint: "⇧⌘K",
            keywords: "lyrics synced karaoke words text romaji",
            run: { [weak self] in self?.toggleLyrics() }
        ))
        all.append(PaletteCommand(
            id: "win.cinema",
            icon: "sparkles.tv",
            title: "Now Playing Cinema Mode",
            subtitle: "Ambient full artwork, synced lyrics & live FFT visualizer",
            category: "Window",
            shortcutHint: "⇧⌘N",
            keywords: "cinema ambient now playing visualizer fullscreen cover art",
            run: { [weak self] in self?.toggleCinemaMode() }
        ))
        all.append(PaletteCommand(
            id: "win.stats",
            icon: "chart.bar.fill",
            title: "Listening Stats (Local Wrapped)",
            subtitle: "Top tracks, top artists, listening time & history",
            category: "Window",
            shortcutHint: "⇧⌘S",
            keywords: "stats wrapped history top songs artists listening time",
            run: { [weak self] in self?.toggleListeningStats() }
        ))
        all.append(PaletteCommand(
            id: "loop.toggle",
            icon: "repeat",
            title: abLoopService.isLooping ? "Clear A-B Loop" : (abLoopService.pointA == nil ? "A-B Loop: Mark Point A" : "A-B Loop: Mark Point B & Start"),
            subtitle: abLoopService.statusLabel ?? "Loop a section of the current track",
            category: "Playback",
            shortcutHint: "⌥⌘L",
            keywords: "ab loop repeat section mark point",
            run: { [weak self] in
                guard let self = self else { return }
                self.abLoopService.toggleOrAdvance()
                if let label = self.abLoopService.statusLabel {
                    self.dynamicHUDController.showNotice(icon: "repeat", title: "A-B Loop", subtitle: label)
                } else {
                    self.dynamicHUDController.showNotice(icon: "repeat", title: "A-B Loop Cleared", subtitle: "")
                }
            }
        ))
        all.append(PaletteCommand(
            id: "share.link",
            icon: "link",
            title: "Copy Clean Song Link",
            subtitle: playbackState.videoId.isEmpty ? "Play a song first" : "https://music.youtube.com/watch?v=\(playbackState.videoId)",
            category: "Share",
            shortcutHint: "⇧⌘C",
            keywords: "copy link share url clean music",
            run: { [weak self] in self?.copyCleanSongLink() }
        ))
        all.append(PaletteCommand(
            id: "share.card",
            icon: "square.and.arrow.up",
            title: "Create Track / Lyric Share Card",
            subtitle: "Render Retina PNG card for Discord / X / IG",
            category: "Share",
            shortcutHint: nil,
            keywords: "share card lyric image png poster discord",
            run: { [weak self] in self?.openShareCard() }
        ))
        for preset in FocusPreset.allCases {
            all.append(PaletteCommand(
                id: "focus.\(preset.focusMinutes)",
                icon: "timer",
                title: "Focus Pomodoro: \(preset.rawValue) min",
                subtitle: "Fades music out smoothly when Focus ends",
                category: "Focus",
                shortcutHint: nil,
                keywords: "focus pomodoro timer work study \(preset.focusMinutes)",
                run: { [weak self] in self?.focusTimerService.startFocus(preset: preset) }
            ))
        }
        if focusTimerService.isActive {
            all.append(PaletteCommand(
                id: "focus.cancel",
                icon: "xmark.circle",
                title: "Stop Focus Pomodoro Timer",
                subtitle: focusTimerService.shortLabel ?? "",
                category: "Focus",
                shortcutHint: nil,
                keywords: "focus pomodoro stop cancel",
                run: { [weak self] in self?.focusTimerService.cancel() }
            ))
        }
        all.append(PaletteCommand(
            id: "dsp.channelswap",
            icon: "arrow.left.arrow.right",
            title: settings.channelSwapEnabled ? "Disable L↔R Channel Swap" : "Swap Left / Right Channels (L↔R)",
            subtitle: "Reverse stereo left & right channels",
            category: "DSP",
            shortcutHint: nil,
            keywords: "channel swap left right stereo reverse",
            run: { [weak self] in self?.settings.channelSwapEnabled.toggle() }
        ))
        all.append(PaletteCommand(
            id: "dsp.tone.reset",
            icon: "dial.low",
            title: "Reset Quick Bass & Treble (0 dB)",
            subtitle: String(format: "Bass %+.1f dB • Treble %+.1f dB", settings.toneBassDB, settings.toneTrebleDB),
            category: "DSP",
            shortcutHint: nil,
            keywords: "bass treble tone reset flat",
            run: { [weak self] in
                self?.settings.toneBassDB = 0
                self?.settings.toneTrebleDB = 0
            }
        ))
        all.append(PaletteCommand(
            id: "backup.export",
            icon: "square.and.arrow.up",
            title: "Export Full Backup (.json)",
            subtitle: "Save all PEQ profiles, bindings, shortcuts & stats",
            category: "Backup",
            shortcutHint: nil,
            keywords: "backup export save json profiles settings",
            run: { [weak self] in
                guard let self = self else { return }
                if let msg = AppBackupManager.exportBackupInteractive(
                    settings: self.settings,
                    peqStore: self.peqStore,
                    lyricsService: self.lyricsService,
                    statsService: self.listeningStatsService,
                    trackMemory: self.trackMemoryService,
                    bookmarkService: self.trackBookmarkService,
                    ambientService: self.ambientSoundService,
                    localPlayer: self.localPlayerService
                ) {
                    self.dynamicHUDController.showNotice(icon: "checkmark.circle.fill", title: "Backup Exported", subtitle: msg)
                }
            }
        ))
        all.append(PaletteCommand(
            id: "backup.import",
            icon: "square.and.arrow.down",
            title: "Restore Backup (.json)",
            subtitle: "Restore PEQ profiles, bindings, shortcuts & stats",
            category: "Backup",
            shortcutHint: nil,
            keywords: "backup restore import json profiles settings",
            run: { [weak self] in
                guard let self = self else { return }
                if let msg = AppBackupManager.importBackupInteractive(
                    settings: self.settings,
                    peqStore: self.peqStore,
                    lyricsService: self.lyricsService,
                    statsService: self.listeningStatsService,
                    trackMemory: self.trackMemoryService,
                    bookmarkService: self.trackBookmarkService,
                    ambientService: self.ambientSoundService,
                    localPlayer: self.localPlayerService
                ) {
                    self.dynamicHUDController.showNotice(icon: "checkmark.circle.fill", title: "Backup Restored", subtitle: msg)
                }
            }
        ))

        // 4b. Audio Output Devices (Quick Switcher)
        for dev in nativeAudioDSPService.availableOutputDevices {
            let isCurrent = dev.uid == nativeAudioDSPService.currentOutputDeviceUID
            all.append(PaletteCommand(
                id: "audio.out.\(dev.uid)",
                icon: isCurrent ? "checkmark.circle.fill" : "headphones",
                title: "Output: \(dev.name)",
                subtitle: isCurrent ? "Current macOS audio output" : "Switch macOS audio output device",
                category: "Output",
                shortcutHint: nil,
                keywords: "audio output device dac headphone speaker switch \(dev.name)",
                run: { [weak self] in
                    _ = self?.nativeAudioDSPService.setDefaultOutputDevice(uid: dev.uid)
                }
            ))
        }
        all.append(PaletteCommand(
            id: "win.pin",
            icon: "pin.fill",
            title: settings.alwaysOnTop ? "Unpin Main Window" : "Pin Main Window (Always on Top)",
            subtitle: "Keep window floating above other apps",
            category: "Window",
            shortcutHint: "⇧⌘T",
            keywords: "pin always on top float window",
            run: { [weak self] in self?.settings.alwaysOnTop.toggle() }
        ))
        all.append(PaletteCommand(
            id: "win.prefs",
            icon: "gearshape.fill",
            title: "Open Settings",
            subtitle: "General, Global Shortcuts & Discord RPC",
            category: "Window",
            shortcutHint: "⌘,",
            keywords: "settings preferences discord shortcuts",
            run: { [weak self] in self?.openPreferences() }
        ))
        all.append(PaletteCommand(
            id: "win.permissions",
            icon: "checkmark.shield.fill",
            title: "Permissions & System Audio Access",
            subtitle: "Review & grant macOS System Audio Recording and Automation permissions",
            category: "Window",
            shortcutHint: nil,
            keywords: "permissions privacy audio capture grant allow system audio automation",
            run: { [weak self] in self?.openPermissions() }
        ))
        all.append(PaletteCommand(
            id: "app.updates",
            icon: "arrow.down.circle.fill",
            title: "Check for Updates",
            subtitle: "Current version v\(updateCheckService.currentVersion) — checks GitHub Releases",
            category: "App",
            shortcutHint: nil,
            keywords: "update version upgrade brew release github",
            run: { [weak self] in self?.checkForUpdates() }
        ))
        for theme in AppTheme.allCases {
            all.append(PaletteCommand(
                id: "theme.\(theme.rawValue)",
                icon: theme == .light ? "sun.max.fill" : (theme == .dark ? "moon.fill" : "laptopcomputer"),
                title: "Theme: \(theme.displayName)",
                subtitle: "Switch Auralis & YouTube Music appearance",
                category: "Theme",
                shortcutHint: nil,
                keywords: "theme appearance \(theme.rawValue) color mode",
                run: { [weak self] in self?.settings.appTheme = theme }
            ))
        }

        // 5. All PEQ Profiles (Built-in + Custom Imported)
        for profile in peqStore.allProfiles {
            all.append(PaletteCommand(
                id: "peq.profile.\(profile.id.uuidString)",
                icon: "waveform",
                title: "PEQ: \(profile.name)",
                subtitle: "\(profile.bands.count) bands • Preamp \(String(format: "%+.1f dB", profile.preamp))",
                category: "PEQ Profile",
                shortcutHint: nil,
                keywords: "peq eq profile preset headphone iem \(profile.name)",
                run: { [weak self] in
                    guard let self = self else { return }
                    self.peqStore.selectProfile(profile)
                    self.peqStore.isEnabled = true
                    self.dynamicHUDController.showNotice(icon: "slider.horizontal.3", title: "PEQ → \(profile.name)", subtitle: "Slot \(self.peqStore.activeSlot.rawValue)")
                }
            ))
        }

        return all
    }

    private func forceQuit() {
        bypassQuitConfirmation = true
        NSApp.terminate(nil)
    }

    // MARK: - Menu Actions

    @objc func showAbout() {
        let alert = NSAlert()
        alert.messageText = "Auralis"
        alert.informativeText = "Version \(updateCheckService.currentVersion)"
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Close")
        alert.addButton(withTitle: "GitHub")
        if alert.runModal() == .alertSecondButtonReturn,
           let url = URL(string: "https://github.com/NonBytes/auralis") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc func menuOpenHelpGuide() { helpGuideWindowController.showAndFocus() }

    @objc func menuCheckForUpdates() { checkForUpdates() }

    @objc func menuOpenPreferences() { openPreferences() }
    @objc func menuPlayPause() { playbackRouter.playPause() }
    @objc func menuNextTrack() { playbackRouter.nextTrack() }
    @objc func menuPreviousTrack() { playbackRouter.previousTrack() }
    @objc func menuVolumeUp() { playbackRouter.adjustVolume(by: 10) }
    @objc func menuVolumeDown() { playbackRouter.adjustVolume(by: -10) }
    @objc func menuToggleMute() { playbackRouter.toggleMute() }
    @objc func menuToggleLike() { playbackRouter.toggleLike() }
    @objc func menuSleepOff() { sleepTimerService.cancel() }
    @objc func menuSleep15() { sleepTimerService.startCountdown(minutes: 15) }
    @objc func menuSleep30() { sleepTimerService.startCountdown(minutes: 30) }
    @objc func menuSleep45() { sleepTimerService.startCountdown(minutes: 45) }
    @objc func menuSleep60() { sleepTimerService.startCountdown(minutes: 60) }
    @objc func menuSleepEndOfTrack() { sleepTimerService.startEndOfTrack() }
    @objc func menuToggleCommandPalette() { toggleCommandPalette() }
    @objc func menuTogglePEQ() { togglePEQStudio() }
    @objc func menuSwapPEQSlot() {
        peqStore.toggleSlot()
        dynamicHUDController.showNotice(
            icon: "slider.horizontal.3",
            title: "PEQ Slot \(peqStore.activeSlot.rawValue)",
            subtitle: peqStore.activeProfile.name
        )
    }
    @objc func menuToggleLoudness() { settings.loudnessNormalizationEnabled.toggle() }
    @objc func menuResetSpeed() { settings.playbackRate = 1.0 }
    @objc func menuToggleABLoop() {
        abLoopService.toggleOrAdvance()
        if let label = abLoopService.statusLabel {
            dynamicHUDController.showNotice(icon: "repeat", title: "A-B Loop", subtitle: label)
        } else {
            dynamicHUDController.showNotice(icon: "repeat", title: "A-B Loop Cleared", subtitle: "")
        }
    }
    @objc func menuToggleCinema() { toggleCinemaMode() }
    @objc func menuToggleStats() { toggleListeningStats() }
    @objc func menuCopyCleanLink() { copyCleanSongLink() }
    @objc func menuOpenShareCard() { openShareCard() }
    @objc func menuGoBack() { webViewController.goBack() }
    @objc func menuGoForward() { webViewController.goForward() }
    @objc func menuReload() { webViewController.reload() }
    @objc func menuGoHome() { webViewController.loadHome() }
    @objc func menuZoomIn() { webViewController.zoomIn() }
    @objc func menuZoomOut() { webViewController.zoomOut() }
    @objc func menuResetZoom() { webViewController.resetZoom() }
    @objc func menuToggleMiniPlayer() { toggleMiniPlayer() }
    @objc func menuToggleLyrics() { toggleLyrics() }
    @objc func menuToggleAudioOnly() { settings.audioOnlyMode.toggle() }
    @objc func menuToggleAlwaysOnTop() { settings.alwaysOnTop.toggle() }
    @objc func menuThemeSystem() { settings.appTheme = .system }
    @objc func menuThemeLight() { settings.appTheme = .light }
    @objc func menuThemeDark() { settings.appTheme = .dark }
    @objc func menuSourceYouTubeMusic() { settings.activeMusicSource = .youtubeMusic }
    @objc func menuSourceSpotify() { settings.activeMusicSource = .spotify }
    @objc func menuSourceAppleMusic() { settings.activeMusicSource = .appleMusic }
    @objc func menuSourceTidal() { settings.activeMusicSource = .tidal }
    @objc func menuSourceLocalFiles() { settings.activeMusicSource = .localFiles }
    @objc func menuShowMainWindow() { expandFromMiniPlayer() }
    @objc func menuOpenPermissions() { openPermissions() }
    @objc func menuToggleDesktopLyrics() { desktopLyricsController.toggle() }
    @objc func menuToggleAmbientMixer() { ambientMixerWindowController.toggle() }
    @objc func menuJumpToSource(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let src = MusicSource(rawValue: raw) else { return }
        expandFromMiniPlayer()
        playbackRouter.jumpCurrentTrack(to: src)
    }
    @objc func menuSwitchSourceFromDock(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let src = MusicSource(rawValue: raw) else { return }
        settings.activeMusicSource = src
    }
    @objc func menuApplySimplePresetFromDock(_ sender: NSMenuItem) {
        guard let idString = sender.representedObject as? String,
              let id = UUID(uuidString: idString),
              let preset = SimpleEQPreset.all.first(where: { $0.id == id }) else {
            peqStore.isEnabled = false
            return
        }
        peqStore.activeProfile = preset.makeProfile(sampleRate: nativeAudioDSPService.liveSampleRate)
        peqStore.isEnabled = true
    }

    // MARK: - Smart Dock Menu

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu(title: "Auralis")

        if playbackState.hasTrack && !playbackState.title.isEmpty {
            let trackTitle = playbackState.artist.isEmpty
                ? playbackState.title
                : "\(playbackState.title) — \(playbackState.artist)"
            let header = NSMenuItem(title: trackTitle, action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
            menu.addItem(.separator())
        }

        let playPause = NSMenuItem(title: playbackState.isPlaying ? "Pause" : "Play", action: #selector(menuPlayPause), keyEquivalent: "")
        playPause.target = self
        menu.addItem(playPause)

        let next = NSMenuItem(title: "Next Track", action: #selector(menuNextTrack), keyEquivalent: "")
        next.target = self
        menu.addItem(next)

        let prev = NSMenuItem(title: "Previous Track", action: #selector(menuPreviousTrack), keyEquivalent: "")
        prev.target = self
        menu.addItem(prev)

        menu.addItem(.separator())

        // Switch Source submenu
        let sourceItem = NSMenuItem(title: "Music Source", action: nil, keyEquivalent: "")
        let sourceMenu = NSMenu()
        for src in MusicSource.allCases {
            let item = NSMenuItem(title: src.displayName, action: #selector(menuSwitchSourceFromDock(_:)), keyEquivalent: "")
            item.representedObject = src.rawValue
            item.state = settings.activeMusicSource == src ? .on : .off
            item.target = self
            sourceMenu.addItem(item)
        }
        sourceItem.submenu = sourceMenu
        menu.addItem(sourceItem)

        // Cross-App Song Jumper submenu
        if playbackState.hasTrack && !playbackState.title.isEmpty {
            let jumpItem = NSMenuItem(title: "Open Current Song In…", action: nil, keyEquivalent: "")
            let jumpMenu = NSMenu()
            for src in MusicSource.allCases where src != settings.activeMusicSource {
                let item = NSMenuItem(title: src.displayName, action: #selector(menuJumpToSource(_:)), keyEquivalent: "")
                item.representedObject = src.rawValue
                item.target = self
                jumpMenu.addItem(item)
            }
            jumpItem.submenu = jumpMenu
            menu.addItem(jumpItem)
        }

        // Quick Simple EQ Presets submenu
        let eqItem = NSMenuItem(title: "Simple EQ Preset", action: nil, keyEquivalent: "")
        let eqMenu = NSMenu()
        let offItem = NSMenuItem(title: "EQ OFF", action: #selector(menuApplySimplePresetFromDock(_:)), keyEquivalent: "")
        offItem.state = peqStore.isEnabled ? .off : .on
        offItem.target = self
        eqMenu.addItem(offItem)
        eqMenu.addItem(.separator())
        for preset in SimpleEQPreset.all {
            let item = NSMenuItem(title: preset.name, action: #selector(menuApplySimplePresetFromDock(_:)), keyEquivalent: "")
            item.representedObject = preset.id.uuidString
            item.state = (peqStore.isEnabled && preset.matches(peqStore.activeProfile)) ? .on : .off
            item.target = self
            eqMenu.addItem(item)
        }
        eqItem.submenu = eqMenu
        menu.addItem(eqItem)

        menu.addItem(.separator())

        let desktopLyricsItem = NSMenuItem(title: "Desktop Lyrics Overlay", action: #selector(menuToggleDesktopLyrics), keyEquivalent: "")
        desktopLyricsItem.state = settings.isDesktopLyricsActive ? .on : .off
        desktopLyricsItem.target = self
        menu.addItem(desktopLyricsItem)

        let ambientItem = NSMenuItem(title: "Ambient Soundscapes Mixer…", action: #selector(menuToggleAmbientMixer), keyEquivalent: "")
        ambientItem.target = self
        menu.addItem(ambientItem)

        return menu
    }

    // MARK: - Custom URL Scheme (auralis://)

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            guard let command = AuralisURLParser.parse(url) else { continue }
            handleURLCommand(command)
        }
    }

    private var recentURLCommandTimestamps: [TimeInterval] = []

    private func allowURLCommand() -> Bool {
        let now = Date().timeIntervalSinceReferenceDate
        recentURLCommandTimestamps.removeAll { now - $0 > 2.0 }
        guard recentURLCommandTimestamps.count < 12 else { return false }
        recentURLCommandTimestamps.append(now)
        return true
    }

    private func isValidSpotifyTrackURI(_ raw: String) -> Bool {
        guard raw.hasPrefix("spotify:track:") else { return false }
        let trackID = raw.dropFirst("spotify:track:".count)
        return !trackID.isEmpty && trackID.count <= 64 && trackID.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }

    private func handleURLCommand(_ command: AuralisURLCommand) {
        guard allowURLCommand() else { return }
        switch command {
        case .play: playbackRouter.play()
        case .pause: playbackRouter.pause()
        case .playPause: playbackRouter.playPause()
        case .next: playbackRouter.nextTrack()
        case .previous: playbackRouter.previousTrack()
        case .volume(let v):
            guard v.isFinite else { return }
            playbackRouter.setVolume(min(max(v, 0), 100))
        case .source(let src): settings.activeMusicSource = src
        case .mood(let name): _ = moodModeService.apply(query: name)
        case .ambient(let scene):
            let q = scene.lowercased()
            if q == "off" || q == "stop" {
                ambientSoundService.stopAll()
            } else if let match = AmbientScene.presets.first(where: { $0.id.lowercased() == q || $0.name.lowercased().contains(q) }) {
                ambientSoundService.applyScene(match)
            } else if let custom = ambientSoundService.customPresets.first(where: { $0.name.lowercased().contains(q) }) {
                ambientSoundService.applyCustomPreset(custom)
            }
        case .duck(let enabled):
            if let e = enabled {
                if e { audioDuckService.duck() } else { audioDuckService.unduck() }
            } else {
                audioDuckService.toggle()
            }
        case .nightMode(let enabled):
            if let e = enabled { settings.nightModeEnabled = e } else { settings.nightModeEnabled.toggle() }
        case .peqToggle:
            peqStore.isEnabled.toggle()
        case .peqProfile(let name):
            if let match = peqStore.allProfiles.first(where: { $0.name.localizedCaseInsensitiveContains(name) }) {
                peqStore.selectProfile(match)
                peqStore.isEnabled = true
            }
        case .peqImportShare(let encoded):
            if let imported = PEQShareLinkCodec.decodeBase64URLPayload(encoded) {
                let alert = NSAlert()
                alert.alertStyle = .informational
                alert.messageText = "Import Shared EQ Profile?"
                alert.informativeText = "Profile: \(imported.name)\nBands: \(imported.bands.count) · Preamp: \(String(format: "%+.1f dB", imported.preamp))\n\nImporting will save it as a custom profile and enable PEQ."
                alert.addButton(withTitle: "Import & Enable")
                alert.addButton(withTitle: "Cancel")
                if alert.runModal() == .alertFirstButtonReturn {
                    peqStore.selectProfile(imported)
                    peqStore.saveAsCustomProfile(name: imported.name)
                    peqStore.isEnabled = true
                }
            }
        case .focusStart(let mins):
            focusTimerService.startFocus(focusMinutes: mins, breakMinutes: max(1, mins / 5))
        case .focusStop:
            focusTimerService.cancel()
        case .lyrics:
            toggleLyrics()
        case .desktopLyrics:
            desktopLyricsController.toggle()
        case .library(let tab):
            libraryManagerWindowController.show(tab: tab)
        case .stats:
            toggleListeningStats()
        case .show:
            expandFromMiniPlayer()
        }
    }
}
