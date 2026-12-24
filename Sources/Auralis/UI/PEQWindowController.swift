import AppKit
import SwiftUI

@MainActor
final class PEQWindowController: NSWindowController, NSWindowDelegate {
    private let dspService: NativeAudioDSPService
    private let makeRootView: () -> PEQStudioView

    init(
        peqStore: PEQStore,
        settings: AppSettings,
        dspService: NativeAudioDSPService,
        autoEQCloud: AutoEQCloudService,
        abLoop: ABLoopService,
        testToneGenerator: TestToneGeneratorService,
        onOpenPermissions: @escaping () -> Void
    ) {
        self.dspService = dspService
        self.makeRootView = {
            PEQStudioView(
                peqStore: peqStore,
                settings: settings,
                dspService: dspService,
                autoEQCloud: autoEQCloud,
                abLoop: abLoop,
                testToneGenerator: testToneGenerator,
                onOpenPermissions: onOpenPermissions
            )
        }

        let window = EscClosableWindow(
            contentRect: NSRect(x: 0, y: 0, width: 880, height: 820),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Audio & Parametric EQ Studio"
        window.minSize = NSSize(width: 840, height: 760)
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
        dspService.isMeteringVisible = true
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func toggle() {
        if window?.isVisible == true {
            dspService.isMeteringVisible = false
            window?.orderOut(nil)
            unmountContent()
        } else {
            showAndFocus()
        }
    }

    func windowWillClose(_ notification: Notification) {
        dspService.isMeteringVisible = false
        unmountContent()
    }
}
