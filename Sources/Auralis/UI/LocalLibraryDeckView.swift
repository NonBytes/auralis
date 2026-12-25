import SwiftUI
import UniformTypeIdentifiers

struct LocalLibraryDeckView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var player: LocalLosslessPlayerService
    @ObservedObject var playbackState: PlaybackState
    @ObservedObject var settings: AppSettings
    @ObservedObject var peqStore: PEQStore
    @ObservedObject var dspService: NativeAudioDSPService

    let onTogglePEQ: () -> Void
    let onToggleLyrics: () -> Void
    let onToggleCinema: () -> Void
    let onToggleStats: () -> Void

    @State private var isDropTargeted: Bool = false
    @State private var showWatchedFoldersPopover: Bool = false
    @State private var showNewPlaylistPopover: Bool = false
    @State private var newPlaylistName: String = ""
    @State private var renamingPlaylistID: UUID? = nil
    @State private var editingTrack: LocalAudioTrack? = nil
    @State private var editTitle: String = ""
    @State private var editArtist: String = ""
    @State private var editAlbum: String = ""
    @State private var draggingPlaylistKey: String? = nil

    private var isDark: Bool { colorScheme == .dark }
    private var hiResAmber: Color { MusicSource.localFiles.accentColor }
    private var accentFg: Color { MusicSource.localFiles.accentForegroundColor }

    private var localDSPStatusOverride: (label: String, color: Color) {
        let outName = dspService.currentOutputDeviceName
        if let t = player.currentTrack {
            if player.bitPerfectEnabled {
                return ("Bit-Perfect Bypass · \(t.formattedSampleRate) → \(outName)", hiResAmber)
            }
            return ("Direct-to-DSP Active · \(t.formattedSampleRate) → \(outName)", YTMTheme.green)
        }
        return player.bitPerfectEnabled
            ? ("Bit-Perfect Ready → \(outName)", hiResAmber)
            : ("Direct-to-DSP Ready → \(outName)", YTMTheme.green)
    }

    var body: some View {
        ZStack {
            // Subtle ambient artwork backdrop (matches Spotify & Apple Music decks!)
            ambientBackdrop

            VStack(spacing: 14) {
                headerBar
                    .padding(.horizontal, 24)
                    .padding(.top, 16)

                HStack(alignment: .top, spacing: 18) {
                    nowPlayingColumn
                        .frame(width: 368)
                        .frame(minHeight: 0, maxHeight: .infinity)

                    libraryColumn
                        .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                }
                .padding(.horizontal, 24)
                .frame(minHeight: 0, maxHeight: .infinity)

                DSPQuickStatusBarView(
                    settings: settings,
                    peqStore: peqStore,
                    dspService: dspService,
                    playbackState: playbackState,
                    onOpenPEQ: onTogglePEQ,
                    statusOverride: localDSPStatusOverride
                )
                .padding(.horizontal, 24)
                .padding(.bottom, 22)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()

            if isDropTargeted {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(hiResAmber, style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
                    .background(hiResAmber.opacity(0.08).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous)))
                    .overlay(
                        VStack(spacing: 10) {
                            Image(systemName: "opticaldisc.fill")
                                .font(.system(size: 46, weight: .semibold))
                                .foregroundStyle(hiResAmber)
                            Text("Drop Lossless Files or Folders")
                                .font(.system(size: 18, weight: .bold))
                            Text("FLAC · ALAC · WAV · AIFF · M4A · MP3")
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    )
                    .padding(18)
                    .allowsHitTesting(false)
            }
        }
        .onAppear {
            if settings.activeMusicSource == .localFiles {
                dspService.isExternalDeckSpectrumVisible = true
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
        .tint(hiResAmber)
    }

    private var ambientBackdrop: some View {
        GeometryReader { geo in
            ZStack {
                YTMTheme.canvas(colorScheme)

                if let art = player.currentArtwork {
                    Image(nsImage: AmbientBackdropCache.blurredImage(for: art))
                        .resizable()
                        .interpolation(.medium)
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .opacity(isDark ? 0.24 : 0.13)
                        .clipped()
                } else {
                    RadialGradient(
                        colors: [
                            hiResAmber.opacity(isDark ? 0.14 : 0.08),
                            hiResAmber.opacity(isDark ? 0.06 : 0.03),
                            Color.clear
                        ],
                        center: .topLeading,
                        startRadius: 40,
                        endRadius: max(geo.size.width, geo.size.height) * 0.72
                    )
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .ignoresSafeArea()
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                Circle()
                    .fill(hiResAmber)
                    .frame(width: 9, height: 9)
                Text(player.bitPerfectEnabled ? "Bit-Perfect Bypass" : "Direct-to-DSP")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(player.bitPerfectEnabled ? hiResAmber : YTMTheme.green)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2.5)
                    .background(Color.primary.opacity(0.07))
                    .clipShape(Capsule())
            }

            if let msg = player.lastStatusMessage, !msg.isEmpty {
                Text(msg)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                TextField("Filter library…", text: $player.searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .frame(width: 170)
                if !player.searchQuery.isEmpty {
                    Button { player.searchQuery = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(YTMTheme.card(colorScheme))
            .clipShape(Capsule())
            .overlay(Capsule().stroke(YTMTheme.cardBorder(colorScheme), lineWidth: 1))

            YTMPillButton(title: "Add Files / Folder", icon: "plus", isAccent: true, accentColor: hiResAmber, accentForeground: accentFg, height: 28) {
                player.pickAndAddFiles()
            }

            if !player.tracks.isEmpty {
                YTMPillIconButton(icon: "trash", isDestructive: true, size: 28, help: "Clear Local Library") {
                    player.clearLibrary()
                }
            }
        }
    }

    // MARK: - Left Column: Now Playing + Signal Path

    private var nowPlayingColumn: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 14) {
                YTMCard(padding: 18) {
                    VStack(spacing: 14) {
                        Group {
                        if let art = player.currentArtwork {
                            Image(nsImage: art)
                                .resizable()
                                .scaledToFill()
                        } else {
                            ZStack {
                                LinearGradient(
                                    colors: [hiResAmber.opacity(0.62), YTMTheme.red.opacity(0.58)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                                VStack(spacing: 8) {
                                    Image(systemName: "opticaldisc.fill")
                                        .font(.system(size: 68, weight: .semibold))
                                        .foregroundStyle(.white.opacity(0.94))
                                    if let t = player.currentTrack {
                                        Text(t.codecLabel)
                                            .font(.system(size: 11, weight: .heavy, design: .rounded))
                                            .foregroundStyle(.white.opacity(0.88))
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 3)
                                            .background(Color.black.opacity(0.22))
                                            .clipShape(Capsule())
                                    }
                                }
                            }
                        }
                    }
                    .frame(width: 248, height: 248)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(Color.primary.opacity(isDark ? 0.14 : 0.08), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(isDark ? 0.45 : 0.18), radius: 18, x: 0, y: 8)

                    VStack(spacing: 4) {
                        Text(player.currentTrack?.title ?? "No Track Selected")
                            .font(.system(size: 18, weight: .bold))
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                        Text(player.currentTrack?.artist ?? "Drop FLAC, ALAC, WAV, AIFF, M4A or MP3")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        if let track = player.currentTrack {
                            if !track.album.isEmpty {
                                Text(track.album)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary.opacity(0.8))
                                    .lineLimit(1)
                            }
                            HStack(spacing: 6) {
                                if track.isHiRes {
                                    Text("HI-RES")
                                        .font(.system(size: 9, weight: .heavy, design: .rounded))
                                        .foregroundStyle(.black)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1.5)
                                        .background(hiResAmber)
                                        .clipShape(Capsule())
                                }
                                if track.isMQA == true {
                                    Text("MQA")
                                        .font(.system(size: 8.5, weight: .heavy, design: .monospaced))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1.5)
                                        .background(Color.blue)
                                        .clipShape(Capsule())
                                        .help("MQA metadata detected — enable Bit-Perfect Bypass + Exclusive DAC Hog Mode for external MQA DAC passthrough")
                                }
                                Text(track.formatBadge)
                                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.top, 2)
                        }
                    }

                    YTMScrubberBar(
                        clock: playbackState.clock,
                        barHeight: 4.5,
                        fillColor: hiResAmber,
                        showKnobOnScrub: true,
                        onSeek: { player.seek(to: $0) }
                    )

                    // Transport row
                    HStack(spacing: 16) {
                        Button { player.toggleShuffle() } label: {
                            Image(systemName: "shuffle")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(player.shuffleEnabled ? hiResAmber : .secondary)
                        }
                        .buttonStyle(.plain)

                        Button { player.previousTrack() } label: {
                            Image(systemName: "backward.fill")
                                .font(.system(size: 16.5))
                                .frame(width: 28, height: 28)
                        }
                        .buttonStyle(.plain)

                        Button { player.playPause() } label: {
                            ZStack {
                                Circle()
                                    .fill(hiResAmber)
                                    .frame(width: 46, height: 46)
                                    .shadow(color: hiResAmber.opacity(0.32), radius: 10, x: 0, y: 3)
                                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 18, weight: .bold))
                                    .foregroundStyle(accentFg)
                                    .offset(x: player.isPlaying ? 0 : 1.5)
                            }
                        }
                        .buttonStyle(.plain)

                        Button { player.nextTrack() } label: {
                            Image(systemName: "forward.fill")
                                .font(.system(size: 16.5))
                                .frame(width: 28, height: 28)
                        }
                        .buttonStyle(.plain)

                        Button { player.cycleRepeatMode() } label: {
                            Image(systemName: player.repeatMode.iconName)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(player.repeatMode != .off ? hiResAmber : .secondary)
                        }
                        .buttonStyle(.plain)
                    }

                    // Volume row
                    HStack(spacing: 8) {
                        Button { player.toggleMute() } label: {
                            Image(systemName: (player.isMuted && !player.bitPerfectEnabled) ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .disabled(player.bitPerfectEnabled)

                        YTMSlimSlider(
                            value: Binding(
                                get: { player.bitPerfectEnabled ? 100 : (player.isMuted ? 0 : player.volume) },
                                set: { player.setVolume($0) }
                            ),
                            range: 0...100,
                            accentColor: hiResAmber
                        )
                        .disabled(player.bitPerfectEnabled)
                        .opacity(player.bitPerfectEnabled ? 0.45 : 1.0)

                        Text(player.bitPerfectEnabled ? "100%" : "\(Int(round(player.isMuted ? 0 : player.volume)))%")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(width: 34, alignment: .trailing)
                    }

                    Divider().opacity(0.35)

                    // Flush-aligned Audiophile Mode Switches
                    VStack(spacing: 8) {
                        alignedToggleRow(
                            title: "Bit-Perfect Bypass",
                            subtitle: "Unity gain · no EQ or limiter",
                            isOn: $player.bitPerfectEnabled
                        )
                        alignedToggleRow(
                            title: "Auto-Match DAC Sample Rate",
                            subtitle: "Follow native track clock",
                            isOn: $player.autoSampleRateEnabled
                        )
                        alignedToggleRow(
                            title: "Gapless Playback",
                            subtitle: "Seamless 0 ms same-rate albums",
                            isOn: $player.gaplessEnabled
                        )
                        alignedToggleRow(
                            title: player.isHogModeActive ? "Exclusive DAC (Locked)" : "Exclusive DAC (Hog Mode)",
                            subtitle: "Block macOS alerts on DAC output",
                            isOn: $player.exclusiveHogModeEnabled
                        )

                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("ReplayGain 2.0")
                                    .font(.system(size: 11, weight: .semibold))
                                Text(player.bitPerfectEnabled ? "Bypassed in Bit-Perfect" : "Lossless tag leveling")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            YTMSegmentedPill(
                                items: ReplayGainMode.allCases.map {
                                    YTMSegmentedItem(id: $0, label: $0.label, icon: nil)
                                },
                                selection: $player.replayGainMode,
                                height: 22
                            )
                            .frame(width: 142)
                            .disabled(player.bitPerfectEnabled)
                            .opacity(player.bitPerfectEnabled ? 0.45 : 1.0)
                        }

                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("DSD Gain")
                                    .font(.system(size: 11, weight: .semibold))
                                Text("SACD level for .dsf/.dff → PCM")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            YTMSegmentedPill(
                                items: DSDGainMode.allCases.map {
                                    YTMSegmentedItem(id: $0, label: $0.label, icon: nil)
                                },
                                selection: $player.dsdGainMode,
                                height: 22
                            )
                            .frame(width: 142)
                        }
                    }

                    HStack(spacing: 6) {
                        YTMPillButton(title: "Lyrics", icon: "quote.bubble", isAccent: settings.isLyricsActive, accentColor: hiResAmber, accentForeground: accentFg, height: 24, action: onToggleLyrics)
                        YTMPillButton(title: "Cinema", icon: "sparkles.tv", isAccent: settings.isCinemaActive, accentColor: hiResAmber, accentForeground: accentFg, height: 24, action: onToggleCinema)
                        YTMPillButton(title: "Stats", icon: "chart.bar.fill", height: 24, action: onToggleStats)
                        if let t = player.currentTrack {
                            YTMPillIconButton(icon: "folder", size: 24, help: "Reveal in Finder") {
                                player.revealTrackInFinder(t)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity)
            }

            // Signal Path Card (Audiophile Chain)
            signalPathCard

            // Card 1: Live Output Levels (Stereo Peak Meter)
            liveOutputLevelsCard

            // Card 2: Library Overview & Quick File Actions
            libraryOverviewCard
            }
            .padding(.bottom, 4)
        }
    }

    private func alignedToggleRow(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
        }
    }

    private var signalPathCard: some View {
        YTMCard(padding: 14) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 6) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(player.bitPerfectEnabled ? hiResAmber : YTMTheme.green)
                    Text("Signal Path")
                        .font(.system(size: 11.5, weight: .bold))
                    Spacer()
                    Text(player.bitPerfectEnabled ? "LOSSLESS BIT-PERFECT" : "64-BIT ENHANCED")
                        .font(.system(size: 8.5, weight: .heavy, design: .monospaced))
                        .foregroundStyle(player.bitPerfectEnabled ? hiResAmber : YTMTheme.green)
                }

                signalStep(
                    color: hiResAmber,
                    label: "Source",
                    value: player.currentTrack.map { "\($0.formatBadge) · \($0.channels == 1 ? "Mono" : "Stereo")" } ?? "Waiting for local file"
                )
                signalStep(
                    color: player.bitPerfectEnabled ? hiResAmber : YTMTheme.red,
                    label: "Engine",
                    value: player.bitPerfectEnabled
                        ? "Direct Bypass (Unity 0.0 dB)"
                        : (peqStore.isEnabled ? "Direct DSP · \(peqStore.activeProfile.name)" : "Direct DSP · Flat")
                        + (settings.spatialAudioMode != .off ? " · \(settings.spatialAudioMode.displayName)" : "")
                )
                signalStep(
                    color: YTMTheme.green,
                    label: "Output",
                    value: dspService.currentOutputDeviceName
                )
            }
        }
    }

    private var liveOutputLevelsCard: some View {
        YTMCard(padding: 14) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 6) {
                    Image(systemName: "chart.bar.xaxis")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(player.bitPerfectEnabled ? hiResAmber : YTMTheme.red)
                    Text("Live Output Levels")
                        .font(.system(size: 11.5, weight: .bold))
                    Spacer()
                    if dspService.meter.isClipping {
                        Text("CLIP")
                            .font(.system(size: 8.5, weight: .heavy, design: .monospaced))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(YTMTheme.red)
                            .clipShape(Capsule())
                    } else {
                        let gr = dspService.meter.gainReductionDB
                        Text(player.bitPerfectEnabled ? "UNITY 0.0 dB" : (gr < 0.05 ? "GR 0.0 dB" : String(format: "GR -%.1f dB", gr)))
                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }

                LocalStereoLevelMeter(meter: dspService.meter, accent: player.bitPerfectEnabled ? hiResAmber : YTMTheme.green)

                HStack {
                    Text("-48")
                    Spacer()
                    Text("-24")
                    Spacer()
                    Text("-12")
                    Spacer()
                    Text("-6")
                    Spacer()
                    Text("-3")
                    Spacer()
                    Text("0 dB")
                }
                .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary.opacity(0.65))
                .padding(.leading, 17)
                .padding(.trailing, 38)
                .padding(.top, -3)

                TidalMiniSpectrumTelemetry(
                    meter: dspService.meter,
                    accent: player.bitPerfectEnabled ? hiResAmber : YTMTheme.green
                )
            }
        }
    }

    private var libraryOverviewCard: some View {
        YTMCard(padding: 14) {
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 6) {
                    Image(systemName: "opticaldisc")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(hiResAmber)
                    Text("Library Overview")
                        .font(.system(size: 11.5, weight: .bold))
                    Spacer()
                }

                HStack(spacing: 8) {
                    miniStatBox(label: "LIBRARY", value: "\(player.tracks.count) \(player.tracks.count == 1 ? "Track" : "Tracks")")
                    miniStatBox(label: "HI-RES", value: "\(player.cachedHiResCount)")
                    miniStatBox(label: "DURATION", value: ListeningStatsService.formatDurationLong(player.cachedTotalDuration))
                }

                if !player.tracks.isEmpty {
                    formatBreakdownBar
                }

                HStack(spacing: 8) {
                    let peqActive = peqStore.isEnabled && !player.bitPerfectEnabled
                    Button(action: onTogglePEQ) {
                        HStack(spacing: 5) {
                            Image(systemName: "slider.horizontal.3")
                                .font(.system(size: 11, weight: .semibold))
                            Text("PEQ Studio")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .foregroundStyle(peqActive ? accentFg : .primary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 28)
                        .background(peqActive ? hiResAmber : Color.primary.opacity(0.07))
                        .clipShape(Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        player.pickAndAddFiles()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "plus")
                                .font(.system(size: 11, weight: .semibold))
                            Text("Add Music")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 28)
                        .background(Color.primary.opacity(0.07))
                        .clipShape(Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }

                HStack(spacing: 6) {
                    Button {
                        let panel = NSOpenPanel()
                        panel.allowedContentTypes = [UTType(filenameExtension: "m3u8") ?? .plainText, UTType(filenameExtension: "m3u") ?? .plainText]
                        panel.allowsMultipleSelection = false
                        if panel.runModal() == .OK, let url = panel.url {
                            player.importM3U8(from: url)
                        }
                    } label: {
                        Label("Import .m3u8", systemImage: "square.and.arrow.down")
                            .font(.system(size: 10, weight: .medium))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                            .frame(height: 24)
                            .background(Color.primary.opacity(0.055))
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        let panel = NSSavePanel()
                        panel.allowedContentTypes = [UTType(filenameExtension: "m3u8") ?? .plainText]
                        let label = player.activePlaylist?.name ?? player.selectedSmartPlaylist?.label
                        let safe = (label ?? "Auralis-Playlist")
                            .replacingOccurrences(of: "/", with: "-")
                            .replacingOccurrences(of: ":", with: "-")
                        panel.nameFieldStringValue = "\(safe).m3u8"
                        if panel.runModal() == .OK, let url = panel.url {
                            _ = player.exportM3U8(to: url, onlyActiveView: label != nil)
                        }
                    } label: {
                        Label("Export .m3u8", systemImage: "square.and.arrow.up")
                            .font(.system(size: 10, weight: .medium))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                            .frame(height: 24)
                            .background(Color.primary.opacity(0.055))
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(player.tracks.isEmpty)
                    .opacity(player.tracks.isEmpty ? 0.45 : 1.0)
                }

                HStack(spacing: 6) {
                    Button {
                        let panel = NSOpenPanel()
                        panel.allowedContentTypes = [UTType(filenameExtension: "cue") ?? .plainText]
                        panel.allowsMultipleSelection = true
                        if panel.runModal() == .OK {
                            player.addURLs(panel.urls, autoPlayFirst: player.currentTrack == nil)
                        }
                    } label: {
                        Label("Import .cue", systemImage: "list.bullet.rectangle")
                            .font(.system(size: 10, weight: .medium))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                            .frame(height: 24)
                            .background(Color.primary.opacity(0.055))
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        showWatchedFoldersPopover.toggle()
                    } label: {
                        Label(
                            player.watchedFolders.isEmpty ? "Watched" : "Watched (\(player.watchedFolders.count))",
                            systemImage: player.watchedFolders.isEmpty ? "folder.badge.gearshape" : "eye.fill"
                        )
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(player.watchedFolders.isEmpty ? Color.primary : hiResAmber)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .frame(height: 24)
                        .background(player.watchedFolders.isEmpty ? Color.primary.opacity(0.055) : hiResAmber.opacity(0.14))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: $showWatchedFoldersPopover, arrowEdge: .top) {
                        watchedFoldersPopover
                    }
                }

                Spacer(minLength: 0)

                if let t = player.currentTrack {
                    Button {
                        player.revealTrackInFinder(t)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "folder.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(hiResAmber)
                            Text((t.filePath as NSString).abbreviatingWithTildeInPath)
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 4)
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(.secondary.opacity(0.7))
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(Color.primary.opacity(isDark ? 0.05 : 0.04))
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help("Click to reveal file in Finder")
                }
            }
        }
    }

    private var watchedFoldersPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Watched Music Folders")
                        .font(.system(size: 12.5, weight: .bold))
                    Text("Auto-imports new FLAC, DSD, WAV, ALAC & .cue files")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button { player.pickAndAddWatchedFolder() } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(hiResAmber)
                }
                .buttonStyle(.plain)
                .help("Add folder to watch")
            }

            if player.watchedFolders.isEmpty {
                Text("No watched folders yet. Click + to monitor a folder automatically.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
            } else {
                ForEach(player.watchedFolders, id: \.self) { path in
                    HStack(spacing: 6) {
                        Image(systemName: "folder.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(hiResAmber)
                        Text((path as NSString).abbreviatingWithTildeInPath)
                            .font(.system(size: 10, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button {
                            player.removeWatchedFolder(path)
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Stop watching folder")
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.primary.opacity(0.05))
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
            }

            HStack {
                Spacer()
                YTMPillButton(title: "Rescan Now", icon: "arrow.clockwise", height: 24) {
                    player.rescanWatchedFolders(silent: false)
                }
                .disabled(player.watchedFolders.isEmpty)
                .opacity(player.watchedFolders.isEmpty ? 0.45 : 1.0)
            }
        }
        .padding(12)
        .frame(width: 310)
    }

    private var formatBreakdownBar: some View {
        let total = max(1, player.tracks.count)
        let counts = player.cachedFormatBreakdown
        let palette: [Color] = [hiResAmber, YTMTheme.red, YTMTheme.green, .blue, .purple]

        return VStack(alignment: .leading, spacing: 5) {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(Array(counts.enumerated()), id: \.element.codec) { idx, item in
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(palette[idx % palette.count])
                            .frame(width: max(8, geo.size.width * CGFloat(item.count) / CGFloat(total)))
                    }
                }
            }
            .frame(height: 6)

            HStack(spacing: 10) {
                ForEach(Array(counts.prefix(4).enumerated()), id: \.element.codec) { idx, item in
                    HStack(spacing: 4) {
                        Circle()
                            .fill(palette[idx % palette.count])
                            .frame(width: 6, height: 6)
                        Text("\(item.codec) \(item.percent)%")
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(isDark ? 0.04 : 0.03))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func miniStatBox(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 8.5, weight: .bold))
                .foregroundStyle(.secondary.opacity(0.8))
            Text(value)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(isDark ? 0.05 : 0.04))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func signalStep(color: Color, label: String, value: String) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(color)
                .frame(width: 6.5, height: 6.5)
            Text(label)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .leading)
            Text(value)
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
    }

    // MARK: - Right Column: Library + Live Visualizer + File Inspector

    private var libraryColumn: some View {
        YTMCard(padding: 0) {
            VStack(spacing: 0) {
                if !player.tracks.isEmpty {
                    // Library summary & format filter bar
                    HStack(spacing: 8) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 5) {
                                ForEach(player.cachedFormatFilters, id: \.self) { chip in
                                    let selected = player.selectedFormatFilter == chip
                                    Button {
                                        player.selectedFormatFilter = chip
                                    } label: {
                                        Text(chip)
                                            .font(.system(size: 10.5, weight: selected ? .bold : .medium))
                                            .foregroundStyle(selected ? accentFg : .primary.opacity(0.8))
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 4)
                                            .background(selected ? hiResAmber : Color.primary.opacity(0.06))
                                            .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        Spacer(minLength: 6)

                        Menu {
                            Button {
                                player.selectedPlaylistID = nil
                                player.selectedSmartPlaylist = nil
                            } label: {
                                if player.selectedPlaylistID == nil && player.selectedSmartPlaylist == nil {
                                    Label("All Library Tracks", systemImage: "checkmark")
                                } else {
                                    Text("All Library Tracks")
                                }
                            }
                            Divider()
                            Section("Smart Playlists") {
                                ForEach(LocalSmartPlaylist.allCases) { smart in
                                    Button {
                                        player.selectedSmartPlaylist = smart
                                    } label: {
                                        if player.selectedSmartPlaylist == smart {
                                            Label(smart.label, systemImage: "checkmark")
                                        } else {
                                            Label(smart.label, systemImage: smart.iconName)
                                        }
                                    }
                                }
                            }
                            if !player.playlists.isEmpty {
                                Divider()
                                Section("My Playlists") {
                                    ForEach(player.playlists) { pl in
                                        Button {
                                            player.selectedPlaylistID = pl.id
                                        } label: {
                                            if player.selectedPlaylistID == pl.id {
                                                Label("\(pl.name) (\(pl.trackKeys.count))", systemImage: "checkmark")
                                            } else {
                                                Text("\(pl.name) (\(pl.trackKeys.count))")
                                            }
                                        }
                                    }
                                }
                            }
                            Divider()
                            Button {
                                renamingPlaylistID = nil
                                newPlaylistName = ""
                                showNewPlaylistPopover = true
                            } label: {
                                Label("New Playlist…", systemImage: "plus")
                            }
                            if let active = player.activePlaylist {
                                Button {
                                    renamingPlaylistID = active.id
                                    newPlaylistName = active.name
                                    showNewPlaylistPopover = true
                                } label: {
                                    Label("Rename \"\(active.name)\"…", systemImage: "pencil")
                                }
                                Button(role: .destructive) {
                                    player.deletePlaylist(id: active.id)
                                } label: {
                                    Label("Delete \"\(active.name)\"", systemImage: "trash")
                                }
                            }
                        } label: {
                            let plActive = (player.activePlaylist != nil || player.selectedSmartPlaylist != nil)
                            HStack(spacing: 4) {
                                Image(systemName: player.selectedSmartPlaylist?.iconName ?? "music.note.list")
                                    .font(.system(size: 10, weight: .semibold))
                                Text(player.activePlaylist?.name ?? player.selectedSmartPlaylist?.label ?? "Playlists")
                                    .font(.system(size: 10, weight: .semibold))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(plActive ? accentFg : .primary)
                            .padding(.horizontal, 8)
                            .frame(height: 22)
                            .background(plActive ? hiResAmber : Color.primary.opacity(0.065))
                            .clipShape(Capsule())
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .popover(isPresented: $showNewPlaylistPopover, arrowEdge: .bottom) {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(renamingPlaylistID == nil ? "New Local Playlist" : "Rename Playlist")
                                    .font(.system(size: 12, weight: .bold))
                                TextField("Playlist name", text: $newPlaylistName)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 200)
                                    .onSubmit {
                                        if let rid = renamingPlaylistID {
                                            player.renamePlaylist(id: rid, name: newPlaylistName)
                                        } else if let created = player.createPlaylist(name: newPlaylistName) {
                                            player.selectedPlaylistID = created.id
                                        }
                                        showNewPlaylistPopover = false
                                    }
                                HStack {
                                    Spacer()
                                    Button("Cancel") { showNewPlaylistPopover = false }
                                        .buttonStyle(.plain)
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                    YTMPillButton(title: renamingPlaylistID == nil ? "Create" : "Save", icon: nil, isAccent: true, accentColor: hiResAmber, accentForeground: accentFg, height: 24) {
                                        if let rid = renamingPlaylistID {
                                            player.renamePlaylist(id: rid, name: newPlaylistName)
                                        } else if let created = player.createPlaylist(name: newPlaylistName) {
                                            player.selectedPlaylistID = created.id
                                        }
                                        showNewPlaylistPopover = false
                                    }
                                }
                            }
                            .padding(12)
                        }

                        if player.activePlaylist != nil || player.selectedSmartPlaylist != nil {
                            YTMPillButton(title: "Play", icon: "play.fill", isAccent: true, accentColor: hiResAmber, accentForeground: accentFg, height: 22) {
                                player.playFilteredTracks(shuffle: false)
                            }
                            YTMPillIconButton(icon: "shuffle", size: 22, help: "Shuffle playlist") {
                                player.playFilteredTracks(shuffle: true)
                            }
                        }

                        YTMPillButton(
                            title: player.isScanningReplayGain ? "Scanning…" : "Scan LUFS",
                            icon: "waveform.badge.magnifyingglass",
                            height: 22
                        ) {
                            player.scanMissingReplayGain(targetLUFS: settings.loudnessTargetLUFS.lufs)
                        }
                        .disabled(player.isScanningReplayGain || player.tracks.isEmpty)
                        .opacity((player.isScanningReplayGain || player.tracks.isEmpty) ? 0.45 : 1.0)
                        .help("Compute real EBU R128 / ITU-R BS.1770-4 LUFS & Peak ReplayGain tags for tracks missing tags")

                        YTMSegmentedPill(
                            items: LocalLibraryViewMode.allCases.map {
                                YTMSegmentedItem(id: $0, label: $0.label, icon: nil)
                            },
                            selection: $player.libraryViewMode,
                            height: 22
                        )
                        .frame(width: 112)

                        Text("\(player.tracks.count) \(player.tracks.count == 1 ? "track" : "tracks") · \(ListeningStatsService.formatDurationLong(player.cachedTotalDuration))")
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .fixedSize()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    Divider().opacity(0.35)

                    if player.libraryViewMode == .tracks {
                        // Table header
                        HStack(spacing: 10) {
                            Text("#")
                                .frame(width: 24, alignment: .center)
                            Text("TITLE / ARTIST")
                            Spacer()
                            Text("FORMAT")
                                .frame(width: 150, alignment: .trailing)
                            Text("TIME")
                                .frame(width: 46, alignment: .trailing)
                            Spacer().frame(width: 64)
                        }
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(.secondary.opacity(0.8))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 7)

                        Divider().opacity(0.28)
                    }
                }

                let items = player.filteredTracks
                if player.tracks.isEmpty {
                    emptyLibraryView
                } else if items.isEmpty {
                    Text("No tracks match your filter")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if player.libraryViewMode == .albums {
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 155, maximum: 210), spacing: 12)], spacing: 12) {
                            ForEach(player.cachedAlbums) { album in
                                albumCard(album)
                            }
                        }
                        .padding(14)
                    }
                    .frame(maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { idx, track in
                                trackRow(index: idx + 1, track: track)
                            }
                        }
                        .padding(10)
                    }
                    .frame(maxHeight: .infinity)
                }

                // Bottom visual anchor: Drop Hint + File Details + Unobstructed Live Spectrum
                if !player.tracks.isEmpty {
                    Divider().opacity(0.3)
                    bottomInspectorAndVisualizer
                }
            }
        }
    }

    private func trackRow(index: Int, track: LocalAudioTrack) -> some View {
        let isCurrent = player.currentTrack?.id == track.id
        return HStack(spacing: 10) {
            Button {
                player.playTrack(id: track.id)
            } label: {
                HStack(spacing: 10) {
                    Group {
                        if isCurrent {
                            Image(systemName: player.isPlaying ? "speaker.wave.2.fill" : "pause.fill")
                                .font(.system(size: 11.5, weight: .bold))
                                .foregroundStyle(hiResAmber)
                        } else {
                            Text("\(index)")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 24, alignment: .center)

                    VStack(alignment: .leading, spacing: 1.5) {
                        Text(track.title)
                            .font(.system(size: 12.5, weight: isCurrent ? .bold : .semibold))
                            .foregroundStyle(isCurrent ? hiResAmber : .primary)
                            .lineLimit(1)
                        Text(track.album.isEmpty ? track.artist : "\(track.artist) · \(track.album)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 6)

                    HStack(spacing: 5) {
                        if let cueNum = track.cueTrackNumber, track.isCueTrack {
                            Text(String(format: "CUE %02d", cueNum))
                                .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(hiResAmber)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(hiResAmber.opacity(0.14))
                                .clipShape(Capsule())
                        }
                        if track.isHiRes {
                            Text("HI-RES")
                                .font(.system(size: 8.5, weight: .heavy))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(hiResAmber)
                                .clipShape(Capsule())
                        }
                        Text(track.formatBadge)
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    .frame(width: 150, alignment: .trailing)

                    Text(track.formattedDuration)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(width: 46, alignment: .trailing)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            HStack(spacing: 2) {
                let fav = player.isFavorite(track)
                Button { player.toggleFavorite(track) } label: {
                    Image(systemName: fav ? "star.fill" : "star")
                        .font(.system(size: 10.5))
                        .foregroundStyle(fav ? hiResAmber : .secondary.opacity(0.55))
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .help(fav ? "Remove from Favorites" : "Add to Favorites")

                if let activePL = player.activePlaylist {
                    Button { player.moveTrack(inPlaylist: activePL.id, key: track.dedupKey, by: -1) } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.secondary.opacity(0.75))
                            .frame(width: 18, height: 20)
                    }
                    .buttonStyle(.plain)
                    .help("Move up in playlist")
                    Button { player.moveTrack(inPlaylist: activePL.id, key: track.dedupKey, by: 1) } label: {
                        Image(systemName: "arrow.down")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.secondary.opacity(0.75))
                            .frame(width: 18, height: 20)
                    }
                    .buttonStyle(.plain)
                    .help("Move down in playlist")
                } else if !player.playlists.isEmpty {
                    Menu {
                        ForEach(player.playlists) { pl in
                            Button(pl.name) {
                                player.addTrack(track, toPlaylist: pl.id)
                            }
                        }
                    } label: {
                        Image(systemName: "text.badge.plus")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary.opacity(0.7))
                            .frame(width: 20, height: 20)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .frame(width: 20, height: 20)
                    .help("Add to playlist")
                }

                Button {
                    editingTrack = track
                    editTitle = track.title
                    editArtist = track.artist
                    editAlbum = track.album
                } label: {
                    Image(systemName: "pencil")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary.opacity(0.75))
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .help("Edit title, artist, album or custom artwork")
                .popover(isPresented: Binding(
                    get: { editingTrack?.id == track.id },
                    set: { if !$0 { editingTrack = nil } }
                ), arrowEdge: .leading) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Edit Track Info")
                            .font(.system(size: 12, weight: .bold))
                        TextField("Title", text: $editTitle)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 230)
                        TextField("Artist", text: $editArtist)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 230)
                        TextField("Album", text: $editAlbum)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 230)
                        HStack(spacing: 6) {
                            YTMPillButton(title: "Cover…", icon: "photo", height: 22) {
                                let panel = NSOpenPanel()
                                panel.allowedContentTypes = [.png, .jpeg, .image]
                                panel.allowsMultipleSelection = false
                                if panel.runModal() == .OK, let u = panel.url {
                                    player.setCustomArtwork(forTrackID: track.id, from: u)
                                }
                            }
                            if track.customArtworkPath != nil {
                                Button("Reset") {
                                    player.clearCustomArtwork(forTrackID: track.id)
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                            }
                            Spacer()
                            YTMPillButton(title: "Save", icon: nil, isAccent: true, accentColor: hiResAmber, accentForeground: accentFg, height: 22) {
                                player.updateTrackMetadata(id: track.id, title: editTitle, artist: editArtist, album: editAlbum)
                                editingTrack = nil
                            }
                        }
                    }
                    .padding(12)
                }

                Button { player.revealTrackInFinder(track) } label: {
                    Image(systemName: "folder")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary.opacity(0.75))
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .help("Reveal in Finder")

                Button {
                    if let activePL = player.activePlaylist {
                        player.removeTrack(key: track.dedupKey, fromPlaylist: activePL.id)
                    } else {
                        player.removeTrack(id: track.id)
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary.opacity(0.7))
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .help(player.activePlaylist != nil ? "Remove from playlist" : "Remove from library")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .background(isCurrent ? hiResAmber.opacity(0.12) : (index % 2 == 0 ? Color.primary.opacity(0.02) : Color.clear))
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .onDrag {
            guard player.activePlaylist != nil else { return NSItemProvider() }
            draggingPlaylistKey = track.dedupKey
            return NSItemProvider(object: track.dedupKey as NSString)
        }
        .onDrop(of: [.plainText], isTargeted: nil) { providers in
            guard let activePL = player.activePlaylist,
                  let fromKey = draggingPlaylistKey,
                  let provider = providers.first else {
                draggingPlaylistKey = nil
                return false
            }
            // Validate dropped payload matches our in-flight playlist drag key so unrelated text drops are ignored.
            _ = provider.loadObject(ofClass: NSString.self) { obj, _ in
                let dropped = obj as? String
                Task { @MainActor in
                    defer { draggingPlaylistKey = nil }
                    guard dropped == fromKey else { return }
                    player.moveTrack(inPlaylist: activePL.id, fromKey: fromKey, toKey: track.dedupKey)
                }
            }
            return true
        }
    }

    private func albumCard(_ album: LocalAlbumGroup) -> some View {
        Button {
            if let first = album.tracks.first {
                player.playTrack(id: first.id)
            }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                AlbumCoverThumbnail(
                    url: album.representativeURL,
                    customArtworkPath: album.tracks.first(where: { $0.customArtworkPath != nil })?.customArtworkPath,
                    accent: hiResAmber
                )
                    .frame(height: 126)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(album.title)
                            .font(.system(size: 12, weight: .bold))
                            .lineLimit(1)
                        if album.isHiRes {
                            Text("HR")
                                .font(.system(size: 7.5, weight: .heavy))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(hiResAmber)
                                .clipShape(Capsule())
                        }
                    }
                    Text("\(album.artist) · \(album.tracks.count) tracks")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(10)
            .background(Color.primary.opacity(isDark ? 0.05 : 0.035))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.primary.opacity(0.06), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private var bottomInspectorAndVisualizer: some View {
        VStack(spacing: 12) {
            if player.tracks.count <= 6 {
                HStack(spacing: 8) {
                    Image(systemName: "plus.circle.dashed")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(hiResAmber)
                    Text("Drag & drop more FLAC, ALAC, WAV, AIFF, M4A, or MP3 files/folders anywhere here")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Button("Browse…") { player.pickAndAddFiles() }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(hiResAmber)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(isDark ? 0.14 : 0.10), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                )
                .padding(.horizontal, 14)
                .padding(.top, 12)
            }

            if let t = player.currentTrack {
                // Track technical spec strip
                HStack(spacing: 10) {
                    specTile(title: "CODEC", value: t.codecLabel)
                    specTile(title: "BIT DEPTH", value: t.bitDepth > 0 ? "\(t.bitDepth)-bit" : "Lossy")
                    specTile(title: "SAMPLE RATE", value: t.formattedSampleRate)
                    specTile(title: "EST. BITRATE", value: t.estimatedBitrateLabel)
                    specTile(title: "FILE SIZE", value: t.fileSizeLabel)
                    specTile(title: "CHANNELS", value: t.channels == 1 ? "Mono" : "Stereo (2.0)")
                }
                .padding(.horizontal, 14)
                .padding(.top, player.tracks.count <= 6 ? 0 : 12)
            }

            // Unobstructed full-width Live 64-bit FFT spectrum visualizer
            LocalDeckSpectrumVisualizer(meter: dspService.meter, accent: hiResAmber)
                .frame(height: 118)
                .padding(.horizontal, 14)
                .padding(.bottom, 12)
                .allowsHitTesting(false)
        }
        .background(Color.primary.opacity(isDark ? 0.025 : 0.015))
    }

    private func specTile(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 8.5, weight: .bold))
                .foregroundStyle(.secondary.opacity(0.8))
            Text(value)
                .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.primary.opacity(isDark ? 0.05 : 0.04))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var emptyLibraryView: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(hiResAmber.opacity(0.14))
                    .frame(width: 72, height: 72)
                Image(systemName: "opticaldisc.fill")
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(hiResAmber)
            }
            Text("Your Local Lossless Library is empty")
                .font(.system(size: 17, weight: .bold))
            Text("Drag & drop FLAC, ALAC, WAV, AIFF, M4A, or MP3 files/folders here — or click Add Files / Folder.")
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
            YTMPillButton(title: "Add Files / Folder", icon: "folder.badge.plus", isAccent: true, accentColor: hiResAmber, accentForeground: accentFg, height: 32) {
                player.pickAndAddFiles()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        var collected: [URL] = []
        let group = DispatchGroup()
        let lock = NSLock()
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    lock.lock()
                    collected.append(url)
                    lock.unlock()
                } else if let url = item as? URL {
                    lock.lock()
                    collected.append(url)
                    lock.unlock()
                }
            }
        }
        group.notify(queue: .main) {
            if !collected.isEmpty {
                player.addURLs(collected, autoPlayFirst: player.currentTrack == nil)
            }
        }
        return true
    }
}

private struct LocalDeckSpectrumVisualizer: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var meter: DSPMeterState
    let accent: Color

    var body: some View {
        Canvas { context, size in
            let bins = meter.spectrumBins
            let count = bins.count
            guard count >= 2, size.width > 0, size.height > 0 else { return }

            let barSpacing: CGFloat = 4
            let totalSpacing = barSpacing * CGFloat(count - 1)
            let barWidth = max(2, (size.width - totalSpacing) / CGFloat(count))
            let maxBarHeight = size.height * 0.90
            let cornerRadius = min(2.5, barWidth / 2)
            let color = accent.opacity(colorScheme == .dark ? 0.34 : 0.24)

            var bars = Path()
            for i in 0..<count {
                let level = CGFloat(min(max(bins[i], 0), 1))
                let h = max(3, level * maxBarHeight)
                let x = CGFloat(i) * (barWidth + barSpacing)
                let rect = CGRect(x: x, y: size.height - h, width: barWidth, height: h)
                bars.addRoundedRect(in: rect, cornerSize: CGSize(width: cornerRadius, height: cornerRadius))
            }
            context.fill(bars, with: .color(color))
        }
    }
}

private struct AlbumCoverThumbnail: View {
    let url: URL?
    var customArtworkPath: String? = nil
    let accent: Color
    @State private var image: NSImage? = nil

    var body: some View {
        ZStack {
            if let img = image {
                Image(nsImage: img)
                    .resizable()
                    .scaledToFill()
            } else {
                LinearGradient(
                    colors: [accent.opacity(0.45), Color.primary.opacity(0.14)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Image(systemName: "opticaldisc.fill")
                    .font(.system(size: 38))
                    .foregroundStyle(.white.opacity(0.85))
            }
        }
        .task(id: "\(url?.path ?? "")|\(customArtworkPath ?? "")") {
            if let customArtworkPath, !customArtworkPath.isEmpty {
                if let cached = LocalArtworkFallback.cachedCustomArtwork(path: customArtworkPath) {
                    image = cached
                    return
                }
                let loaded = await Task.detached(priority: .utility) {
                    LocalArtworkFallback.loadCustomArtwork(path: customArtworkPath, maxPixelDimension: 512)
                }.value
                if !Task.isCancelled, let loaded {
                    image = loaded
                    return
                }
            }
            guard let url else { image = nil; return }
            if let cached = LocalArtworkFallback.cachedFolderArtwork(for: url) {
                image = cached
                return
            }
            let loaded = await Task.detached(priority: .utility) {
                LocalArtworkFallback.loadFolderArtwork(for: url)
            }.value
            if !Task.isCancelled {
                image = loaded
            }
        }
    }
}

struct LocalStereoLevelMeter: View {
    @ObservedObject var meter: DSPMeterState
    let accent: Color

    var body: some View {
        VStack(spacing: 6) {
            meterRow(channel: "L", level: CGFloat(min(max(meter.levelL, 0), 1)))
            meterRow(channel: "R", level: CGFloat(min(max(meter.levelR, 0), 1)))
        }
    }

    private func meterRow(channel: String, level: CGFloat) -> some View {
        HStack(spacing: 7) {
            Text(channel)
                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 10, alignment: .leading)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.08))
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [accent.opacity(0.85), level > 0.90 ? YTMTheme.red : accent],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: max(4, geo.size.width * level))
                }
            }
            .frame(height: 7)

            let db = level > 0.0005 ? max(-60, 20.0 * log10(Double(level))) : -60.0
            let dbRounded = abs(db) < 0.5 ? 0 : Int(round(db))
            Text(level > 0.0005 ? (dbRounded == 0 ? "0" : String(format: "%+d", dbRounded)) : "-∞")
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 30, alignment: .trailing)
        }
    }
}
