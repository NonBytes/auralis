import SwiftUI

/// Native Hi-Fi Control Deck displayed in the Main Window when Spotify or Apple Music is selected.
/// Connects our full 64-bit CoreAudio DSP (PEQ, AutoEQ, Spatial Audio, Crossfeed, Tube Warmth),
/// Output Switcher, Lyrics, Cinema Mode, and Stats directly to Spotify.app or Apple Music.app.
struct ExternalSourceDeckView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var playbackState: PlaybackState
    @ObservedObject var settings: AppSettings
    @ObservedObject var peqStore: PEQStore
    @ObservedObject var dspService: NativeAudioDSPService
    @ObservedObject var externalBridge: ExternalPlayerBridge

    let onPlayPause: () -> Void
    let onNext: () -> Void
    let onPrevious: () -> Void
    let onSeek: (Double) -> Void
    let onSetVolume: (Double) -> Void
    let onToggleMute: () -> Void
    let onTogglePEQ: () -> Void
    let onToggleLyrics: () -> Void
    let onToggleCinema: () -> Void
    let onToggleStats: () -> Void
    let onShareCard: () -> Void

    private var source: MusicSource { settings.activeMusicSource }
    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        ZStack {
            ExternalDeckAmbientBackdrop(artwork: playbackState.artworkImage, colorScheme: colorScheme)

            ExternalDeckSpectrumVisualizer(meter: dspService.meter)
                .frame(height: 220)
                .padding(.bottom, 86)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .allowsHitTesting(false)

            VStack(spacing: 18) {
                // Top Source Header & Isolated Quick Search Bar
                HStack(spacing: 10) {
                    HStack(spacing: 7) {
                        Circle()
                            .fill(source.accentColor)
                            .frame(width: 9, height: 9)
                        Text(source.displayName)
                            .font(.system(size: 13.5, weight: .bold))
                            .lineLimit(1)
                            .frame(width: 86, alignment: .leading)
                        Text(externalBridge.isTargetAppRunning ? "Connected" : "Not Running")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(externalBridge.isTargetAppRunning ? YTMTheme.green : .secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.07))
                            .clipShape(Capsule())
                            .fixedSize()
                    }

                    Spacer(minLength: 10)

                    ExternalDeckSearchBar(source: source, externalBridge: externalBridge)

                    Button {
                        externalBridge.openTargetApp()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.up.forward.app")
                                .font(.system(size: 11, weight: .semibold))
                            Text("Open \(source.displayName)")
                                .font(.system(size: 11.5, weight: .semibold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(.white)
                        .frame(width: 152, height: 28)
                        .background(YTMTheme.red)
                        .clipShape(Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 24)
                .padding(.top, 16)

                Spacer(minLength: 0)

                if !externalBridge.isTargetAppRunning {
                    notRunningCard
                } else {
                    nowPlayingStage
                }

                Spacer(minLength: 0)

                // Bottom 64-bit CoreAudio DSP & Quick Actions Card
                DSPQuickStatusBarView(
                    settings: settings,
                    peqStore: peqStore,
                    dspService: dspService,
                    onOpenPEQ: onTogglePEQ
                )
                .padding(.horizontal, 24)
                .padding(.bottom, 22)
            }
        }
        .tint(YTMTheme.red)
    }

    private var notRunningCard: some View {
        YTMCard(padding: 28) {
            VStack(spacing: 14) {
                ZStack {
                    Circle()
                        .fill(source.accentColor.opacity(0.16))
                        .frame(width: 64, height: 64)
                    Image(systemName: source.iconName)
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(source.accentColor)
                }

                Text("\(source.displayName) isn’t open yet")
                    .font(.system(size: 18, weight: .bold))

                Text("Launch \(source.displayName) to play tracks with full native quality while routing its audio through our 64-bit Parametric EQ, Spatial Audio, AutoEQ, Synced Lyrics, Notch HUD & Cinema Mode.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 440)

                HStack(spacing: 10) {
                    YTMPillButton(title: "Launch \(source.displayName)", icon: "play.fill", isAccent: true, height: 32) {
                        externalBridge.openTargetApp()
                    }
                    YTMPillButton(title: "Refresh Status", icon: "arrow.clockwise", height: 32) {
                        externalBridge.refreshStateNow()
                    }
                }
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: 540)
    }

    private var nowPlayingStage: some View {
        VStack(spacing: 18) {
            // Artwork
            Group {
                if let art = playbackState.artworkImage {
                    Image(nsImage: art)
                        .resizable()
                        .scaledToFill()
                } else {
                    ZStack {
                        YTMTheme.artworkPlaceholderGradient
                        Image(systemName: source.iconName)
                            .font(.system(size: 52, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.9))
                    }
                }
            }
            .frame(width: 230, height: 230)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(Color.primary.opacity(isDark ? 0.14 : 0.08), lineWidth: 1)
            )
            .shadow(color: .black.opacity(isDark ? 0.5 : 0.2), radius: 22, x: 0, y: 10)

            // Track Metadata
            VStack(spacing: 4) {
                Text(playbackState.title)
                    .font(.system(size: 22, weight: .bold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)

                Text(playbackState.artist)
                    .font(.system(size: 14.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                if !playbackState.album.isEmpty {
                    Text(playbackState.album)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary.opacity(0.75))
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: 520)

            // Isolated Scrubber Bar
            YTMScrubberBar(
                clock: playbackState.clock,
                barHeight: 5,
                showKnobOnScrub: true,
                onSeek: onSeek
            )
            .frame(maxWidth: 460)

            // Transport & Volume Controls
            HStack(spacing: 20) {
                Button(action: onPrevious) {
                    Image(systemName: "backward.fill")
                        .font(.system(size: 17))
                        .frame(width: 36, height: 36)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Previous Track")

                Button(action: onPlayPause) {
                    ZStack {
                        Circle()
                            .fill(YTMTheme.red)
                            .frame(width: 48, height: 48)
                            .shadow(color: YTMTheme.red.opacity(0.35), radius: 10, x: 0, y: 3)
                        Image(systemName: playbackState.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 19, weight: .bold))
                            .foregroundStyle(.white)
                            .offset(x: playbackState.isPlaying ? 0 : 1.5)
                    }
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(playbackState.isPlaying ? "Pause" : "Play")

                Button(action: onNext) {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 17))
                        .frame(width: 36, height: 36)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Next Track")

                Divider().frame(height: 20)

                HStack(spacing: 8) {
                    Button(action: onToggleMute) {
                        Image(systemName: playbackState.isMuted || playbackState.volume <= 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .frame(width: 24, height: 24)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(playbackState.isMuted ? "Unmute" : "Mute")

                    YTMSlimSlider(
                        value: Binding(
                            get: { playbackState.isMuted ? 0 : playbackState.volume },
                            set: { onSetVolume($0) }
                        ),
                        range: 0...100
                    )
                    .frame(width: 110)

                    Text("\(Int(round(playbackState.isMuted ? 0 : playbackState.volume)))%")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(width: 34, alignment: .trailing)
                }
            }

            // Quick Studio Actions
            HStack(spacing: 8) {
                YTMPillButton(title: "PEQ Studio", icon: "slider.horizontal.3", isAccent: peqStore.isEnabled, height: 28, action: onTogglePEQ)
                YTMPillButton(title: "Lyrics", icon: "quote.bubble", isAccent: settings.isLyricsActive, height: 28, action: onToggleLyrics)
                YTMPillButton(title: "Cinema Mode", icon: "sparkles.tv", isAccent: settings.isCinemaActive, height: 28, action: onToggleCinema)
                YTMPillButton(title: "Stats", icon: "chart.bar.fill", height: 28, action: onToggleStats)
                YTMPillButton(title: "Share Card", icon: "square.and.arrow.up", height: 28, action: onShareCard)
            }
        }
        .padding(.horizontal, 24)
    }
}

/// Shared 64-bit CoreAudio DSP quick status & control bar displayed at the bottom of
/// YouTube Music, Spotify, and Apple Music windows for consistent 1-click DSP access.
struct DSPQuickStatusBarView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var peqStore: PEQStore
    @ObservedObject var dspService: NativeAudioDSPService
    let onOpenPEQ: () -> Void
    var statusOverride: (label: String, color: Color)? = nil

    private var scopeLabel: String {
        switch settings.dspAudioScope {
        case .systemWide:
            return "All Mac"
        case .selectedApps:
            let extra = settings.customAudioApps.count
            return extra > 0 ? "Apps (4+\(extra))" : "Apps (4)"
        }
    }

    var body: some View {
        YTMCard(padding: 10) {
            HStack(spacing: 10) {
                Button {
                    if case .permissionRequired = dspService.status {
                        NSApp.sendAction(#selector(AppDelegate.menuOpenPermissions), to: nil, from: nil)
                    } else {
                        onOpenPEQ()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(
                                statusOverride?.color ?? (
                                    dspService.status.isHealthyActive
                                        ? YTMTheme.green
                                        : (dspService.status == .permissionRequired ? YTMTheme.red : (dspService.status == .bypassed ? Color.secondary.opacity(0.45) : .orange))
                                )
                            )
                            .frame(width: 8, height: 8)
                        Text(statusOverride?.label ?? dspService.status.label)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle((statusOverride == nil && dspService.status == .permissionRequired) ? YTMTheme.red : .primary)
                            .lineLimit(1)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(
                    dspService.status == .permissionRequired
                        ? "Click to review & grant System Audio Recording permission"
                        : "Open Audio & Parametric EQ Studio (⇧⌘E)"
                )

                Spacer(minLength: 6)

                YTMToggleChip(
                    title: peqStore.isEnabled ? "PEQ: \(peqStore.activeProfile.name)" : "PEQ OFF",
                    icon: "waveform",
                    isOn: $peqStore.isEnabled
                )

                Button {
                    settings.spatialAudioMode = settings.spatialAudioMode.next
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "person.spatialaudio.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text("Spatial: \(settings.spatialAudioMode.displayName)")
                            .font(.system(size: 11, weight: settings.spatialAudioMode != .off ? .semibold : .medium))
                    }
                    .foregroundStyle(settings.spatialAudioMode != .off ? .white : .primary)
                    .padding(.horizontal, 10)
                    .frame(height: 24)
                    .background(settings.spatialAudioMode != .off ? YTMTheme.red : Color.primary.opacity(0.065))
                    .clipShape(Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Cycle 64-bit Binaural Spatial Audio (Off → Studio → Cinema → Concert)")

                Button {
                    settings.dspAudioScope = (settings.dspAudioScope == .systemWide) ? .selectedApps : .systemWide
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: settings.dspAudioScope.iconName)
                            .font(.system(size: 10, weight: .semibold))
                        Text(scopeLabel)
                            .font(.system(size: 10.5, weight: settings.dspAudioScope == .systemWide ? .semibold : .medium))
                    }
                    .foregroundStyle(settings.dspAudioScope == .systemWide ? .white : .primary)
                    .padding(.horizontal, 9)
                    .frame(height: 24)
                    .background(settings.dspAudioScope == .systemWide ? YTMTheme.red : Color.primary.opacity(0.065))
                    .clipShape(Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(settings.dspAudioScope == .systemWide
                      ? "All Mac Audio DSP ON — click to switch to Selected Apps"
                      : "Selected Apps DSP — click to enable All Mac Audio (System-Wide)")

                Menu {
                    ForEach(dspService.availableOutputDevices) { dev in
                        Button {
                            _ = dspService.setDefaultOutputDevice(uid: dev.uid)
                        } label: {
                            if dev.uid == dspService.currentOutputDeviceUID {
                                Label(dev.name, systemImage: "checkmark")
                            } else {
                                Text(dev.name)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "headphones")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(YTMTheme.red)
                        Text(dspService.currentOutputDeviceName)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8.5))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 24)
                    .background(Color.primary.opacity(0.065))
                    .clipShape(Capsule())
                    .contentShape(Capsule())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize(horizontal: true, vertical: false)
                .help("Switch macOS Audio Output Device")
            }
        }
    }
}

/// Docked container hosting the shared DSP status bar below the YouTube Music WKWebView
/// at the exact same horizontal & bottom inset (24pt / 22pt) as Spotify & Apple Music for zero-jump tab switching.
struct YTMDSPBottomBarContainer: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var settings: AppSettings
    @ObservedObject var peqStore: PEQStore
    @ObservedObject var dspService: NativeAudioDSPService
    let onOpenPEQ: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Divider().opacity(0.35)
            Spacer(minLength: 0)
            DSPQuickStatusBarView(
                settings: settings,
                peqStore: peqStore,
                dspService: dspService,
                onOpenPEQ: onOpenPEQ
            )
            .padding(.horizontal, 24)
            .padding(.bottom, 22)
        }
        .background(YTMTheme.canvas(colorScheme))
        .tint(YTMTheme.red)
    }
}

/// Isolated pre-blurred ambient backdrop: plays a smooth fade on normal switches,
/// and immediately kills animations during rapid switching so spam-clicking stays instant.
private struct ExternalDeckAmbientBackdrop: View {
    let artwork: NSImage?
    let colorScheme: ColorScheme

    @State private var displayedBlurred: NSImage?
    @State private var displayedKey: ObjectIdentifier?
    @State private var clearTask: Task<Void, Never>?
    @State private var lastChangeAt: Date = .distantPast
    @State private var fadeOpacity: Double = 1.0

    var body: some View {
        GeometryReader { geo in
            ZStack {
                YTMTheme.canvas(colorScheme)

                if let art = displayedBlurred {
                    Image(nsImage: art)
                        .resizable()
                        .interpolation(.medium)
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .opacity((colorScheme == .dark ? 0.26 : 0.14) * fadeOpacity)
                        .clipped()
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .ignoresSafeArea()
        .onAppear {
            if let art = artwork {
                displayedKey = ObjectIdentifier(art)
                displayedBlurred = AmbientBackdropCache.blurredImage(for: art)
                fadeOpacity = 1.0
            }
        }
        .onChange(of: artwork.map { ObjectIdentifier($0) }) { _, newKey in
            clearTask?.cancel()
            clearTask = nil
            let now = Date()
            let isRapid = now.timeIntervalSince(lastChangeAt) < 0.32
            lastChangeAt = now

            if let nextArt = artwork, let key = newKey {
                let blurred = AmbientBackdropCache.blurredImage(for: nextArt)
                if isRapid {
                    // Kill animation immediately when switching rapidly
                    var tx = Transaction(animation: nil)
                    tx.disablesAnimations = true
                    withTransaction(tx) {
                        displayedKey = key
                        displayedBlurred = blurred
                        fadeOpacity = 1.0
                    }
                } else {
                    displayedKey = key
                    displayedBlurred = blurred
                    fadeOpacity = 0.35
                    withAnimation(.easeOut(duration: 0.24)) {
                        fadeOpacity = 1.0
                    }
                }
            } else {
                clearTask = Task {
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    guard !Task.isCancelled else { return }
                    var tx = Transaction(animation: nil)
                    tx.disablesAnimations = true
                    withTransaction(tx) {
                        displayedKey = nil
                        displayedBlurred = nil
                    }
                }
            }
        }
    }
}

/// Large ambient bar visualizer filling the empty space below the Now Playing card, driven by the
/// same 64-bit CoreAudio spectrum analyzer that powers PEQ Studio's live graph.
private struct ExternalDeckSpectrumVisualizer: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var meter: DSPMeterState

    var body: some View {
        Canvas { context, size in
            let bins = meter.spectrumBins
            let count = bins.count
            guard count >= 2, size.width > 0, size.height > 0 else { return }

            let barSpacing: CGFloat = 4
            let totalSpacing = barSpacing * CGFloat(count - 1)
            let barWidth = max(1.5, (size.width - totalSpacing) / CGFloat(count))
            let maxBarHeight = size.height * 0.92
            let cornerRadius = min(2, barWidth / 2)
            let barColor = YTMTheme.red.opacity(colorScheme == .dark ? 0.24 : 0.16)

            // Merge every bar into one Path so the frame costs a single fill call, not N.
            var bars = Path()
            for i in 0..<count {
                let level = CGFloat(min(max(bins[i], 0), 1))
                let barHeight = max(2, level * maxBarHeight)
                let x = CGFloat(i) * (barWidth + barSpacing)
                let rect = CGRect(x: x, y: size.height - barHeight, width: barWidth, height: barHeight)
                bars.addRoundedRect(in: rect, cornerSize: CGSize(width: cornerRadius, height: cornerRadius))
            }
            context.fill(bars, with: .color(barColor))
        }
        .mask(
            LinearGradient(
                colors: [.black.opacity(0), .black],
                startPoint: .top,
                endPoint: .init(x: 0.5, y: 0.35)
            )
        )
    }
}

/// Isolated search field + Apple Music Search Popover so keystrokes never re-render the main Now Playing stage.
private struct ExternalDeckSearchBar: View {
    @Environment(\.colorScheme) private var colorScheme
    let source: MusicSource
    @ObservedObject var externalBridge: ExternalPlayerBridge

    @State private var searchQuery: String = ""
    @State private var showSearchPopover: Bool = false

    var body: some View {
        HStack(spacing: 6) {
            Button {
                triggerSearch()
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 18)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)

            TextField("Search in \(source.displayName)…", text: $searchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .onSubmit {
                    triggerSearch()
                }

            if !searchQuery.isEmpty {
                Button {
                    searchQuery = ""
                    showSearchPopover = false
                    externalBridge.clearSearchResults()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary.opacity(0.75))
                        .frame(width: 18, height: 18)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .frame(width: 248, height: 28)
        .background(YTMTheme.card(colorScheme))
        .clipShape(Capsule())
        .overlay(Capsule().stroke(YTMTheme.cardBorder(colorScheme), lineWidth: 1))
        .popover(isPresented: $showSearchPopover, arrowEdge: .bottom) {
            appleMusicSearchPopover
        }
    }

    private func triggerSearch() {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if source == .appleMusic {
            showSearchPopover = true
            externalBridge.searchInTargetApp(trimmed)
        } else {
            externalBridge.searchInTargetApp(trimmed)
            searchQuery = ""
        }
    }

    private var appleMusicSearchPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(YTMTheme.red)
                Text("Apple Music Search")
                    .font(.system(size: 12.5, weight: .bold))
                if !externalBridge.lastSearchQuery.isEmpty {
                    Text("“\(externalBridge.lastSearchQuery)”")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if externalBridge.isSearching {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            Divider().opacity(0.45)

            if externalBridge.isSearching
                && externalBridge.searchResultsLibrary.isEmpty
                && externalBridge.searchResultsCatalog.isEmpty {
                VStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.regular)
                    Text("Searching Library & Apple Music Catalog…")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 30)
            } else if externalBridge.searchResultsLibrary.isEmpty
                        && externalBridge.searchResultsCatalog.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "music.note.list")
                        .font(.system(size: 22))
                        .foregroundStyle(.secondary.opacity(0.6))
                    Text("No results found")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text("Try another song title, artist, or album name.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        if !externalBridge.searchResultsLibrary.isEmpty {
                            Text("IN YOUR LIBRARY — INSTANT PLAY")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.top, 2)

                            ForEach(externalBridge.searchResultsLibrary) { item in
                                searchResultRow(item: item, isLibrary: true)
                            }
                        }

                        if !externalBridge.searchResultsCatalog.isEmpty {
                            Text("APPLE MUSIC CATALOG — OPEN IN MUSIC")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.top, externalBridge.searchResultsLibrary.isEmpty ? 2 : 8)

                            ForEach(externalBridge.searchResultsCatalog) { item in
                                searchResultRow(item: item, isLibrary: false)
                            }
                        }
                    }
                }
                .frame(maxHeight: 360)
            }

            Divider().opacity(0.45)

            HStack {
                Text("Library tracks play instantly • Catalog opens directly in Music")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 6)
                YTMPillButton(title: "Open Music", icon: "arrow.up.forward.app", height: 22) {
                    showSearchPopover = false
                    externalBridge.openTargetApp()
                }
            }
        }
        .padding(12)
        .frame(width: 380)
        .background(YTMTheme.canvas(colorScheme))
        .tint(YTMTheme.red)
    }

    private func searchResultRow(item: ExternalSearchResult, isLibrary: Bool) -> some View {
        Button {
            externalBridge.playOrOpenSearchResult(item)
            showSearchPopover = false
        } label: {
            HStack(spacing: 10) {
                Group {
                    if let artStr = item.artworkURL, let url = URL(string: artStr) {
                        AsyncImage(url: url) { phase in
                            switch phase {
                            case .success(let image):
                                image.resizable().scaledToFill()
                            default:
                                ZStack {
                                    Color.primary.opacity(0.08)
                                    Image(systemName: "music.note")
                                        .font(.system(size: 13))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    } else {
                        ZStack {
                            YTMTheme.red.opacity(0.14)
                            Image(systemName: isLibrary ? "play.fill" : "music.note")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(YTMTheme.red)
                        }
                    }
                }
                .frame(width: 36, height: 36)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(item.album.isEmpty ? item.artist : "\(item.artist) · \(item.album)")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                if !item.formattedDuration.isEmpty {
                    Text(item.formattedDuration)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                Image(systemName: isLibrary ? "play.circle.fill" : "arrow.up.forward.circle")
                    .font(.system(size: 15))
                    .foregroundStyle(isLibrary ? YTMTheme.red : .secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.04))
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
