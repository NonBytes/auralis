import AppKit
import SwiftUI

@MainActor
final class CommandPaletteController: NSWindowController, NSWindowDelegate {
    private let commandsProvider: (_ query: String) -> [PaletteCommand]

    init(commandsProvider: @escaping (_ query: String) -> [PaletteCommand]) {
        self.commandsProvider = commandsProvider

        let panel = EscClosablePanel(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 420),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = true
        panel.closeOnEscapeWhileEditing = true

        super.init(window: panel)
        panel.delegate = self
        panel.onEscapeClose = { [weak self] in self?.dismiss() }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func toggle() {
        if window?.isVisible == true {
            dismiss()
        } else {
            show()
        }
    }

    func show() {
        guard let panel = window else { return }
        // Recreate fresh view state each open so query starts empty and focused
        let view = CommandPaletteView(
            commandsProvider: commandsProvider,
            onDismiss: { [weak self] in self?.dismiss() }
        )
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(x: 0, y: 0, width: 560, height: 420)
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting

        if let screen = NSScreen.main?.visibleFrame {
            let x = screen.midX - 280
            let y = screen.maxY - 520
            panel.setFrame(NSRect(x: x, y: max(screen.minY + 40, y), width: 560, height: 420), display: true)
        } else {
            panel.center()
        }

        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func dismiss() {
        window?.orderOut(nil)
        window?.contentView = nil
    }

    func windowDidResignKey(_ notification: Notification) {
        dismiss()
    }
}
