import AppKit
import SwiftUI
import Combine

@MainActor
final class MiniPlayerController: NSWindowController, NSWindowDelegate {
    private let settings: AppSettings
    private var cancellables = Set<AnyCancellable>()
    private var originSaveTask: Task<Void, Never>?
    private var makeRootView: (() -> MiniPlayerView)!
    private var isContentMounted: Bool = false

    init(
        playbackState: PlaybackState,
        settings: AppSettings,
        router: PlaybackRouter,
        onToggleLyrics: @escaping () -> Void,
        onExpandToMain: @escaping () -> Void
    ) {
        self.settings = settings

        let panel = EscClosablePanel(
            contentRect: NSRect(x: 0, y: 0, width: 344, height: 112),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )

        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false

        super.init(window: panel)
        panel.delegate = self
        panel.onEscapeClose = { [weak self] in self?.hide() }

        self.makeRootView = { [weak self] in
            MiniPlayerView(
                playbackState: playbackState,
                settings: settings,
                onPlayPause: { router.playPause() },
                onNext: { router.nextTrack() },
                onPrevious: { router.previousTrack() },
                onSeek: { router.seek(to: $0) },
                onToggleLike: { router.toggleLike() },
                onToggleLyrics: onToggleLyrics,
                onExpandToMain: onExpandToMain,
                onCloseMini: { [weak self] in self?.hide() }
            )
        }

        applySpacesBehavior(settings.miniPlayerOnAllSpaces)
        positionInitialWindow(panel)

        settings.$miniPlayerOnAllSpaces
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] allSpaces in
                self?.applySpacesBehavior(allSpaces)
            }
            .store(in: &cancellables)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func positionInitialWindow(_ panel: NSPanel) {
        if let saved = settings.savedMiniPlayerOrigin {
            panel.setFrameOrigin(saved)
        } else if let screen = NSScreen.main?.visibleFrame {
            let x = screen.maxX - panel.frame.width - 24
            let y = screen.minY + 24
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        }
    }

    private func applySpacesBehavior(_ allSpaces: Bool) {
        if allSpaces {
            window?.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        } else {
            window?.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        }
    }

    private func mountIfNeeded() {
        guard let panel = window, !isContentMounted else { return }
        let hosting = NSHostingView(rootView: makeRootView())
        hosting.frame = NSRect(origin: .zero, size: panel.frame.size)
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting
        isContentMounted = true
    }

    func show() {
        mountIfNeeded()
        settings.isMiniPlayerActive = true
        window?.makeKeyAndOrderFront(nil)
    }

    func hide() {
        saveOrigin()
        settings.isMiniPlayerActive = false
        window?.orderOut(nil)
        window?.contentView = nil
        isContentMounted = false
    }

    func toggle() {
        if isVisible {
            hide()
        } else {
            show()
        }
    }

    var isVisible: Bool {
        window?.isVisible ?? false
    }

    private func saveOrigin() {
        originSaveTask?.cancel()
        originSaveTask = nil
        if let origin = window?.frame.origin {
            settings.savedMiniPlayerOrigin = origin
        }
    }

    func windowDidMove(_ notification: Notification) {
        originSaveTask?.cancel()
        originSaveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            self?.saveOrigin()
        }
    }
}
