import SwiftUI

struct CinemaView: View {
    @ObservedObject var playbackState: PlaybackState
    @ObservedObject var router: PlaybackRouter
    let lyricsService: LyricsService
    let dspService: NativeAudioDSPService
    @ObservedObject var abLoop: ABLoopService
    @ObservedObject var settings: AppSettings

    let onPlayPause: () -> Void
    let onNext: () -> Void
    let onPrevious: () -> Void
    let onSeek: (Double) -> Void
    let onToggleLike: () -> Void
    let onShareCard: () -> Void

    @State private var showLyricsColumn: Bool = true
    @State private var showVisualizer: Bool = true

    var body: some View {
        ZStack {
            // Deep Ambient Artwork Backdrop (constrained via GeometryReader so wide thumbnails never clip)
            GeometryReader { geo in
                ZStack {
                    Color(red: 0.04, green: 0.04, blue: 0.05)

                    if let art = playbackState.artworkImage {
                        Image(nsImage: AmbientBackdropCache.blurredImage(for: art, radius: 14.0))
                            .resizable()
                            .interpolation(.medium)
                            .scaledToFill()
                            .frame(width: geo.size.width * 1.15, height: geo.size.height * 1.15)
                            .saturation(1.35)
                            .opacity(0.48)
                            .animation(.easeInOut(duration: 0.6), value: playbackState.artworkURL)
                    } else {
                        YTMTheme.artworkPlaceholderGradient
                            .opacity(0.35)
                    }

                    LinearGradient(
                        colors: [Color.black.opacity(0.32), Color.black.opacity(0.72)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
            }
            .ignoresSafeArea()

            VStack(spacing: 0) {
                // Top Floating Toolbar (cleared past traffic lights)
                HStack(spacing: 8) {
                    Spacer()

                    if let loopLabel = abLoop.statusLabel {
                        HStack(spacing: 5) {
                            Image(systemName: "repeat")
                                .font(.system(size: 10, weight: .bold))
                            Text("Loop \(loopLabel)")
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .background(YTMTheme.red.opacity(0.88))
                        .clipShape(Capsule())
                    }

                    // Quick Spatial Audio cycler (Off → Studio → Cinema → Concert)
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            settings.spatialAudioMode = settings.spatialAudioMode.next
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "person.spatialaudio.fill")
                                .font(.system(size: 10, weight: .semibold))
                            Text(settings.spatialAudioMode == .off ? "Spatial" : "Spatial: \(settings.spatialAudioMode.displayName)")
                                .font(.system(size: 11, weight: settings.spatialAudioMode != .off ? .semibold : .medium))
                        }
                        .foregroundStyle(settings.spatialAudioMode != .off ? .white : .white.opacity(0.75))
                        .padding(.horizontal, 10)
                        .frame(height: 25)
                        .background(settings.spatialAudioMode != .off ? YTMTheme.red : Color.white.opacity(0.12))
                        .clipShape(Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Cycle 64-bit Spatial Audio (Off / Studio / Cinema / Concert)")

                    cinemaPillToggle(title: "Lyrics", icon: "quote.bubble", isOn: $showLyricsColumn)
                    if showLyricsColumn {
                        cinemaPillToggle(title: "Romaji", icon: "character.textbox", isOn: $settings.lyricsShowRomanization)
                    }
                    cinemaPillToggle(title: "RTA", icon: "waveform.path.ecg", isOn: $showVisualizer)

                    Button(action: onShareCard) {
                        HStack(spacing: 5) {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 10, weight: .semibold))
                            Text("Share")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 10)
                        .frame(height: 25)
                        .background(Color.white.opacity(0.12))
                        .clipShape(Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Create Shareable Track / Lyric Card")
                }
                .padding(.top, 14)
                .padding(.horizontal, 20)

                // Center Stage: Artwork + Controls | Synced Lyrics
                HStack(spacing: 36) {
                    leftArtworkDeck
                        .frame(maxWidth: showLyricsColumn ? 360 : 480)

                    if showLyricsColumn {
                        CinemaSyncedLyricsColumn(
                            lyricsService: lyricsService,
                            router: router,
                            showRomanization: settings.lyricsShowRomanization,
                            onSeek: onSeek
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .padding(.horizontal, 36)
                .padding(.top, 16)
                .padding(.bottom, 10)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                // Bottom Real-Time FFT Ambient Visualizer Bar (isolated 22Hz observer)
                if showVisualizer {
                    CinemaSpectrumVisualizerView(meter: dspService.meter)
                        .frame(height: 54)
                        .padding(.horizontal, 36)
                        .padding(.bottom, 18)
                }
            }
        }
        .tint(YTMTheme.red)
        .onAppear {
            lyricsService.setRomanizationEnabled(settings.lyricsShowRomanization)
        }
        .onChange(of: settings.lyricsShowRomanization) { _, val in
            lyricsService.setRomanizationEnabled(val)
        }
    }

    private var leftArtworkDeck: some View {
        VStack(spacing: 20) {
            Spacer(minLength: 0)

            // Large Album Art with Ambient Glow
            Group {
                if let art = playbackState.artworkImage {
                    Image(nsImage: art)
                        .resizable()
                        .scaledToFill()
                } else {
                    ZStack {
                        YTMTheme.artworkPlaceholderGradient
                        Image(systemName: "music.note")
                            .font(.system(size: 56, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.9))
                    }
                }
            }
            .frame(width: showLyricsColumn ? 270 : 320, height: showLyricsColumn ? 270 : 320)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(Color.white.opacity(0.14), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.55), radius: 28, x: 0, y: 14)

            // Track Metadata
            VStack(spacing: 5) {
                Text(playbackState.title)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)

                Text(playbackState.artist)
                    .font(.system(size: 14.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(1)

                if !playbackState.album.isEmpty {
                    Text(playbackState.album)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.45))
                        .lineLimit(1)
                }
            }

            // Isolated Scrubber Bar
            YTMScrubberBar(
                clock: playbackState.clock,
                barHeight: 5,
                trackColor: Color.white.opacity(0.18),
                timeColor: Color.white.opacity(0.60),
                showKnobOnScrub: true,
                onSeek: onSeek
            )

            // Transport Controls
            HStack(spacing: 18) {
                Button(action: onToggleLike) {
                    Image(systemName: playbackState.likeStatus == .like ? "hand.thumbsup.fill" : "hand.thumbsup")
                        .font(.system(size: 16))
                        .foregroundStyle(playbackState.likeStatus == .like ? YTMTheme.red : .white.opacity(0.7))
                        .frame(width: 34, height: 34)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)

                Button(action: onPrevious) {
                    Image(systemName: "backward.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)

                Button(action: onPlayPause) {
                    ZStack {
                        Circle()
                            .fill(YTMTheme.red)
                            .frame(width: 50, height: 50)
                            .shadow(color: YTMTheme.red.opacity(0.45), radius: 12, x: 0, y: 4)
                        Image(systemName: playbackState.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(.white)
                            .offset(x: playbackState.isPlaying ? 0 : 1.5)
                    }
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)

                Button(action: onNext) {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)

                Button {
                    abLoop.toggleOrAdvance()
                } label: {
                    Image(systemName: abLoop.isLooping ? "repeat.1" : "repeat")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(abLoop.pointA != nil ? YTMTheme.red : .white.opacity(0.7))
                        .frame(width: 34, height: 34)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Mark / Clear A-B Loop")
            }

            Spacer(minLength: 0)
        }
    }

    private func cinemaPillToggle(title: String, icon: String, isOn: Binding<Bool>) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.16)) {
                isOn.wrappedValue.toggle()
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: isOn.wrappedValue ? .semibold : .medium))
            }
            .foregroundStyle(isOn.wrappedValue ? .white : .white.opacity(0.75))
            .padding(.horizontal, 10)
            .frame(height: 25)
            .background(isOn.wrappedValue ? YTMTheme.red : Color.white.opacity(0.12))
            .clipShape(Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Isolated Cinema Lyrics Column

private struct CinemaSyncedLyricsColumn: View {
    @ObservedObject var lyricsService: LyricsService
    @ObservedObject var router: PlaybackRouter
    let showRomanization: Bool
    let onSeek: (Double) -> Void

    var body: some View {
        switch lyricsService.content {
        case .synced(let lines):
            if router.liveIsPlaying {
                TimelineView(.periodic(from: .now, by: 0.2)) { _ in
                    syncedLyricsContent(lines: lines, at: router.liveEstimatedPosition())
                }
            } else {
                syncedLyricsContent(lines: lines, at: router.liveEstimatedPosition())
            }
        case .plain(let text):
            ScrollView(showsIndicators: false) {
                Text(text)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(.white.opacity(0.82))
                    .lineSpacing(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 32)
            }
        case .loading:
            VStack(spacing: 10) {
                ProgressView().colorScheme(.dark)
                Text("Finding synced lyrics…")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.6))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        default:
            VStack(spacing: 10) {
                Image(systemName: "quote.bubble")
                    .font(.system(size: 32))
                    .foregroundStyle(.white.opacity(0.35))
                Text("No synced lyrics for this track")
                    .font(.system(size: 14))
                    .foregroundStyle(.white.opacity(0.55))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func syncedLyricsContent(lines: [LyricLine], at currentTime: Double) -> some View {
        let activeIndex = lyricsService.activeLineIndex(at: currentTime)
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 18) {
                    Spacer().frame(height: 60)
                    ForEach(lines) { line in
                        let idx = line.id
                        let isActive = (idx == activeIndex)
                        let isPast = (activeIndex != nil && idx < activeIndex!)
                        let romText = showRomanization ? lyricsService.romanizedLines[idx] : nil

                        Button {
                            onSeek(line.time)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(line.text)
                                    .font(.system(size: isActive ? 25 : 21, weight: isActive ? .bold : .semibold))
                                    .foregroundStyle(isActive ? Color.white : Color.white.opacity(isPast ? 0.28 : 0.48))

                                if let rom = romText, !rom.isEmpty {
                                    Text(rom)
                                        .font(.system(size: 14, weight: .regular))
                                        .foregroundStyle(isActive ? YTMTheme.redSoft : Color.white.opacity(isPast ? 0.22 : 0.38))
                                }
                            }
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .animation(.easeInOut(duration: 0.2), value: isActive)
                        }
                        .buttonStyle(.plain)
                        .id(line.id)
                    }
                    Spacer().frame(height: 120)
                }
                .padding(.vertical, 12)
            }
            .onChange(of: activeIndex) { _, newIdx in
                guard let idx = newIdx, lines.indices.contains(idx) else { return }
                withAnimation(.easeInOut(duration: 0.35)) {
                    proxy.scrollTo(lines[idx].id, anchor: .center)
                }
            }
        }
    }
}

// MARK: - Isolated 22 Hz Cinema Spectrum Visualizer

private struct CinemaSpectrumVisualizerView: View {
    @ObservedObject var meter: DSPMeterState

    var body: some View {
        Canvas { context, size in
            let bins = meter.spectrumBins
            let count = bins.count
            guard count >= 2 else { return }

            let barCount = 48
            let spacing: CGFloat = 4
            let barWidth = max(2, (size.width - CGFloat(barCount - 1) * spacing) / CGFloat(barCount))

            for i in 0..<barCount {
                let srcIdx = min(count - 1, Int(Double(i) / Double(barCount) * Double(count)))
                let level = CGFloat(min(max(bins[srcIdx], 0.03), 1.0))
                let barH = max(3, level * size.height)
                let x = CGFloat(i) * (barWidth + spacing)
                let y = size.height - barH

                let rect = CGRect(x: x, y: y, width: barWidth, height: barH)
                let path = Path(roundedRect: rect, cornerRadius: barWidth * 0.5)
                let grad = Gradient(colors: [YTMTheme.red, YTMTheme.redSoft.opacity(0.45)])
                context.fill(
                    path,
                    with: .linearGradient(grad, startPoint: CGPoint(x: x, y: y), endPoint: CGPoint(x: x, y: size.height))
                )
            }
        }
        .allowsHitTesting(false)
    }
}
