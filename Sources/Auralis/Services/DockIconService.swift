import AppKit
import Combine

/// Dynamically renders the playing track's album artwork as a native rounded-square macOS Dock icon
/// with a small play/pause status badge in the bottom-right corner.
@MainActor
final class DockIconService {
    private let playbackState: PlaybackState
    private let settings: AppSettings
    private var cancellables = Set<AnyCancellable>()
    private var lastArtworkID: ObjectIdentifier?
    private var lastPlaying: Bool = false
    private var lastEnabled: Bool = false

    init(playbackState: PlaybackState, settings: AppSettings) {
        self.playbackState = playbackState
        self.settings = settings

        Publishers.CombineLatest3(
            playbackState.$artworkImage,
            playbackState.$isPlaying,
            settings.$showAlbumArtDockIcon
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] artwork, isPlaying, enabled in
            self?.updateIcon(artwork: artwork, isPlaying: isPlaying, enabled: enabled)
        }
        .store(in: &cancellables)
    }

    private func updateIcon(artwork: NSImage?, isPlaying: Bool, enabled: Bool) {
        let artID = artwork.map(ObjectIdentifier.init)
        guard artID != lastArtworkID || isPlaying != lastPlaying || enabled != lastEnabled else { return }
        lastArtworkID = artID
        lastPlaying = isPlaying
        lastEnabled = enabled

        guard enabled, let artwork else {
            NSApp.applicationIconImage = nil
            return
        }

        NSApp.applicationIconImage = renderDockIcon(artwork: artwork, isPlaying: isPlaying)
    }

    private func renderDockIcon(artwork: NSImage, isPlaying: Bool) -> NSImage {
        let size = NSSize(width: 256, height: 256)
        return NSImage(size: size, flipped: false) { _ in
            let inset: CGFloat = 20
            let rect = NSRect(x: inset, y: inset, width: size.width - inset * 2, height: size.height - inset * 2)
            let corner: CGFloat = 48

            NSGraphicsContext.current?.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowOffset = NSSize(width: 0, height: -6)
            shadow.shadowBlurRadius = 14
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.38)
            shadow.set()

            let clipPath = NSBezierPath(roundedRect: rect, xRadius: corner, yRadius: corner)
            NSColor.black.setFill()
            clipPath.fill()
            NSGraphicsContext.current?.restoreGraphicsState()

            // Aspect-fill artwork inside rounded squircle
            NSGraphicsContext.current?.saveGraphicsState()
            clipPath.addClip()
            let srcSize = artwork.size
            if srcSize.width > 0 && srcSize.height > 0 {
                let scale = max(rect.width / srcSize.width, rect.height / srcSize.height)
                let drawW = srcSize.width * scale
                let drawH = srcSize.height * scale
                let drawRect = NSRect(
                    x: rect.midX - drawW * 0.5,
                    y: rect.midY - drawH * 0.5,
                    width: drawW,
                    height: drawH
                )
                artwork.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
            }
            NSColor.white.withAlphaComponent(0.18).setStroke()
            clipPath.lineWidth = 2.0
            clipPath.stroke()
            NSGraphicsContext.current?.restoreGraphicsState()

            // Bottom-right status badge (red play/pause dot)
            let badgeSize: CGFloat = 58
            let badgeRect = NSRect(x: size.width - badgeSize - 10, y: 12, width: badgeSize, height: badgeSize)
            let badgeBg = NSBezierPath(ovalIn: badgeRect)
            NSColor(calibratedRed: 1.0, green: 0.0, blue: 0.2, alpha: 1.0).setFill()
            badgeBg.fill()
            NSColor.white.withAlphaComponent(0.92).setStroke()
            badgeBg.lineWidth = 3.5
            badgeBg.stroke()

            let symName = isPlaying ? "pause.fill" : "play.fill"
            if let sym = NSImage(systemSymbolName: symName, accessibilityDescription: nil)?
                .withSymbolConfiguration(
                    NSImage.SymbolConfiguration(pointSize: 22, weight: .bold)
                        .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
                ) {
                let symSize = sym.size
                let symRect = NSRect(
                    x: badgeRect.midX - symSize.width * 0.5 + (isPlaying ? 0 : 1.5),
                    y: badgeRect.midY - symSize.height * 0.5,
                    width: symSize.width,
                    height: symSize.height
                )
                sym.draw(in: symRect)
            }
            return true
        }
    }
}
