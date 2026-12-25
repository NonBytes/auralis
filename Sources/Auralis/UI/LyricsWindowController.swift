import AppKit
import SwiftUI
import Combine

@MainActor
final class LyricsWindowController: NSWindowController, NSWindowDelegate {
    private let settings: AppSettings
    private let lyricsService: LyricsService
    private var cancellables = Set<AnyCancellable>()
    private var makeRootView: (() -> LyricsView)!

    init(
        playbackState: PlaybackState,
        lyricsService: LyricsService,
        bookmarkService: TrackBookmarkService,
        settings: AppSettings,
        router: PlaybackRouter,
        onShareCard: @escaping () -> Void
    ) {
        self.settings = settings
        self.lyricsService = lyricsService

        // Native titled-transparent resizable panel so dragging and edge-resizing always work smoothly
        let panel = EscClosablePanel(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 560),
            styleMask: [.titled, .resizable, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.isMovableByWindowBackground = true
        panel.hasShadow = true
        panel.minSize = NSSize(width: 420, height: 360)
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false

        super.init(window: panel)
        panel.delegate = self
        panel.onEscapeClose = { [weak self] in self?.hide() }

        self.makeRootView = { [weak self] in
            LyricsView(
                playbackState: playbackState,
                router: router,
                lyricsService: lyricsService,
                bookmarkService: bookmarkService,
                settings: settings,
                onSeek: { router.liveSeek(to: $0) },
                onPlayPause: { router.livePlayPause() },
                onNext: { router.liveNextTrack() },
                onPrevious: { router.livePreviousTrack() },
                onShareCard: onShareCard,
                onClose: { [weak self] in self?.hide() }
            )
        }

        if let screen = NSScreen.main?.visibleFrame {
            let x = screen.maxX - panel.frame.width - 28
            let y = screen.midY - panel.frame.height / 2
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        }

        applyPinLevel(settings.lyricsAlwaysOnTop)
        settings.$lyricsAlwaysOnTop
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] pinned in
                self?.applyPinLevel(pinned)
            }
            .store(in: &cancellables)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func applyPinLevel(_ pinned: Bool) {
        window?.level = pinned ? .floating : .normal
    }

    private func mountIfNeeded() {
        guard let window = window, window.contentViewController == nil else { return }
        window.setContentViewControllerPreservingFrame(NSHostingController(rootView: makeRootView()))
    }

    private func unmountContent() {
        window?.setContentViewControllerPreservingFrame(nil)
    }

    func show() {
        mountIfNeeded()
        settings.isLyricsActive = true
        lyricsService.setActiveConsumer(true)
        window?.makeKeyAndOrderFront(nil)
    }

    func hide() {
        settings.isLyricsActive = false
        lyricsService.setActiveConsumer(false)
        window?.orderOut(nil)
        unmountContent()
    }

    func toggle() {
        if window?.isVisible == true {
            hide()
        } else {
            show()
        }
    }

    func windowWillClose(_ notification: Notification) {
        settings.isLyricsActive = false
        lyricsService.setActiveConsumer(false)
        unmountContent()
    }
}
