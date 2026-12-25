import AppKit
import SwiftUI
import Combine

@MainActor
final class MainWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate {
    private enum ToolbarID {
        static let back = NSToolbarItem.Identifier("ytm.back")
        static let forward = NSToolbarItem.Identifier("ytm.forward")
        static let reload = NSToolbarItem.Identifier("ytm.reload")
        static let home = NSToolbarItem.Identifier("ytm.home")
        static let sourceSwitcher = NSToolbarItem.Identifier("ytm.sourceSwitcher")
        static let transportControls = NSToolbarItem.Identifier("auralis.transportControls")
        static let audioOnly = NSToolbarItem.Identifier("ytm.audioOnly")
        static let peq = NSToolbarItem.Identifier("ytm.peq")
        static let lyrics = NSToolbarItem.Identifier("ytm.lyrics")
        static let cinema = NSToolbarItem.Identifier("auralis.cinema")
        static let stats = NSToolbarItem.Identifier("auralis.stats")
        static let miniPlayer = NSToolbarItem.Identifier("ytm.miniPlayer")
        static let alwaysOnTop = NSToolbarItem.Identifier("ytm.alwaysOnTop")
        static let preferences = NSToolbarItem.Identifier("ytm.preferences")
        static let help = NSToolbarItem.Identifier("auralis.help")
    }

    let webViewController: WebViewController
    private let playbackState: PlaybackState
    private let settings: AppSettings
    private let peqStore: PEQStore
    private let dspService: NativeAudioDSPService
    private let externalBridge: ExternalPlayerBridge
    private let router: PlaybackRouter
    private let onToggleMiniPlayer: () -> Void
    private let onTogglePEQ: () -> Void
    private let onToggleLyrics: () -> Void
    private let onToggleCinema: () -> Void
    private let onToggleStats: () -> Void
    private let onShareCard: () -> Void
    private let onOpenPreferences: () -> Void
    private let onOpenHelp: () -> Void
    private let onOpenTidalPermissions: (() -> Void)?
    private var cancellables = Set<AnyCancellable>()
    private var frameSaveTask: Task<Void, Never>?

    private var rootContainerView: NSView!
    private var ytmDSPBarView: NSView!
    private var externalDeckView: NSView?
    private var localDeckView: NSView?
    private var localPlayer: LocalLosslessPlayerService?
    private var webFocusTask: Task<Void, Never>?
    private let ytmDSPBarHeight: CGFloat = 76
    private let sourceSelection: ToolbarSourceSelection
    private var sourceSwitcherWidthConstraint: NSLayoutConstraint?
    private var backButton: NSButton?
    private var forwardButton: NSButton?
    private var reloadButton: NSButton?
    private var homeButton: NSButton?
    private var audioOnlyButton: NSButton?
    private var peqButton: NSButton?
    private var lyricsButton: NSButton?
    private var cinemaButton: NSButton?
    private var statsButton: NSButton?
    private var pinButton: NSButton?
    private var miniButton: NSButton?
    private var preferencesButton: NSButton?
    private var helpButton: NSButton?

    init(
        webViewController: WebViewController,
        playbackState: PlaybackState,
        settings: AppSettings,
        peqStore: PEQStore,
        dspService: NativeAudioDSPService,
        externalBridge: ExternalPlayerBridge,
        router: PlaybackRouter,
        onToggleMiniPlayer: @escaping () -> Void,
        onTogglePEQ: @escaping () -> Void,
        onToggleLyrics: @escaping () -> Void,
        onToggleCinema: @escaping () -> Void,
        onToggleStats: @escaping () -> Void,
        onShareCard: @escaping () -> Void,
        onOpenPreferences: @escaping () -> Void,
        onOpenHelp: @escaping () -> Void,
        onOpenTidalPermissions: (() -> Void)? = nil
    ) {
        self.webViewController = webViewController
        self.playbackState = playbackState
        self.settings = settings
        self.peqStore = peqStore
        self.dspService = dspService
        self.externalBridge = externalBridge
        self.router = router
        self.sourceSelection = ToolbarSourceSelection(
            selected: settings.activeMusicSource,
            visibleSources: settings.orderedVisibleSources
        )
        self.onToggleMiniPlayer = onToggleMiniPlayer
        self.onTogglePEQ = onTogglePEQ
        self.onToggleLyrics = onToggleLyrics
        self.onToggleCinema = onToggleCinema
        self.onToggleStats = onToggleStats
        self.onShareCard = onShareCard
        self.onOpenPreferences = onOpenPreferences
        self.onOpenHelp = onOpenHelp
        self.onOpenTidalPermissions = onOpenTidalPermissions

        let defaultRect = NSRect(x: 0, y: 0, width: 1240, height: 820)
        let window = NSWindow(
            contentRect: settings.savedMainWindowFrame ?? defaultRect,
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )

        window.title = "Auralis"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.toolbarStyle = .unifiedCompact
        window.backgroundColor = YTMTheme.nsWindowBackground(isDark: settings.isEffectiveDarkMode)
        window.minSize = NSSize(width: 680, height: 480)
        window.isReleasedWhenClosed = false

        let container = NSView(frame: window.contentLayoutRect)
        container.autoresizingMask = [.width, .height]

        let barHeight = ytmDSPBarHeight
        let dspBarHost = NSHostingView(
            rootView: YTMDSPBottomBarContainer(
                settings: settings,
                peqStore: peqStore,
                dspService: dspService,
                playbackState: playbackState,
                onOpenPEQ: onTogglePEQ
            )
        )
        dspBarHost.frame = NSRect(x: 0, y: 0, width: container.bounds.width, height: barHeight)
        dspBarHost.autoresizingMask = [.width, .maxYMargin]

        let webView = webViewController.view
        webView.frame = NSRect(
            x: 0,
            y: barHeight,
            width: container.bounds.width,
            height: max(0, container.bounds.height - barHeight)
        )
        webView.autoresizingMask = [.width, .height]

        container.addSubview(webView)
        container.addSubview(dspBarHost)
        window.contentView = container
        self.rootContainerView = container
        self.ytmDSPBarView = dspBarHost

        if settings.savedMainWindowFrame == nil {
            window.center()
        }

        super.init(window: window)
        window.delegate = self

        setupToolbar(for: window)
        applyAlwaysOnTop(settings.alwaysOnTop)
        bindState()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupToolbar(for window: NSWindow) {
        let toolbar = NSToolbar(identifier: "AuralisMainToolbarV5")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.showsBaselineSeparator = false
        window.toolbar = toolbar
    }

    private func bindState() {
        playbackState.$canGoBack
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] canGoBack in
                guard let self = self else { return }
                self.backButton?.isEnabled = (self.settings.activeMusicSource == .youtubeMusic) && canGoBack
            }
            .store(in: &cancellables)

        playbackState.$canGoForward
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] canGoForward in
                guard let self = self else { return }
                self.forwardButton?.isEnabled = (self.settings.activeMusicSource == .youtubeMusic) && canGoForward
            }
            .store(in: &cancellables)

        settings.$alwaysOnTop
            .receive(on: DispatchQueue.main)
            .sink { [weak self] pinned in
                self?.applyAlwaysOnTop(pinned)
                self?.updatePinAppearance(pinned)
            }
            .store(in: &cancellables)

        settings.$isMiniPlayerActive
            .receive(on: DispatchQueue.main)
            .sink { [weak self] active in self?.updateMiniAppearance(active) }
            .store(in: &cancellables)

        settings.$isLyricsActive
            .receive(on: DispatchQueue.main)
            .sink { [weak self] active in self?.updateLyricsAppearance(active) }
            .store(in: &cancellables)

        settings.$isCinemaActive
            .receive(on: DispatchQueue.main)
            .sink { [weak self] active in self?.updateCinemaAppearance(active) }
            .store(in: &cancellables)

        settings.$audioOnlyMode
            .receive(on: DispatchQueue.main)
            .sink { [weak self] active in self?.updateAudioOnlyAppearance(active) }
            .store(in: &cancellables)

        settings.$appTheme
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshAllToolbarAppearances()
            }
            .store(in: &cancellables)

        settings.$accentColor
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshAllToolbarAppearances()
            }
            .store(in: &cancellables)

        peqStore.$isEnabled
            .receive(on: DispatchQueue.main)
            .sink { [weak self] enabled in self?.updatePEQAppearance(enabled) }
            .store(in: &cancellables)

        settings.$isEffectiveDarkMode
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isDark in self?.applyWindowTheme(isDark: isDark) }
            .store(in: &cancellables)

        settings.$activeMusicSource
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] source in
                guard let self else { return }
                if self.sourceSelection.selected != source {
                    self.sourceSelection.selected = source
                }
                self.applyActiveMusicSourceUI(source)
            }
            .store(in: &cancellables)

        settings.$hiddenMusicSources
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                let visible = self.settings.orderedVisibleSources
                self.sourceSelection.visibleSources = visible
                self.sourceSwitcherWidthConstraint?.constant = ToolbarSourceSwitcherView.preferredWidth(for: visible)
            }
            .store(in: &cancellables)

        Publishers.CombineLatest(playbackState.$title, playbackState.$isPlaying)
            .removeDuplicates { $0.0 == $1.0 && $0.1 == $1.1 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] title, isPlaying in
                guard let self = self, let window = self.window else { return }
                window.title = isPlaying ? "\(title) — Auralis" : "Auralis"
            }
            .store(in: &cancellables)
    }

    func attachLocalPlayer(_ player: LocalLosslessPlayerService) {
        self.localPlayer = player
        if settings.activeMusicSource == .localFiles {
            applyActiveMusicSourceUI(.localFiles)
        }
    }

    private func applyActiveMusicSourceUI(_ source: MusicSource) {
        let isYTM = (source == .youtubeMusic)
        let isLocal = (source == .localFiles)
        backButton?.isEnabled = isYTM && playbackState.canGoBack
        forwardButton?.isEnabled = isYTM && playbackState.canGoForward
        reloadButton?.isEnabled = isYTM
        homeButton?.isEnabled = isYTM
        audioOnlyButton?.isEnabled = isYTM

        if isYTM {
            externalDeckView?.isHidden = true
            localDeckView?.isHidden = true
            dspService.isExternalDeckSpectrumVisible = false
            let bounds = rootContainerView.bounds
            let barHeight = ytmDSPBarHeight
            let expectedBarFrame = NSRect(x: 0, y: 0, width: bounds.width, height: barHeight)
            if ytmDSPBarView.frame != expectedBarFrame { ytmDSPBarView.frame = expectedBarFrame }
            ytmDSPBarView.isHidden = false

            let webFrame = NSRect(x: 0, y: barHeight, width: bounds.width, height: max(0, bounds.height - barHeight))
            if webViewController.view.frame != webFrame { webViewController.view.frame = webFrame }
            webViewController.view.isHidden = false
            webViewController.ensureInteractive()

            webFocusTask?.cancel()
            webFocusTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 70_000_000)
                guard !Task.isCancelled, let self = self, self.settings.activeMusicSource == .youtubeMusic else { return }
                self.window?.makeFirstResponder(self.webViewController.webView)
            }
        } else if isLocal {
            webFocusTask?.cancel()
            webFocusTask = nil
            webViewController.view.isHidden = true
            ytmDSPBarView.isHidden = true
            externalDeckView?.isHidden = true
            dspService.isExternalDeckSpectrumVisible = true
            ensureLocalDeckMounted()
            if let deck = localDeckView {
                if deck.frame != rootContainerView.bounds { deck.frame = rootContainerView.bounds }
                deck.isHidden = false
            }
        } else {
            webFocusTask?.cancel()
            webFocusTask = nil
            webViewController.view.isHidden = true
            ytmDSPBarView.isHidden = true
            localDeckView?.isHidden = true
            ensureExternalDeckMounted()
            if let deck = externalDeckView {
                if deck.frame != rootContainerView.bounds {
                    deck.frame = rootContainerView.bounds
                }
                deck.isHidden = false
            }
            dspService.isExternalDeckSpectrumVisible = true
        }
    }

    private func ensureLocalDeckMounted() {
        guard localDeckView == nil, let player = localPlayer else { return }
        let deck = LocalLibraryDeckView(
            player: player,
            playbackState: playbackState,
            settings: settings,
            peqStore: peqStore,
            dspService: dspService,
            onTogglePEQ: onTogglePEQ,
            onToggleLyrics: onToggleLyrics,
            onToggleCinema: onToggleCinema,
            onToggleStats: onToggleStats
        )
        let hosting = HitSafeHostingView(rootView: deck)
        hosting.frame = rootContainerView.bounds
        hosting.autoresizingMask = [.width, .height]
        rootContainerView.addSubview(hosting)
        self.localDeckView = hosting
    }

    private func ensureExternalDeckMounted() {
        guard externalDeckView == nil else { return }
        let deck = ExternalSourceDeckView(
            playbackState: playbackState,
            settings: settings,
            peqStore: peqStore,
            dspService: dspService,
            externalBridge: externalBridge,
            onPlayPause: { [weak self] in self?.router.playPause() },
            onNext: { [weak self] in self?.router.nextTrack() },
            onPrevious: { [weak self] in self?.router.previousTrack() },
            onSeek: { [weak self] in self?.router.seek(to: $0) },
            onSetVolume: { [weak self] in self?.router.setVolume($0) },
            onToggleMute: { [weak self] in self?.router.toggleMute() },
            onTogglePEQ: onTogglePEQ,
            onToggleLyrics: onToggleLyrics,
            onToggleCinema: onToggleCinema,
            onToggleStats: onToggleStats,
            onShareCard: onShareCard,
            onOpenTidalPermissions: onOpenTidalPermissions
        )
        let hosting = HitSafeHostingView(rootView: deck)
        hosting.frame = rootContainerView.bounds
        hosting.autoresizingMask = [.width, .height]
        rootContainerView.addSubview(hosting)
        self.externalDeckView = hosting
    }

    private func applyAlwaysOnTop(_ pinned: Bool) {
        window?.level = pinned ? .floating : .normal
    }

    private func applyWindowTheme(isDark: Bool) {
        window?.backgroundColor = YTMTheme.nsWindowBackground(isDark: isDark)
        refreshAllToolbarAppearances()
    }

    private func refreshAllToolbarAppearances() {
        updatePinAppearance(settings.alwaysOnTop)
        updateMiniAppearance(settings.isMiniPlayerActive)
        updateLyricsAppearance(settings.isLyricsActive)
        updateCinemaAppearance(settings.isCinemaActive)
        updateStatsAppearance()
        updateAudioOnlyAppearance(settings.audioOnlyMode)
        updatePEQAppearance(peqStore.isEnabled)
        updatePreferencesAppearance()
    }

    private func symbolImage(_ name: String, active: Bool, description: String, twoToneForeground: NSColor? = nil) -> NSImage? {
        let inactiveColor: NSColor = settings.isEffectiveDarkMode
            ? NSColor.white.withAlphaComponent(0.78)
            : NSColor.black.withAlphaComponent(0.72)
        let color: NSColor = active ? YTMTheme.nsRed : inactiveColor
        let sizeConfig = NSImage.SymbolConfiguration(pointSize: 13.5, weight: active ? .semibold : .regular)
        let palette: [NSColor] = (active && twoToneForeground != nil) ? [twoToneForeground!, color] : [color]
        let colorConfig = NSImage.SymbolConfiguration(paletteColors: palette)
        let img = NSImage(systemSymbolName: name, accessibilityDescription: description)?
            .withSymbolConfiguration(sizeConfig.applying(colorConfig))
        img?.isTemplate = false
        return img
    }

    private func updatePinAppearance(_ pinned: Bool) {
        guard let btn = pinButton else { return }
        btn.image = symbolImage(pinned ? "pin.fill" : "pin", active: pinned, description: "Always on Top")
        btn.toolTip = pinned ? "Always on Top: ON (⇧⌘T)" : "Always on Top: OFF (⇧⌘T)"
    }

    private func updateMiniAppearance(_ active: Bool) {
        guard let btn = miniButton else { return }
        btn.image = symbolImage(active ? "pip.exit" : "pip.enter", active: active, description: "Mini Player")
    }

    private func updateLyricsAppearance(_ active: Bool) {
        guard let btn = lyricsButton else { return }
        btn.image = symbolImage(active ? "quote.bubble.fill" : "quote.bubble", active: active, description: "Synced Lyrics", twoToneForeground: .white)
    }

    private func updateCinemaAppearance(_ active: Bool) {
        guard let btn = cinemaButton else { return }
        btn.image = symbolImage("sparkles.tv", active: active, description: "Cinema Mode")
        btn.toolTip = active ? "Cinema Mode: ON (⇧⌘N)" : "Now Playing Cinema Mode (⇧⌘N)"
    }

    private func updateStatsAppearance() {
        guard let btn = statsButton else { return }
        btn.image = symbolImage("chart.bar.fill", active: false, description: "Listening Stats")
        btn.toolTip = "Listening Stats (⇧⌘S)"
    }

    private func updateAudioOnlyAppearance(_ active: Bool) {
        guard let btn = audioOnlyButton else { return }
        btn.image = symbolImage("headphones", active: active, description: "Audio-Only Mode")
        btn.toolTip = active ? "Audio-Only Mode: ON (⇧⌘A)" : "Audio-Only Mode: OFF (⇧⌘A)"
    }

    private func updatePEQAppearance(_ enabled: Bool) {
        guard let btn = peqButton else { return }
        btn.image = symbolImage("slider.horizontal.3", active: enabled, description: "Audio & PEQ Studio")
        btn.toolTip = enabled ? "Audio & PEQ Studio: ON (⇧⌘E)" : "Audio & PEQ Studio (⇧⌘E)"
    }

    private func updatePreferencesAppearance() {
        guard let btn = preferencesButton else { return }
        btn.image = symbolImage("gearshape", active: false, description: "Settings")
        btn.toolTip = "Settings (⌘,)"
        helpButton?.image = symbolImage("questionmark.circle", active: false, description: "Guide & Features")
    }

    // MARK: - Window Visibility

    func showAndFocus(forceFront: Bool = false) {
        window?.bringToFrontAndFocus(forceFront: forceFront)
    }

    func hideWindow() {
        saveWindowFrameNow()
        window?.orderOut(nil)
    }

    func toggleVisibility() {
        guard let window = window else { return }
        if window.isVisible && !window.isMiniaturized {
            hideWindow()
        } else {
            showAndFocus()
        }
    }

    var isWindowVisible: Bool {
        guard let window = window else { return false }
        return window.isVisible && !window.isMiniaturized
    }

    private func saveWindowFrameNow() {
        frameSaveTask?.cancel()
        frameSaveTask = nil
        if let frame = window?.frame {
            settings.savedMainWindowFrame = frame
        }
    }

    private func scheduleSaveWindowFrame() {
        frameSaveTask?.cancel()
        frameSaveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            self?.saveWindowFrameNow()
        }
    }

    // MARK: - NSWindowDelegate

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        hideWindow()
        return false
    }

    func windowDidMove(_ notification: Notification) { scheduleSaveWindowFrame() }
    func windowDidResize(_ notification: Notification) { scheduleSaveWindowFrame() }

    // MARK: - NSToolbarDelegate

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [
            ToolbarID.back,
            ToolbarID.forward,
            ToolbarID.reload,
            ToolbarID.home,
            .flexibleSpace,
            ToolbarID.sourceSwitcher,
            ToolbarID.transportControls,
            .flexibleSpace,
            ToolbarID.audioOnly,
            ToolbarID.peq,
            ToolbarID.lyrics,
            ToolbarID.cinema,
            ToolbarID.stats,
            ToolbarID.miniPlayer,
            ToolbarID.alwaysOnTop,
            ToolbarID.preferences,
            ToolbarID.help
        ]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)

        switch itemIdentifier {
        case ToolbarID.back:
            let btn = makeToolbarButton(symbol: "chevron.left", tooltip: "Back (⌘[)", action: #selector(handleBack))
            btn.isEnabled = playbackState.canGoBack
            backButton = btn
            item.view = btn
            item.label = "Back"
        case ToolbarID.forward:
            let btn = makeToolbarButton(symbol: "chevron.right", tooltip: "Forward (⌘])", action: #selector(handleForward))
            btn.isEnabled = playbackState.canGoForward
            forwardButton = btn
            item.view = btn
            item.label = "Forward"
        case ToolbarID.reload:
            let btn = makeToolbarButton(symbol: "arrow.clockwise", tooltip: "Reload (⌘R)", action: #selector(handleReload))
            reloadButton = btn
            item.view = btn
            item.label = "Reload"
        case ToolbarID.home:
            let btn = makeToolbarButton(symbol: "house", tooltip: "YouTube Music Home", action: #selector(handleHome))
            homeButton = btn
            item.view = btn
            item.label = "Home"
        case ToolbarID.sourceSwitcher:
            let hosting = NonDraggableHostingView(
                rootView: ToolbarSourceSwitcherView(
                    selection: sourceSelection,
                    onSelect: { [weak settings] target in
                        if settings?.activeMusicSource != target {
                            settings?.activeMusicSource = target
                        }
                    }
                )
            )
            hosting.translatesAutoresizingMaskIntoConstraints = false
            hosting.wantsLayer = true
            hosting.layer?.backgroundColor = NSColor.clear.cgColor
            let width = ToolbarSourceSwitcherView.preferredWidth(for: sourceSelection.visibleSources)
            let widthConstraint = hosting.widthAnchor.constraint(equalToConstant: width)
            self.sourceSwitcherWidthConstraint = widthConstraint
            NSLayoutConstraint.activate([
                widthConstraint,
                hosting.heightAnchor.constraint(equalToConstant: 30)
            ])
            item.view = hosting
            item.label = "Music Source"
            item.toolTip = "Switch Music Source (⌥⌘1 / ⌥⌘2 / ⌥⌘3 / ⌥⌘4 / ⌥⌘5)"
        case ToolbarID.transportControls:
            let hosting = NonDraggableHostingView(
                rootView: ToolbarTransportControlsView(
                    router: router,
                    settings: settings,
                    totalWidth: ToolbarTransportControlsView.defaultWidth
                )
            )
            hosting.translatesAutoresizingMaskIntoConstraints = false
            hosting.wantsLayer = true
            hosting.layer?.backgroundColor = NSColor.clear.cgColor
            NSLayoutConstraint.activate([
                hosting.widthAnchor.constraint(equalToConstant: ToolbarTransportControlsView.defaultWidth),
                hosting.heightAnchor.constraint(equalToConstant: 30)
            ])
            item.view = hosting
            item.label = "Playback Controls"
            item.toolTip = "Now playing app & transport controls"
        case ToolbarID.audioOnly:
            let btn = makeToolbarButton(symbol: "headphones", tooltip: "Audio-Only Mode (⇧⌘A)", action: #selector(handleAudioOnly))
            audioOnlyButton = btn
            updateAudioOnlyAppearance(settings.audioOnlyMode)
            item.view = btn
            item.label = "Audio-Only"
        case ToolbarID.peq:
            let btn = makeToolbarButton(symbol: "slider.horizontal.3", tooltip: "Audio & PEQ Studio (⇧⌘E)", action: #selector(handlePEQ))
            peqButton = btn
            updatePEQAppearance(peqStore.isEnabled)
            item.view = btn
            item.label = "PEQ"
        case ToolbarID.lyrics:
            let btn = makeToolbarButton(symbol: "quote.bubble", tooltip: "Synced Lyrics (⇧⌘K)", action: #selector(handleLyrics))
            lyricsButton = btn
            updateLyricsAppearance(settings.isLyricsActive)
            item.view = btn
            item.label = "Lyrics"
        case ToolbarID.cinema:
            let btn = makeToolbarButton(symbol: "sparkles.tv", tooltip: "Now Playing Cinema Mode (⇧⌘N)", action: #selector(handleCinema))
            cinemaButton = btn
            updateCinemaAppearance(settings.isCinemaActive)
            item.view = btn
            item.label = "Cinema Mode"
        case ToolbarID.stats:
            let btn = makeToolbarButton(symbol: "chart.bar.fill", tooltip: "Listening Stats (⇧⌘S)", action: #selector(handleStats))
            statsButton = btn
            updateStatsAppearance()
            item.view = btn
            item.label = "Listening Stats"
        case ToolbarID.miniPlayer:
            let btn = makeToolbarButton(symbol: "pip.enter", tooltip: "Mini Player (⇧⌘M)", action: #selector(handleMiniPlayer))
            miniButton = btn
            updateMiniAppearance(settings.isMiniPlayerActive)
            item.view = btn
            item.label = "Mini Player"
        case ToolbarID.alwaysOnTop:
            let btn = makeToolbarButton(symbol: "pin", tooltip: "Always on Top (⇧⌘T)", action: #selector(handleAlwaysOnTop))
            pinButton = btn
            updatePinAppearance(settings.alwaysOnTop)
            item.view = btn
            item.label = "Always on Top"
        case ToolbarID.preferences:
            let btn = makeToolbarButton(symbol: "gearshape", tooltip: "Settings (⌘,)", action: #selector(handlePreferences))
            preferencesButton = btn
            updatePreferencesAppearance()
            item.view = btn
            item.label = "Settings"
        case ToolbarID.help:
            let btn = makeToolbarButton(symbol: "questionmark.circle", tooltip: "Guide & Features (⇧⌘/)", action: #selector(handleHelp))
            helpButton = btn
            btn.image = symbolImage("questionmark.circle", active: false, description: "Guide & Features")
            item.view = btn
            item.label = "Help"
        default:
            return nil
        }

        return item
    }

    private func makeToolbarButton(symbol: String, tooltip: String, action: Selector) -> NSButton {
        let button = NSButton(frame: NSRect(x: 0, y: 0, width: 32, height: 24))
        button.bezelStyle = .texturedRounded
        button.isBordered = true
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)
        button.imagePosition = .imageOnly
        button.toolTip = tooltip
        button.target = self
        button.action = action
        return button
    }

    @objc private func handleBack() { webViewController.goBack() }
    @objc private func handleForward() { webViewController.goForward() }
    @objc private func handleReload() { webViewController.reload() }
    @objc private func handleHome() { webViewController.loadHome() }
    @objc private func handleAudioOnly() { settings.audioOnlyMode.toggle() }
    @objc private func handlePEQ() { onTogglePEQ() }
    @objc private func handleLyrics() { onToggleLyrics() }
    @objc private func handleCinema() { onToggleCinema() }
    @objc private func handleStats() { onToggleStats() }
    @objc private func handleMiniPlayer() { onToggleMiniPlayer() }
    @objc private func handleAlwaysOnTop() { settings.alwaysOnTop.toggle() }
    @objc private func handlePreferences() { onOpenPreferences() }
    @objc private func handleHelp() { onOpenHelp() }
}

/// Toolbar hosting view that blocks macOS titlebar drag/double-click interception so rapid tab clicks fire at 0ms.
private final class NonDraggableHostingView<Content: View>: NSHostingView<Content> {
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Permanently mounted SwiftUI deck host that guarantees zero click-blocking on WKWebView when hidden.
private final class HitSafeHostingView<Content: View>: NSHostingView<Content> {
    override func hitTest(_ point: NSPoint) -> NSView? {
        isHidden ? nil : super.hitTest(point)
    }
}

/// Isolated single-property model so `ToolbarSourceSwitcherView` never re-renders
/// when unrelated `AppSettings` properties (sliders, DSP toggles, prefs) change.
@MainActor
private final class ToolbarSourceSelection: ObservableObject {
    @Published var selected: MusicSource
    @Published var visibleSources: [MusicSource]

    init(selected: MusicSource, visibleSources: [MusicSource]) {
        self.selected = selected
        self.visibleSources = visibleSources
    }
}

/// Instant mouse-down toolbar source switcher with 0.4s settle debounce:
/// each tab uses its own app brand color, and width adapts dynamically to the user's visible tabs.
private struct ToolbarSourceSwitcherView: View {
    static func preferredWidth(for sources: [MusicSource]) -> CGFloat {
        let font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        let textSum = sources.reduce(CGFloat(0)) { sum, src in
            let w = (src.shortName as NSString).size(withAttributes: [.font: font]).width
            return sum + ceil(w) + 24 // 12pt horizontal padding on each side
        }
        let spacing = CGFloat(max(0, sources.count - 1)) * 4
        return textSum + spacing + 6 // 3pt outer capsule padding on each side
    }

    @ObservedObject var selection: ToolbarSourceSelection
    let onSelect: (MusicSource) -> Void
    @State private var visualSelection: MusicSource
    @State private var lastTapTime: Date = .distantPast
    @State private var commitTask: Task<Void, Never>?

    init(selection: ToolbarSourceSelection, onSelect: @escaping (MusicSource) -> Void) {
        self.selection = selection
        self.onSelect = onSelect
        self._visualSelection = State(initialValue: selection.selected)
    }

    var body: some View {
        let sources = selection.visibleSources
        HStack(spacing: 4) {
            ForEach(sources) { src in
                let isSelected = visualSelection == src
                Text(src.shortName)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(isSelected ? src.accentForegroundColor : .primary.opacity(0.82))
                    .padding(.horizontal, 12)
                    .frame(height: 24)
                    .background(isSelected ? src.accentColor : Color.clear)
                    .clipShape(Capsule())
                    .contentShape(Capsule())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { _ in
                                guard visualSelection != src else { return }
                                let now = Date()
                                let isRapid = now.timeIntervalSince(lastTapTime) < 0.35
                                lastTapTime = now
                                if isRapid {
                                    var tx = Transaction(animation: nil)
                                    tx.disablesAnimations = true
                                    withTransaction(tx) {
                                        visualSelection = src
                                    }
                                } else {
                                    withAnimation(.spring(response: 0.22, dampingFraction: 0.85)) {
                                        visualSelection = src
                                    }
                                }
                                schedulePageCommit(target: src)
                            }
                    )
            }
        }
        .padding(3)
        .background(Color.primary.opacity(0.07))
        .clipShape(Capsule())
        .frame(width: Self.preferredWidth(for: sources), height: 30)
        .onChange(of: selection.selected) { _, newSource in
            // Keep pill synced when switched via shortcuts (⌥⌘1..5), Menu Bar, ⌘K, or Auto-Follow
            commitTask?.cancel()
            commitTask = nil
            if visualSelection != newSource {
                withAnimation(.spring(response: 0.22, dampingFraction: 0.85)) {
                    visualSelection = newSource
                }
            }
        }
    }

    private func schedulePageCommit(target: MusicSource) {
        commitTask?.cancel()
        commitTask = Task {
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            onSelect(target)
        }
    }
}

/// Compact Toolbar Now-Playing + Transport Pill (`● App · Track` + `⏮ ⏸ ⏭ | 🔊`)
/// separated cleanly from the tab switcher, always controlling whichever app is actively playing.
private struct ToolbarTransportControlsView: View {
    static let defaultWidth: CGFloat = 340
    private static let leadingGap: CGFloat = 10

    @ObservedObject var router: PlaybackRouter
    let settings: AppSettings
    let totalWidth: CGFloat

    private var targetName: String { router.liveControllingSource.displayName }
    private var targetShort: String { router.liveControllingSource.shortName }

    var body: some View {
        HStack(spacing: 0) {
            // Crisp visual breathing space between Source Switcher and Transport Block
            Color.clear.frame(width: Self.leadingGap, height: 1)

            HStack(spacing: 4) {
                // Now-playing app + track info badge — click to jump straight to that app's tab
                Button {
                    if settings.activeMusicSource != router.liveControllingSource {
                        settings.activeMusicSource = router.liveControllingSource
                    }
                } label: {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(router.liveControllingSource.accentColor)
                            .opacity(router.liveIsPlaying ? 1.0 : 0.45)
                            .frame(width: 6.5, height: 6.5)

                        Text(targetShort)
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(.primary.opacity(0.85))
                            .fixedSize()

                        if !router.liveTrackTitle.isEmpty {
                            Text("·")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.secondary.opacity(0.65))
                            Text(router.liveTrackTitle)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        } else {
                            Text(router.liveIsPlaying ? "Playing" : "Paused")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary.opacity(0.75))
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 22)
                    .padding(.leading, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(
                    router.liveTrackTitle.isEmpty
                        ? "\(targetName) — click to switch to tab"
                        : "\(targetName): \(router.liveTrackTitle) — click to switch to tab"
                )

                Divider()
                    .frame(height: 12)
                    .opacity(0.45)

                Button {
                    router.livePreviousTrack()
                } label: {
                    Image(systemName: "backward.fill")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.primary.opacity(0.85))
                        .frame(width: 22, height: 22)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Previous Track (\(targetName))")

                Button {
                    router.livePlayPause()
                } label: {
                    ZStack {
                        Circle()
                            .fill(router.liveIsPlaying ? router.liveControllingSource.accentColor : Color.primary.opacity(0.10))
                            .frame(width: 22, height: 22)
                        Image(systemName: router.liveIsPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(router.liveIsPlaying ? router.liveControllingSource.accentForegroundColor : .primary)
                            .offset(x: router.liveIsPlaying ? 0 : 0.7)
                    }
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("\(router.liveIsPlaying ? "Pause" : "Play") \(targetName)")

                Button {
                    router.liveNextTrack()
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.primary.opacity(0.85))
                        .frame(width: 22, height: 22)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Next Track (\(targetName))")

                Divider()
                    .frame(height: 12)
                    .opacity(0.45)

                Button {
                    router.liveToggleMute()
                } label: {
                    Image(systemName: router.liveIsMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(router.liveIsMuted ? YTMTheme.red : .primary.opacity(0.8))
                        .frame(width: 24, height: 22)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("\(router.liveIsMuted ? "Unmute" : "Mute") \(targetName)")
            }
            .padding(.horizontal, 7)
            .frame(width: totalWidth - Self.leadingGap, height: 30)
            .background(Color.primary.opacity(0.07))
            .clipShape(Capsule())
        }
        .frame(width: totalWidth, height: 30)
    }
}
