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
    let onOpenTidalPermissions: (() -> Void)?

    private var source: MusicSource { settings.activeMusicSource }
    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        ZStack {
            ExternalDeckAmbientBackdrop(artwork: playbackState.artworkImage, colorScheme: colorScheme)

            ExternalDeckSpectrumVisualizer(meter: dspService.meter, accent: source.accentColor)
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
                        .foregroundStyle(source.accentForegroundColor)
                        .frame(width: 152, height: 28)
                        .background(source.accentColor)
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

                if source == .tidal {
                    TidalAudiophilePanel(
                        playbackState: playbackState,
                        settings: settings,
                        peqStore: peqStore,
                        dspService: dspService,
                        externalBridge: externalBridge,
                        onOpenPermissions: onOpenTidalPermissions
                    )
                    .padding(.horizontal, 24)
                }

                Spacer(minLength: 0)

                // Bottom 64-bit CoreAudio DSP & Quick Actions Card
                DSPQuickStatusBarView(
                    settings: settings,
                    peqStore: peqStore,
                    dspService: dspService,
                    playbackState: playbackState,
                    onOpenPEQ: onTogglePEQ
                )
                .padding(.horizontal, 24)
                .padding(.bottom, 22)
            }
        }
        .tint(source.accentColor)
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

                if source == .tidal && externalBridge.tidalHelperName == nil {
                    VStack(spacing: 6) {
                        Text("Optional: enable Now Playing metadata & transport controls (no Accessibility permission needed)")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        HStack(spacing: 8) {
                            Text(TidalMediaBridge.installCommand)
                                .font(.system(size: 10.5, design: .monospaced))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color.primary.opacity(0.06))
                                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                            YTMPillButton(title: "Copy", icon: "doc.on.doc", height: 24) {
                                TidalMediaBridge.copyInstallCommand()
                            }
                        }
                    }
                    .padding(.top, 4)
                }

                HStack(spacing: 10) {
                    if externalBridge.isTargetAppInstalled {
                        YTMPillButton(title: "Launch \(source.displayName)", icon: "play.fill", isAccent: true, accentColor: source.accentColor, accentForeground: source.accentForegroundColor, height: 32) {
                            externalBridge.openTargetApp()
                        }
                    } else if source == .tidal, let dlURL = URL(string: "https://tidal.com/download") {
                        YTMPillButton(title: "Download TIDAL", icon: "arrow.down.circle.fill", isAccent: true, accentColor: source.accentColor, accentForeground: source.accentForegroundColor, height: 32) {
                            NSWorkspace.shared.open(dlURL)
                        }
                    }
                    YTMPillButton(title: "Refresh Status", icon: "arrow.clockwise", height: 32) {
                        externalBridge.refreshTidalHelper()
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
                fillColor: source.accentColor,
                showKnobOnScrub: true,
                onSeek: onSeek
            )
            .frame(maxWidth: 460)

            // Transport & Volume Controls
            HStack(spacing: source == .tidal ? 14 : 20) {
                if source == .tidal {
                    Button {
                        externalBridge.toggleTidalShuffle()
                    } label: {
                        Image(systemName: "shuffle")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(externalBridge.tidalShuffleOn ? source.accentColor : .secondary)
                            .frame(width: 28, height: 28)
                            .background(externalBridge.tidalShuffleOn ? source.accentColor.opacity(0.14) : Color.clear)
                            .clipShape(Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(externalBridge.tidalAccessibilityTrusted
                          ? "Toggle TIDAL Shuffle (via Playback menu)"
                          : "Click to grant Accessibility for TIDAL Shuffle control")
                    .accessibilityLabel("Toggle Shuffle")
                }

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
                            .fill(source.accentColor)
                            .frame(width: 48, height: 48)
                            .shadow(color: source.accentColor.opacity(0.35), radius: 10, x: 0, y: 3)
                        Image(systemName: playbackState.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 19, weight: .bold))
                            .foregroundStyle(source.accentForegroundColor)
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

                if source == .tidal {
                    Button {
                        externalBridge.toggleTidalRepeat()
                    } label: {
                        Image(systemName: "repeat")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(externalBridge.tidalRepeatOn ? source.accentColor : .secondary)
                            .frame(width: 28, height: 28)
                            .background(externalBridge.tidalRepeatOn ? source.accentColor.opacity(0.14) : Color.clear)
                            .clipShape(Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(externalBridge.tidalAccessibilityTrusted
                          ? "Toggle TIDAL Repeat (via Playback menu)"
                          : "Click to grant Accessibility for TIDAL Repeat control")
                    .accessibilityLabel("Toggle Repeat")
                }

                Divider().frame(height: 20)

                if source == .tidal {
                    let isAttenuated = dspService.tidalDSPMuted || dspService.tidalDSPGainDB < -0.05
                    HStack(spacing: 7) {
                        Button {
                            dspService.toggleTidalDSPMute()
                        } label: {
                            Image(systemName: dspService.tidalDSPMuted || dspService.tidalDSPGainDB <= -47.95 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(dspService.tidalDSPMuted ? source.accentColor : .secondary)
                                .frame(width: 24, height: 24)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .help("64-bit DSP Mute (TIDAL audio only)")
                        .accessibilityLabel(dspService.tidalDSPMuted ? "Unmute TIDAL DSP" : "Mute TIDAL DSP")

                        YTMSlimSlider(
                            value: Binding(
                                get: { dspService.tidalDSPMuted ? -48.0 : dspService.tidalDSPGainDB },
                                set: { dspService.setTidalDSPGain(db: $0) }
                            ),
                            range: -48.0...0.0,
                            accentColor: source.accentColor
                        )
                        .frame(width: 108)
                        .help("Auralis 64-bit software gain for TIDAL (-48 to 0.0 dB Unity)")

                        Text(dspService.tidalDSPMuted ? "MUTE" : String(format: "%.1f dB", abs(dspService.tidalDSPGainDB) < 0.05 ? 0.0 : dspService.tidalDSPGainDB))
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(isAttenuated ? source.accentColor : .secondary)
                            .frame(width: 48, alignment: .trailing)

                        if isAttenuated {
                            Button {
                                if dspService.tidalDSPMuted { dspService.toggleTidalDSPMute() }
                                dspService.setTidalDSPGain(db: 0.0)
                            } label: {
                                Text("0 dB")
                                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(source.accentColor)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .help("Reset TIDAL DSP gain to Unity 0.0 dB")
                        }
                    }
                } else {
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
                            range: 0...100,
                            accentColor: source.accentColor
                        )
                        .frame(width: 110)

                        Text("\(Int(round(playbackState.isMuted ? 0 : playbackState.volume)))%")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(width: 34, alignment: .trailing)
                    }
                }
            }

            // Quick Studio Actions
            HStack(spacing: 8) {
                YTMPillButton(title: "PEQ Studio", icon: "slider.horizontal.3", isAccent: peqStore.isEnabled, accentColor: source.accentColor, accentForeground: source.accentForegroundColor, height: 28, action: onTogglePEQ)
                YTMPillButton(title: "Lyrics", icon: "quote.bubble", isAccent: settings.isLyricsActive, accentColor: source.accentColor, accentForeground: source.accentForegroundColor, height: 28, action: onToggleLyrics)
                YTMPillButton(title: "Cinema Mode", icon: "sparkles.tv", isAccent: settings.isCinemaActive, accentColor: source.accentColor, accentForeground: source.accentForegroundColor, height: 28, action: onToggleCinema)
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
    @ObservedObject var playbackState: PlaybackState
    let onOpenPEQ: () -> Void
    var statusOverride: (label: String, color: Color)? = nil

    private var scopeLabel: String {
        switch settings.dspAudioScope {
        case .systemWide:
            return "All Mac"
        case .selectedApps:
            let extra = settings.customAudioApps.count
            return extra > 0 ? "Apps (5+\(extra))" : "Apps (5)"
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

                HStack(spacing: 6) {
                    DSPBarFormatPill(
                        playbackState: playbackState,
                        source: settings.activeMusicSource
                    )
                    if dspService.status.isHealthyActive || settings.activeMusicSource == .localFiles {
                        DSPBarLiveMeterPill(
                            meter: dspService.meter,
                            onTap: onOpenPEQ
                        )
                    }
                }

                Spacer(minLength: 6)

                let themeAccent = settings.activeMusicSource.accentColor
                let themeFg = settings.activeMusicSource.accentForegroundColor
                YTMToggleChip(
                    title: peqStore.isEnabled ? "PEQ: \(peqStore.activeProfile.name)" : "PEQ OFF",
                    icon: "waveform",
                    isOn: $peqStore.isEnabled,
                    accentColor: themeAccent,
                    accentForeground: themeFg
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
                    .foregroundStyle(settings.spatialAudioMode != .off ? themeFg : .primary)
                    .padding(.horizontal, 10)
                    .frame(height: 24)
                    .background(settings.spatialAudioMode != .off ? themeAccent : Color.primary.opacity(0.065))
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
                    .foregroundStyle(settings.dspAudioScope == .systemWide ? themeFg : .primary)
                    .padding(.horizontal, 9)
                    .frame(height: 24)
                    .background(settings.dspAudioScope == .systemWide ? themeAccent : Color.primary.opacity(0.065))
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
                            .foregroundStyle(themeAccent)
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

private struct DSPBarFormatPill: View {
    @ObservedObject var playbackState: PlaybackState
    let source: MusicSource

    private var iconName: String {
        switch source {
        case .localFiles: return "opticaldisc"
        case .youtubeMusic, .spotify, .appleMusic, .tidal: return "dot.radiowaves.left.and.right"
        }
    }

    private var tooltipText: String {
        switch source {
        case .youtubeMusic:
            return "Audio codec / bitrate detected from the live YouTube Music stream (itag)"
        case .localFiles:
            return "Exact format and estimated bitrate from the local audio file"
        case .appleMusic:
            return "Library/matched bitrate reported by Music.app (streaming bitrate is not exposed by AppleScript)"
        case .spotify:
            return "Live stream bitrate is not exposed by Spotify's macOS AppleScript API"
        case .tidal:
            return "Live stream bitrate is not exposed by macOS MediaRemote"
        }
    }

    var body: some View {
        let label = playbackState.audioFormatLabel
        if playbackState.hasTrack && !label.isEmpty {
            HStack(spacing: 4) {
                Image(systemName: iconName)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(source.accentColor)
                Text(label)
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 9)
            .frame(height: 24)
            .background(Color.primary.opacity(0.055))
            .clipShape(Capsule())
            .help(tooltipText)
        }
    }
}

private struct DSPBarLiveMeterPill: View {
    @ObservedObject var meter: DSPMeterState
    let onTap: () -> Void

    var body: some View {
        let hasSignal = meter.shortTermLUFS > -68 || meter.truePeakDBTP > -90
        if hasSignal {
            Button(action: onTap) {
                HStack(spacing: 6) {
                    Text(String(format: "LUFS %.1f", meter.shortTermLUFS))
                        .foregroundStyle(.secondary)
                    Text("·")
                        .foregroundStyle(.tertiary)
                    Text(String(format: "dBTP %+.1f", meter.truePeakDBTP))
                        .foregroundStyle(meter.truePeakDBTP > -0.1 ? YTMTheme.red : .secondary)
                    if meter.gainReductionDB >= 0.15 {
                        Text(String(format: "GR -%.1f", meter.gainReductionDB))
                            .foregroundStyle(.orange)
                    }
                }
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .lineLimit(1)
                .padding(.horizontal, 9)
                .frame(height: 24)
                .background(Color.primary.opacity(0.055))
                .clipShape(Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("Live Short-Term LUFS, 4× True Peak (dBTP), and Limiter Gain Reduction — click to open PEQ Studio")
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
    @ObservedObject var playbackState: PlaybackState
    let onOpenPEQ: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Divider().opacity(0.35)
            Spacer(minLength: 0)
            DSPQuickStatusBarView(
                settings: settings,
                peqStore: peqStore,
                dspService: dspService,
                playbackState: playbackState,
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
    var accent: Color = YTMTheme.red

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
            let barColor = accent.opacity(colorScheme == .dark ? 0.24 : 0.16)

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
        } else if source == .tidal {
            showSearchPopover = true
            externalBridge.searchTidalCatalog(trimmed)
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
                            Text(source == .tidal ? "CATALOG — OPEN IN TIDAL" : "APPLE MUSIC CATALOG — OPEN IN MUSIC")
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
                Text(source == .tidal
                     ? "Click any track to search & open directly in TIDAL.app"
                     : "Library tracks play instantly • Catalog opens directly in Music")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 6)
                YTMPillButton(title: source == .tidal ? "Open TIDAL" : "Open Music", icon: "arrow.up.forward.app", height: 22) {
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

/// Compact Audiophile Control & Diagnostics Panel for TIDAL Desktop:
/// - Signal Path (`TIDAL → PEQ / Flat → Output DAC @ kHz`) + 1-click PEQ ON/BYPASS toggle
/// - Live L/R Stereo Peak Meter (reuses `LocalStereoLevelMeter`)
/// - DAC Sample Rate Quick-Switch chips (filtered to supported rates)
/// - Helper Status badge (`media-control · Live` / `nowplaying-cli · Poll` / `No helper`) + Re-check
/// - Gentle Exclusive Mode warning when TIDAL is playing yet CoreAudio Process Tap receives silence
private struct TidalAudiophilePanel: View {
    @ObservedObject var playbackState: PlaybackState
    @ObservedObject var settings: AppSettings
    @ObservedObject var peqStore: PEQStore
    @ObservedObject var dspService: NativeAudioDSPService
    @ObservedObject var externalBridge: ExternalPlayerBridge
    let onOpenPermissions: (() -> Void)?

    @State private var supportedRates: [Double] = []
    @State private var silentSince: Date? = nil
    @State private var showExclusiveWarning: Bool = false
    @State private var copiedInstallCmd: Bool = false
    @State private var showHelperPopover: Bool = false

    private var tidalAccent: Color { MusicSource.tidal.accentColor }

    private var helperBadgeText: String {
        if let name = externalBridge.tidalHelperName {
            return externalBridge.tidalStreamActive ? "\(name) · Live" : "\(name) · Poll"
        }
        return "No helper"
    }

    private func rateLabel(_ hz: Double) -> String {
        let khz = hz / 1000.0
        return abs(khz.rounded() - khz) < 0.05
            ? String(format: "%.0f kHz", khz)
            : String(format: "%.1f kHz", khz)
    }

    var body: some View {
        VStack(spacing: 8) {
            if showExclusiveWarning {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(Color(red: 0.96, green: 0.62, blue: 0.04))
                    Text("No audio signal detected — turn off Exclusive Mode in TIDAL settings so 64-bit PEQ & spectrum can capture audio.")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.primary.opacity(0.9))
                        .lineLimit(2)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color(red: 0.96, green: 0.62, blue: 0.04).opacity(0.14))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color(red: 0.96, green: 0.62, blue: 0.04).opacity(0.4), lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if externalBridge.tidalHelperName == nil {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(tidalAccent)
                    Text("For song title, artwork & controls:")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text(TidalMediaBridge.installCommand)
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(0.06))
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    Spacer(minLength: 4)
                    YTMPillButton(
                        title: copiedInstallCmd ? "Copied" : "Copy",
                        icon: copiedInstallCmd ? "checkmark" : "doc.on.doc",
                        height: 22
                    ) {
                        TidalMediaBridge.copyInstallCommand()
                        copiedInstallCmd = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { copiedInstallCmd = false }
                    }
                    YTMPillButton(title: "Re-check", icon: "arrow.clockwise", height: 22) {
                        externalBridge.refreshTidalHelper()
                        externalBridge.refreshStateNow()
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(tidalAccent.opacity(0.09))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(tidalAccent.opacity(0.28), lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            HStack(spacing: 12) {
                // Signal Path + PEQ Bypass + Helper Status + DAC Sample Rate Chips
                YTMCard(padding: 12, fillHeight: true) {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 6) {
                            Image(systemName: "waveform.path.ecg")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(peqStore.isEnabled ? YTMTheme.green : tidalAccent)
                            Text("Signal Path")
                                .font(.system(size: 11.5, weight: .bold))
                            Spacer()
                            Button {
                                peqStore.isEnabled.toggle()
                            } label: {
                                Text(peqStore.isEnabled ? "PEQ ON" : "PEQ BYPASS")
                                    .font(.system(size: 8.5, weight: .heavy, design: .monospaced))
                                    .foregroundStyle(peqStore.isEnabled ? .white : .secondary)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(peqStore.isEnabled ? YTMTheme.green : Color.primary.opacity(0.08))
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }

                        HStack(spacing: 5) {
                            Text("TIDAL")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(tidalAccent)
                            Image(systemName: "chevron.right").font(.system(size: 8)).foregroundStyle(.tertiary)
                            Text(peqStore.isEnabled ? peqStore.activeProfile.name : "Flat")
                                .font(.system(size: 10.5, weight: .medium))
                                .lineLimit(1)
                            Image(systemName: "chevron.right").font(.system(size: 8)).foregroundStyle(.tertiary)
                            Text("\(dspService.currentOutputDeviceName) · \(rateLabel(dspService.liveSampleRate))")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 0)

                        HStack(spacing: 6) {
                            Button {
                                showHelperPopover.toggle()
                            } label: {
                                HStack(spacing: 4) {
                                    Circle()
                                        .fill(externalBridge.tidalHelperName != nil ? YTMTheme.green : .orange)
                                        .frame(width: 6, height: 6)
                                    Text(helperBadgeText)
                                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                    if externalBridge.tidalHelperName == nil {
                                        Image(systemName: "questionmark.circle")
                                            .font(.system(size: 9))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.primary.opacity(0.06))
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .help(externalBridge.tidalHelperName == nil ? "Click for TIDAL helper setup instructions" : "View TIDAL helper status")
                            .popover(isPresented: $showHelperPopover, arrowEdge: .bottom) {
                                helperSetupPopover
                            }

                            Button {
                                externalBridge.refreshTidalHelper()
                                externalBridge.refreshStateNow()
                            } label: {
                                Label("Re-check", systemImage: "arrow.clockwise")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)

                            Spacer()

                            if !supportedRates.isEmpty {
                                HStack(spacing: 3) {
                                    ForEach(supportedRates, id: \.self) { rate in
                                        let active = abs(dspService.liveSampleRate - rate) <= 10.0
                                        let pinned = settings.tidalPreferredSampleRate >= 44_100
                                            && abs(settings.tidalPreferredSampleRate - rate) <= 10.0
                                        Button {
                                            if pinned {
                                                // Clicking the already-pinned rate unpins auto-switch while keeping DAC clock.
                                                settings.tidalPreferredSampleRate = 0
                                            } else {
                                                settings.tidalPreferredSampleRate = rate
                                                _ = dspService.matchOutputSampleRateIfNeeded(targetSampleRate: rate)
                                            }
                                        } label: {
                                            HStack(spacing: 2.5) {
                                                if pinned {
                                                    Image(systemName: "pin.fill")
                                                        .font(.system(size: 6.5, weight: .bold))
                                                }
                                                Text(rateLabel(rate).replacingOccurrences(of: " kHz", with: "k"))
                                                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                                            }
                                            .foregroundStyle(active ? .white : (pinned ? tidalAccent : .secondary))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(active ? tidalAccent : (pinned ? tidalAccent.opacity(0.14) : Color.primary.opacity(0.07)))
                                            .clipShape(Capsule())
                                        }
                                        .buttonStyle(.plain)
                                        .help(pinned
                                              ? "Pinned \(rateLabel(rate)) for TIDAL (restores default clock when leaving tab) — click to unpin"
                                              : "Switch & pin \(rateLabel(rate)) automatically for the TIDAL tab")
                                    }
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity)

                // Live L/R Output Levels + Mini Spectrum + Dynamic Range Telemetry Card
                YTMCard(padding: 12, fillHeight: true) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Image(systemName: "chart.bar.xaxis")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(tidalAccent)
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
                                Text(gr < 0.05 ? "GR 0.0 dB" : String(format: "GR -%.1f dB", gr))
                                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                        }

                        LocalStereoLevelMeter(meter: dspService.meter, accent: peqStore.isEnabled ? YTMTheme.green : tidalAccent)

                        HStack {
                            Text("-48"); Spacer(); Text("-24"); Spacer(); Text("-12"); Spacer(); Text("-6"); Spacer(); Text("-3"); Spacer(); Text("0 dB")
                        }
                        .font(.system(size: 8, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary.opacity(0.65))
                        .padding(.leading, 17)
                        .padding(.trailing, 38)
                        .padding(.top, -3)

                        TidalMiniSpectrumTelemetry(
                            meter: dspService.meter,
                            accent: peqStore.isEnabled ? YTMTheme.green : tidalAccent
                        )
                    }
                }
                .frame(width: 290)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: 880)
        .onAppear {
            supportedRates = dspService.supportedCommonSampleRates()
        }
        .onChange(of: dspService.currentOutputDeviceName) { _, _ in
            supportedRates = dspService.supportedCommonSampleRates()
        }
        .task(id: externalBridge.isTargetAppRunning && playbackState.isPlaying) {
            // Only poll silence detector while TIDAL is actually playing (zero wakeups when idle/paused).
            guard externalBridge.isTargetAppRunning && playbackState.isPlaying else {
                silentSince = nil
                if showExclusiveWarning { showExclusiveWarning = false }
                return
            }
            while !Task.isCancelled {
                let peak = max(dspService.meter.levelL, dspService.meter.levelR)
                if peak < 0.002 {
                    if let since = silentSince {
                        if Date().timeIntervalSince(since) >= 3.0 && !showExclusiveWarning {
                            showExclusiveWarning = true
                        }
                    } else {
                        silentSince = Date()
                    }
                } else {
                    silentSince = nil
                    if showExclusiveWarning { showExclusiveWarning = false }
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    private var helperSetupPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: externalBridge.tidalHelperName != nil ? "checkmark.circle.fill" : "terminal.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(externalBridge.tidalHelperName != nil ? YTMTheme.green : tidalAccent)
                Text(externalBridge.tidalHelperName != nil ? "TIDAL Helper Active" : "Enable TIDAL Metadata & Controls")
                    .font(.system(size: 13, weight: .bold))
                Spacer()
            }

            if let helper = externalBridge.tidalHelperName {
                Text("Connected via **\(helper)** (\(externalBridge.tidalStreamActive ? "real-time stream" : "polling fallback")). Metadata works without Accessibility; grant it below for silent background switching.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Text("Tip: If playback plays but the meter stays flat, turn off **Exclusive Mode** in TIDAL settings so 64-bit PEQ & spectrum can capture audio.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Divider().opacity(0.45)

                HStack(spacing: 8) {
                    Image(systemName: externalBridge.tidalAccessibilityTrusted ? "checkmark.shield.fill" : "hand.raised.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(externalBridge.tidalAccessibilityTrusted ? YTMTheme.green : .orange)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(externalBridge.tidalAccessibilityTrusted ? "Background Switching Ready" : "Background Switching (Optional)")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(externalBridge.tidalAccessibilityTrusted
                             ? "Resumes TIDAL silently even after playing Apple Music / Spotify"
                             : "Allow Accessibility to resume TIDAL from background after switching apps")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !externalBridge.tidalAccessibilityTrusted {
                        YTMPillButton(title: "Grant", icon: "lock.open", height: 22) {
                            externalBridge.requestTidalAccessibility()
                        }
                    }
                }
            } else {
                Text("64-bit PEQ, Spatial Audio, and Spectrum already work for TIDAL. To also display song title, artwork, progress bar & playback controls (no Accessibility permission needed):")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: 4) {
                    Text("1. Open Terminal and run:")
                        .font(.system(size: 11, weight: .semibold))
                    Text(TidalMediaBridge.installCommand)
                        .font(.system(size: 10.5, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.primary.opacity(0.06))
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }

                Text("2. Click **Re-check** below — no restart required.")
                    .font(.system(size: 11, weight: .semibold))
            }

            HStack(spacing: 8) {
                if externalBridge.tidalHelperName == nil {
                    YTMPillButton(
                        title: copiedInstallCmd ? "Copied!" : "Copy Command",
                        icon: copiedInstallCmd ? "checkmark" : "doc.on.doc",
                        isAccent: true,
                        accentColor: tidalAccent,
                        height: 26
                    ) {
                        TidalMediaBridge.copyInstallCommand()
                        copiedInstallCmd = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { copiedInstallCmd = false }
                    }

                    YTMPillButton(title: "Open Terminal", icon: "terminal", height: 26) {
                        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") {
                            NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration())
                        }
                    }
                }

                Spacer()

                if let onOpenPermissions {
                    YTMPillButton(title: "Permissions…", icon: "checkmark.shield", height: 26) {
                        showHelperPopover = false
                        onOpenPermissions()
                    }
                }

                YTMPillButton(title: "Re-check", icon: "arrow.clockwise", height: 26) {
                    externalBridge.refreshTidalHelper()
                    externalBridge.refreshStateNow()
                }
            }
        }
        .padding(14)
        .frame(width: 400)
    }
}

/// Compact real-time FFT mini spectrum + ITU-R BS.1770-4 `LUFS`, 4× True Peak (`dBTP`),
/// true `DR` (Crest Factor) & Phase Correlation (`-1 .. +1`) meter from `DSPMeterState`.
struct TidalMiniSpectrumTelemetry: View {
    @ObservedObject var meter: DSPMeterState
    let accent: Color
    var showSpectrum: Bool = true

    private var tpText: String {
        meter.truePeakDBTP <= -90 ? "—" : String(format: "%.1f", meter.truePeakDBTP)
    }

    private var lufsText: String {
        meter.shortTermLUFS <= -68 ? "—" : String(format: "%.1f", meter.shortTermLUFS)
    }

    private var drText: String {
        meter.shortTermLUFS <= -68 ? "—" : String(format: "%.0f", meter.dynamicRangeDB)
    }

    private var corrColor: Color {
        meter.phaseCorrelation < -0.1 ? YTMTheme.red : accent
    }

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                if showSpectrum {
                    Canvas { context, size in
                        let bins = meter.spectrumBins
                        let barCount = min(20, bins.count)
                        guard barCount > 0 else { return }
                        let stride = max(1, bins.count / barCount)
                        let spacing: CGFloat = 2
                        let barW = max(2, (size.width - CGFloat(barCount - 1) * spacing) / CGFloat(barCount))
                        for i in 0..<barCount {
                            let v = CGFloat(min(max(bins[min(i * stride, bins.count - 1)], 0.04), 1.0))
                            let h = max(2, size.height * v)
                            let x = CGFloat(i) * (barW + spacing)
                            let rect = CGRect(x: x, y: size.height - h, width: barW, height: h)
                            context.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(accent.opacity(0.35 + 0.55 * v)))
                        }
                    }
                    .frame(height: 16)
                }

                HStack(spacing: 6) {
                    Text("dBTP \(tpText)")
                    Text("LUFS \(lufsText)")
                    Text("DR \(drText)")
                        .foregroundStyle(accent)
                }
                .font(.system(size: 8.2, weight: .bold, design: .monospaced))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: true, vertical: false)
            }

            // Phase Correlation Bar (-1 out-of-phase -> 0 wide -> +1 mono)
            HStack(spacing: 5) {
                Text("-1")
                    .font(.system(size: 7.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.tertiary)
                GeometryReader { geo in
                    let norm = CGFloat(min(max((meter.phaseCorrelation + 1.0) * 0.5, 0.0), 1.0))
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.08))
                        Rectangle()
                            .fill(Color.primary.opacity(0.22))
                            .frame(width: 1)
                            .offset(x: geo.size.width * 0.5 - 0.5)
                        Circle()
                            .fill(corrColor)
                            .frame(width: 6, height: 6)
                            .offset(x: max(0, min(geo.size.width - 6, geo.size.width * norm - 3)))
                    }
                }
                .frame(height: 6)
                Text("+1")
                    .font(.system(size: 7.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.tertiary)
                Text(String(format: "φ %+.2f", meter.phaseCorrelation))
                    .font(.system(size: 8, weight: .bold, design: .monospaced))
                    .foregroundStyle(corrColor)
                    .frame(width: 44, alignment: .trailing)
            }
        }
        .padding(.top, 2)
    }
}
