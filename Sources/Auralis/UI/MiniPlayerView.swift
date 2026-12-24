import SwiftUI

struct MiniPlayerView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var playbackState: PlaybackState
    @ObservedObject var settings: AppSettings

    let onPlayPause: () -> Void
    let onNext: () -> Void
    let onPrevious: () -> Void
    let onSeek: (Double) -> Void
    let onToggleLike: () -> Void
    let onToggleLyrics: () -> Void
    let onExpandToMain: () -> Void
    let onCloseMini: () -> Void

    @State private var isHovering: Bool = false

    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        ZStack {
            if let art = playbackState.artworkImage {
                Image(nsImage: AmbientBackdropCache.blurredImage(for: art, radius: 10.0))
                    .resizable()
                    .interpolation(.medium)
                    .scaledToFill()
                    .frame(width: 344, height: 112)
                    .opacity(isDark ? 0.30 : 0.16)
                    .clipped()
            }

            VisualEffectBackground(
                material: isDark ? .hudWindow : .popover,
                blendingMode: .behindWindow
            )
            .opacity(isDark ? 0.86 : 0.92)

            VStack(spacing: 8) {
                HStack(spacing: 12) {
                    artworkView
                        .frame(width: 62, height: 62)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .shadow(color: .black.opacity(isDark ? 0.45 : 0.18), radius: 6, x: 0, y: 2)

                    VStack(alignment: .leading, spacing: 5) {
                        HStack(alignment: .top, spacing: 6) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(playbackState.title)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)

                                Text(playbackState.skipNotice ?? playbackState.artist)
                                    .font(.system(size: 11, weight: playbackState.skipNotice != nil ? .medium : .regular))
                                    .foregroundStyle(playbackState.skipNotice != nil ? YTMTheme.redSoft : .secondary)
                                    .lineLimit(1)
                            }

                            Spacer(minLength: 4)

                            HStack(spacing: 4) {
                                Button(action: onExpandToMain) {
                                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                                        .font(.system(size: 10, weight: .semibold))
                                        .frame(width: 22, height: 22)
                                        .background(Color.primary.opacity(isHovering ? 0.14 : 0.06))
                                        .clipShape(Circle())
                                        .contentShape(Circle())
                                }
                                .buttonStyle(.plain)
                                .help("Open Full Window")

                                Button(action: onCloseMini) {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 10, weight: .semibold))
                                        .frame(width: 22, height: 22)
                                        .background(Color.primary.opacity(isHovering ? 0.14 : 0.06))
                                        .clipShape(Circle())
                                        .contentShape(Circle())
                                }
                                .buttonStyle(.plain)
                                .help("Close Mini Player (keeps playing)")
                            }
                            .foregroundStyle(.primary.opacity(0.85))
                        }

                        HStack(spacing: 8) {
                            Button(action: onPrevious) {
                                Image(systemName: "backward.fill")
                                    .font(.system(size: 13))
                                    .frame(width: 24, height: 24)
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.primary.opacity(0.9))

                            Button(action: onPlayPause) {
                                ZStack {
                                    Circle()
                                        .fill(YTMTheme.red)
                                        .frame(width: 28, height: 28)
                                        .shadow(color: YTMTheme.red.opacity(0.3), radius: 4, x: 0, y: 1)
                                    Image(systemName: playbackState.isPlaying ? "pause.fill" : "play.fill")
                                        .font(.system(size: 11.5, weight: .bold))
                                        .foregroundStyle(.white)
                                        .offset(x: playbackState.isPlaying ? 0 : 1)
                                }
                                .contentShape(Circle())
                            }
                            .buttonStyle(.plain)

                            Button(action: onNext) {
                                Image(systemName: "forward.fill")
                                    .font(.system(size: 13))
                                    .frame(width: 24, height: 24)
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.primary.opacity(0.9))

                            Spacer()

                            Button(action: onToggleLyrics) {
                                Image(systemName: settings.isLyricsActive ? "quote.bubble.fill" : "quote.bubble")
                                    .font(.system(size: 12))
                                    .foregroundStyle(settings.isLyricsActive ? YTMTheme.red : .secondary)
                                    .frame(width: 24, height: 24)
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .help("Synced Lyrics")

                            Button(action: onToggleLike) {
                                Image(systemName: playbackState.likeStatus == .like ? "hand.thumbsup.fill" : "hand.thumbsup")
                                    .font(.system(size: 12))
                                    .foregroundStyle(playbackState.likeStatus == .like ? YTMTheme.red : .secondary)
                                    .frame(width: 24, height: 24)
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .help("Like Song")
                        }
                    }
                }

                YTMScrubberBar(
                    clock: playbackState.clock,
                    barHeight: isHovering ? 5 : 3.5,
                    trackColor: Color.primary.opacity(0.15),
                    onSeek: onSeek
                )
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
        .frame(width: 344, height: 112)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.primary.opacity(isDark ? 0.16 : 0.12), lineWidth: 1)
        )
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) {
                isHovering = hovering
            }
        }
    }

    @ViewBuilder
    private var artworkView: some View {
        if let image = playbackState.artworkImage {
            Image(nsImage: image)
                .resizable()
                .scaledToFill()
        } else {
            ZStack {
                YTMTheme.artworkPlaceholderGradient
                Image(systemName: "music.note")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
            }
        }
    }
}

struct VisualEffectBackground: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}
