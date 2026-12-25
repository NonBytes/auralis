import AppKit
import SwiftUI

@MainActor
final class PermissionsWindowController: NSWindowController, NSWindowDelegate {
    static let windowSize = NSSize(width: 540, height: 575)

    private let makeRootView: () -> PermissionsView
    private let scrollState = PermissionsScrollState()

    init(settings: AppSettings, dspService: NativeAudioDSPService, externalBridge: ExternalPlayerBridge) {
        var closeHandler: (() -> Void)?
        let scrollState = self.scrollState
        self.makeRootView = {
            PermissionsView(
                settings: settings,
                dspService: dspService,
                externalBridge: externalBridge,
                scrollState: scrollState,
                onClose: { closeHandler?() }
            )
        }

        let window = EscClosableWindow(
            contentRect: NSRect(origin: .zero, size: Self.windowSize),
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

    func showAndFocus(focusTidal: Bool = false) {
        if let window = window, window.contentViewController == nil {
            window.setContentViewControllerPreservingFrame(NSHostingController(rootView: makeRootView()))
        }
        if focusTidal {
            scrollState.focusTidalToken &+= 1
        }
        window?.center()
        window?.bringToFrontAndFocus(forceFront: true)
    }

    func closeWindow() {
        window?.orderOut(nil)
        window?.setContentViewControllerPreservingFrame(nil)
    }

    func windowWillClose(_ notification: Notification) {
        window?.setContentViewControllerPreservingFrame(nil)
    }
}

@MainActor
private final class PermissionsScrollState: ObservableObject {
    @Published var focusTidalToken: Int = 0
}

struct PermissionsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var settings: AppSettings
    @ObservedObject var dspService: NativeAudioDSPService
    @ObservedObject var externalBridge: ExternalPlayerBridge
    @ObservedObject fileprivate var scrollState: PermissionsScrollState
    let onClose: () -> Void

    private enum PermLang: String, CaseIterable, Identifiable {
        case en = "EN"
        case th = "TH"
        var id: String { rawValue }
    }

    @State private var lang: PermLang = .en
    @State private var copiedTidalCmd: Bool = false

    private var isTH: Bool { lang == .th }

    private func uiFont(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        isTH ? AppFonts.thai(size: size, weight: weight) : .system(size: size, weight: weight)
    }

    private var tidalBadge: (label: String, color: Color, icon: String) {
        if externalBridge.tidalAccessibilityTrusted && externalBridge.tidalHelperName != nil {
            return (isTH ? "พร้อมใช้งาน" : "Ready", YTMTheme.green, "checkmark.circle.fill")
        }
        if externalBridge.tidalAccessibilityTrusted {
            return (isTH ? "ยังไม่มี Helper" : "Helper Missing", .orange, "terminal.fill")
        }
        return (isTH ? "ไม่บังคับ" : "Optional", .secondary, "hand.raised.fill")
    }

    private var audioBadge: (label: String, color: Color, icon: String) {
        if dspService.isRequestingAudioPermission {
            return (isTH ? "รอ macOS…" : "Waiting for macOS…", .orange, "hourglass")
        }
        if dspService.status.isHealthyActive {
            return (isTH ? "อนุญาตและทำงานอยู่" : "Granted & Active", YTMTheme.green, "checkmark.circle.fill")
        }
        if settings.audioCapturePermissionConfirmed {
            if case .permissionRequired = dspService.status {
                return (isTH ? "เปิดใน System Settings" : "Allow in System Settings", YTMTheme.red, "exclamationmark.triangle.fill")
            }
            return (isTH ? "อนุญาตแล้ว (กดเล่นเพลง)" : "Granted (Play a song)", YTMTheme.green, "checkmark.circle.fill")
        }
        return (isTH ? "จำเป็นสำหรับ DSP" : "Required for DSP", YTMTheme.red, "lock.fill")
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
                    Text(isTH ? "สิทธิ์การเข้าถึง & ระบบเสียง" : "Permissions & Audio Access")
                        .font(uiFont(16, weight: .bold))
                    Text(
                        settings.hadPreviouslyConfirmedAudioPermission
                            ? (isTH
                               ? "Auralis มีการอัปเดต — กดปุ่ม Grant ด้านล่างเพื่ออนุญาตสิทธิ์ System Audio ใหม่อีกครั้ง"
                               : "Auralis was updated — click Grant below to re-approve macOS System Audio access")
                            : (isTH
                               ? "ตรวจสอบสิทธิ์ที่ Auralis ขอใช้ก่อนกดยืนยันกับ macOS"
                               : "Review what Auralis requests before macOS asks for your approval")
                    )
                        .font(uiFont(11.3))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                YTMSegmentedPill(
                    items: PermLang.allCases.map { YTMSegmentedItem(id: $0, label: $0.rawValue, icon: nil) },
                    selection: $lang,
                    height: 24
                )
                .frame(width: 82)
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, 16)

            Divider().opacity(0.45)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                    // Card 1: System Audio Recording (CoreAudio Process Tap)
                    VStack(alignment: .leading, spacing: 4) {
                        YTMSectionLabel(text: isTH ? "จำเป็นสำหรับระบบเสียง 64-Bit DSP" : "Required for 64-Bit Audio Engine")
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
                                        Text(isTH ? "บันทึกเสียงระบบ (System Audio Recording)" : "System Audio Recording")
                                            .font(uiFont(13.5, weight: .bold))
                                        Text("macOS CoreAudio Process Tap")
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(.secondary)
                                    }

                                    Spacer()

                                    HStack(spacing: 4) {
                                        Image(systemName: audioBadge.icon)
                                            .font(.system(size: 10, weight: .semibold))
                                        Text(audioBadge.label)
                                            .font(uiFont(10.5, weight: .semibold))
                                    }
                                    .foregroundStyle(audioBadge.color)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(audioBadge.color.opacity(0.12))
                                    .clipShape(Capsule())
                                }

                                Text(isTH
                                     ? "ใช้สำหรับส่งเสียงแบบเรียลไทม์ผ่านระบบ 64-bit Parametric EQ, โปรไฟล์หูฟัง AutoEQ, MSEB, Binaural Spatial Audio, Crossfeed, Loudness Normalization และ Live RTA Spectrum สำหรับ YouTube Music, Spotify, Apple Music, TIDAL หรือเสียงทั้งหมดของ Mac"
                                     : "Used to route audio in real time through Auralis’s 64-bit Parametric EQ, AutoEQ headphone profiles, Binaural Spatial Audio, Crossfeed, Loudness Normalization, and Live RTA Spectrum across YouTube Music, Spotify, Apple Music, TIDAL, or All Mac Audio.")
                                    .font(uiFont(11.3))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)

                                HStack(spacing: 7) {
                                    Image(systemName: "lock.shield.fill")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(YTMTheme.green)
                                    Text(isTH
                                         ? "ประมวลผล DSP ในหน่วยความจำเครื่อง 100% — Auralis ไม่เคยอัด เก็บ หรืออัปโหลดเสียงของคุณ"
                                         : "100% local in-memory DSP — Auralis never records, saves, or uploads your audio.")
                                        .font(uiFont(10.8, weight: .medium))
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
                                            ? (isTH ? "กำลังขอสิทธิ์…" : "Requesting…")
                                            : (isAudioGrantedOrReady
                                               ? (isTH ? "ตรวจสอบสิทธิ์อีกครั้ง" : "Re-verify Access")
                                               : (isTH ? "อนุญาตสิทธิ์เสียงระบบ" : "Grant System Audio Access")),
                                        icon: dspService.isRequestingAudioPermission ? "hourglass" : "lock.open.fill",
                                        isAccent: !isAudioGrantedOrReady,
                                        height: 30
                                    ) {
                                        dspService.requestAudioCaptureAccess()
                                    }
                                    .disabled(dspService.isRequestingAudioPermission)

                                    YTMPillButton(
                                        title: isTH ? "เปิด System Settings" : "Open System Settings",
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
                        YTMSectionLabel(text: isTH ? "ไม่บังคับ — ศูนย์รวมแอปเพลง" : "Optional — Multi-App Hub")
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
                                        Text(isTH ? "ควบคุมแอปอัตโนมัติ (Spotify & Apple Music)" : "App Automation (Spotify & Apple Music)")
                                            .font(uiFont(13, weight: .semibold))
                                        Text(isTH ? "macOS จะถามอัตโนมัติเมื่อคุณสลับไปแท็บ Spotify หรือ Apple Music" : "Requested automatically when you switch to Spotify or Apple Music")
                                            .font(uiFont(10.5))
                                            .foregroundStyle(.secondary)
                                    }

                                    Spacer()

                                    Text(isTH ? "ไม่บังคับ" : "Optional")
                                        .font(uiFont(10, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Color.primary.opacity(0.07))
                                        .clipShape(Capsule())
                                }

                                Text(isTH
                                     ? "ช่วยให้ Auralis อ่านชื่อเพลงที่กำลังเล่น แสดงเนื้อเพลงซิงค์ เก็บสถิติการฟัง และสั่งเล่น/หยุด ข้ามเพลง เลื่อนเวลา และปรับเสียงให้ Spotify กับ Apple Music ได้"
                                     : "Lets Auralis read now-playing track info, display synced lyrics & listening stats, and send Play/Pause, Skip, Seek, and Volume controls to Spotify and Apple Music.")
                                    .font(uiFont(11.3))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)

                                HStack {
                                    YTMPillButton(
                                        title: isTH ? "ตั้งค่า Automation" : "Automation Settings",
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
                    // Card 3: TIDAL Desktop (Helper & Accessibility)
                    VStack(alignment: .leading, spacing: 4) {
                        YTMSectionLabel(text: isTH ? "ไม่บังคับ — การเชื่อมต่อ TIDAL Desktop" : "Optional — TIDAL Desktop Integration")
                        YTMCard(padding: 14) {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(spacing: 10) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .fill(MusicSource.tidal.accentColor.opacity(0.15))
                                            .frame(width: 34, height: 34)
                                        Image(systemName: MusicSource.tidal.iconName)
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundStyle(MusicSource.tidal.accentColor)
                                    }

                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(isTH ? "ควบคุม TIDAL & สลับเล่นพื้นหลัง" : "TIDAL Desktop Control & Switching")
                                            .font(uiFont(13, weight: .bold))
                                        Text(isTH ? "Helper ดึงชื่อเพลง + Accessibility สำหรับสั่งเล่นจากพื้นหลัง" : "Metadata helper + Accessibility for background resume")
                                            .font(uiFont(10.5))
                                            .foregroundStyle(.secondary)
                                    }

                                    Spacer()

                                    HStack(spacing: 4) {
                                        Image(systemName: tidalBadge.icon)
                                            .font(.system(size: 9.5, weight: .semibold))
                                        Text(tidalBadge.label)
                                            .font(uiFont(10, weight: .semibold))
                                    }
                                    .foregroundStyle(tidalBadge.color)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3.5)
                                    .background(tidalBadge.color.opacity(0.12))
                                    .clipShape(Capsule())
                                }

                                VStack(spacing: 7) {
                                    HStack(spacing: 8) {
                                        Image(systemName: externalBridge.tidalHelperName != nil ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                                            .font(.system(size: 12))
                                            .foregroundStyle(externalBridge.tidalHelperName != nil ? YTMTheme.green : .orange)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(externalBridge.tidalHelperName.map { "\($0) Helper" } ?? "media-control Helper")
                                                .font(.system(size: 11.5, weight: .semibold))
                                            Text(isTH
                                                 ? "ใช้อ่านชื่อเพลง ปกอัลบั้ม และแถบเวลาสด (ไม่ต้องใช้ Accessibility)"
                                                 : "Reads live title, artwork & scrubber (no Accessibility needed)")
                                                .font(uiFont(10))
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Text(externalBridge.tidalHelperName != nil
                                             ? (isTH ? "ติดตั้งแล้ว" : "Installed")
                                             : (isTH ? "ยังไม่ติดตั้ง" : "Missing"))
                                            .font(uiFont(10, weight: .semibold))
                                            .foregroundStyle(externalBridge.tidalHelperName != nil ? YTMTheme.green : .orange)
                                    }

                                    Divider().opacity(0.35)

                                    HStack(spacing: 8) {
                                        Image(systemName: externalBridge.tidalAccessibilityTrusted ? "checkmark.shield.fill" : "hand.raised.fill")
                                            .font(.system(size: 12))
                                            .foregroundStyle(externalBridge.tidalAccessibilityTrusted ? YTMTheme.green : .orange)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(isTH ? "Accessibility (สลับเล่นพื้นหลัง & Shuffle/Repeat)" : "Accessibility (Background Switching & Shuffle/Repeat)")
                                                .font(uiFont(11.3, weight: .semibold))
                                            Text(isTH
                                                 ? "สั่งเมนู TIDAL → Playback แบบเงียบๆ หลังเล่น Apple Music / Spotify"
                                                 : "Triggers TIDAL → Playback silently after Apple Music / Spotify")
                                                .font(uiFont(10))
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Text(externalBridge.tidalAccessibilityTrusted
                                             ? (isTH ? "อนุญาตแล้ว" : "Granted")
                                             : (isTH ? "ยังไม่อนุญาต" : "Not Granted"))
                                            .font(uiFont(10, weight: .semibold))
                                            .foregroundStyle(externalBridge.tidalAccessibilityTrusted ? YTMTheme.green : .orange)
                                    }
                                }
                                .padding(10)
                                .background(Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04))
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

                                Text(isTH
                                     ? "เนื่องจาก TIDAL Desktop ไม่มี AppleScript dictionary และ macOS MediaRemote สั่งได้เฉพาะแอปที่เล่นอยู่ สิทธิ์ Accessibility (พร้อมคำขอ System Events ครั้งแรกครั้งเดียว) จึงช่วยให้ Auralis สั่งเล่น/หยุด/Shuffle/Repeat ของ TIDAL ได้โดยไม่ต้องดึงหน้าต่างแอปขึ้นมาบัง · หากมิเตอร์ DSP นิ่ง ให้ปิด **Exclusive Mode** ใน TIDAL → Settings → Audio"
                                     : "Because TIDAL Desktop has no AppleScript dictionary and macOS MediaRemote only controls the active player, Accessibility (plus a one-time System Events prompt) lets Auralis resume TIDAL without bringing it forward. Turn off **Exclusive Mode** in TIDAL → Settings → Audio if the DSP meter stays flat.")
                                    .font(uiFont(10.8))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)

                                HStack(spacing: 8) {
                                    YTMPillButton(
                                        title: externalBridge.tidalAccessibilityTrusted
                                            ? (isTH ? "ตรวจสอบอีกครั้ง" : "Re-verify")
                                            : (isTH ? "อนุญาต Accessibility" : "Grant Accessibility"),
                                        icon: externalBridge.tidalAccessibilityTrusted ? "arrow.clockwise" : "lock.open.fill",
                                        isAccent: !externalBridge.tidalAccessibilityTrusted,
                                        accentColor: MusicSource.tidal.accentColor,
                                        height: 28
                                    ) {
                                        if externalBridge.tidalAccessibilityTrusted {
                                            externalBridge.refreshTidalHelper()
                                        } else {
                                            externalBridge.requestTidalAccessibility()
                                        }
                                    }

                                    YTMPillButton(
                                        title: isTH ? "ตั้งค่า Accessibility" : "Accessibility Settings",
                                        icon: "gearshape",
                                        height: 28
                                    ) {
                                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                                            NSWorkspace.shared.open(url)
                                        }
                                    }

                                    if externalBridge.tidalHelperName == nil {
                                        YTMPillButton(
                                            title: copiedTidalCmd
                                                ? (isTH ? "คัดลอกแล้ว!" : "Copied!")
                                                : (isTH ? "คัดลอกคำสั่งติดตั้ง" : "Copy Install Cmd"),
                                            icon: copiedTidalCmd ? "checkmark" : "doc.on.doc",
                                            height: 28
                                        ) {
                                            TidalMediaBridge.copyInstallCommand()
                                            copiedTidalCmd = true
                                            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { copiedTidalCmd = false }
                                        }
                                    }

                                    Spacer()
                                }
                                .padding(.top, 2)
                            }
                        }
                    }
                    .id("tidal-permissions-card")
                }
                .padding(18)
                }
                .onAppear {
                    externalBridge.refreshTidalHelper()
                    if scrollState.focusTidalToken > 0 {
                        scrollToTidal(proxy: proxy, delayed: true)
                    }
                }
                .onChange(of: scrollState.focusTidalToken) { _, _ in
                    externalBridge.refreshTidalHelper()
                    scrollToTidal(proxy: proxy, delayed: false)
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    externalBridge.refreshTidalHelper()
                }
            }

            Divider().opacity(0.45)

            // Footer
            HStack(spacing: 10) {
                Text(isTH ? "เปิดดูหน้านี้ใหม่ได้ตลอดที่ Settings → Permissions" : "You can revisit this anytime in Settings → Permissions")
                    .font(uiFont(10.5))
                    .foregroundStyle(.secondary)

                Spacer()

                if !isAudioGrantedOrReady {
                    YTMPillButton(title: isTH ? "ข้ามไปก่อน" : "Skip for Now", icon: nil, height: 28) {
                        onClose()
                    }
                }

                YTMPillButton(
                    title: isAudioGrantedOrReady
                        ? (isTH ? "เข้าสู่ Auralis" : "Continue to Auralis")
                        : (isTH ? "เสร็จสิ้น" : "Done"),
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
        .frame(width: PermissionsWindowController.windowSize.width, height: PermissionsWindowController.windowSize.height)
        .background(YTMTheme.canvas(colorScheme))
        .tint(YTMTheme.red)
    }

    private func scrollToTidal(proxy: ScrollViewProxy, delayed: Bool) {
        let action = {
            withAnimation(.easeOut(duration: 0.25)) {
                proxy.scrollTo("tidal-permissions-card", anchor: .bottom)
            }
        }
        if delayed {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: action)
        } else {
            action()
        }
    }
}
