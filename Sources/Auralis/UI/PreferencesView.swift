import SwiftUI
import AppKit
import Carbon.HIToolbox

private enum SettingsTab: String, Hashable {
    case general
    case shortcuts
    case discord
}

struct PreferencesView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var settings: AppSettings
    @ObservedObject var launchAtLogin: LaunchAtLoginService
    @ObservedObject var discordRPC: DiscordRPCService
    @ObservedObject var localAPI: LocalAPIServer
    @ObservedObject var cloudSync: CloudSyncService
    @ObservedObject var scrobbleService: ScrobbleService
    @ObservedObject var updateService: UpdateCheckService
    let onOpenPermissions: () -> Void
    let onCheckForUpdates: () -> Void
    let onExportBackup: () -> String?
    let onImportBackup: () -> String?

    @State private var selectedTab: SettingsTab = .general
    @State private var backupMessage: String? = nil
    @State private var copiedCurl: Bool = false
    @State private var copiedToken: Bool = false
    @State private var showAPIToken: Bool = false
    @State private var regeneratedToken: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            // Header bar with Auralis badge + pill tabs
            HStack(spacing: 12) {
                HStack(spacing: 8) {
                    ZStack {
                        Circle()
                            .fill(YTMTheme.red)
                            .frame(width: 26, height: 26)
                        Image(systemName: "waveform")
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(.white)
                    }
                    Text("Auralis Settings")
                        .font(.system(size: 15, weight: .bold))
                }

                Spacer()

                YTMSegmentedPill(
                    items: [
                        YTMSegmentedItem(id: SettingsTab.general, label: "General", icon: "gearshape"),
                        YTMSegmentedItem(id: SettingsTab.shortcuts, label: "Shortcuts", icon: "command"),
                        YTMSegmentedItem(id: SettingsTab.discord, label: "Discord", icon: "bubble.left.and.bubble.right")
                    ],
                    selection: $selectedTab,
                    height: 30
                )
                .frame(width: 318)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)

            Divider().opacity(0.45)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch selectedTab {
                    case .general:
                        generalTab
                    case .shortcuts:
                        shortcutsTab
                    case .discord:
                        discordTab
                    }
                }
                .padding(16)
            }
        }
        .frame(width: 560, height: 560)
        .background(YTMTheme.canvas(colorScheme))
        .tint(YTMTheme.red)
    }

    // MARK: - General Tab

    private var generalTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                YTMSectionLabel(text: "Appearance")
                YTMCard(padding: 12) {
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(YTMTheme.red.opacity(0.14))
                                .frame(width: 28, height: 28)
                            Image(systemName: "paintbrush.fill")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(YTMTheme.red)
                        }

                        Text("App Theme")
                            .font(.system(size: 12.5, weight: .medium))

                        Spacer()

                        YTMSegmentedPill(
                            items: [
                                YTMSegmentedItem(id: AppTheme.system, label: "System", icon: "laptopcomputer"),
                                YTMSegmentedItem(id: AppTheme.light, label: "Light", icon: "sun.max.fill"),
                                YTMSegmentedItem(id: AppTheme.dark, label: "Dark", icon: "moon.fill")
                            ],
                            selection: $settings.appTheme,
                            height: 28
                        )
                        .frame(width: 256)
                    }

                    rowDivider

                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(YTMTheme.red.opacity(0.14))
                                .frame(width: 28, height: 28)
                            Image(systemName: "paintpalette.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(YTMTheme.red)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Accent Color")
                                .font(.system(size: 12.5, weight: .medium))
                            Text(settings.accentColor.displayName)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        HStack(spacing: 8) {
                            ForEach(AppAccentColor.allCases) { swatch in
                                let rgb = swatch.rgb
                                let selected = settings.accentColor == swatch
                                Button {
                                    settings.accentColor = swatch
                                } label: {
                                    Circle()
                                        .fill(Color(red: rgb.r, green: rgb.g, blue: rgb.b))
                                        .frame(width: 20, height: 20)
                                        .overlay(
                                            Circle()
                                                .strokeBorder(Color.white.opacity(selected ? 0.95 : 0.0), lineWidth: 2)
                                                .padding(2)
                                        )
                                        .overlay(
                                            Circle()
                                                .strokeBorder(Color.primary.opacity(selected ? 0.45 : 0.15), lineWidth: 1)
                                        )
                                }
                                .buttonStyle(.plain)
                                .help(swatch.displayName)
                            }
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                YTMSectionLabel(text: "Startup & Window")
                YTMCard(padding: 12) {
                    YTMSettingToggleRow(
                        icon: "power",
                        title: "Launch at Login",
                        subtitle: "Start Auralis automatically when you sign in",
                        isOn: Binding(
                            get: { launchAtLogin.isEnabled },
                            set: { launchAtLogin.setEnabled($0) }
                        )
                    )
                    rowDivider
                    YTMSettingToggleRow(
                        icon: "menubar.rectangle",
                        title: "Start hidden in Menu Bar at Login",
                        subtitle: "Only hides the window when launched at login — opening manually always brings it up",
                        isOn: $settings.startHiddenInMenuBar
                    )
                    rowDivider
                    YTMSettingToggleRow(
                        icon: "music.note",
                        title: "Show track title in Menu Bar",
                        isOn: $settings.showTrackInMenuBar
                    )
                    rowDivider
                    YTMSettingToggleRow(
                        icon: "shield.checkered",
                        title: "Confirm before quitting while playing",
                        subtitle: "Prevents accidental ⌘Q from stopping your music",
                        isOn: $settings.confirmQuitWhenPlaying
                    )
                    rowDivider
                    YTMSettingToggleRow(
                        icon: "pip.enter",
                        title: "Mini Player visible across all Spaces",
                        isOn: $settings.miniPlayerOnAllSpaces
                    )
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                YTMSectionLabel(text: "Playback & Experience")
                YTMCard(padding: 12) {
                    YTMSettingToggleRow(
                        icon: "sparkles",
                        title: "Notch Dynamic Island / Top-Bar HUD",
                        subtitle: "Album art & equalizer wings on Notch, expands on hover",
                        isOn: $settings.dynamicHUDEnabled
                    )
                    rowDivider
                    YTMSettingToggleRow(
                        icon: "slider.horizontal.3",
                        title: "Auto-Switch PEQ by Audio Device",
                        subtitle: "Automatically load bound PEQ profile when switching headphones",
                        isOn: $settings.autoSwitchPEQByDevice
                    )
                    rowDivider
                    YTMSettingToggleRow(
                        icon: "speaker.wave.2.fill",
                        title: "Per-Device Volume Memory",
                        subtitle: "Remembers volume separately for each DAC / headphone",
                        isOn: $settings.perDeviceVolumeEnabled
                    )
                    rowDivider
                    YTMSettingToggleRow(
                        icon: "lock.fill",
                        title: "Auto-Pause on Screen Lock / Sleep",
                        isOn: $settings.autoPauseOnLock
                    )
                    rowDivider
                    YTMSettingToggleRow(
                        icon: "headphones",
                        title: "Auto-Pause on Audio Device Switch",
                        subtitle: "Pauses automatically if headphones disconnect",
                        isOn: $settings.autoPauseOnDeviceChange
                    )
                    rowDivider
                    YTMSettingToggleRow(
                        icon: "forward.frame.fill",
                        title: "Skip Trailing Silence",
                        subtitle: "Automatically skips long silent outros / hidden-track gaps",
                        isOn: $settings.skipSilenceEnabled
                    )
                    rowDivider
                    YTMSettingToggleRow(
                        icon: "waveform.path.ecg.rectangle",
                        title: "Smooth Hi-Fi Audio Fade",
                        subtitle: "Gentle fade-in/out on Play/Pause & 4.5s fade on Sleep/Focus timers",
                        isOn: $settings.smoothFadeEnabled
                    )
                    rowDivider
                    YTMSettingToggleRow(
                        icon: "bell.badge",
                        title: "Song change notifications",
                        subtitle: "Shown when the main window is hidden",
                        isOn: $settings.songNotificationsEnabled
                    )
                    rowDivider
                    YTMSettingToggleRow(
                        icon: "forward.end.fill",
                        title: "SponsorBlock (Skip non-music MV sections)",
                        subtitle: "Skips talking intros, skits, and credits in music videos",
                        isOn: $settings.sponsorBlockEnabled
                    )
                    rowDivider
                    YTMSettingToggleRow(
                        icon: "ear",
                        title: "Audio-Only Mode",
                        subtitle: "Switches MVs to Song mode to save GPU & battery",
                        isOn: $settings.audioOnlyMode
                    )
                    rowDivider
                    YTMSettingToggleRow(
                        icon: "waveform.badge.magnifyingglass",
                        title: "Loudness Normalization",
                        subtitle: "Gently balances quiet and loud tracks via 64-bit DSP",
                        isOn: $settings.loudnessNormalizationEnabled
                    )
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                YTMSectionLabel(text: "Music Hub Tabs (Show / Hide in Toolbar)")
                YTMCard(padding: 12) {
                    VStack(spacing: 8) {
                        ForEach(Array(MusicSource.allCases.enumerated()), id: \.element.id) { idx, src in
                            let visible = settings.isSourceVisible(src)
                            let isLastVisible = visible && settings.orderedVisibleSources.count <= 1
                            HStack(spacing: 10) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(src.accentColor.opacity(0.16))
                                        .frame(width: 26, height: 26)
                                    Image(systemName: src.iconName)
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(src.accentColor)
                                }
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(src.displayName)
                                        .font(.system(size: 12.5, weight: .medium))
                                    Text(isLastVisible ? "At least one tab must remain visible" : "Shortcut \(src.shortcutHint)")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Toggle("", isOn: Binding(
                                    get: { settings.isSourceVisible(src) },
                                    set: { settings.setSourceVisible(src, $0) }
                                ))
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.small)
                                .disabled(isLastVisible)
                            }
                            if idx < MusicSource.allCases.count - 1 {
                                rowDivider
                            }
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                YTMSectionLabel(text: "Local Remote API (Raycast / Shortcuts / Stream Deck)")
                YTMCard(padding: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        YTMSettingToggleRow(
                            icon: "network",
                            title: "Enable Localhost HTTP API (127.0.0.1)",
                            subtitle: "Control playback, PEQ & Spatial Audio from local scripts",
                            isOn: $settings.localAPIEnabled
                        )

                        if settings.localAPIEnabled {
                            rowDivider
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(localAPI.isRunning ? YTMTheme.green : .orange)
                                    .frame(width: 7.5, height: 7.5)
                                Text(localAPI.statusLabel)
                                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(.primary)
                                Spacer()
                                YTMPillButton(
                                    title: copiedCurl ? "Copied!" : "Copy curl",
                                    icon: copiedCurl ? "checkmark" : "doc.on.doc",
                                    height: 22
                                ) {
                                    let cmd = "curl -fsS -H \"Authorization: Bearer \(settings.localAPIToken)\" http://127.0.0.1:\(settings.localAPIPort)/api/status"
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(cmd, forType: .string)
                                    copiedCurl = true
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { copiedCurl = false }
                                }
                            }
                            .padding(.top, 2)

                            HStack(spacing: 6) {
                                Image(systemName: "lock.shield.fill")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(YTMTheme.green)
                                let token = settings.localAPIToken
                                let displayToken = showAPIToken
                                    ? token
                                    : (token.count > 12 ? "\(token.prefix(6))••••••••••••\(token.suffix(4))" : "••••••••••••")
                                Text(displayToken)
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .textSelection(.enabled)
                                Spacer()
                                Button {
                                    showAPIToken.toggle()
                                } label: {
                                    Image(systemName: showAPIToken ? "eye.slash" : "eye")
                                        .font(.system(size: 11))
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(.secondary)
                                .help(showAPIToken ? "Hide Bearer token" : "Reveal Bearer token")

                                YTMPillButton(
                                    title: copiedToken ? "Copied" : "Copy Token",
                                    icon: copiedToken ? "checkmark" : "key.fill",
                                    height: 21
                                ) {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(settings.localAPIToken, forType: .string)
                                    copiedToken = true
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { copiedToken = false }
                                }

                                YTMPillButton(
                                    title: regeneratedToken ? "Rotated" : "Rotate",
                                    icon: regeneratedToken ? "checkmark" : "arrow.clockwise",
                                    height: 21
                                ) {
                                    settings.regenerateLocalAPIToken()
                                    regeneratedToken = true
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { regeneratedToken = false }
                                }
                            }

                            Text("Bearer token required · Host & anti-CSRF checks enabled · 60 req/10s limit · Token is excluded from backups & sync")
                                .font(.system(size: 9.8))
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                YTMSectionLabel(text: "Permissions & Privacy")
                YTMCard(padding: 12) {
                    HStack(spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(YTMTheme.red.opacity(0.14))
                                .frame(width: 28, height: 28)
                            Image(systemName: "checkmark.shield.fill")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(YTMTheme.red)
                        }
                        VStack(alignment: .leading, spacing: 1.5) {
                            Text("System Audio & App Automation")
                                .font(.system(size: 12.5, weight: .medium))
                            Text(settings.audioCapturePermissionConfirmed
                                 ? "Review or re-grant macOS System Audio Recording & Automation permissions"
                                 : "Grant System Audio Recording access to enable 64-bit PEQ & Spatial Audio")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 6)
                        YTMPillButton(
                            title: "Permissions…",
                            icon: "lock.open",
                            isAccent: !settings.audioCapturePermissionConfirmed,
                            height: 26
                        ) {
                            onOpenPermissions()
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                YTMSectionLabel(text: "Software Updates")
                YTMCard(padding: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        YTMSettingToggleRow(
                            icon: "arrow.down.circle.fill",
                            title: "Check for Updates Automatically",
                            subtitle: "Checks GitHub Releases daily in the background (v\(updateService.currentVersion))",
                            isOn: $settings.autoCheckUpdates
                        )
                        rowDivider
                        HStack(spacing: 8) {
                            Text(updateStatusSummary)
                                .font(.system(size: 11, weight: updateService.status.isUpdateAvailable ? .semibold : .regular))
                                .foregroundStyle(updateService.status.isUpdateAvailable ? YTMTheme.red : .secondary)
                            Spacer()
                            YTMPillButton(
                                title: updateService.status == .checking ? "Checking…" : "Check Now",
                                icon: "arrow.clockwise",
                                isAccent: updateService.status.isUpdateAvailable,
                                height: 26
                            ) {
                                onCheckForUpdates()
                            }
                            .disabled(updateService.status == .checking)
                        }
                        .padding(.top, 2)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                YTMSectionLabel(text: "Cloud Sync (iCloud Drive / Folder)")
                YTMCard(padding: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Image(systemName: "icloud.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(cloudSync.isEnabled ? YTMTheme.green : .secondary)
                            VStack(alignment: .leading, spacing: 1.5) {
                                Text(cloudSync.isEnabled ? cloudSync.folderDisplayPath : "Sync PEQ profiles, bindings & stats across Macs")
                                    .font(.system(size: 12, weight: .medium))
                                    .lineLimit(1)
                                Text(cloudSync.isEnabled
                                     ? cloudSync.statusMessage
                                     : "Uses iCloud Drive or any synced folder — no paid Developer ID required")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 4)
                            if cloudSync.isEnabled {
                                YTMPillButton(title: cloudSync.isSyncing ? "Syncing…" : "Sync Now", icon: "arrow.triangle.2.circlepath", isAccent: true, height: 24) {
                                    Task { await cloudSync.syncNow() }
                                }
                                .disabled(cloudSync.isSyncing)
                                YTMPillIconButton(icon: "xmark", isDestructive: true, size: 24, help: "Disable Sync") {
                                    cloudSync.disable()
                                }
                            }
                        }

                        if !cloudSync.isEnabled {
                            HStack(spacing: 8) {
                                if CloudSyncService.defaultICloudDriveFolderURL != nil {
                                    YTMPillButton(title: "Use iCloud Drive", icon: "icloud.and.arrow.up", isAccent: true, height: 24) {
                                        cloudSync.useDefaultICloudDriveFolder()
                                    }
                                }
                                YTMPillButton(title: "Choose Folder…", icon: "folder.badge.plus", height: 24) {
                                    cloudSync.chooseSyncFolder()
                                }
                                Spacer()
                            }
                        } else {
                            HStack(spacing: 8) {
                                YTMPillButton(title: "Change Folder…", icon: "folder", height: 22) {
                                    cloudSync.chooseSyncFolder()
                                }
                                if let last = cloudSync.lastSyncAt {
                                    Text("Last: \(last.formatted(date: .omitted, time: .shortened))")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                YTMSectionLabel(text: "Scrobbling (ListenBrainz & Last.fm)")
                YTMCard(padding: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        YTMSettingToggleRow(
                            icon: "music.note.house.fill",
                            title: "ListenBrainz Scrobbling",
                            subtitle: "Paste your ListenBrainz user token to log plays across all 3 apps",
                            isOn: $settings.listenBrainzEnabled
                        )
                        if settings.listenBrainzEnabled {
                            SecureField("ListenBrainz User Token", text: $settings.listenBrainzToken)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11.5, design: .monospaced))
                        }

                        rowDivider

                        YTMSettingToggleRow(
                            icon: "radio.fill",
                            title: "Last.fm Scrobbling",
                            subtitle: "Requires Last.fm API Key, Secret & Session Key",
                            isOn: $settings.lastFmEnabled
                        )
                        if settings.lastFmEnabled {
                            HStack(spacing: 6) {
                                TextField("API Key", text: $settings.lastFmApiKey)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 11, design: .monospaced))
                                SecureField("API Secret", text: $settings.lastFmApiSecret)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 11, design: .monospaced))
                            }
                            SecureField("Session Key (sk)", text: $settings.lastFmSessionKey)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11, design: .monospaced))
                        }

                        if settings.listenBrainzEnabled || settings.lastFmEnabled {
                            HStack {
                                Text("Status: \(scrobbleService.lastStatus)")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                if scrobbleService.scrobbledCount > 0 {
                                    Text("\(scrobbleService.scrobbledCount) sent")
                                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                                        .foregroundStyle(YTMTheme.green)
                                }
                            }
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                YTMSectionLabel(text: "Backup & Restore")
                YTMCard(padding: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Text("Export or restore all PEQ profiles, device bindings, shortcuts, lyrics offsets & stats.")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 6)
                            YTMPillButton(title: "Export…", icon: "square.and.arrow.up", isAccent: true, height: 26) {
                                if let msg = onExportBackup() { backupMessage = msg }
                            }
                            YTMPillButton(title: "Restore…", icon: "square.and.arrow.down", height: 26) {
                                if let msg = onImportBackup() { backupMessage = msg }
                            }
                        }
                        if let msg = backupMessage {
                            Text(msg)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(YTMTheme.red)
                        }
                    }
                }
            }
        }
    }

    private var updateStatusSummary: String {
        switch updateService.status {
        case .idle:
            return "Current version: v\(updateService.currentVersion)"
        case .checking:
            return "Checking github.com/\(updateService.githubRepo)…"
        case .upToDate:
            return "Up to date (v\(updateService.currentVersion))"
        case .updateAvailable(let rel):
            return "Update available: v\(rel.version)"
        case .noReleasesYet:
            return "Local build v\(updateService.currentVersion) (no GitHub releases yet)"
        case .error(let msg):
            return "Check failed: \(msg)"
        }
    }

    // MARK: - Custom Global Shortcuts Tab

    private var shortcutsTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                YTMSectionLabel(text: "System-Wide Hotkeys")
                YTMCard(padding: 12) {
                    YTMSettingToggleRow(
                        icon: "command",
                        title: "Enable Global Keyboard Shortcuts",
                        subtitle: "Control music from any app without Accessibility permissions",
                        isOn: $settings.globalShortcutsEnabled
                    )
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    YTMSectionLabel(text: "Key Bindings")
                    Spacer()
                    YTMPillButton(title: "Reset Defaults", icon: "arrow.counterclockwise", height: 22) {
                        settings.globalHotKeys = .defaults
                    }
                    .padding(.bottom, 4)
                }

                YTMCard(padding: 12) {
                    YTMShortcutRecorderRow(
                        icon: "playpause.fill",
                        title: "Play / Pause",
                        binding: $settings.globalHotKeys.playPause
                    )
                    rowDivider
                    YTMShortcutRecorderRow(
                        icon: "forward.fill",
                        title: "Next Track",
                        binding: $settings.globalHotKeys.nextTrack
                    )
                    rowDivider
                    YTMShortcutRecorderRow(
                        icon: "backward.fill",
                        title: "Previous Track",
                        binding: $settings.globalHotKeys.previousTrack
                    )
                    rowDivider
                    YTMShortcutRecorderRow(
                        icon: "pip.enter",
                        title: "Toggle Mini Player",
                        binding: $settings.globalHotKeys.toggleMiniPlayer
                    )
                    rowDivider
                    YTMShortcutRecorderRow(
                        icon: "macwindow",
                        title: "Show / Hide Main Window",
                        binding: $settings.globalHotKeys.toggleMainWindow
                    )
                    rowDivider
                    YTMShortcutRecorderRow(
                        icon: "slider.horizontal.3",
                        title: "Toggle PEQ ON / OFF",
                        binding: $settings.globalHotKeys.togglePEQ
                    )
                    rowDivider
                    YTMShortcutRecorderRow(
                        icon: "arrow.left.arrow.right",
                        title: "Switch PEQ Slot (A ↔ B)",
                        binding: $settings.globalHotKeys.switchPEQSlot
                    )
                    rowDivider
                    YTMShortcutRecorderRow(
                        icon: "cloud.rain.fill",
                        title: "Toggle Ambient Mixer",
                        binding: $settings.globalHotKeys.toggleAmbientMixer
                    )
                    rowDivider
                    YTMShortcutRecorderRow(
                        icon: "captions.bubble.fill",
                        title: "Toggle Desktop Lyrics",
                        binding: $settings.globalHotKeys.toggleDesktopLyrics
                    )
                    rowDivider
                    YTMShortcutRecorderRow(
                        icon: "waveform.path.badge.minus",
                        title: "Duck Audio (15%)",
                        binding: $settings.globalHotKeys.toggleDuck
                    )
                }
                .opacity(settings.globalShortcutsEnabled ? 1.0 : 0.45)
                .disabled(!settings.globalShortcutsEnabled)

                Text("Click any shortcut pill and press a new key combination (must include ⌘, ⌥, or ⌃). Press Esc to cancel.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                    .padding(.top, 4)
            }
        }
    }

    // MARK: - Discord RPC Tab

    private var discordTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                YTMSectionLabel(text: "Connection")
                YTMCard(padding: 14) {
                    YTMSettingToggleRow(
                        icon: "bubble.left.and.bubble.right.fill",
                        title: "Enable Discord Rich Presence",
                        subtitle: "Broadcasts your active listening track with live progress bar",
                        isOn: $settings.discordRPCEnabled
                    )

                    rowDivider

                    HStack(spacing: 10) {
                        Text("Status")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        HStack(spacing: 6) {
                            Circle()
                                .fill(discordRPC.isConnected ? YTMTheme.green : Color.secondary.opacity(0.5))
                                .frame(width: 8, height: 8)
                            Text(discordRPC.statusText)
                                .font(.system(size: 12, weight: .semibold))
                        }
                    }
                    .padding(.vertical, 7)

                    rowDivider

                    HStack(spacing: 10) {
                        Text("Activity")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(discordRPC.activityStatusText)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.primary.opacity(0.85))
                            .lineLimit(1)
                        YTMPillButton(title: "Refresh", icon: "arrow.clockwise", height: 24) {
                            discordRPC.refreshNow()
                        }
                    }
                    .padding(.vertical, 6)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                YTMSectionLabel(text: "Application ID")
                YTMCard(padding: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Discord Application Client ID")
                            .font(.system(size: 12, weight: .medium))

                        YTMTextField(placeholder: "463151177836658699", text: $settings.discordClientID, monospaced: true)

                        Text("In Discord → Settings → Activity Privacy, make sure 'Share your detected activities with others' is enabled and your status is not set to Invisible.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private var rowDivider: some View {
        Divider().opacity(0.45).padding(.leading, 39)
    }
}

// MARK: - Interactive Shortcut Recorder Row

private struct YTMShortcutRecorderRow: View {
    let icon: String
    let title: String
    @Binding var binding: GlobalHotKeyBinding

    @State private var isRecording = false
    @State private var monitor: Any? = nil

    var body: some View {
        HStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isRecording ? YTMTheme.red : YTMTheme.red.opacity(0.14))
                    .frame(width: 28, height: 28)
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(isRecording ? .white : YTMTheme.red)
            }

            Text(title)
                .font(.system(size: 12.5, weight: .medium))

            Spacer()

            Button {
                if isRecording {
                    stopRecording()
                } else {
                    startRecording()
                }
            } label: {
                Group {
                    if isRecording {
                        Text("Press shortcut…")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .frame(minWidth: 96, minHeight: 26)
                            .background(YTMTheme.red)
                            .clipShape(Capsule())
                    } else {
                        ShortcutKeycapsView(combo: binding.displayString)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 3)
                            .background(Color.clear)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 5)
        .onDisappear { stopRecording() }
    }

    private func startRecording() {
        stopRecording()
        isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Esc cancels recording cleanly
            if Int(event.keyCode) == kVK_Escape {
                stopRecording()
                return nil
            }
            let carbonMods = GlobalHotKeyBinding.carbonModifiers(from: event.modifierFlags)
            // Require at least Command, Option, or Control so plain typing isn't hijacked
            let hasPrimaryMod = (carbonMods & UInt32(cmdKey | optionKey | controlKey)) != 0
            guard hasPrimaryMod else { return nil }

            binding = GlobalHotKeyBinding(keyCode: UInt32(event.keyCode), modifiers: carbonMods)
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        isRecording = false
        if let m = monitor {
            NSEvent.removeMonitor(m)
            monitor = nil
        }
    }
}
