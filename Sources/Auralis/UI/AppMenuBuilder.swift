import AppKit

@MainActor
final class AppMenuBuilder {
    private weak var appDelegate: AppDelegate?

    init(appDelegate: AppDelegate) {
        self.appDelegate = appDelegate
    }

    func buildMainMenu() -> NSMenu {
        let mainMenu = NSMenu()

        // 1. Application Menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: "Auralis")
        appMenu.addItem(withTitle: "About Auralis", action: #selector(AppDelegate.showAbout), keyEquivalent: "")
        appMenu.addItem(makeDelegateItem("Check for Updates…", action: #selector(AppDelegate.menuCheckForUpdates), key: "", modifiers: []))
        appMenu.addItem(.separator())
        appMenu.addItem(makeDelegateItem("Preferences…", action: #selector(AppDelegate.menuOpenPreferences), key: ",", modifiers: [.command]))
        appMenu.addItem(makeDelegateItem("Permissions…", action: #selector(AppDelegate.menuOpenPermissions), key: "", modifiers: []))
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Auralis", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Auralis", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // 2. Edit Menu (essential for copy/paste/undo inside WKWebView search bar)
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // 3. Playback Menu
        let playbackMenuItem = NSMenuItem()
        let playbackMenu = NSMenu(title: "Playback")

        let playPause = makeDelegateItem("Play / Pause", action: #selector(AppDelegate.menuPlayPause), key: "p", modifiers: [.command, .option])
        playbackMenu.addItem(playPause)

        let next = makeDelegateItem("Next Track", action: #selector(AppDelegate.menuNextTrack), key: String(UnicodeScalar(NSRightArrowFunctionKey)!), modifiers: [.command])
        playbackMenu.addItem(next)

        let prev = makeDelegateItem("Previous Track", action: #selector(AppDelegate.menuPreviousTrack), key: String(UnicodeScalar(NSLeftArrowFunctionKey)!), modifiers: [.command])
        playbackMenu.addItem(prev)

        playbackMenu.addItem(.separator())

        let volUp = makeDelegateItem("Volume Up", action: #selector(AppDelegate.menuVolumeUp), key: String(UnicodeScalar(NSUpArrowFunctionKey)!), modifiers: [.command])
        playbackMenu.addItem(volUp)

        let volDown = makeDelegateItem("Volume Down", action: #selector(AppDelegate.menuVolumeDown), key: String(UnicodeScalar(NSDownArrowFunctionKey)!), modifiers: [.command])
        playbackMenu.addItem(volDown)

        let mute = makeDelegateItem("Toggle Mute", action: #selector(AppDelegate.menuToggleMute), key: "d", modifiers: [.command, .shift])
        playbackMenu.addItem(mute)

        playbackMenu.addItem(.separator())

        let like = makeDelegateItem("Like Song", action: #selector(AppDelegate.menuToggleLike), key: "l", modifiers: [.command, .shift])
        playbackMenu.addItem(like)

        let copyLink = makeDelegateItem("Copy Clean Song Link", action: #selector(AppDelegate.menuCopyCleanLink), key: "c", modifiers: [.command, .shift])
        playbackMenu.addItem(copyLink)

        let shareCard = makeDelegateItem("Share Track / Lyric Card…", action: #selector(AppDelegate.menuOpenShareCard), key: "", modifiers: [])
        playbackMenu.addItem(shareCard)

        playbackMenu.addItem(.separator())

        let sleepItem = NSMenuItem(title: "Sleep Timer", action: nil, keyEquivalent: "")
        let sleepMenu = NSMenu(title: "Sleep Timer")
        sleepMenu.addItem(makeDelegateItem("Off", action: #selector(AppDelegate.menuSleepOff), key: "", modifiers: []))
        sleepMenu.addItem(.separator())
        sleepMenu.addItem(makeDelegateItem("15 Minutes", action: #selector(AppDelegate.menuSleep15), key: "", modifiers: []))
        sleepMenu.addItem(makeDelegateItem("30 Minutes", action: #selector(AppDelegate.menuSleep30), key: "", modifiers: []))
        sleepMenu.addItem(makeDelegateItem("45 Minutes", action: #selector(AppDelegate.menuSleep45), key: "", modifiers: []))
        sleepMenu.addItem(makeDelegateItem("60 Minutes", action: #selector(AppDelegate.menuSleep60), key: "", modifiers: []))
        sleepMenu.addItem(.separator())
        sleepMenu.addItem(makeDelegateItem("End of Current Track", action: #selector(AppDelegate.menuSleepEndOfTrack), key: "", modifiers: []))
        sleepItem.submenu = sleepMenu
        playbackMenu.addItem(sleepItem)

        playbackMenu.addItem(.separator())
        playbackMenu.addItem(makeDelegateItem("Command Palette…", action: #selector(AppDelegate.menuToggleCommandPalette), key: "k", modifiers: [.command]))
        playbackMenu.addItem(makeDelegateItem("Audio & PEQ Studio…", action: #selector(AppDelegate.menuTogglePEQ), key: "e", modifiers: [.command, .shift]))
        playbackMenu.addItem(makeDelegateItem("Cycle PEQ Compare Slot (A → B → C)", action: #selector(AppDelegate.menuSwapPEQSlot), key: "b", modifiers: [.command]))
        playbackMenu.addItem(makeDelegateItem("Toggle Loudness Normalization", action: #selector(AppDelegate.menuToggleLoudness), key: "", modifiers: []))
        playbackMenu.addItem(makeDelegateItem("Reset Playback Speed (1.0x)", action: #selector(AppDelegate.menuResetSpeed), key: "", modifiers: []))
        playbackMenu.addItem(.separator())
        playbackMenu.addItem(makeDelegateItem("Mark A-B Loop Point / Clear", action: #selector(AppDelegate.menuToggleABLoop), key: "l", modifiers: [.command, .option]))

        playbackMenuItem.submenu = playbackMenu
        mainMenu.addItem(playbackMenuItem)

        // 4. View Menu
        let viewMenuItem = NSMenuItem()
        let viewMenu = NSMenu(title: "View")

        viewMenu.addItem(makeDelegateItem("Back", action: #selector(AppDelegate.menuGoBack), key: "[", modifiers: [.command]))
        viewMenu.addItem(makeDelegateItem("Forward", action: #selector(AppDelegate.menuGoForward), key: "]", modifiers: [.command]))
        viewMenu.addItem(makeDelegateItem("Reload", action: #selector(AppDelegate.menuReload), key: "r", modifiers: [.command]))
        viewMenu.addItem(makeDelegateItem("Home", action: #selector(AppDelegate.menuGoHome), key: "h", modifiers: [.command, .shift]))
        viewMenu.addItem(.separator())

        viewMenu.addItem(makeDelegateItem("Zoom In", action: #selector(AppDelegate.menuZoomIn), key: "+", modifiers: [.command]))
        viewMenu.addItem(makeDelegateItem("Zoom Out", action: #selector(AppDelegate.menuZoomOut), key: "-", modifiers: [.command]))
        viewMenu.addItem(makeDelegateItem("Actual Size", action: #selector(AppDelegate.menuResetZoom), key: "0", modifiers: [.command]))
        viewMenu.addItem(.separator())

        viewMenu.addItem(makeDelegateItem("Toggle Mini Player", action: #selector(AppDelegate.menuToggleMiniPlayer), key: "m", modifiers: [.command, .shift]))
        viewMenu.addItem(makeDelegateItem("Toggle Synced Lyrics", action: #selector(AppDelegate.menuToggleLyrics), key: "k", modifiers: [.command, .shift]))
        viewMenu.addItem(makeDelegateItem("Now Playing Cinema Mode", action: #selector(AppDelegate.menuToggleCinema), key: "n", modifiers: [.command, .shift]))
        viewMenu.addItem(makeDelegateItem("Listening Stats (Wrapped)", action: #selector(AppDelegate.menuToggleStats), key: "s", modifiers: [.command, .shift]))
        viewMenu.addItem(makeDelegateItem("Toggle Audio-Only Mode", action: #selector(AppDelegate.menuToggleAudioOnly), key: "a", modifiers: [.command, .shift]))
        viewMenu.addItem(makeDelegateItem("Toggle Always on Top", action: #selector(AppDelegate.menuToggleAlwaysOnTop), key: "t", modifiers: [.command, .shift]))
        viewMenu.addItem(.separator())

        let sourceItem = NSMenuItem(title: "Music Source", action: nil, keyEquivalent: "")
        let sourceMenu = NSMenu(title: "Music Source")
        sourceMenu.addItem(makeDelegateItem("YouTube Music", action: #selector(AppDelegate.menuSourceYouTubeMusic), key: "1", modifiers: [.command, .option]))
        sourceMenu.addItem(makeDelegateItem("Spotify", action: #selector(AppDelegate.menuSourceSpotify), key: "2", modifiers: [.command, .option]))
        sourceMenu.addItem(makeDelegateItem("Apple Music", action: #selector(AppDelegate.menuSourceAppleMusic), key: "3", modifiers: [.command, .option]))
        sourceMenu.addItem(makeDelegateItem("TIDAL", action: #selector(AppDelegate.menuSourceTidal), key: "4", modifiers: [.command, .option]))
        sourceMenu.addItem(makeDelegateItem("Local Lossless", action: #selector(AppDelegate.menuSourceLocalFiles), key: "5", modifiers: [.command, .option]))
        sourceItem.submenu = sourceMenu
        viewMenu.addItem(sourceItem)

        let themeItem = NSMenuItem(title: "Appearance", action: nil, keyEquivalent: "")
        let themeMenu = NSMenu(title: "Appearance")
        themeMenu.addItem(makeDelegateItem("System", action: #selector(AppDelegate.menuThemeSystem), key: "", modifiers: []))
        themeMenu.addItem(makeDelegateItem("Light", action: #selector(AppDelegate.menuThemeLight), key: "", modifiers: []))
        themeMenu.addItem(makeDelegateItem("Dark", action: #selector(AppDelegate.menuThemeDark), key: "", modifiers: []))
        themeItem.submenu = themeMenu
        viewMenu.addItem(themeItem)

        viewMenuItem.submenu = viewMenu
        mainMenu.addItem(viewMenuItem)

        // 5. Window Menu
        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")

        windowMenu.addItem(withTitle: "Hide to Menu Bar", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(.separator())
        windowMenu.addItem(makeDelegateItem("Show Main Window", action: #selector(AppDelegate.menuShowMainWindow), key: "1", modifiers: [.command]))

        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)
        NSApp.windowsMenu = windowMenu

        // 6. Help Menu
        let helpMenuItem = NSMenuItem()
        let helpMenu = NSMenu(title: "Help")
        helpMenu.addItem(makeDelegateItem("Auralis Guide & Features", action: #selector(AppDelegate.menuOpenHelpGuide), key: "/", modifiers: [.command, .shift]))
        helpMenuItem.submenu = helpMenu
        mainMenu.addItem(helpMenuItem)
        NSApp.helpMenu = helpMenu

        return mainMenu
    }

    private func makeDelegateItem(
        _ title: String,
        action: Selector,
        key: String,
        modifiers: NSEvent.ModifierFlags
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.target = appDelegate
        return item
    }
}
