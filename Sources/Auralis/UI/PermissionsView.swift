import AppKit
import SwiftUI

@MainActor
final class PermissionsWindowController: NSWindowController, NSWindowDelegate {
    private let makeRootView: () -> PermissionsView

    init(settings: AppSettings, dspService: NativeAudioDSPService) {
        var closeHandler: (() -> Void)?
        self.makeRootView = {
            PermissionsView(
                settings: settings,
                dspService: dspService,
                onClose: { closeHandler?() }
            )
        }

        let window = EscClosableWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 530),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Permissions — Auralis"
        window.isReleasedWhenClosed = false
        window.center()

        super.init(window: window)
        window.delegate = self

        closeHandler = { [weak self] in
            self?.closeWindow()
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func showAndFocus() {
        if let window = window, window.contentViewController == nil {
            window.setContentViewControllerPreservingFrame(NSHostingController(rootView: makeRootView()))
        }
        window?.center()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func closeWindow() {
        window?.orderOut(nil)
        window?.setContentViewControllerPreservingFrame(nil)
    }

    func windowWillClose(_ notification: Notification) {
        window?.setContentViewControllerPreservingFrame(nil)
    }
}

struct PermissionsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var settings: AppSettings
    @ObservedObject var dspService: NativeAudioDSPService
    let onClose: () -> Void

    private var audioBadge: (label: String, color: Color, icon: String) {
        if dspService.isRequestingAudioPermission {
            return ("Waiting for macOS…", .orange, "hourglass")
        }
        if dspService.status.isHealthyActive {
            return ("Granted & Active", YTMTheme.green, "checkmark.circle.fill")
        }
        if settings.audioCapturePermissionConfirmed {
            if case .permissionRequired = dspService.status {
                return ("Allow in System Settings", YTMTheme.red, "exclamationmark.triangle.fill")
            }
            return ("Granted (Play a song)", YTMTheme.green, "checkmark.circle.fill")
        }
        return ("Required for DSP", YTMTheme.red, "lock.fill")
    }

    private var isAudioGrantedOrReady: Bool {
        if dspService.status.isHealthyActive { return true }
        if settings.audioCapturePermissionConfirmed {
            if case .permissionRequired = dspService.status { return false }
            return true
        }
        return false
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [YTMTheme.red, Color(red: 0.72, green: 0.04, blue: 0.22)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 42, height: 42)
                    Image(systemName: "checkmark.shield.fill")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.white)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("Permissions & Audio Access")
                        .font(.system(size: 16, weight: .bold))
                    Text(
                        settings.hadPreviouslyConfirmedAudioPermission
                            ? "Auralis was updated — click Grant below to re-approve macOS System Audio access"
                            : "Review what Auralis requests before macOS asks for your approval"
                    )
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }

                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, 16)

            Divider().opacity(0.45)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // Card 1: System Audio Recording (CoreAudio Process Tap)
                    VStack(alignment: .leading, spacing: 4) {
                        YTMSectionLabel(text: "Required for 64-Bit Audio Engine")
                        YTMCard(padding: 14) {
                            VStack(alignment: .leading, spacing: 11) {
                                HStack(spacing: 10) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .fill(YTMTheme.red.opacity(0.14))
                                            .frame(width: 34, height: 34)
                                        Image(systemName: "waveform.circle.fill")
                                            .font(.system(size: 17, weight: .semibold))
                                            .foregroundStyle(YTMTheme.red)
                                    }

                                    VStack(alignment: .leading, spacing: 1) {
                                        Text("System Audio Recording")
                                            .font(.system(size: 13.5, weight: .bold))
                                        Text("macOS CoreAudio Process Tap")
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(.secondary)
                                    }

                                    Spacer()

                                    HStack(spacing: 4) {
                                        Image(systemName: audioBadge.icon)
                                            .font(.system(size: 10, weight: .semibold))
                                        Text(audioBadge.label)
                                            .font(.system(size: 10.5, weight: .semibold))
                                    }
                                    .foregroundStyle(audioBadge.color)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(audioBadge.color.opacity(0.12))
                                    .clipShape(Capsule())
                                }

                                Text("Used to route audio in real time through Auralis’s 64-bit Parametric EQ, AutoEQ headphone profiles, Binaural Spatial Audio, Crossfeed, Loudness Normalization, and Live RTA Spectrum across YouTube Music, Spotify, Apple Music, or All Mac Audio.")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)

                                HStack(spacing: 7) {
                                    Image(systemName: "lock.shield.fill")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(YTMTheme.green)
                                    Text("100% local in-memory DSP — Auralis never records, saves, or uploads your audio.")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(.primary.opacity(0.85))
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(YTMTheme.green.opacity(colorScheme == .dark ? 0.12 : 0.09))
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                                HStack(spacing: 8) {
                                    YTMPillButton(
                                        title: dspService.isRequestingAudioPermission
                                            ? "Requesting…"
                                            : (isAudioGrantedOrReady ? "Re-verify Access" : "Grant System Audio Access"),
                                        icon: dspService.isRequestingAudioPermission ? "hourglass" : "lock.open.fill",
                                        isAccent: !isAudioGrantedOrReady,
                                        height: 30
                                    ) {
                                        dspService.requestAudioCaptureAccess()
                                    }
                                    .disabled(dspService.isRequestingAudioPermission)

                                    YTMPillButton(
                                        title: "Open System Settings",
                                        icon: "gearshape",
                                        height: 30
                                    ) {
                                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture") {
                                            NSWorkspace.shared.open(url)
                                        }
                                    }

                                    Spacer()
                                }
                                .padding(.top, 2)
                            }
                        }
                    }

                    // Card 2: App Automation (Spotify & Apple Music)
                    VStack(alignment: .leading, spacing: 4) {
                        YTMSectionLabel(text: "Optional — Multi-App Hub")
                        YTMCard(padding: 14) {
                            VStack(alignment: .leading, spacing: 9) {
                                HStack(spacing: 10) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .fill(Color.primary.opacity(0.07))
                                            .frame(width: 34, height: 34)
                                        Image(systemName: "music.note.house.fill")
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundStyle(.primary.opacity(0.8))
                                    }

                                    VStack(alignment: .leading, spacing: 1) {
                                        Text("App Automation (Spotify & Apple Music)")
                                            .font(.system(size: 13, weight: .semibold))
                                        Text("Requested automatically when you switch to Spotify or Apple Music")
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(.secondary)
                                    }

                                    Spacer()

                                    Text("Optional")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Color.primary.opacity(0.07))
                                        .clipShape(Capsule())
                                }

                                Text("Lets Auralis read now-playing track info, display synced lyrics & listening stats, and send Play/Pause, Skip, Seek, and Volume controls to Spotify and Apple Music.")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)

                                HStack {
                                    YTMPillButton(
                                        title: "Automation Settings",
                                        icon: "arrow.up.forward.app",
                                        height: 26
                                    ) {
                                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                                            NSWorkspace.shared.open(url)
                                        }
                                    }
                                    Spacer()
                                }
                            }
                        }
                    }
                }
                .padding(18)
            }

            Divider().opacity(0.45)

            // Footer
            HStack(spacing: 10) {
                Text("You can revisit this anytime in Settings → Permissions")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)

                Spacer()

                if !isAudioGrantedOrReady {
                    YTMPillButton(title: "Skip for Now", icon: nil, height: 28) {
                        onClose()
                    }
                }

                YTMPillButton(
                    title: isAudioGrantedOrReady ? "Continue to Auralis" : "Done",
                    icon: isAudioGrantedOrReady ? "checkmark" : nil,
                    isAccent: isAudioGrantedOrReady,
                    height: 28
                ) {
                    onClose()
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
        .frame(width: 520, height: 530)
        .background(YTMTheme.canvas(colorScheme))
        .tint(YTMTheme.red)
    }
}
