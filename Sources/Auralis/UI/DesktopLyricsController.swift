import AppKit
import SwiftUI
import Combine

/// Floating transparent, click-through karaoke lyrics overlay anchored near the bottom center of the screen.
/// Users can see live synced lyrics (and optional translation) above any app without blocking clicks.
@MainActor
final class DesktopLyricsController {
    private let panel: NSPanel
    private let settings: AppSettings
    private let lyricsService: LyricsService
    private var cancellables = Set<AnyCancellable>()
    private var isVisible = false

    init(playbackState: PlaybackState, lyricsService: LyricsService, settings: AppSettings) {
        self.settings = settings
        self.lyricsService = lyricsService

        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 96),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        p.ignoresMouseEvents = true
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        self.panel = p

        let hosting = NSHostingController(
            rootView: DesktopLyricsOverlayView(
                playbackState: playbackState,
                clock: playbackState.clock,
                lyricsService: lyricsService,
                settings: settings
            )
        )
        hosting.view.wantsLayer = true
        hosting.view.layer?.backgroundColor = NSColor.clear.cgColor
        p.contentViewController = hosting
        reposition()

        settings.$isDesktopLyricsActive
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] active in
                if active { self?.show() } else { self?.hide() }
            }
            .store(in: &cancellables)
    }

    func toggle() {
        settings.isDesktopLyricsActive.toggle()
    }

    func show() {
        guard !isVisible else { return }
        isVisible = true
        lyricsService.setActiveConsumer(true)
        reposition()
        panel.orderFrontRegardless()
    }

    func hide() {
        guard isVisible else { return }
        isVisible = false
        lyricsService.setActiveConsumer(false)
        panel.orderOut(nil)
    }

    private func reposition() {
        guard let screen = NSScreen.main?.visibleFrame else { return }
        let x = screen.midX - panel.frame.width * 0.5
        let y = screen.minY + 26
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }
}

private struct DesktopLyricsOverlayView: View {
    @ObservedObject var playbackState: PlaybackState
    @ObservedObject var clock: PlaybackClock
    @ObservedObject var lyricsService: LyricsService
    @ObservedObject var settings: AppSettings

    private var activeLineInfo: (index: Int, text: String, translation: String?)? {
        guard playbackState.isPlaying,
              case let .synced(lines) = lyricsService.content,
              !lines.isEmpty else { return nil }
        let adjusted = clock.currentTime + lyricsService.currentOffset
        // Binary search O(log N) for the latest line whose timestamp <= adjusted + 0.08
        var lo = 0
        var hi = lines.count - 1
        var best = 0
        while lo <= hi {
            let mid = (lo + hi) >> 1
            if lines[mid].time <= adjusted + 0.08 {
                best = mid
                lo = mid + 1
            } else {
                hi = mid - 1
            }
        }
        let line = lines[best]
        let trimmed = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let tr = settings.lyricsShowTranslation ? lyricsService.translatedLines[line.id] : nil
        return (line.id, trimmed, tr)
    }

    var body: some View {
        Group {
            if let info = activeLineInfo {
                VStack(spacing: 3) {
                    Text(info.text)
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)

                    if let tr = info.translation, !tr.isEmpty {
                        Text(tr)
                            .font(.system(size: 13.5, weight: .medium, design: .rounded))
                            .foregroundStyle(.white.opacity(0.82))
                            .multilineTextAlignment(.center)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color.black.opacity(0.62))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color.white.opacity(0.14), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.35), radius: 14, x: 0, y: 4)
                .transition(.opacity.combined(with: .scale(scale: 0.98)))
                .animation(.easeOut(duration: 0.18), value: info.index)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }
}
