import AppKit
import SwiftUI
import Combine

@MainActor
final class MenuBarController: NSObject, NSPopoverDelegate {
    private let statusItem: NSStatusItem
    private let popover: NSPopover
    private let playbackState: PlaybackState
    private let settings: AppSettings
    private let peqStore: PEQStore
    private let dspService: NativeAudioDSPService
    private let abLoop: ABLoopService
    private let sleepTimer: SleepTimerService
    private let focusTimer: FocusTimerService
    private let launchAtLogin: LaunchAtLoginService
    private let moodModeService: MoodModeService
    private let audioDuckService: AudioDuckService
    private weak var router: PlaybackRouter?

    private let isMainWindowVisible: () -> Bool
    private let onToggleMainWindow: () -> Void
    private let onToggleMiniPlayer: () -> Void
    private let onTogglePEQ: () -> Void
    private let onToggleLyrics: () -> Void
    private let onToggleCinema: () -> Void
    private let onToggleStats: () -> Void
    private let onToggleAmbient: () -> Void
    private let onOpenLibraryManager: () -> Void
    private let onShareCard: () -> Void
    private let onOpenPreferences: () -> Void
    private let onQuit: () -> Void

    private var cancellables = Set<AnyCancellable>()
    private var eventMonitor: Any?
    private var iconCache: [String: NSImage] = [:]
    private var lastSymbolName: String = ""
    private var lastButtonTitle: String = ""
    private var lastToolTip: String = ""
    private var isPopoverContentBuilt: Bool = false
    private var audioBarTimer: Timer?
    private var audioBarPhase: Int = 0
    private var audioBarFrames: [NSImage] = []

    init(
        playbackState: PlaybackState,
        settings: AppSettings,
        peqStore: PEQStore,
        dspService: NativeAudioDSPService,
        abLoop: ABLoopService,
        sleepTimer: SleepTimerService,
        focusTimer: FocusTimerService,
        launchAtLogin: LaunchAtLoginService,
        moodModeService: MoodModeService,
        audioDuckService: AudioDuckService,
        router: PlaybackRouter,
        isMainWindowVisible: @escaping () -> Bool,
        onToggleMainWindow: @escaping () -> Void,
        onToggleMiniPlayer: @escaping () -> Void,
        onTogglePEQ: @escaping () -> Void,
        onToggleLyrics: @escaping () -> Void,
        onToggleCinema: @escaping () -> Void,
        onToggleStats: @escaping () -> Void,
        onToggleAmbient: @escaping () -> Void,
        onOpenLibraryManager: @escaping () -> Void,
        onShareCard: @escaping () -> Void,
        onOpenPreferences: @escaping () -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.playbackState = playbackState
        self.settings = settings
        self.peqStore = peqStore
        self.dspService = dspService
        self.abLoop = abLoop
        self.sleepTimer = sleepTimer
        self.focusTimer = focusTimer
        self.launchAtLogin = launchAtLogin
        self.moodModeService = moodModeService
        self.audioDuckService = audioDuckService
        self.router = router
        self.isMainWindowVisible = isMainWindowVisible
        self.onToggleMainWindow = onToggleMainWindow
        self.onToggleMiniPlayer = onToggleMiniPlayer
        self.onTogglePEQ = onTogglePEQ
        self.onToggleLyrics = onToggleLyrics
        self.onToggleCinema = onToggleCinema
        self.onToggleStats = onToggleStats
        self.onToggleAmbient = onToggleAmbient
        self.onOpenLibraryManager = onOpenLibraryManager
        self.onShareCard = onShareCard
        self.onOpenPreferences = onOpenPreferences
        self.onQuit = onQuit

        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.popover = NSPopover()
        super.init()

        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        setupStatusButton()
        bindStatusAppearance()
    }

    private func ensurePopoverContent() {
        guard !isPopoverContentBuilt else { return }
        isPopoverContentBuilt = true

        let rootView = MenuBarPopoverView(
            playbackState: playbackState,
            settings: settings,
            peqStore: peqStore,
            dspService: dspService,
            abLoop: abLoop,
            sleepTimer: sleepTimer,
            focusTimer: focusTimer,
            launchAtLogin: launchAtLogin,
            moodModeService: moodModeService,
            audioDuckService: audioDuckService,
            isMainWindowVisible: isMainWindowVisible,
            onPlayPause: { [weak self] in self?.router?.playPause() },
            onNext: { [weak self] in self?.router?.nextTrack() },
            onPrevious: { [weak self] in self?.router?.previousTrack() },
            onSeek: { [weak self] in self?.router?.seek(to: $0) },
            onSetVolume: { [weak self] in self?.router?.setVolume($0) },
            onToggleMute: { [weak self] in self?.router?.toggleMute() },
            onToggleLike: { [weak self] in self?.router?.toggleLike() },
            onToggleMainWindow: { [weak self] in
                self?.closePopover()
                self?.onToggleMainWindow()
            },
            onToggleMiniPlayer: { [weak self] in
                self?.closePopover()
                self?.onToggleMiniPlayer()
            },
            onTogglePEQ: { [weak self] in
                self?.closePopover()
                self?.onTogglePEQ()
            },
            onToggleLyrics: { [weak self] in
                self?.closePopover()
                self?.onToggleLyrics()
            },
            onToggleCinema: { [weak self] in
                self?.closePopover()
                self?.onToggleCinema()
            },
            onToggleStats: { [weak self] in
                self?.closePopover()
                self?.onToggleStats()
            },
            onToggleAmbient: { [weak self] in
                self?.closePopover()
                self?.onToggleAmbient()
            },
            onOpenLibraryManager: { [weak self] in
                self?.closePopover()
                self?.onOpenLibraryManager()
            },
            onShareCard: { [weak self] in
                self?.closePopover()
                self?.onShareCard()
            },
            onOpenPreferences: { [weak self] in
                self?.closePopover()
                self?.onOpenPreferences()
            },
            onReload: { [weak self] in self?.router?.webViewController.reload() },
            onQuit: { [weak self] in
                self?.closePopover()
                self?.onQuit()
            }
        )

        let controller = NSHostingController(rootView: rootView)
        popover.contentViewController = controller
    }

    private func setupStatusButton() {
        guard let button = statusItem.button else { return }
        button.imagePosition = .imageLeading
        button.target = self
        button.action = #selector(handleStatusClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        updateStatusItemUI()
    }

    private func bindStatusAppearance() {
        Publishers.CombineLatest4(
            playbackState.$isPlaying,
            playbackState.$hasTrack,
            playbackState.$title,
            settings.$showTrackInMenuBar
        )
        .combineLatest(Publishers.CombineLatest3(sleepTimer.$mode, focusTimer.$phase, settings.$menuBarShowAudioBars))
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _ in
            self?.updateStatusItemUI()
        }
        .store(in: &cancellables)
    }

    private func updateStatusItemUI() {
        guard let button = statusItem.button else { return }

        let shouldAnimateBars = settings.menuBarShowAudioBars && playbackState.isPlaying && !focusTimer.isActive && !sleepTimer.isActive
        if shouldAnimateBars {
            ensureAudioBarTimer()
            lastSymbolName = "__bars__"
            let frames = getAudioBarFrames()
            button.image = frames[audioBarPhase % frames.count]
        } else {
            stopAudioBarTimer()
            let symbolName: String
            if focusTimer.isActive {
                symbolName = "timer"
            } else if sleepTimer.isActive {
                symbolName = "moon.zzz.fill"
            } else if playbackState.isPlaying {
                symbolName = "play.circle.fill"
            } else {
                symbolName = "music.note"
            }

            if symbolName != lastSymbolName {
                lastSymbolName = symbolName
                button.image = cachedSymbolImage(named: symbolName)
            }
        }

        let newTitle: String
        if settings.showTrackInMenuBar && playbackState.hasTrack {
            newTitle = " \(truncate(playbackState.title, maxLength: 24))"
        } else {
            newTitle = ""
        }
        if newTitle != lastButtonTitle {
            lastButtonTitle = newTitle
            button.title = newTitle
        }

        var tip = playbackState.hasTrack
            ? "\(playbackState.title) — \(playbackState.artist)"
            : "Auralis"
        if let timerLabel = sleepTimer.statusLabel {
            tip += " (Sleep: \(timerLabel))"
        }
        if tip != lastToolTip {
            lastToolTip = tip
            button.toolTip = tip
        }
    }

    private func getAudioBarFrames() -> [NSImage] {
        if !audioBarFrames.isEmpty { return audioBarFrames }
        // 6 lightweight pre-rendered template NSImages (3 vertical bars) — 0 allocation per tick!
        let heights: [[CGFloat]] = [
            [4, 10, 6],
            [8, 6, 11],
            [11, 8, 5],
            [6, 12, 9],
            [9, 5, 7],
            [5, 9, 12]
        ]
        audioBarFrames = heights.map { h in
            let size = NSSize(width: 14, height: 14)
            let img = NSImage(size: size, flipped: false) { _ in
                NSColor.labelColor.setFill()
                for i in 0..<3 {
                    let barH = h[i]
                    let x = CGFloat(i) * 4.5 + 1.0
                    let y = (size.height - barH) * 0.5
                    let path = NSBezierPath(roundedRect: NSRect(x: x, y: y, width: 2.6, height: barH), xRadius: 1.2, yRadius: 1.2)
                    path.fill()
                }
                return true
            }
            img.isTemplate = true
            return img
        }
        return audioBarFrames
    }

    private func ensureAudioBarTimer() {
        guard audioBarTimer == nil else { return }
        let t = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self,
                      self.settings.menuBarShowAudioBars,
                      self.playbackState.isPlaying,
                      !self.focusTimer.isActive,
                      !self.sleepTimer.isActive,
                      let button = self.statusItem.button else {
                    self?.stopAudioBarTimer()
                    return
                }
                let frames = self.getAudioBarFrames()
                self.audioBarPhase = (self.audioBarPhase + 1) % frames.count
                button.image = frames[self.audioBarPhase]
            }
        }
        t.tolerance = 0.06
        audioBarTimer = t
    }

    private func stopAudioBarTimer() {
        audioBarTimer?.invalidate()
        audioBarTimer = nil
    }

    private func cachedSymbolImage(named symbolName: String) -> NSImage? {
        if let cached = iconCache[symbolName] { return cached }
        let config = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .medium)
        let icon = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Auralis")?
            .withSymbolConfiguration(config)
        icon?.isTemplate = true
        if let icon { iconCache[symbolName] = icon }
        return icon
    }

    private func truncate(_ text: String, maxLength: Int) -> String {
        guard text.count > maxLength else { return text }
        let idx = text.index(text.startIndex, offsetBy: maxLength - 1)
        return String(text[..<idx]) + "…"
    }

    @objc private func handleStatusClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            togglePopover()
            return
        }

        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            closePopover()
            showContextMenu()
        } else {
            togglePopover()
        }
    }

    private func togglePopover() {
        if popover.isShown {
            closePopover()
        } else if let button = statusItem.button {
            ensurePopoverContent()
            launchAtLogin.refreshStatus()
            router?.forceSync()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
            installOutsideClickMonitor()
        }
    }

    func closePopover() {
        if popover.isShown {
            popover.performClose(nil)
        }
        removeOutsideClickMonitor()
    }

    func popoverDidClose(_ notification: Notification) {
        removeOutsideClickMonitor()
        popover.contentViewController = nil
        isPopoverContentBuilt = false
    }

    private func installOutsideClickMonitor() {
        removeOutsideClickMonitor()
        eventMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                self?.closePopover()
            }
        }
    }

    private func removeOutsideClickMonitor() {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
    }

    private func showContextMenu() {
        let menu = NSMenu()

        if playbackState.hasTrack {
            let trackItem = NSMenuItem(title: "\(playbackState.title) — \(playbackState.artist)", action: nil, keyEquivalent: "")
            trackItem.isEnabled = false
            menu.addItem(trackItem)
            menu.addItem(.separator())
        }

        let playPauseTitle = playbackState.isPlaying ? "Pause" : "Play"
        menu.addItem(makeItem(playPauseTitle, action: #selector(menuPlayPause)))
        menu.addItem(makeItem("Next Track", action: #selector(menuNext)))
        menu.addItem(makeItem("Previous Track", action: #selector(menuPrevious)))
        menu.addItem(.separator())

        // Sleep Timer Submenu
        let sleepTitle = sleepTimer.statusLabel.map { "Sleep Timer (\($0))" } ?? "Sleep Timer"
        let sleepItem = NSMenuItem(title: sleepTitle, action: nil, keyEquivalent: "")
        let sleepMenu = NSMenu()
        sleepMenu.addItem(makeItem("Off", action: #selector(menuSleepOff)))
        sleepMenu.addItem(.separator())
        sleepMenu.addItem(makeItem("15 Minutes", action: #selector(menuSleep15)))
        sleepMenu.addItem(makeItem("30 Minutes", action: #selector(menuSleep30)))
        sleepMenu.addItem(makeItem("45 Minutes", action: #selector(menuSleep45)))
        sleepMenu.addItem(makeItem("60 Minutes", action: #selector(menuSleep60)))
        sleepMenu.addItem(.separator())
        sleepMenu.addItem(makeItem("End of Current Track", action: #selector(menuSleepEndOfTrack)))
        sleepItem.submenu = sleepMenu
        menu.addItem(sleepItem)

        menu.addItem(.separator())

        let showHideTitle = isMainWindowVisible() ? "Hide Main Window" : "Show Main Window"
        menu.addItem(makeItem(showHideTitle, action: #selector(menuToggleMainWindow)))

        let miniItem = makeItem("Mini Player", action: #selector(menuToggleMiniPlayer))
        miniItem.state = settings.isMiniPlayerActive ? .on : .off
        menu.addItem(miniItem)

        let pinItem = makeItem("Always on Top", action: #selector(menuTogglePin))
        pinItem.state = settings.alwaysOnTop ? .on : .off
        menu.addItem(pinItem)

        let peqItem = makeItem("Audio & PEQ Studio…", action: #selector(menuTogglePEQ))
        peqItem.state = peqStore.isEnabled ? .on : .off
        menu.addItem(peqItem)

        let lyricsItem = makeItem("Synced Lyrics", action: #selector(menuToggleLyrics))
        lyricsItem.state = settings.isLyricsActive ? .on : .off
        menu.addItem(lyricsItem)

        menu.addItem(makeItem("Preferences…", action: #selector(menuOpenPreferences)))

        menu.addItem(.separator())
        menu.addItem(makeItem("Reload YouTube Music", action: #selector(menuReload)))
        menu.addItem(.separator())
        menu.addItem(makeItem("Quit Auralis", action: #selector(menuQuit)))

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    private func makeItem(_ title: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func menuPlayPause() { router?.playPause() }
    @objc private func menuNext() { router?.nextTrack() }
    @objc private func menuPrevious() { router?.previousTrack() }
    @objc private func menuSleepOff() { sleepTimer.cancel() }
    @objc private func menuSleep15() { sleepTimer.startCountdown(minutes: 15) }
    @objc private func menuSleep30() { sleepTimer.startCountdown(minutes: 30) }
    @objc private func menuSleep45() { sleepTimer.startCountdown(minutes: 45) }
    @objc private func menuSleep60() { sleepTimer.startCountdown(minutes: 60) }
    @objc private func menuSleepEndOfTrack() { sleepTimer.startEndOfTrack() }
    @objc private func menuToggleMainWindow() { onToggleMainWindow() }
    @objc private func menuToggleMiniPlayer() { onToggleMiniPlayer() }
    @objc private func menuTogglePin() { settings.alwaysOnTop.toggle() }
    @objc private func menuTogglePEQ() { onTogglePEQ() }
    @objc private func menuToggleLyrics() { onToggleLyrics() }
    @objc private func menuOpenPreferences() { onOpenPreferences() }
    @objc private func menuReload() { router?.webViewController.reload() }
    @objc private func menuQuit() { onQuit() }
}
