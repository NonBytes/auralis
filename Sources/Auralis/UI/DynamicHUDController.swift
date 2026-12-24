import AppKit
import SwiftUI
import Combine

/// True MacBook Pro Notch Dynamic Island & Top-Bar HUD:
/// - Docks compact album-art + animated equalizer wings seamlessly on both sides of the Notch while playing
/// - Expands smoothly on hover into a full media player with scrubber & controls
/// - Pops down cleanly on track changes, volume changes, Auto-PEQ switches, and SponsorBlock skips
@MainActor
final class DynamicHUDController: NSWindowController {
    private let model = DynamicHUDModel()
    private let playbackState: PlaybackState
    private let settings: AppSettings

    private var collapseTask: Task<Void, Never>?
    private var trackDebounceTask: Task<Void, Never>?
    private var lastTrackKey: String = ""
    private var lastObservedVolume: Double = -1
    private var lastObservedMuted: Bool? = nil
    private var cancellables = Set<AnyCancellable>()

    private let panelWidth: CGFloat = 430
    private let panelHeight: CGFloat = 190

    init(
        playbackState: PlaybackState,
        settings: AppSettings,
        router: PlaybackRouter,
        onOpenMain: @escaping () -> Void
    ) {
        self.playbackState = playbackState
        self.settings = settings

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: panelWidth, height: panelHeight),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        // Render cleanly above the macOS Menu Bar & Notch
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

        super.init(window: panel)

        let view = DynamicHUDView(
            model: model,
            playbackState: playbackState,
            onPlayPause: { router.playPause() },
            onNext: { router.nextTrack() },
            onPrevious: { router.previousTrack() },
            onSeek: { router.seek(to: $0) },
            onToggleLike: { router.toggleLike() },
            onOpenMain: { [weak self] in
                self?.collapseToRestingState()
                onOpenMain()
            },
            onHoverChanged: { [weak self] hovering in
                self?.handleHoverChanged(hovering)
            }
        )

        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(x: 0, y: 0, width: panelWidth, height: panelHeight)
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting

        observeEvents()
        reconcileRestingVisibility()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func observeEvents() {
        // Setting toggled ON/OFF
        settings.$dynamicHUDEnabled
            .receive(on: DispatchQueue.main)
            .sink { [weak self] enabled in
                guard let self = self else { return }
                if !enabled {
                    self.hideCompletely()
                } else {
                    self.reconcileRestingVisibility()
                    if self.playbackState.hasTrack {
                        self.showToast(.track(title: self.playbackState.title, artist: self.playbackState.artist), duration: 2.2)
                    } else {
                        self.showNotice(icon: "music.note", title: "Notch Dynamic HUD Enabled", subtitle: "Hover the Notch while playing to expand", duration: 2.5)
                    }
                }
            }
            .store(in: &cancellables)

        // Playing state controls persistent compact Notch wings
        Publishers.CombineLatest(playbackState.$hasTrack, playbackState.$isPlaying)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _ in
                self?.reconcileRestingVisibility()
            }
            .store(in: &cancellables)

        // Track changes
        Publishers.CombineLatest4(
            playbackState.$hasTrack,
            playbackState.$isPlaying,
            playbackState.$title,
            playbackState.$artist
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] hasTrack, isPlaying, title, artist in
            guard let self = self,
                  self.settings.dynamicHUDEnabled,
                  hasTrack, isPlaying,
                  !title.isEmpty, title != "YouTube Music" else { return }

            let key = "\(title)|\(artist)"
            guard key != self.lastTrackKey else { return }
            self.lastTrackKey = key

            self.trackDebounceTask?.cancel()
            self.trackDebounceTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 350_000_000)
                guard !Task.isCancelled, let self = self else { return }
                if self.model.mode != .expanded {
                    self.showToast(.track(title: title, artist: artist), duration: 2.8)
                }
            }
        }
        .store(in: &cancellables)

        // Volume & mute changes
        Publishers.CombineLatest(playbackState.$volume, playbackState.$isMuted)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] volume, isMuted in
                guard let self = self else { return }
                if self.lastObservedVolume < 0 {
                    self.lastObservedVolume = volume
                    self.lastObservedMuted = isMuted
                    return
                }
                let changed = abs(volume - self.lastObservedVolume) >= 1.0 || (isMuted != self.lastObservedMuted)
                self.lastObservedVolume = volume
                self.lastObservedMuted = isMuted
                guard changed, self.settings.dynamicHUDEnabled, self.playbackState.hasTrack else { return }
                if self.model.mode != .expanded {
                    self.showToast(.volume(percent: volume, isMuted: isMuted), duration: 1.8)
                }
            }
            .store(in: &cancellables)

        // SponsorBlock skip notice
        playbackState.$skipNotice
            .compactMap { $0 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notice in
                guard let self = self, self.settings.dynamicHUDEnabled else { return }
                self.showNotice(icon: "forward.end.fill", title: notice, subtitle: self.playbackState.title)
            }
            .store(in: &cancellables)
    }

    func showNotice(icon: String, title: String, subtitle: String, duration: Double = 2.8) {
        guard settings.dynamicHUDEnabled else { return }
        showToast(.notice(icon: icon, title: title, subtitle: subtitle), duration: duration)
    }

    private func showToast(_ toast: DynamicHUDToast, duration: Double) {
        guard let panel = window else { return }
        positionOnNotchScreen(panel)
        panel.orderFrontRegardless()
        model.mode = .toast(toast)
        scheduleReturnToResting(after: duration)
    }

    private func expandNow() {
        guard let panel = window else { return }
        positionOnNotchScreen(panel)
        panel.orderFrontRegardless()
        model.mode = .expanded
    }

    private func reconcileRestingVisibility() {
        guard settings.dynamicHUDEnabled else {
            hideCompletely()
            return
        }
        if model.isHovering || model.mode == .expanded { return }
        if case .toast = model.mode { return }

        if playbackState.hasTrack && playbackState.isPlaying {
            guard let panel = window else { return }
            positionOnNotchScreen(panel)
            panel.orderFrontRegardless()
            model.mode = .compactWing
        } else {
            // Keep compact wing briefly when paused, or hide when idle
            collapseTask?.cancel()
            collapseTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                guard !Task.isCancelled, let self = self else { return }
                if !self.playbackState.isPlaying && !self.model.isHovering {
                    self.hideCompletely()
                }
            }
        }
    }

    private func collapseToRestingState() {
        collapseTask?.cancel()
        if settings.dynamicHUDEnabled && playbackState.hasTrack && playbackState.isPlaying {
            model.mode = .compactWing
        } else {
            hideCompletely()
        }
    }

    private func hideCompletely() {
        collapseTask?.cancel()
        model.mode = .hidden
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self = self, self.model.mode == .hidden else { return }
            self.window?.orderOut(nil)
        }
    }

    private func scheduleReturnToResting(after seconds: Double) {
        collapseTask?.cancel()
        collapseTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled, let self = self else { return }
            if !self.model.isHovering {
                self.collapseToRestingState()
            }
        }
    }

    private func handleHoverChanged(_ hovering: Bool) {
        if hovering {
            collapseTask?.cancel()
            if playbackState.hasTrack {
                model.mode = .expanded
            }
        } else {
            scheduleReturnToResting(after: 0.45)
        }
    }

    private func positionOnNotchScreen(_ panel: NSWindow) {
        // Prefer built-in Notch screen if present, otherwise main screen
        let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let screen = screen else { return }

        let frame = screen.frame
        let safeTop = screen.safeAreaInsets.top
        let hasNotch = safeTop > 0
        model.hasPhysicalNotch = hasNotch

        if hasNotch,
           let left = screen.auxiliaryTopLeftArea,
           let right = screen.auxiliaryTopRightArea {
            let measuredNotchWidth = max(160, right.minX - left.maxX)
            model.notchWidth = measuredNotchWidth
            model.notchHeight = safeTop
        } else {
            model.notchWidth = 200
            model.notchHeight = 36
        }

        let x = frame.midX - panelWidth / 2
        // Flush with the exact top edge of the screen on Notch MacBooks, or just below Menu Bar on external monitors
        let topY = hasNotch ? frame.maxY : (screen.visibleFrame.maxY - 6)
        let y = topY - panelHeight
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }
}
