import AppKit
import SwiftUI

@MainActor
final class PreferencesWindowController: NSWindowController, NSWindowDelegate {
    private let makeRootView: () -> PreferencesView

    init(
        settings: AppSettings,
        launchAtLogin: LaunchAtLoginService,
        discordRPC: DiscordRPCService,
        localAPI: LocalAPIServer,
        cloudSync: CloudSyncService,
        scrobbleService: ScrobbleService,
        updateService: UpdateCheckService,
        onOpenPermissions: @escaping () -> Void,
        onCheckForUpdates: @escaping () -> Void,
        onExportBackup: @escaping () -> String?,
        onImportBackup: @escaping () -> String?
    ) {
        self.makeRootView = {
            PreferencesView(
                settings: settings,
                launchAtLogin: launchAtLogin,
                discordRPC: discordRPC,
                localAPI: localAPI,
                cloudSync: cloudSync,
                scrobbleService: scrobbleService,
                updateService: updateService,
                onOpenPermissions: onOpenPermissions,
                onCheckForUpdates: onCheckForUpdates,
                onExportBackup: onExportBackup,
                onImportBackup: onImportBackup
            )
        }

        let window = EscClosableWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 620),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Settings — Auralis"
        window.isReleasedWhenClosed = false
        window.center()

        super.init(window: window)
        window.delegate = self
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func showAndFocus() {
        if let window = window, window.contentViewController == nil {
            window.setContentViewControllerPreservingFrame(NSHostingController(rootView: makeRootView()))
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        window?.setContentViewControllerPreservingFrame(nil)
    }
}
