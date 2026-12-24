import AppKit
import SwiftUI

@MainActor
final class StatsWindowController: NSWindowController, NSWindowDelegate {
    private let makeRootView: () -> StatsView

    init(
        statsService: ListeningStatsService,
        onPlayTrack: @escaping (_ videoId: String, _ searchQuery: String) -> Void
    ) {
        self.makeRootView = {
            StatsView(statsService: statsService, onPlayTrack: onPlayTrack)
        }

        let window = EscClosableWindow(
            contentRect: NSRect(x: 0, y: 0, width: 780, height: 720),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Listening Stats — Auralis"
        window.minSize = NSSize(width: 640, height: 540)
        window.isReleasedWhenClosed = false
        window.center()

        super.init(window: window)
        window.delegate = self
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func mountIfNeeded() {
        guard let window = window, window.contentViewController == nil else { return }
        window.setContentViewControllerPreservingFrame(NSHostingController(rootView: makeRootView()))
    }

    private func unmountContent() {
        window?.setContentViewControllerPreservingFrame(nil)
    }

    func showAndFocus() {
        mountIfNeeded()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func toggle() {
        if window?.isVisible == true {
            window?.orderOut(nil)
            unmountContent()
        } else {
            showAndFocus()
        }
    }

    func windowWillClose(_ notification: Notification) {
        unmountContent()
    }
}
