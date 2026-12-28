import SwiftUI

struct MenuBarPopoverView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var playbackState: PlaybackState
    @ObservedObject var settings: AppSettings
    @ObservedObject var peqStore: PEQStore
    @ObservedObject var dspService: NativeAudioDSPService
    @ObservedObject var abLoop: ABLoopService
    @ObservedObject var sleepTimer: SleepTimerService
    @ObservedObject var focusTimer: FocusTimerService
    @ObservedObject var launchAtLogin: LaunchAtLoginService
    @ObservedObject var moodModeService: MoodModeService
    @ObservedObject var audioDuckService: AudioDuckService

    let isMainWindowVisible: () -> Bool
    let onPlayPause: () -> Void
    let onNext: () -> Void
    let onPrevious: () -> Void
    let onSeek: (Double) -> Void
    let onSetVolume: (Double) -> Void
    let onToggleMute: () -> Void
    let onToggleLike: () -> Void
    let onToggleMainWindow: () -> Void
    let onToggleMiniPlayer: () -> Void
    let onTogglePEQ: () -> Void
    let onToggleLyrics: () -> Void
    let onToggleCinema: () -> Void
    let onToggleStats: () -> Void
    let onToggleAmbient: () -> Void
    let onOpenLibraryManager: () -> Void
    let onShareCard: () -> Void
    let onOpenPreferences: () -> Void
    let onReload: () -> Void
    let onQuit: () -> Void

    @State private var showOptions: Bool = false
    @State private var showSleepTimer: Bool = false
    @State private var timerDrawerTab: String = "sleep"

    var body: some View {
        VStack(spacing: 0) {
            // Header artwork & track info
            HStack(spacing: 12) {
                artworkView
                    .frame(width: 72, height: 72)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .shadow(color: .black.opacity(0.45), radius: 8, x: 0, y: 3)

                VStack(alignment: .leading, spacing: 3) {
                    Text(playbackState.title)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(2)

                    Text(playbackState.artist)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.78))
                        .lineLimit(1)

                    if let notice = playbackState.skipNotice {
                        Label(notice, systemImage: "forward.end.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(YTMTheme.redSoft)
                            .lineLimit(1)
                    } else if let focusLabel = focusTimer.shortLabel {
                        Label(focusLabel, systemImage: "timer")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(YTMTheme.redSoft)
                            .lineLimit(1)
                    } else if let timerLabel = sleepTimer.statusLabel {
                        Label("Sleep in \(timerLabel)", systemImage: "moon.zzz.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(YTMTheme.redSoft)
                            .lineLimit(1)
                    } else if !playbackState.album.isEmpty {
                        Text(playbackState.album)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.white.opacity(0.55))
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, minHeight: 112, maxHeight: 112, alignment: .bottomLeading)
            .background {
                GeometryReader { geo in
                    ZStack {
                        if let art = playbackState.artworkImage {
                            Image(nsImage: AmbientBackdropCache.blurredImage(for: art, radius: 10.0))
                                .resizable()
                                .interpolation(.medium)
                                .scaledToFill()
                                .frame(width: geo.size.width, height: geo.size.height)
                                .opacity(0.45)
                                .clipped()
                        } else {
                            LinearGradient(
                                colors: colorScheme == .dark
                                    ? [Color(red: 0.45, green: 0.04, blue: 0.1), Color(red: 0.08, green: 0.08, blue: 0.1)]
                                    : [YTMTheme.red, Color(red: 0.45, green: 0.04, blue: 0.12)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        }

                        LinearGradient(
                            colors: [Color.black.opacity(0.28), Color.black.opacity(0.64)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    }
                }
            }
            .clipped()
            .frame(height: 112)

            VStack(spacing: 12) {
                // 3-App Source Switcher (YouTube Music | Spotify | Apple Music)
                YTMSegmentedPill(
                    items: MusicSource.allCases.map {
                        YTMSegmentedItem(id: $0, label: $0.shortName, icon: nil)
                    },
                    selection: $settings.activeMusicSource,
                    height: 25
                )

                // Interactive scrubber (isolated clock observer — zero parent re-render during playback)
                YTMScrubberBar(
                    clock: playbackState.clock,
                    barHeight: 4,
                    showKnobOnScrub: true,
                    onSeek: onSeek
                )

                // Transport controls
                HStack(spacing: 8) {
                    Button(action: onToggleLike) {
                        Image(systemName: playbackState.likeStatus == .like ? "hand.thumbsup.fill" : "hand.thumbsup")
                            .font(.system(size: 14))
                            .foregroundStyle(playbackState.likeStatus == .like ? YTMTheme.red : .secondary)
                            .frame(width: 28, height: 28)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Like Song")

                    Button(action: onPrevious) {
                        Image(systemName: "backward.fill")
                            .font(.system(size: 15))
                            .frame(width: 28, height: 28)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Previous Track")

                    Button(action: onPlayPause) {
                        ZStack {
                            Circle()
                                .fill(YTMTheme.red)
                                .frame(width: 38, height: 38)
                                .shadow(color: YTMTheme.red.opacity(0.32), radius: 6, x: 0, y: 2)
                            Image(systemName: playbackState.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(.white)
                                .offset(x: playbackState.isPlaying ? 0 : 1)
                        }
                        .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(playbackState.isPlaying ? "Pause" : "Play")

                    Button(action: onNext) {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 15))
                            .frame(width: 28, height: 28)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Next Track")

                    Button(action: {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            showSleepTimer.toggle()
                            if showSleepTimer { showOptions = false }
                        }
                    }) {
                        Image(systemName: (focusTimer.isActive ? "timer" : (sleepTimer.isActive ? "moon.zzz.fill" : "moon.zzz")))
                            .font(.system(size: 14))
                            .foregroundStyle((sleepTimer.isActive || focusTimer.isActive) ? YTMTheme.red : (showSleepTimer ? .primary : .secondary))
                            .frame(width: 28, height: 28)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Sleep & Focus Pomodoro Timer")

                    Button(action: {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            showOptions.toggle()
                            if showOptions { showSleepTimer = false }
                        }
                    }) {
                        Image(systemName: "gearshape")
                            .font(.system(size: 14))
                            .foregroundStyle(showOptions ? YTMTheme.red : .secondary)
                            .frame(width: 28, height: 28)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Quick Settings")
                }
                .foregroundStyle(.primary)

                // Slim YouTube Music Volume Slider
                HStack(spacing: 8) {
                    Button(action: onToggleMute) {
                        Image(systemName: volumeIcon)
                            .font(.system(size: 12))
                            .frame(width: 22, height: 22)
                            .foregroundStyle(.secondary)
                            .contentShape(Rectangle())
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

                    Text("\(Int(round(playbackState.isMuted ? 0 : playbackState.volume)))%")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(width: 30, alignment: .trailing)
                }

                // Quick Audio Output Device Switcher (DAC / Headphones / Speakers)
                HStack(spacing: 6) {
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
                        HStack(spacing: 6) {
                            Image(systemName: "headphones")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(YTMTheme.red)
                            Text(dspService.currentOutputDeviceName)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8.5, weight: .semibold))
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

                    Button {
                        settings.dspAudioScope = (settings.dspAudioScope == .systemWide) ? .selectedApps : .systemWide
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: settings.dspAudioScope.iconName)
                                .font(.system(size: 9.5, weight: .semibold))
                            Text(settings.dspAudioScope == .systemWide ? "All Mac" : "Apps")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .foregroundStyle(settings.dspAudioScope == .systemWide ? .white : .primary)
                        .padding(.horizontal, 8)
                        .frame(height: 24)
                        .background(settings.dspAudioScope == .systemWide ? YTMTheme.red : Color.primary.opacity(0.065))
                        .clipShape(Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(settings.dspAudioScope == .systemWide
                          ? "All Mac Audio DSP ON — click for Selected Apps only"
                          : "Selected Apps DSP — click for All Mac Audio (System-Wide)")

                    if let loopLabel = abLoop.statusLabel {
                        Button {
                            abLoop.clear()
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "repeat")
                                    .font(.system(size: 9, weight: .bold))
                                Text(loopLabel)
                                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .frame(height: 24)
                            .background(YTMTheme.red)
                            .clipShape(Capsule())
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .help("Click to clear A-B Loop")
                    }
                }

                // Quick Simple EQ Preset + Audio Duck + Library Strip
                HStack(spacing: 6) {
                    Menu {
                        Button {
                            peqStore.isEnabled = false
                        } label: {
                            if !peqStore.isEnabled {
                                Label("EQ Off", systemImage: "checkmark")
                            } else {
                                Text("EQ Off")
                            }
                        }
                        Divider()
                        ForEach(SimpleEQPreset.all) { preset in
                            Button {
                                peqStore.activeProfile = preset.makeProfile(sampleRate: dspService.liveSampleRate)
                                peqStore.isEnabled = true
                            } label: {
                                if peqStore.isEnabled && preset.matches(peqStore.activeProfile) {
                                    Label(preset.name, systemImage: "checkmark")
                                } else {
                                    Text(preset.name)
                                }
                            }
                        }
                        if !peqStore.customProfiles.isEmpty {
                            Divider()
                            ForEach(peqStore.customProfiles.prefix(12)) { profile in
                                Button {
                                    peqStore.selectProfile(profile)
                                    peqStore.isEnabled = true
                                } label: {
                                    if peqStore.isEnabled && peqStore.activeProfile.id == profile.id {
                                        Label(profile.name, systemImage: "checkmark")
                                    } else {
                                        Text(profile.name)
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(peqStore.isEnabled ? YTMTheme.green : Color.secondary.opacity(0.45))
                                .frame(width: 6, height: 6)
                            Text(peqStore.isEnabled ? "PEQ: \(peqStore.activeProfile.name)" : "EQ: Off")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 23)
                        .background(Color.primary.opacity(0.065))
                        .clipShape(Capsule())
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)

                    Button {
                        audioDuckService.toggle()
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: audioDuckService.isDucked ? "speaker.wave.1.fill" : "waveform.path.badge.minus")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text(audioDuckService.isDucked ? "Restore" : "Duck")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .foregroundStyle(audioDuckService.isDucked ? .white : .primary)
                        .padding(.horizontal, 8)
                        .frame(height: 23)
                        .background(audioDuckService.isDucked ? YTMTheme.red : Color.primary.opacity(0.065))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Duck volume to 15% for calls/conversations")

                    Button(action: onOpenLibraryManager) {
                        Image(systemName: "bookmark.circle")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 24, height: 23)
                            .background(Color.primary.opacity(0.065))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Track Memory, Bookmarks & Mood Modes")
                }

                // 1-Click Mood Modes Row
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(moodModeService.allMoods) { mood in
                            let isActive = moodModeService.activeMoodID == mood.id
                            Button {
                                moodModeService.apply(mood)
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: mood.icon)
                                        .font(.system(size: 9, weight: .semibold))
                                    Text(mood.name)
                                        .font(.system(size: 10, weight: isActive ? .bold : .medium))
                                }
                                .foregroundStyle(isActive ? .white : .primary.opacity(0.85))
                                .padding(.horizontal, 8)
                                .frame(height: 21)
                                .background(isActive ? YTMTheme.red : Color.primary.opacity(0.055))
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                // Sleep & Focus Pomodoro Timer Drawer
                if showSleepTimer {
                    Divider().opacity(0.45)
                    VStack(alignment: .leading, spacing: 8) {
                        YTMSegmentedPill(
                            items: [
                                YTMSegmentedItem(id: "sleep", label: "Sleep Timer", icon: "moon.zzz.fill"),
                                YTMSegmentedItem(id: "focus", label: "Focus Pomodoro", icon: "timer")
                            ],
                            selection: $timerDrawerTab,
                            height: 24
                        )

                        if timerDrawerTab == "sleep" {
                            if let label = sleepTimer.statusLabel {
                                HStack {
                                    Text("Fades out & pauses in:")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Text(label)
                                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                                        .foregroundStyle(YTMTheme.red)
                                }
                            }

                            HStack(spacing: 6) {
                                ForEach([15, 30, 45, 60], id: \.self) { mins in
                                    TimerPresetButton(label: "\(mins)m", isActive: false) {
                                        sleepTimer.startCountdown(minutes: mins)
                                    }
                                }
                            }

                            HStack(spacing: 6) {
                                ForEach([1, 2, 3, 5], id: \.self) { count in
                                    let active = (count == 1 && sleepTimer.isEndOfTrack) || sleepTimer.remainingTrackCount == count
                                    TimerPresetButton(label: count == 1 ? "End" : "\(count) songs", isActive: active) {
                                        sleepTimer.startAfterTracks(count)
                                    }
                                }
                            }

                            HStack(spacing: 8) {
                                compactToggle("Sleep Mac when done", isOn: Binding(
                                    get: { sleepTimer.sleepMacWhenDone },
                                    set: { sleepTimer.sleepMacWhenDone = $0 }
                                ))
                                if sleepTimer.isActive {
                                    TimerPresetButton(label: "Cancel", isActive: false, isDestructive: true) {
                                        sleepTimer.cancel()
                                    }
                                }
                            }
                        } else {
                            HStack {
                                Text(focusTimer.shortLabel ?? "Pick a Focus / Break cycle:")
                                    .font(.system(size: 11, weight: focusTimer.isActive ? .bold : .medium, design: focusTimer.isActive ? .monospaced : .default))
                                    .foregroundStyle(focusTimer.isActive ? YTMTheme.red : .secondary)
                                Spacer()
                                if focusTimer.completedSessionsToday > 0 {
                                    Text("\(focusTimer.completedSessionsToday) done")
                                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                            }

                            HStack(spacing: 6) {
                                ForEach(FocusPreset.allCases) { preset in
                                    TimerPresetButton(label: preset.rawValue, isActive: false) {
                                        focusTimer.startFocus(preset: preset)
                                    }
                                }
                                if focusTimer.isActive {
                                    TimerPresetButton(label: "Stop", isActive: false, isDestructive: true) {
                                        focusTimer.cancel()
                                    }
                                }
                            }

                            compactToggle("Auto-Ambient during Focus", isOn: $settings.focusAutoAmbientEnabled)
                            if settings.focusAutoAmbientEnabled {
                                Picker("Scene", selection: $settings.focusAmbientSceneID) {
                                    ForEach(AmbientScene.presets) { scene in
                                        Text(scene.name).tag(scene.id)
                                    }
                                }
                                .pickerStyle(.menu)
                                .controlSize(.small)
                            }
                            compactToggle("Auto Warm EQ during Focus", isOn: $settings.focusWarmEQEnabled)
                        }
                    }
                }

                // Quick Preferences Drawer (Custom YTM Switches & Theme Pill)
                if showOptions {
                    Divider().opacity(0.45)
                    VStack(spacing: 8) {
                        YTMSegmentedPill(
                            items: [
                                YTMSegmentedItem(id: AppTheme.system, label: "System", icon: nil),
                                YTMSegmentedItem(id: AppTheme.light, label: "Light", icon: nil),
                                YTMSegmentedItem(id: AppTheme.dark, label: "Dark", icon: nil)
                            ],
                            selection: $settings.appTheme,
                            height: 26
                        )

                        compactToggle("Launch at Login", isOn: Binding(
                            get: { launchAtLogin.isEnabled },
                            set: { launchAtLogin.setEnabled($0) }
                        ))
                        compactToggle("Notch Dynamic HUD", isOn: $settings.dynamicHUDEnabled)
                        compactToggle("Desktop Lyrics (Click-Through)", isOn: $settings.isDesktopLyricsActive)
                        if settings.isDesktopLyricsActive {
                            VStack(spacing: 6) {
                                compactToggle("Lock Position (Click-Through)", isOn: $settings.desktopLyricsLocked)
                                compactToggle("Show Extra Lines (Romaji / Translation)", isOn: $settings.desktopLyricsShowSecondLine)
                                HStack(spacing: 8) {
                                    Text("Size")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 44, alignment: .leading)
                                    Slider(value: $settings.desktopLyricsFontSize, in: 13...34)
                                    Text("\(Int(round(settings.desktopLyricsFontSize)))pt")
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 30, alignment: .trailing)
                                }
                                HStack(spacing: 8) {
                                    Text("Opacity")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 44, alignment: .leading)
                                    Slider(value: $settings.desktopLyricsOpacity, in: 0.15...0.95)
                                    Text("\(Int(round(settings.desktopLyricsOpacity * 100)))%")
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 30, alignment: .trailing)
                                }
                            }
                            .padding(.leading, 8)
                        }
                        compactToggle("Album Art on Dock Icon", isOn: $settings.showAlbumArtDockIcon)
                        compactToggle("Audio-Only Mode", isOn: $settings.audioOnlyMode)
                        compactToggle("Loudness Normalization", isOn: $settings.loudnessNormalizationEnabled)
                        compactToggle("Night Mode (Late-Night Comp)", isOn: $settings.nightModeEnabled)
                        compactToggle("Safe Volume Cap (Headphones)", isOn: $settings.safeVolumeCapEnabled)
                        if settings.safeVolumeCapEnabled {
                            HStack(spacing: 8) {
                                Text("Max")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 44, alignment: .leading)
                                Slider(value: $settings.safeMaxVolumePercent, in: 50...100, step: 5)
                                Text("\(Int(round(settings.safeMaxVolumePercent)))%")
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 34, alignment: .trailing)
                            }
                            .padding(.leading, 8)
                        }
                        compactToggle("Ear Fatigue Guard (\(settings.safeExposureMinutes)m ≥80%)", isOn: $settings.safeListeningEnabled)
                        compactToggle("Show track in Menu Bar", isOn: $settings.showTrackInMenuBar)
                        compactToggle("Menu Bar Audio Bars", isOn: $settings.menuBarShowAudioBars)

                        YTMPillButton(title: "Ambient Soundscapes Mixer…", icon: "cloud.rain.fill", height: 26, action: onToggleAmbient)

                        // Quick Spatial Audio Mode Switcher
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 4) {
                                Image(systemName: "person.spatialaudio.fill")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(settings.spatialAudioMode == .off ? .secondary : YTMTheme.red)
                                Text("Spatial Audio")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(.secondary)
                            }
                            YTMSegmentedPill(
                                items: SpatialAudioMode.allCases.map {
                                    YTMSegmentedItem(id: $0, label: $0.displayName, icon: nil)
                                },
                                selection: $settings.spatialAudioMode,
                                height: 24
                            )
                        }

                        // Quick Tone Overlay Sliders (Bass / Treble)
                        HStack(spacing: 6) {
                            Text("Bass")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 38, alignment: .leading)
                            YTMSlimSlider(
                                value: Binding(
                                    get: { settings.toneBassDB },
                                    set: { settings.toneBassDB = abs($0) < 0.2 ? 0 : round($0 * 2) / 2 }
                                ),
                                range: -6...6,
                                bipolarCenter: 0
                            )
                            Text(String(format: "%+.1f", settings.toneBassDB))
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(abs(settings.toneBassDB) > 0.05 ? YTMTheme.red : .secondary)
                                .frame(width: 32, alignment: .trailing)
                        }

                        HStack(spacing: 6) {
                            Text("Treble")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 38, alignment: .leading)
                            YTMSlimSlider(
                                value: Binding(
                                    get: { settings.toneTrebleDB },
                                    set: { settings.toneTrebleDB = abs($0) < 0.2 ? 0 : round($0 * 2) / 2 }
                                ),
                                range: -6...6,
                                bipolarCenter: 0
                            )
                            Text(String(format: "%+.1f", settings.toneTrebleDB))
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(abs(settings.toneTrebleDB) > 0.05 ? YTMTheme.red : .secondary)
                                .frame(width: 32, alignment: .trailing)
                        }

                        Button(action: onOpenPreferences) {
                            HStack(spacing: 5) {
                                Image(systemName: "slider.horizontal.below.rectangle")
                                Text("Discord RPC & All Settings…")
                            }
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 26)
                            .background(Color.primary.opacity(0.08))
                            .clipShape(Capsule())
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 2)
                    }
                }

                Divider().opacity(0.45)

                // Quick PEQ Profile & A/B Slot Switcher
                HStack(spacing: 6) {
                    Button {
                        peqStore.isEnabled.toggle()
                    } label: {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(peqStore.isEnabled ? YTMTheme.red : Color.secondary.opacity(0.5))
                                .frame(width: 6, height: 6)
                            Text(peqStore.isEnabled ? "PEQ" : "OFF")
                                .font(.system(size: 10, weight: .bold))
                        }
                        .foregroundStyle(peqStore.isEnabled ? .primary : .secondary)
                        .padding(.horizontal, 8)
                        .frame(height: 24)
                        .background(Color.primary.opacity(0.07))
                        .clipShape(Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Toggle PEQ ON/OFF")

                    Menu {
                        ForEach(peqStore.allProfiles) { p in
                            Button {
                                peqStore.selectProfile(p)
                                peqStore.isEnabled = true
                            } label: {
                                if peqStore.activeProfile.id == p.id {
                                    Label(p.name, systemImage: "checkmark")
                                } else {
                                    Text(p.name)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(peqStore.activeProfile.name)
                                .font(.system(size: 10.5, weight: .medium))
                                .lineLimit(1)
                            Spacer(minLength: 2)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 9)
                        .frame(maxWidth: .infinity)
                        .frame(height: 24)
                        .background(Color.primary.opacity(0.06))
                        .clipShape(Capsule())
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)

                    Button {
                        peqStore.toggleSlot()
                    } label: {
                        Text(peqStore.activeSlot.rawValue)
                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(.white)
                            .frame(width: 24, height: 24)
                            .background(YTMTheme.red)
                            .clipShape(Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Switch PEQ Slot A ↔ B (current: \(peqStore.activeSlot.rawValue))")
                }

                // Quick actions Row 1 (PEQ, Lyrics, Cinema, Mini)
                HStack(spacing: 6) {
                    ActionPillButton(
                        icon: "slider.horizontal.3",
                        label: peqStore.isEnabled ? "PEQ" : "PEQ",
                        isActive: peqStore.isEnabled,
                        action: onTogglePEQ
                    )

                    ActionPillButton(
                        icon: "quote.bubble",
                        label: "Lyrics",
                        isActive: settings.isLyricsActive,
                        action: onToggleLyrics
                    )

                    ActionPillButton(
                        icon: "sparkles.tv",
                        label: "Cinema",
                        isActive: settings.isCinemaActive,
                        action: onToggleCinema
                    )

                    ActionPillButton(
                        icon: "pip.enter",
                        label: "Mini",
                        isActive: settings.isMiniPlayerActive,
                        action: onToggleMiniPlayer
                    )
                }

                // Quick actions Row 2 (Window, Stats, Pin, Reload, Quit)
                HStack(spacing: 6) {
                    ActionPillButton(
                        icon: isMainWindowVisible() ? "eye.slash" : "macwindow",
                        label: isMainWindowVisible() ? "Hide" : "Open",
                        isActive: false,
                        action: onToggleMainWindow
                    )

                    ActionPillButton(
                        icon: "chart.bar.fill",
                        label: "Stats",
                        isActive: false,
                        action: onToggleStats
                    )

                    YTMPillIconButton(icon: "square.and.arrow.up", size: 26, help: "Share Track / Lyric Card", action: onShareCard)

                    YTMPillIconButton(
                        icon: settings.alwaysOnTop ? "pin.fill" : "pin",
                        isActive: settings.alwaysOnTop,
                        size: 26,
                        help: "Always on Top"
                    ) {
                        settings.alwaysOnTop.toggle()
                    }

                    YTMPillIconButton(icon: "arrow.clockwise", size: 26, help: "Reload YouTube Music", action: onReload)

                    YTMPillIconButton(icon: "power", isDestructive: true, size: 26, help: "Quit Auralis", action: onQuit)
                }
            }
            .padding(14)
        }
        .frame(width: 326)
        .background(YTMTheme.canvas(colorScheme))
        .tint(YTMTheme.red)
    }

    private func compactToggle(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
            Spacer()
            YTMSwitch(isOn: isOn, compact: true)
        }
    }

    private var volumeIcon: String {
        if playbackState.isMuted || playbackState.volume <= 0 {
            return "speaker.slash.fill"
        } else if playbackState.volume < 35 {
            return "speaker.wave.1.fill"
        } else if playbackState.volume < 70 {
            return "speaker.wave.2.fill"
        } else {
            return "speaker.wave.3.fill"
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
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
            }
        }
    }
}

private struct TimerPresetButton: View {
    let label: String
    let isActive: Bool
    var isDestructive: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 11, weight: isActive ? .semibold : .medium))
                .foregroundStyle(isDestructive ? YTMTheme.red : (isActive ? .white : .primary))
                .frame(maxWidth: .infinity)
                .frame(height: 24)
                .background(isActive ? YTMTheme.red : Color.primary.opacity(0.08))
                .clipShape(Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

private struct ActionPillButton: View {
    let icon: String
    let label: String
    let isActive: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .semibold))
                Text(label)
                    .font(.system(size: 11.5, weight: isActive ? .semibold : .medium))
            }
            .foregroundStyle(isActive ? .white : .primary)
            .frame(maxWidth: .infinity)
            .frame(height: 26)
            .background(isActive ? YTMTheme.red : Color.primary.opacity(0.08))
            .clipShape(Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}
