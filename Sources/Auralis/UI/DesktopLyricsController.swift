import AppKit
import SwiftUI
import Combine

/// Floating transparent, customizable karaoke lyrics overlay above all apps.
/// Click-through by default (`desktopLyricsLocked = true`); unlock to drag anywhere on screen.
@MainActor
final class DesktopLyricsController: NSObject, NSWindowDelegate {
    private let panel: NSPanel
    private let settings: AppSettings
    private let lyricsService: LyricsService
    private var cancellables = Set<AnyCancellable>()
    private var saveOriginTask: Task<Void, Never>?
    private var isVisible = false

    init(playbackState: PlaybackState, lyricsService: LyricsService, router: PlaybackRouter, settings: AppSettings) {
        self.settings = settings
        self.lyricsService = lyricsService

        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 840, height: 156),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        p.ignoresMouseEvents = settings.desktopLyricsLocked
        p.isMovableByWindowBackground = !settings.desktopLyricsLocked
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        self.panel = p

        super.init()
        p.delegate = self

        let hosting = NSHostingController(
            rootView: DesktopLyricsOverlayView(
                playbackState: playbackState,
                clock: playbackState.clock,
                lyricsService: lyricsService,
                router: router,
                settings: settings
            )
        )
        // Prevent SwiftUI from collapsing the floating NSPanel to 0x0 when content is empty
        hosting.sizingOptions = []
        hosting.view.wantsLayer = true
        hosting.view.layer?.backgroundColor = NSColor.clear.cgColor
        p.contentViewController = hosting
        p.setContentSize(NSSize(width: 840, height: 156))
        reposition()

        settings.$isDesktopLyricsActive
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] active in
                if active { self?.show() } else { self?.hide() }
            }
            .store(in: &cancellables)

        Publishers.CombineLatest3(
            settings.$lyricsShowRomanization,
            settings.$lyricsShowTranslation,
            settings.$lyricsTranslationLang
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] rom, trans, lang in
            guard let self, self.isVisible else { return }
            self.lyricsService.setRomanizationEnabled(rom)
            self.lyricsService.setTranslation(enabled: trans, targetLang: lang)
        }
        .store(in: &cancellables)

        settings.$desktopLyricsLocked
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] locked in
                guard let self else { return }
                self.panel.ignoresMouseEvents = locked
                self.panel.isMovableByWindowBackground = !locked
            }
            .store(in: &cancellables)
    }

    func toggle() {
        settings.isDesktopLyricsActive.toggle()
    }

    func resetPosition() {
        settings.savedDesktopLyricsOrigin = nil
        reposition(forceCenter: true)
    }

    func show() {
        guard !isVisible else { return }
        isVisible = true
        lyricsService.setRomanizationEnabled(settings.lyricsShowRomanization)
        lyricsService.setTranslation(enabled: settings.lyricsShowTranslation, targetLang: settings.lyricsTranslationLang)
        lyricsService.setActiveConsumer(true)
        panel.setContentSize(NSSize(width: 840, height: 156))
        reposition()
        panel.orderFrontRegardless()
    }

    func hide() {
        guard isVisible else { return }
        isVisible = false
        lyricsService.setActiveConsumer(false)
        panel.orderOut(nil)
    }

    func windowDidMove(_ notification: Notification) {
        guard !settings.desktopLyricsLocked else { return }
        let origin = panel.frame.origin
        saveOriginTask?.cancel()
        saveOriginTask = Task { [weak self] in
            // Debounce UserDefaults writes while dragging smoothly across screen
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled, let self else { return }
            self.settings.savedDesktopLyricsOrigin = origin
        }
    }

    private func reposition(forceCenter: Bool = false) {
        guard let screen = NSScreen.main?.visibleFrame else { return }
        if !forceCenter, let saved = settings.savedDesktopLyricsOrigin {
            let clampedX = min(max(saved.x, screen.minX - 200), screen.maxX - 120)
            let clampedY = min(max(saved.y, screen.minY), screen.maxY - panel.frame.height)
            panel.setFrameOrigin(NSPoint(x: clampedX, y: clampedY))
            return
        }
        let x = screen.midX - panel.frame.width * 0.5
        let y = screen.minY + 26
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }
}

private struct DesktopLyricsOverlayView: View {
    @ObservedObject var playbackState: PlaybackState
    @ObservedObject var clock: PlaybackClock
    @ObservedObject var lyricsService: LyricsService
    @ObservedObject var router: PlaybackRouter
    @ObservedObject var settings: AppSettings

    private var displayTitle: String {
        if router.liveTrack.isValid { return router.liveTrack.title }
        return playbackState.title
    }

    private var displayIsPlaying: Bool {
        router.liveTrack.isValid ? router.liveIsPlaying : playbackState.isPlaying
    }

    private func activeLineInfo(at time: Double) -> (index: Int, text: String, romanization: String?, translation: String?)? {
        guard case let .synced(lines) = lyricsService.content,
              let idx = lyricsService.activeLineIndex(at: time),
              lines.indices.contains(idx) else { return nil }
        let line = lines[idx]
        let trimmed = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var romanization: String? = nil
        var translation: String? = nil
        if settings.desktopLyricsShowSecondLine {
            if settings.lyricsShowRomanization,
               let rom = lyricsService.romanizedLines[line.id]?.trimmingCharacters(in: .whitespacesAndNewlines),
               !rom.isEmpty,
               rom.lowercased() != trimmed.lowercased() {
                romanization = rom
            }
            if settings.lyricsShowTranslation,
               let tr = lyricsService.translatedLines[line.id]?.trimmingCharacters(in: .whitespacesAndNewlines),
               !tr.isEmpty {
                translation = tr
            }
        }
        return (line.id, trimmed, romanization, translation)
    }

    private var fallbackMessage: String? {
        if !settings.desktopLyricsLocked {
            return "Drag to reposition Desktop Lyrics — lock when done"
        }
        let title = displayTitle
        switch lyricsService.content {
        case .loading:
            return "Loading lyrics…"
        case .instrumental:
            return "♪ Instrumental"
        case .plain:
            return title.isEmpty ? "Plain lyrics (unsynced)" : "♪ \(title) — unsynced lyrics"
        case .notFound:
            return title.isEmpty ? "No synced lyrics found" : "♪ \(title) — no synced lyrics"
        case .idle:
            return !title.isEmpty ? "♪ \(title)" : "Desktop Lyrics ON — play a song"
        case .synced:
            return nil
        }
    }

    var body: some View {
        if displayIsPlaying {
            // Smooth interpolated clock for ALL sources (fixes 5s TIDAL heartbeat lag & script polling jitter)
            TimelineView(.periodic(from: .now, by: 0.2)) { _ in
                overlayContent(at: router.liveEstimatedPosition())
            }
        } else {
            overlayContent(at: router.liveEstimatedPosition())
        }
    }

    @ViewBuilder
    private func overlayContent(at time: Double) -> some View {
        let isUnlocked = !settings.desktopLyricsLocked
        Group {
            if let info = activeLineInfo(at: time) {
                VStack(spacing: 2.5) {
                    Text(info.text)
                        .font(AppFonts.ui(size: settings.desktopLyricsFontSize, weight: .bold, forText: info.text))
                        .foregroundStyle(.white.opacity(displayIsPlaying ? 1.0 : 0.72))
                        .multilineTextAlignment(.center)
                        .lineLimit((info.romanization != nil && info.translation != nil) ? 1 : 2)

                    if let rom = info.romanization, !rom.isEmpty {
                        Text(rom)
                            .font(AppFonts.ui(size: max(10.5, settings.desktopLyricsFontSize - 5.5), weight: .medium, forText: rom))
                            .foregroundStyle(.white.opacity(displayIsPlaying ? 0.76 : 0.54))
                            .multilineTextAlignment(.center)
                            .lineLimit(1)
                    }

                    if let tr = info.translation, !tr.isEmpty {
                        Text(tr)
                            .font(AppFonts.ui(size: max(11, settings.desktopLyricsFontSize - 4.5), weight: .medium, forText: tr))
                            .foregroundStyle(.white.opacity(displayIsPlaying ? 0.90 : 0.64))
                            .multilineTextAlignment(.center)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 10)
                .modifier(DesktopLyricPillModifier(
                    opacity: settings.desktopLyricsOpacity,
                    isUnlocked: isUnlocked,
                    cornerRadius: 16,
                    shadowRadius: 14
                ))
                .transition(.opacity.combined(with: .scale(scale: 0.98)))
                .animation(.easeOut(duration: 0.18), value: info.index)
            } else if let msg = fallbackMessage {
                HStack(spacing: 6) {
                    if isUnlocked {
                        Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(YTMTheme.red)
                    }
                    Text(msg)
                        .font(.system(size: max(12, settings.desktopLyricsFontSize * 0.72), weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(isUnlocked ? 1.0 : 0.82))
                        .lineLimit(1)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 9)
                .modifier(DesktopLyricPillModifier(
                    opacity: settings.desktopLyricsOpacity,
                    isUnlocked: isUnlocked,
                    cornerRadius: 14,
                    shadowRadius: 10
                ))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }
}

private struct DesktopLyricPillModifier: ViewModifier {
    let opacity: Double
    let isUnlocked: Bool
    let cornerRadius: CGFloat
    let shadowRadius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(shape.fill(Color.black.opacity(opacity)))
            .overlay(
                shape.strokeBorder(
                    isUnlocked ? YTMTheme.red : Color.white.opacity(0.14),
                    style: StrokeStyle(lineWidth: isUnlocked ? 1.5 : 1, dash: isUnlocked ? [6, 4] : [])
                )
            )
            .shadow(color: .black.opacity(0.32), radius: shadowRadius, x: 0, y: 4)
    }
}
