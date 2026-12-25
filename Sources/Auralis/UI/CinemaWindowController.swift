import AppKit
import SwiftUI

@MainActor
final class CinemaWindowController: NSWindowController, NSWindowDelegate {
    private let settings: AppSettings
    private let dspService: NativeAudioDSPService
    private let lyricsService: LyricsService
    private let makeRootView: () -> CinemaView

    init(
        playbackState: PlaybackState,
        lyricsService: LyricsService,
        dspService: NativeAudioDSPService,
        abLoop: ABLoopService,
        settings: AppSettings,
        router: PlaybackRouter,
        onShareCard: @escaping () -> Void
    ) {
        self.settings = settings
        self.dspService = dspService
        self.lyricsService = lyricsService
        self.makeRootView = {
            CinemaView(
                playbackState: playbackState,
                router: router,
                lyricsService: lyricsService,
                dspService: dspService,
                abLoop: abLoop,
                settings: settings,
                onPlayPause: { router.playPause() },
                onNext: { router.nextTrack() },
                onPrevious: { router.previousTrack() },
                onSeek: { router.seek(to: $0) },
                onToggleLike: { router.toggleLike() },
                onShareCard: onShareCard
            )
        }

        let window = EscClosableWindow(
            contentRect: NSRect(x: 0, y: 0, width: 980, height: 640),
            styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Now Playing — Auralis"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.collectionBehavior = [.fullScreenPrimary]
        window.minSize = NSSize(width: 720, height: 500)
        window.isReleasedWhenClosed = false
        window.center()

        super.init(window: window)
        window.delegate = self
        window.onEscapeClose = { [weak self] in self?.hide() }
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
        if window?.isVisible != true {
            settings.isCinemaActive = true
            dspService.isCinemaSpectrumVisible = true
            lyricsService.setActiveConsumer(true)
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func hide() {
        if window?.isVisible == true {
            settings.isCinemaActive = false
            dspService.isCinemaSpectrumVisible = false
            lyricsService.setActiveConsumer(false)
            window?.orderOut(nil)
            unmountContent()
        }
    }

    func toggle() {
        if window?.isVisible == true {
            hide()
        } else {
            showAndFocus()
        }
    }

    func windowWillClose(_ notification: Notification) {
        if settings.isCinemaActive {
            settings.isCinemaActive = false
            dspService.isCinemaSpectrumVisible = false
            lyricsService.setActiveConsumer(false)
        }
        unmountContent()
    }
}
