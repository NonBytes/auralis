import SwiftUI
import AppKit
import UniformTypeIdentifiers

enum ShareCardAspect: String, CaseIterable, Identifiable {
    case square = "Square (1:1)"
    case story = "Story (4:5)"

    var id: String { rawValue }
    var cardSize: CGSize {
        switch self {
        case .square: return CGSize(width: 420, height: 420)
        case .story: return CGSize(width: 420, height: 525)
        }
    }
}

@MainActor
final class ShareCardWindowController: NSWindowController, NSWindowDelegate {
    private let playbackState: PlaybackState
    private let lyricsService: LyricsService

    init(playbackState: PlaybackState, lyricsService: LyricsService) {
        self.playbackState = playbackState
        self.lyricsService = lyricsService

        let window = EscClosableWindow(
            contentRect: NSRect(x: 0, y: 0, width: 470, height: 690),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Share Track / Lyric Card"
        window.isReleasedWhenClosed = false
        window.center()

        super.init(window: window)
        window.delegate = self
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func showAndFocus(initialQuote: String? = nil) {
        let resolvedQuote: String
        if let q = initialQuote, !q.isEmpty {
            resolvedQuote = q
        } else if case let .synced(lines) = lyricsService.content,
                  let idx = lyricsService.activeLineIndex(at: playbackState.currentTime),
                  lines.indices.contains(idx) {
            resolvedQuote = lines[idx].text
        } else {
            resolvedQuote = ""
        }

        let rootView = ShareCardStudioView(
            playbackState: playbackState,
            initialQuote: resolvedQuote,
            onClose: { [weak self] in
                self?.window?.orderOut(nil)
                self?.window?.setContentViewControllerPreservingFrame(nil)
            }
        )
        window?.setContentViewControllerPreservingFrame(NSHostingController(rootView: rootView))
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        window?.setContentViewControllerPreservingFrame(nil)
    }

    /// Copies a clean tracking-free YouTube Music URL to clipboard and returns the URL if available.
    @discardableResult
    static func copyCleanLink(for playbackState: PlaybackState) -> String? {
        guard !playbackState.videoId.isEmpty else { return nil }
        let url = "https://music.youtube.com/watch?v=\(playbackState.videoId)"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url, forType: .string)
        return url
    }
}

private struct ShareCardStudioView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var playbackState: PlaybackState
    @State private var quote: String
    @State private var aspect: ShareCardAspect = .square
    @State private var statusMessage: String? = nil
    let onClose: () -> Void

    init(playbackState: PlaybackState, initialQuote: String, onClose: @escaping () -> Void) {
        self.playbackState = playbackState
        self._quote = State(initialValue: initialQuote)
        self.onClose = onClose
    }

    var body: some View {
        VStack(spacing: 14) {
            // Top bar
            HStack {
                YTMSegmentedPill(
                    items: ShareCardAspect.allCases.map { YTMSegmentedItem(id: $0, label: $0.rawValue, icon: nil) },
                    selection: $aspect,
                    height: 26
                )
                .frame(width: 220)

                Spacer()

                if !playbackState.videoId.isEmpty {
                    YTMPillButton(title: "Copy Link", icon: "link") {
                        if let url = ShareCardWindowController.copyCleanLink(for: playbackState) {
                            flash("Copied \(url)")
                        }
                    }
                }
            }

            // Live Card Preview
            cardCanvas
                .scaleEffect(aspect == .story ? 0.82 : 0.92)
                .frame(height: aspect == .story ? 434 : 390)
                .shadow(color: .black.opacity(0.32), radius: 18, x: 0, y: 8)

            // Optional Lyric / Note editor
            VStack(alignment: .leading, spacing: 5) {
                Text("Lyric Quote (optional)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                TextEditor(text: $quote)
                    .font(.system(size: 12))
                    .frame(height: 54)
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .background(Color.primary.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Color.primary.opacity(0.11)))
            }

            // Export Actions
            HStack(spacing: 8) {
                if let msg = statusMessage {
                    Text(msg)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(YTMTheme.red)
                        .lineLimit(1)
                }
                Spacer()
                YTMPillButton(title: "Save PNG…", icon: "square.and.arrow.down", height: 28) {
                    savePNG()
                }
                YTMPillButton(title: "Copy Image", icon: "doc.on.doc", isAccent: true, height: 28) {
                    copyImageToClipboard()
                }
            }
        }
        .padding(18)
        .frame(width: 470)
        .background(YTMTheme.canvas(colorScheme))
        .tint(YTMTheme.red)
    }

    private var cardCanvas: some View {
        ShareCardRenderable(
            title: playbackState.title,
            artist: playbackState.artist,
            album: playbackState.album,
            artwork: playbackState.artworkImage,
            quote: quote.trimmingCharacters(in: .whitespacesAndNewlines),
            size: aspect.cardSize
        )
    }

    private func renderNSImage() -> NSImage? {
        let renderer = ImageRenderer(content: cardCanvas)
        renderer.scale = 2.5 // Crisp high-DPI (~1050px) export
        return renderer.nsImage
    }

    private func copyImageToClipboard() {
        guard let image = renderNSImage(),
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            flash("Could not render image")
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setData(png, forType: .png)
        flash("Copied Retina PNG to clipboard!")
    }

    private func savePNG() {
        guard let image = renderNSImage(),
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return }

        let safeTitle = playbackState.title.replacingOccurrences(of: "/", with: "-")
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "\(safeTitle).png"
        if panel.runModal() == .OK, let url = panel.url {
            try? png.write(to: url, options: .atomic)
            flash("Saved PNG")
        }
    }

    private func flash(_ msg: String) {
        statusMessage = msg
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            if statusMessage == msg { statusMessage = nil }
        }
    }
}

private struct ShareCardRenderable: View {
    let title: String
    let artist: String
    let album: String
    let artwork: NSImage?
    let quote: String
    let size: CGSize

    var body: some View {
        ZStack {
            // Ambient background
            Color(red: 0.05, green: 0.05, blue: 0.06)

            if let art = artwork {
                Image(nsImage: art)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size.width * 1.25, height: size.height * 1.25)
                    .blur(radius: 48)
                    .saturation(1.35)
                    .opacity(0.60)
                    .clipped()
            } else {
                YTMTheme.artworkPlaceholderGradient.opacity(0.55)
            }

            LinearGradient(
                colors: [Color.black.opacity(0.22), Color.black.opacity(0.72)],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(alignment: .leading, spacing: 18) {
                // Header: Artwork + Track Info
                HStack(spacing: 14) {
                    Group {
                        if let art = artwork {
                            Image(nsImage: art)
                                .resizable()
                                .scaledToFill()
                        } else {
                            ZStack {
                                YTMTheme.artworkPlaceholderGradient
                                Image(systemName: "music.note")
                                    .font(.system(size: 28, weight: .bold))
                                    .foregroundStyle(.white)
                            }
                        }
                    }
                    .frame(width: quote.isEmpty ? 120 : 76, height: quote.isEmpty ? 120 : 76)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .shadow(color: .black.opacity(0.45), radius: 12, x: 0, y: 4)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(title)
                            .font(.system(size: quote.isEmpty ? 21 : 17, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(3)
                        Text(artist)
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.76))
                            .lineLimit(2)
                        if !album.isEmpty {
                            Text(album)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.white.opacity(0.50))
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }

                // Lyric Quote
                if !quote.isEmpty {
                    Spacer(minLength: 4)
                    Text("“\(quote)”")
                        .font(.system(size: 21, weight: .bold))
                        .foregroundStyle(.white)
                        .lineSpacing(5)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                } else {
                    Spacer()
                }

                // Footer Brand Badge
                HStack {
                    HStack(spacing: 7) {
                        ZStack {
                            Circle()
                                .fill(YTMTheme.red)
                                .frame(width: 22, height: 22)
                            Image(systemName: "waveform")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white)
                        }
                        Text("Auralis")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white.opacity(0.85))
                    }
                    Spacer()
                    Text("64-bit Hi-Fi")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.45))
                }
            }
            .padding(28)
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(Color.white.opacity(0.16), lineWidth: 1.2)
        )
    }
}
