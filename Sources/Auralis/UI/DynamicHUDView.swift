import SwiftUI

enum DynamicHUDMode: Equatable {
    case hidden
    case compactWing
    case toast(DynamicHUDToast)
    case expanded
}

enum DynamicHUDToast: Equatable {
    case track(title: String, artist: String)
    case volume(percent: Double, isMuted: Bool)
    case notice(icon: String, title: String, subtitle: String)
}

@MainActor
final class DynamicHUDModel: ObservableObject {
    @Published var mode: DynamicHUDMode = .hidden
    @Published var hasPhysicalNotch: Bool = false
    @Published var notchWidth: CGFloat = 220
    @Published var notchHeight: CGFloat = 38
    @Published var isHovering: Bool = false
}

struct DynamicHUDView: View {
    @ObservedObject var model: DynamicHUDModel
    @ObservedObject var playbackState: PlaybackState

    let onPlayPause: () -> Void
    let onNext: () -> Void
    let onPrevious: () -> Void
    let onSeek: (Double) -> Void
    let onToggleLike: () -> Void
    let onOpenMain: () -> Void
    let onHoverChanged: (Bool) -> Void

    private var pillWidth: CGFloat {
        switch model.mode {
        case .hidden:
            return model.hasPhysicalNotch ? model.notchWidth : 200
        case .compactWing:
            return model.hasPhysicalNotch ? (model.notchWidth + 84) : 236
        case .toast:
            return 370
        case .expanded:
            return 404
        }
    }

    private var pillHeight: CGFloat {
        let topClearance: CGFloat = model.hasPhysicalNotch ? model.notchHeight : 0
        switch model.mode {
        case .hidden:
            return model.hasPhysicalNotch ? model.notchHeight : 36
        case .compactWing:
            return model.hasPhysicalNotch ? model.notchHeight : 36
        case .toast:
            return topClearance + 66
        case .expanded:
            return topClearance + 126
        }
    }

    private var isShown: Bool {
        model.mode != .hidden
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                // Pure matte black shell fusing seamlessly with the physical MacBook Pro Notch
                NotchPillShape(
                    topCornerRadius: model.hasPhysicalNotch ? 0 : 18,
                    bottomCornerRadius: model.mode == .compactWing ? 14 : 24
                )
                .fill(Color.black)
                .overlay(
                    NotchPillShape(
                        topCornerRadius: model.hasPhysicalNotch ? 0 : 18,
                        bottomCornerRadius: model.mode == .compactWing ? 14 : 24
                    )
                    .stroke(Color.white.opacity(model.mode == .compactWing ? 0.08 : 0.14), lineWidth: 0.75)
                )
                .shadow(
                    color: .black.opacity(model.mode == .compactWing ? 0.25 : 0.55),
                    radius: model.mode == .compactWing ? 6 : 18,
                    x: 0,
                    y: model.mode == .compactWing ? 2 : 8
                )

                contentForMode
            }
            .frame(width: pillWidth, height: pillHeight)
            .opacity(isShown ? 1.0 : 0.0)
            .scaleEffect(isShown ? 1.0 : 0.92, anchor: .top)
            .animation(.spring(response: 0.34, dampingFraction: 0.80), value: model.mode)
            .onHover { hovering in
                model.isHovering = hovering
                onHoverChanged(hovering)
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder
    private var contentForMode: some View {
        switch model.mode {
        case .hidden:
            EmptyView()

        case .compactWing:
            compactWingContent

        case .toast(let toast):
            VStack(spacing: 0) {
                if model.hasPhysicalNotch {
                    Spacer().frame(height: model.notchHeight)
                }
                toastContent(toast)
                    .padding(.horizontal, 16)
                    .frame(height: 66)
            }

        case .expanded:
            VStack(spacing: 0) {
                if model.hasPhysicalNotch {
                    Spacer().frame(height: model.notchHeight)
                }
                expandedPlayerContent
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .frame(height: 126)
            }
        }
    }

    // MARK: - Compact Wings Flanking the MacBook Notch

    private var compactWingContent: some View {
        HStack(spacing: 0) {
            if model.hasPhysicalNotch {
                // Left wing: mini album artwork
                artworkThumb
                    .frame(width: 24, height: 24)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .frame(width: 42, height: model.notchHeight)

                // Center: sits cleanly behind the physical camera Notch
                Spacer().frame(width: model.notchWidth)

                // Right wing: live animated crimson equalizer bars
                NotchEqualizerBars(isAnimating: playbackState.isPlaying)
                    .frame(width: 42, height: model.notchHeight)
            } else {
                HStack(spacing: 8) {
                    artworkThumb
                        .frame(width: 22, height: 22)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    Text(playbackState.title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    NotchEqualizerBars(isAnimating: playbackState.isPlaying)
                }
                .padding(.horizontal, 10)
                .frame(height: 36)
            }
        }
    }

    // MARK: - Brief Toast Below the Notch

    @ViewBuilder
    private func toastContent(_ toast: DynamicHUDToast) -> some View {
        switch toast {
        case .track(let title, let artist):
            HStack(spacing: 12) {
                artworkThumb
                    .frame(width: 42, height: 42)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(artist)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.65))
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                NotchEqualizerBars(isAnimating: playbackState.isPlaying)
            }
            .contentShape(Rectangle())
            .onTapGesture { onOpenMain() }

        case .volume(let percent, let isMuted):
            HStack(spacing: 12) {
                Image(systemName: volumeIcon(percent: percent, isMuted: isMuted))
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 24)

                GeometryReader { geo in
                    let ratio = isMuted ? 0 : min(max(percent / 100.0, 0), 1)
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(0.18))
                            .frame(height: 6)
                        Capsule()
                            .fill(YTMTheme.red)
                            .frame(width: max(0, geo.size.width * ratio), height: 6)
                    }
                    .frame(maxHeight: .infinity)
                }
                .frame(height: 16)

                Text(isMuted ? "Muted" : "\(Int(round(percent)))%")
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.75))
                    .frame(width: 46, alignment: .trailing)
            }

        case .notice(let icon, let title, let subtitle):
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(YTMTheme.red.opacity(0.22))
                        .frame(width: 36, height: 36)
                    Image(systemName: icon)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(YTMTheme.redSoft)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.65))
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 0)
            }
        }
    }

    // MARK: - Expanded Hover Dynamic Island Media Player

    private var expandedPlayerContent: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                artworkThumb
                    .frame(width: 56, height: 56)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .shadow(color: .black.opacity(0.4), radius: 6, x: 0, y: 2)
                    .onTapGesture { onOpenMain() }

                VStack(alignment: .leading, spacing: 3) {
                    Text(playbackState.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(playbackState.artist)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.65))
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                HStack(spacing: 6) {
                    Button(action: onPrevious) {
                        Image(systemName: "backward.fill")
                            .font(.system(size: 14))
                            .frame(width: 26, height: 26)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)

                    Button(action: onPlayPause) {
                        ZStack {
                            Circle()
                                .fill(YTMTheme.red)
                                .frame(width: 30, height: 30)
                            Image(systemName: playbackState.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(.white)
                                .offset(x: playbackState.isPlaying ? 0 : 1)
                        }
                        .contentShape(Circle())
                    }
                    .buttonStyle(.plain)

                    Button(action: onNext) {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 14))
                            .frame(width: 26, height: 26)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)

                    Button(action: onToggleLike) {
                        Image(systemName: playbackState.likeStatus == .like ? "hand.thumbsup.fill" : "hand.thumbsup")
                            .font(.system(size: 13))
                            .foregroundStyle(playbackState.likeStatus == .like ? YTMTheme.red : .white.opacity(0.7))
                            .frame(width: 26, height: 26)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                }
                .foregroundStyle(.white)
            }

            // Interactive Scrubber (isolated clock observer — compact/toast HUD never re-renders on ticks)
            YTMScrubberBar(
                clock: playbackState.clock,
                barHeight: 4.5,
                trackColor: Color.white.opacity(0.18),
                timeColor: Color.white.opacity(0.55),
                centerActionTitle: "Open App",
                onCenterAction: onOpenMain,
                onSeek: onSeek
            )
        }
    }

    @ViewBuilder
    private var artworkThumb: some View {
        if let art = playbackState.artworkImage {
            Image(nsImage: art)
                .resizable()
                .scaledToFill()
        } else {
            ZStack {
                YTMTheme.artworkPlaceholderGradient
                Image(systemName: "music.note")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
            }
        }
    }

    private func volumeIcon(percent: Double, isMuted: Bool) -> String {
        if isMuted || percent <= 0 { return "speaker.slash.fill" }
        if percent < 35 { return "speaker.wave.1.fill" }
        if percent < 70 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }
}

private struct NotchPillShape: Shape {
    var topCornerRadius: CGFloat
    var bottomCornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let tr = min(topCornerRadius, rect.width / 2, rect.height / 2)
        let br = min(bottomCornerRadius, rect.width / 2, rect.height / 2)

        path.move(to: CGPoint(x: rect.minX + tr, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - tr, y: rect.minY))
        if tr > 0 {
            path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + tr), control: CGPoint(x: rect.maxX, y: rect.minY))
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - br))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - br, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + br, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - br), control: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + tr))
        if tr > 0 {
            path.addQuadCurve(to: CGPoint(x: rect.minX + tr, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        }
        path.closeSubpath()
        return path
    }
}

private struct NotchEqualizerBars: View {
    let isAnimating: Bool
    @State private var phase: Bool = false

    var body: some View {
        HStack(spacing: 2.5) {
            bar(height: isAnimating ? (phase ? 14 : 5) : 4)
            bar(height: isAnimating ? (phase ? 6 : 16) : 7)
            bar(height: isAnimating ? (phase ? 13 : 5) : 4)
        }
        .frame(width: 16, height: 18)
        .onAppear { syncAnimation(isAnimating) }
        .onChange(of: isAnimating) { _, active in
            syncAnimation(active)
        }
    }

    private func syncAnimation(_ active: Bool) {
        if active {
            withAnimation(.easeInOut(duration: 0.42).repeatForever(autoreverses: true)) {
                phase = true
            }
        } else {
            withAnimation(.easeOut(duration: 0.18)) {
                phase = false
            }
        }
    }

    private func bar(height: CGFloat) -> some View {
        Capsule()
            .fill(YTMTheme.red)
            .frame(width: 2.8, height: height)
    }
}
