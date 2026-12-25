import AppKit
import SwiftUI

@MainActor
final class HelpGuideWindowController: NSWindowController {
    private let version: String
    private let makeView: () -> HelpGuideView

    init(version: String) {
        self.version = version
        let window = EscClosableWindow(
            contentRect: NSRect(x: 0, y: 0, width: 820, height: 680),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Auralis Guide & Features"
        window.minSize = NSSize(width: 620, height: 500)
        window.isReleasedWhenClosed = false
        window.center()

        var closeHandler: (() -> Void) = {}
        self.makeView = {
            HelpGuideView(version: version, onClose: { closeHandler() })
        }
        super.init(window: window)
        closeHandler = { [weak self] in
            self?.window?.orderOut(nil)
            self?.window?.setContentViewControllerPreservingFrame(nil)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func showAndFocus() {
        guard let window else { return }
        if window.contentViewController == nil {
            window.setContentViewControllerPreservingFrame(NSHostingController(rootView: makeView()))
        }
        window.bringToFrontAndFocus(forceFront: false)
    }
}

private enum HelpGuideLang: String, CaseIterable, Identifiable {
    case en = "EN"
    case th = "TH"
    var id: String { rawValue }
}

private struct GuideItem: Identifiable {
    let id: String
    let nameEN: String
    let nameTH: String
    let detailEN: String
    let detailTH: String
    let tipEN: String?
    let tipTH: String?
    let keys: String?

    init(
        _ id: String,
        nameEN: String,
        nameTH: String,
        detailEN: String,
        detailTH: String,
        tipEN: String? = nil,
        tipTH: String? = nil,
        keys: String? = nil
    ) {
        self.id = id
        self.nameEN = nameEN
        self.nameTH = nameTH
        self.detailEN = detailEN
        self.detailTH = detailTH
        self.tipEN = tipEN
        self.tipTH = tipTH
        self.keys = keys
    }
}

private struct GuideSection: Identifiable {
    let id: String
    let icon: String
    let color: Color
    let titleEN: String
    let titleTH: String
    let chipEN: String
    let chipTH: String
    var keys: String? = nil
    let items: [GuideItem]
}

struct HelpGuideView: View {
    @Environment(\.colorScheme) private var colorScheme
    let version: String
    let onClose: () -> Void

    @State private var lang: HelpGuideLang = .en
    @State private var selectedCategory: String = "all"
    @State private var searchQuery: String = ""

    private var isTH: Bool { lang == .th }
    private var cardBg: Color { YTMTheme.card(colorScheme) }
    private var cardBorder: Color { YTMTheme.cardBorder(colorScheme) }

    private static let sections: [GuideSection] = [
        GuideSection(
            id: "hub",
            icon: "music.note.house.fill",
            color: YTMTheme.red,
            titleEN: "5-Source Unified Music Hub",
            titleTH: "ศูนย์รวมเพลง 5 แหล่ง (Music Hub)",
            chipEN: "Hub & TIDAL",
            chipTH: "Hub & TIDAL",
            items: [
                GuideItem("sources",
                          nameEN: "YouTube Music · Spotify · Apple Music · TIDAL · Local Lossless",
                          nameTH: "YouTube Music · Spotify · Apple Music · TIDAL · Local Lossless",
                          detailEN: "Switch between all 5 music sources instantly with per-app brand theming, zero-flicker transitions, and automatic exclusive playback (starting one app pauses the others without launching closed apps).",
                          detailTH: "สลับฟังทั้ง 5 แอปได้ทันทีพร้อมธีมสีเฉพาะของแต่ละแอป และระบบ Smart Exclusive Playback (กดเล่นแอปหนึ่ง แอปอื่นที่เปิดอยู่จะหยุดให้อัตโนมัติ โดยไม่เปิดแอปที่ปิดอยู่)",
                          keys: "⌥⌘1 – ⌥⌘5"),
                GuideItem("show_hide_tabs",
                          nameEN: "Customizable Show / Hide Tabs",
                          nameTH: "เลือกเปิด/ปิดแท็บแอปด้านบนได้",
                          detailEN: "Hide apps you don't use in Settings → General → Music Hub Tabs. The top toolbar pill resizes automatically and always keeps at least 1 tab visible.",
                          detailTH: "ปิดแอปที่ไม่ได้ใช้ได้ใน Settings → General → Music Hub Tabs แถบ switcher ด้านบนจะหด/ขยายขนาดให้อัตโนมัติ และบังคับเหลืออย่างน้อย 1 แท็บเสมอ"),
                GuideItem("unified_transport",
                          nameEN: "Unified Toolbar Transport & Cross-App Song Jumper",
                          nameTH: "แถบควบคุมกลาง & ข้ามแอปฟังเพลงเดียวกัน",
                          detailEN: "The live toolbar pill always controls whichever app is actively playing, even while browsing another tab. Use ⌘K or right-click Dock → Open Current Song In… to jump and auto-play on YouTube Music, Apple Music Library, or Local Lossless.",
                          detailTH: "แถบเล่นด้านบนจะคุมแอปที่กำลังเล่นเพลงจริงเสมอแม้ดูแท็บอื่นอยู่ กด ⌘K หรือคลิกขวาที่ Dock → Open Current Song In… เพื่อกระโดดไปเปิดเพลงเดียวกันข้ามแอปได้ทันที (auto-play บน YT Music, Apple Music Library และ Local)",
                          keys: "⌘K"),
                GuideItem("tidal",
                          nameEN: "TIDAL Desktop Integration (Zero-OAuth)",
                          nameTH: "การเชื่อมต่อ TIDAL Desktop (ไม่ต้องล็อกอิน API)",
                          detailEN: "Routes TIDAL.app HiRes FLAC audio directly through Auralis's 64-bit PEQ, MSEB, Spatial Audio & meters. Includes optional media-control stream for metadata/artwork, Shuffle & Repeat via Playback menu, 64-bit DSP Volume (-48..0 dB + Unity 0 dB), pinned per-tab DAC Sample Rate chips, and in-app Quick Search dropdown.",
                          detailTH: "ดึงเสียง HiRes FLAC จาก TIDAL.app เข้าสู่ 64-bit PEQ, MSEB, Spatial และมิเตอร์ของ Auralis โดยตรง รองรับ media-control สำหรับชื่อเพลง/ปกแบบเรียลไทม์, ปุ่ม Shuffle/Repeat, 64-bit DSP Volume (-48..0 dB + ปุ่ม 0 dB), ปักหมุด DAC Sample Rate ประจำแท็บ และช่องค้นหาเปิดตรงเข้า TIDAL.app",
                          tipEN: "Install optional helper: brew tap ungive/media-control && brew trust ungive/media-control && brew install media-control. Disable Exclusive Mode in TIDAL settings for DSP capture, and grant Accessibility in Settings → Permissions for silent background switching.",
                          tipTH: "ติดตั้ง helper (ไม่บังคับ): brew tap ungive/media-control && brew trust ungive/media-control && brew install media-control · ปิด Exclusive Mode ใน TIDAL เพื่อให้ DSP จับเสียงได้ · กด Allow Accessibility ใน Settings → Permissions เพื่อให้สั่งเล่นพื้นหลังได้เนียนๆ")
            ]
        ),
        GuideSection(
            id: "local",
            icon: "opticaldisc.fill",
            color: Color(red: 0.90, green: 0.62, blue: 0.14),
            titleEN: "Local Lossless & DSD Player",
            titleTH: "เครื่องเล่นไฟล์ Local Lossless & DSD",
            chipEN: "Local Lossless",
            chipTH: "Local Lossless",
            keys: "⌥⌘5",
            items: [
                GuideItem("local_formats",
                          nameEN: "FLAC · ALAC · WAV · AIFF · M4A · MP3 · AAC · CAF · DSD · .cue Sheets",
                          nameTH: "รองรับ FLAC · ALAC · WAV · AIFF · M4A · MP3 · AAC · CAF · DSD · ไฟล์ .cue",
                          detailEN: "Native AVAudioSourceNode pull engine with drag-and-drop file/folder import, .cue sheet album splitting (single-file FLAC/WAV/AIFF into individual tracks), format filter chips, persistent library, embedded artwork, track spec tiles, and .m3u8 playlist Import/Export.",
                          detailTH: "Engine แบบ native AVAudioSourceNode ลากไฟล์หรือทั้งโฟลเดอร์มาวางได้เลย รองรับแยกอัลบั้มจากไฟล์ .cue (FLAC/WAV/AIFF ไฟล์เดียวเป็นรายแทร็ก พร้อมป้าย CUE 01), ตัวกรองตามฟอร์แมต, แสดงสเปกไฟล์ครบ, ปกอัลบั้ม และ Import/Export เพลย์ลิสต์ .m3u8"),
                GuideItem("watched_folders",
                          nameEN: "Watched Music Folders (Auto-Scan)",
                          nameTH: "Watched Music Folders (สแกนไฟล์ใหม่อัตโนมัติ)",
                          detailEN: "Add one or more music folders via the Watched button in Local Lossless. Auralis monitors them passively and automatically imports newly added FLAC, DSD, WAV, ALAC, and .cue files without duplicates.",
                          detailTH: "เพิ่มโฟลเดอร์เพลงที่ปุ่ม Watched ในแท็บ Local Lossless ระบบจะคอยเฝ้าโฟลเดอร์ให้อัตโนมัติและนำเข้าไฟล์ FLAC, DSD, WAV, ALAC และ .cue ใหม่ๆ เข้าคลังทันทีโดยไม่ซ้ำกัน",
                          tipEN: "Use Rescan Now inside the Watched popover to force a manual sweep anytime.",
                          tipTH: "กด Rescan Now ในหน้าต่าง Watched เพื่อสั่งสแกนซ้ำเองได้ทุกเมื่อ"),
                GuideItem("albums_favs_ebur128",
                          nameEN: "Albums Grid · Favorites ★ · EBU R128 LUFS Scanner · Folder Artwork",
                          nameTH: "มุมมอง Albums · Favorites ★ · สแกน LUFS · ดึงปกจากโฟลเดอร์",
                          detailEN: "Switch between Tracks and Albums grid cards, star Favorites, filter by Favorites / Hi-Res / 24-bit+ / DSD / MQA, auto-load cover.jpg / folder.png artwork when files lack embedded covers, and click Scan LUFS to compute real EBU R128 ReplayGain tags for untagged files.",
                          detailTH: "สลับดูแบบ Tracks หรือการ์ด Albums, กดดาว Favorites, กรองตาม Favorites / Hi-Res / 24-bit+ / DSD / MQA, ดึงปก cover.jpg / folder.png อัตโนมัติเมื่อไฟล์ไม่มีปกฝัง และกด Scan LUFS เพื่อคำนวณค่า EBU R128 ReplayGain จริงให้เพลงที่ไม่มี tag"),
                GuideItem("bit_perfect_hog",
                          nameEN: "Bit-Perfect Bypass · Exclusive DAC (Hog Mode) · Auto-Match Sample Rate",
                          nameTH: "Bit-Perfect Bypass · Exclusive DAC (Hog Mode) · ปรับ DAC ตามไฟล์",
                          detailEN: "Direct Unity 0.0 dB bypass keeps passive spectrum/dBTP/LUFS monitoring active without altering a single audio bit. Exclusive DAC (Hog Mode) blocks macOS alerts and automatically releases the DAC on pause, stop, tab switch, or quit. Auto-Match switches your DAC clock to match the track.",
                          detailTH: "โหมด Bit-Perfect ส่งเสียง Unity 0.0 dB ตรงไม่ผ่าน EQ/limiter (แต่มิเตอร์และสเปกตรัมยังอ่านค่าแบบ read-only ได้) · Hog Mode ล็อก DAC ป้องกันเสียงแจ้งเตือนแทรกและคืนเครื่องอัตโนมัติเมื่อหยุด/สลับแท็บ/ปิดแอป · Auto-Match ปรับ sample rate ของ DAC ให้ตรงกับไฟล์"),
                GuideItem("gapless_rg",
                          nameEN: "Gapless Playback & ReplayGain 2.0",
                          nameTH: "Gapless Playback & ReplayGain 2.0",
                          detailEN: "Gapless preloads the next same-sample-rate track into the active ring buffer for 0 ms seamless album/concert transitions. ReplayGain reads REPLAYGAIN_* tags directly from FLAC, MP3 (ID3v2), and M4A/ALAC with peak-limiting anti-clip headroom (Off / Track / Album).",
                          detailTH: "Gapless โหลดเพลงถัดไปที่ sample rate เดียวกันเข้า buffer ล่วงหน้าเพื่อเล่นอัลบั้มคอนเสิร์ตต่อเนื่องไร้รอยต่อ 0 ms · ReplayGain อ่าน tag จากไฟล์ FLAC/MP3/M4A จริง ปรับระดับความดังแบบไม่เสีย dynamic และกัน clipping อัตโนมัติ (Off / Track / Album)"),
                GuideItem("dsd_mqa",
                          nameEN: "DSD→PCM Decoder (+ DSD Gain) & MQA Passthrough Badge",
                          nameTH: "DSD→PCM Decoder (+ DSD Gain) & ป้าย MQA Passthrough",
                          detailEN: "Built-in zero-dependency DSF/DFF (DSD64 / DSD128) decoder with 4th-order ultrasonic LPF and selectable SACD DSD Gain (0 / +3 / +6 dB). FLAC files with MQA metadata show an MQA badge so you can enable Bit-Perfect + Hog Mode for external MQA DAC passthrough.",
                          detailTH: "ถอดรหัสไฟล์ DSD (.dsf/.dff) เป็น 64-bit PCM พร้อมฟิลเตอร์ LPF ตัด ultrasonic noise และปุ่ม DSD Gain (0 / +3 / +6 dB ตามมาตรฐาน SACD) · ไฟล์ FLAC ที่มี MQA tag จะขึ้นป้าย MQA เพื่อเปิด Bit-Perfect + Hog Mode ส่งต่อไปยัง MQA DAC ภายนอกได้")
            ]
        ),
        GuideSection(
            id: "eq",
            icon: "slider.horizontal.3",
            color: YTMTheme.red,
            titleEN: "64-bit Audio & Parametric EQ Studio",
            titleTH: "สตูดิโอเสียง 64-bit & Parametric EQ",
            chipEN: "Audio & EQ",
            chipTH: "Audio & EQ",
            keys: "⇧⌘E",
            items: [
                GuideItem("simple_pro_eq",
                          nameEN: "Simple EQ & Pro 20-Band Parametric EQ",
                          nameTH: "Simple EQ & Pro Parametric EQ 20 แบนด์",
                          detailEN: "Simple mode offers 10-band classic sliders + 12 presets. Pro mode unlocks 20 bands (24 cascaded stages), 8 filter types, 12/24/48 dB/oct slopes, Mid/Side & L/R EQ, Dynamic EQ (D), Solo (S), Slot A/B/C (⌘B), Equal-Loudness A/B/C (EQ-L), Undo/Redo, and a standalone draggable PEQ Guide window (? button inside PEQ Studio).",
                          detailTH: "โหมด Simple มี 10 แบนด์ใช้ง่าย + 12 presets · โหมด Pro เปิดเต็ม 20 แบนด์ (24 stages), 8 ชนิดฟิลเตอร์, 12/24/48 dB/oct, Mid/Side & L/R EQ, Dynamic EQ (D), Solo (S), เทียบ A/B/C (⌘B), EQ-L, Undo/Redo และกดปุ่ม ? มุมขวาบนของ PEQ Studio เพื่อเปิดคู่มือแยกหน้าต่างลากไว้ข้างๆ ปรับไปอ่านไปได้",
                          tipEN: "Tip: Hover any slider (PEQ, Spatial, MSEB, Simple EQ) and scroll with your mouse wheel or trackpad to adjust it — hold Option (⌥) for 0.25× fine control.",
                          tipTH: "ทิป: ชี้เมาส์บน slider ตัวไหนก็ได้แล้วหมุนลูกกลิ้งหรือเลื่อน trackpad เพื่อปรับค่า (กด Option ⌥ ค้างเพื่อปรับละเอียด 0.25×)"),
                GuideItem("mseb_aa",
                          nameEN: "HiBy-Style MSEB · ISO 226 · De-Esser · Sub-Bass Exciter · AA Filter · Ceiling",
                          nameTH: "MSEB (แบบ HiBy) · ISO 226 · De-Esser · Sub-Bass Exciter · AA Filter · Ceiling",
                          detailEN: "MSEB tunes 10 perceptual character sliders with auto-headroom. ISO 226 (45–83 phon) adds Fletcher-Munson bass/air compensation for low-volume listening. Also includes a split-band Dynamic De-Esser (~6.5 kHz), Sub-Bass Harmonic Exciter (<95 Hz), selectable Low-Pass AA Filter (Off/Steep/Soft/NOS), Adjustable True-Peak Limiter Ceiling (-0.1 / -0.5 / -1.0 / -2.0 dBTP), Sub-Bass Mono Maker (60–150 Hz), Polarity Invert (Ø), and TPDF Dither (24/16-bit).",
                          detailTH: "MSEB ปรับคาแร็กเตอร์เสียง 10 แถบเชิงความรู้สึกพร้อม auto-headroom · ISO 226 (45–83 phon) เติมเบส/แหลมให้อิ่มเวลาฟังเบา · เสริมด้วย Dynamic De-Esser (~6.5 kHz ลดเสียง ซ/ส), Sub-Bass Exciter (<95 Hz เติมฮาร์โมนิกเบส), AA Filter (Off/Steep/Soft/NOS), ปรับเพดาน Limiter Ceiling (-0.1 / -0.5 / -1.0 / -2.0 dBTP), Mono Maker (60–150 Hz), Polarity Invert (Ø) และ TPDF Dither (24/16-bit)",
                          tipEN: "Tip: Use -1.0 dBTP Ceiling for Bluetooth AAC / AirPods Max and hot masters to avoid inter-sample distortion.",
                          tipTH: "ทิป: ใช้ Ceiling -1.0 dBTP สำหรับ Bluetooth AAC / AirPods Max หรือเพลงมาสเตอร์ดังๆ เพื่อกันเสียงแตกข้าม sample"),
                GuideItem("meters_pro",
                          nameEN: "dBTP True Peak · LUFS · DR & Phase Correlation Meters",
                          nameTH: "มิเตอร์ dBTP · LUFS · DR & Phase Correlation",
                          detailEN: "Real-time 4× Hermite oversampled True Peak (catches inter-sample clipping), ITU-R BS.1770-4 Short-Term LUFS, true Crest Factor DR, and Phase Correlation (-1 to +1) work across all tabs including Bit-Perfect bypass.",
                          detailTH: "วัด 4× True Peak (จับ inter-sample clipping), Short-Term LUFS ตามมาตรฐาน BS.1770-4, Dynamic Range (DR) และ Phase Correlation (-1..+1) สดๆ ทุกแท็บรวมถึง Bit-Perfect"),
                GuideItem("fir_match_autoeq",
                          nameEN: "FIR Convolution + Linear/Min-Phase .wav Export · Auto-EQ · 8,850+ Cloud EQ",
                          nameTH: "FIR Convolution + Export .wav (Linear/Min-Phase) · Auto-EQ · Cloud EQ 8,850+",
                          detailEN: "Load .wav/.aif/.flac IRs (up to 8,192 taps — free from autoeq.app 'Convolution Eq'), OR export your active PEQ, MSEB, ISO 226, Tone & AA Filter as 32-bit float Linear-Phase or Minimum-Phase .wav FIR (44.1 / 48 / 96 kHz, 4096 / 8192 taps) for Roon, HQPlayer, or EqualizerAPO. Also compare Slot A/B/C (⌘B), save/restore PEQ Snapshot History (up to 10 rollbacks), customize Accent Color in Preferences, and browse 8,850+ AutoEQ profiles.",
                          detailTH: "โหลดไฟล์ IR (.wav/.aif/.flac สูงสุด 8,192 taps — โหลดฟรีได้จาก autoeq.app) หรือ Export เส้น PEQ + MSEB + ISO 226 + Tone + AA Filter เป็นไฟล์ .wav Linear-Phase หรือ Minimum-Phase FIR 32-bit float (44.1 / 48 / 96 kHz, 4096 / 8192 taps) พร้อมสลับเทียบเสียง A/B/C (⌘B), เก็บประวัติ PEQ Snapshot History (ย้อนกลับได้สูงสุด 10 รอบ), เลือกสี Accent Color และค้นหา Cloud EQ กว่า 8,850 รุ่น"),
                GuideItem("spatial_comfort",
                          nameEN: "Binaural Spatial Audio · Crossfeed · Tilt · Imager · Transient",
                          nameTH: "Spatial Audio · Crossfeed · Tilt · Imager · Transient",
                          detailEN: "64-bit Haas + 4-line Hadamard FDN Spatial Audio (Studio/Cinema/Concert + 5 tuning sliders), single-knob Tilt EQ (-6..+6 dB), 3-Band Stereo Imager (Low/Mid/High width), Transient Shaper (Attack/Sustain), Loudness Target picker (-14/-16/-18/-23 LUFS), Vectorscope (Goniometer), Waterfall Spectrogram, Safe L/R Hearing Balance Test, QR / auralis://eq Share Links, ABX, Test Tone, and Mood Modes.",
                          detailTH: "Spatial 64-bit (Studio/Cinema/Concert + จูน 5 ค่า), Tilt EQ ปรับอุ่น/สว่างปุ่มเดียว (-6..+6 dB), 3-Band Stereo Imager แยกคุมความกว้างเบส/กลาง/แหลม, Transient Shaper (Attack/Sustain), เลือกเป้า LUFS (-14/-16/-18/-23), Vectorscope / Waterfall Spectrogram, เทส Hearing Balance L/R, แชร์สูตร EQ ผ่าน QR / auralis://eq รวมถึง ABX, Test Tone และ Mood Modes",
                          tipEN: "Known macOS/Bluetooth limitation (AirPods / Beats): Combining any CoreAudio Process Tap EQ (Auralis, SoundSource, eqMac) with macOS Control Center → Spatialize Stereo → Head Tracked may cause brief crackle/dropouts at song start due to real-time Bluetooth motion telemetry. Auralis automatically requests a 1024-frame Bluetooth buffer and shows an info note in PEQ Studio when Bluetooth output is active; switch Spatialize Stereo to Fixed (or Off) for clean playback. (Auralis's own Head Tracking was removed for this reason.)",
                          tipTH: "ข้อจำกัด macOS/Bluetooth ที่พบได้ (AirPods / Beats): การเปิด EQ ที่ใช้ CoreAudio Process Tap (เช่น Auralis, SoundSource, eqMac) คู่กับ Spatialize Stereo → Head Tracked ใน Control Center อาจทำให้เกิดเสียงแตกหรือหายเสี้ยววิตรงต้นเพลง เพราะมีการส่งข้อมูลเซ็นเซอร์ผ่าน Bluetooth พร้อมเสียง Auralis ตั้ง Bluetooth buffer 1024 frames ให้อัตโนมัติและแสดงแถบข้อมูล (Info) ใน PEQ Studio เมื่อใช้หูฟัง Bluetooth แนะนำตั้ง Spatialize Stereo เป็น Fixed (หรือ Off) เพื่อให้เสียงลื่นคลีน (จึงถอดฟีเจอร์ Head Tracking ในตัว Auralis ออกด้วยเหตุผลนี้)")
            ]
        ),
        GuideSection(
            id: "lyrics",
            icon: "quote.bubble.fill",
            color: .purple,
            titleEN: "Lyrics, Overlays & Cinema Mode",
            titleTH: "เนื้อเพลง ซับลอย & Cinema Mode",
            chipEN: "Lyrics & UI",
            chipTH: "Lyrics & UI",
            items: [
                GuideItem("synced_lyrics",
                          nameEN: "Cross-Tab Synced Lyrics & Translation (TH/EN/JA/KO/ZH)",
                          nameTH: "เนื้อเพลงซิงค์ข้ามแท็บ & แปลภาษา (TH/EN/JA/KO/ZH)",
                          detailEN: "Lyrics window always follows whichever song is actively playing across all 5 tabs (title, artwork, blurred backdrop, scrubber, bookmarks & .lrc export). Powered by LRCLIB (500-track offline cache), instant offline Romaji (Korean/Japanese/Chinese), and MyMemory bilingual translation with per-line language detection.",
                          detailTH: "หน้าต่าง Lyrics จะติดตามเพลงที่กำลังเล่นจริงเสมอแม้เปิดแท็บอื่นอยู่ (ทั้งชื่อเพลง ปก พื้นหลังเบลอ แถบเวลา bookmark และ export .lrc) ดึงเนื้อจาก LRCLIB (cache ออฟไลน์ 500 เพลง), Romaji ออฟไลน์ทันที และแปลสองภาษาผ่าน MyMemory แยกภาษาอัตโนมัติรายบรรทัด",
                          keys: "⇧⌘K"),
                GuideItem("desktop_lyrics",
                          nameEN: "Click-Through Desktop Lyrics & Moment Bookmarks",
                          nameTH: "Desktop Lyrics ลอยบนจอ & บุ๊กมาร์กท่อนเพลง",
                          detailEN: "Transparent dual-line floating karaoke overlay above all apps (unlock padlock to drag; adjust size & opacity in Menu Bar → Options). Hover any lyric line to bookmark that moment and browse all bookmarks across songs.",
                          detailTH: "ซับคาราโอเกะ 2 บรรทัดโปร่งใสลอยเหนือทุกแอป (ปลดล็อกรูปกุญแจเพื่อลากย้ายตำแหน่ง ปรับขนาด/ความโปร่งใสได้ที่ Menu Bar → Options) ชี้บรรทัดเนื้อเพลงเพื่อบุ๊กมาร์กท่อนโปรดและเปิดดูรวมทุกเพลงได้"),
                GuideItem("cinema_mini",
                          nameEN: "Cinema Mode · Mini Player · Dynamic HUD · Dock Art",
                          nameTH: "Cinema Mode · Mini Player · Dynamic HUD · ไอคอน Dock",
                          detailEN: "Full ambient artwork visualizer (30fps RTA), borderless PiP Mini Player, Notch/Top-Bar Dynamic HUD, animated Menu Bar equalizer bars, live album-art Dock icon, and actionable macOS track notifications.",
                          detailTH: "หน้าจอ Now Playing เต็มตาพร้อมกราฟ 30fps, Mini Player แบบ PiP, แถบ HUD ตรง Notch, กราฟแท่งจิ๋วบน Menu Bar, ไอคอน Dock เปลี่ยนตามปกอัลบั้ม และแจ้งเตือนเปลี่ยนเพลงพร้อมปุ่มกด",
                          keys: "⇧⌘N / ⇧⌘M")
            ]
        ),
        GuideSection(
            id: "ambient",
            icon: "cloud.rain.fill",
            color: .teal,
            titleEN: "Ambient Soundscapes, Timers & Focus",
            titleTH: "เสียงบรรยากาศ นาฬิกาจับเวลา & โฟกัส",
            chipEN: "Ambient & Timers",
            chipTH: "Ambient & Timers",
            items: [
                GuideItem("ambient",
                          nameEN: "Offline Ambient Soundscapes Mixer",
                          nameTH: "มิกเซอร์เสียงบรรยากาศออฟไลน์",
                          detailEN: "Seamless loops of Rain, Brown Noise, Pink Noise, Wind, Ocean & Fireplace with 4 quick scenes and custom saved mixes.",
                          detailTH: "เสียงฝน, Brown Noise, Pink Noise, ลม, คลื่นทะเล และกองไฟแบบวนลูปไร้รอยต่อ พร้อม 4 scene สำเร็จรูปและบันทึกมิกซ์ส่วนตัวได้",
                          keys: "⌃⌥A"),
                GuideItem("timers_loop",
                          nameEN: "Sleep Timer · Pomodoro Focus · A-B Loop",
                          nameTH: "Sleep Timer · Pomodoro Focus · วนลูป A-B",
                          detailEN: "Countdown or End of Track / After N tracks sleep timer with 4.5s fade-out and optional Sleep Mac. Focus timer can auto-start your Ambient scene & Warm EQ. Loop any A–B section for practice or replay.",
                          detailTH: "ตั้งเวลาปิดแบบนับถอยหลัง จบเพลง หรือครบ N เพลง (ค่อยๆ เบาเสียง 4.5 วินาที + สั่ง Sleep Mac ได้) · Pomodoro เปิด Ambient & Warm EQ ให้อัตโนมัติ · วนลูปท่อน A-B สำหรับฝึกหรือฟังซ้ำ",
                          keys: "⌥⌘L")
            ]
        ),
        GuideSection(
            id: "power",
            icon: "lock.shield.fill",
            color: YTMTheme.green,
            titleEN: "Stats, Sync, Security & Local API",
            titleTH: "สถิติ ซิงค์ ความปลอดภัย & Local API",
            chipEN: "Stats & API",
            chipTH: "Stats & API",
            items: [
                GuideItem("stats",
                          nameEN: "Listening Stats (Per-Source Filter & Wrapped PNG)",
                          nameTH: "สถิติการฟัง (กรองตามแอป & Wrapped PNG)",
                          detailEN: "100% private local history across all 5 sources with source filter strip, Swift Charts (Activity, 24h Rhythm, Artist Share), Daily Streak, Wrapped Card PNG export, and CSV/JSON export.",
                          detailTH: "ประวัติการฟังเก็บในเครื่อง 100% ครบทั้ง 5 แอป กรองดูเฉพาะแอปได้ พร้อมกราฟ Swift Charts, streak รายวัน, ส่งออกรูป Wrapped PNG และ CSV/JSON",
                          keys: "⇧⌘S"),
                GuideItem("security_sync",
                          nameEN: "macOS Keychain · iCloud Sync · JSON Backup",
                          nameTH: "macOS Keychain · ซิงค์ iCloud · สำรองไฟล์ JSON",
                          detailEN: "API secrets (Local API token, ListenBrainz, Last.fm) are stored strictly in macOS Keychain with lazy loading (zero launch prompts when unused). Backup & sync profiles, stats, memories, bookmarks, hidden tabs & ambient mixes via JSON or iCloud Drive folder.",
                          detailTH: "เก็บ API keys/tokens ใน macOS Keychain แบบ lazy-load (ไม่เด้งถามตอนเปิดแอปถ้าไม่ได้เปิดใช้งาน) และซิงค์/สำรองข้อมูลโปรไฟล์ สถิติ บุ๊กมาร์ก แท็บที่ซ่อน และมิกซ์เสียงผ่าน iCloud Drive หรือไฟล์ JSON ได้ครบ"),
                GuideItem("api_cli",
                          nameEN: "Hardened Localhost API · auralis-cli · auralis:// · Raycast",
                          nameTH: "Localhost API (Bearer Token) · CLI · URL Scheme · Raycast",
                          detailEN: "Loopback-only HTTP API (127.0.0.1:26538) protected by 256-bit Bearer token, Host/Origin anti-CSRF checks, and 60 req/10s rate limit. Pair with scripts/auralis-cli, auralis:// deep links, and extras/raycast Script Commands.",
                          detailTH: "Local HTTP API (127.0.0.1:26538) ป้องกันด้วย Bearer token 256-bit, ตรวจ Host/Origin กัน CSRF และ rate limit 60 req/10s ใช้คู่กับ scripts/auralis-cli, URL scheme auralis:// และสคริปต์ Raycast ได้เลย")
            ]
        )
    ]

    private static let shortcuts: [(actionEN: String, actionTH: String, keys: String)] = [
        ("Command Palette", "เปิด Command Palette", "⌘K"),
        ("Switch Music Source", "สลับแหล่งเพลง (1–5)", "⌥⌘1–5"),
        ("Audio & EQ Studio", "เปิด Audio & EQ Studio", "⇧⌘E"),
        ("Swap PEQ Slot (A ↔ B)", "สลับช่องเทียบ EQ (A ↔ B)", "⌘B"),
        ("Synced Lyrics", "เปิดหน้าต่าง Lyrics", "⇧⌘K"),
        ("Cinema Mode", "เปิด Cinema Mode", "⇧⌘N"),
        ("Listening Stats", "เปิดสถิติการฟัง", "⇧⌘S"),
        ("Mini Player", "เปิด/ปิด Mini Player", "⇧⌘M"),
        ("Audio-Only Mode", "โหมดฟังเฉพาะเสียง", "⇧⌘A"),
        ("Always on Top", "ปักหมุดหน้าต่างบนสุด", "⇧⌘T"),
        ("A-B Loop", "ตั้งลูปท่อน A-B", "⌥⌘L"),
        ("Copy Clean Song Link", "คัดลอกลิงก์เพลง", "⇧⌘C"),
        ("User Guide & Features", "เปิดหน้าคู่มือนี้", "⇧⌘/"),
        ("Settings", "เปิดการตั้งค่า", "⌘,"),
        ("Global: Play / Pause", "Global: เล่น / หยุด", "⌃⌥Space"),
        ("Global: Next / Previous", "Global: เพลงถัดไป / ก่อนหน้า", "⌃⌥→ / ⌃⌥←"),
        ("Global: PEQ On/Off & A↔B", "Global: เปิดปิด PEQ & สลับ A↔B", "⌃⌥E / ⌃⌥S"),
        ("Global: Ambient & Desktop Lyrics", "Global: Ambient & ซับลอย", "⌃⌥A / ⌃⌥L"),
        ("Global: Duck Audio (15%)", "Global: ลดเสียงชั่วคราว (15%)", "⌃⌥D")
    ]

    private var filteredSections: [GuideSection] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return Self.sections.compactMap { section in
            if selectedCategory != "all" && section.id != selectedCategory { return nil }
            if q.isEmpty { return section }
            if section.titleEN.lowercased().contains(q) || section.titleTH.lowercased().contains(q) {
                return section
            }
            let hits = section.items.filter { item in
                [item.nameEN, item.nameTH, item.detailEN, item.detailTH, item.tipEN ?? "", item.tipTH ?? "", item.keys ?? ""]
                    .contains { $0.lowercased().contains(q) }
            }
            guard !hits.isEmpty else { return nil }
            return GuideSection(
                id: section.id,
                icon: section.icon,
                color: section.color,
                titleEN: section.titleEN,
                titleTH: section.titleTH,
                chipEN: section.chipEN,
                chipTH: section.chipTH,
                keys: section.keys,
                items: hits
            )
        }
    }

    private var filteredShortcuts: [(actionEN: String, actionTH: String, keys: String)] {
        if selectedCategory != "all" && selectedCategory != "shortcuts" { return [] }
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return Self.shortcuts }
        return Self.shortcuts.filter {
            $0.actionEN.lowercased().contains(q) || $0.actionTH.lowercased().contains(q) || $0.keys.lowercased().contains(q)
        }
    }

    private func uiFont(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        isTH ? AppFonts.thai(size: size, weight: weight) : .system(size: size, weight: weight)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 10) {
                Image(systemName: "questionmark.circle.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(YTMTheme.red)
                VStack(alignment: .leading, spacing: 1) {
                    Text(isTH ? "คู่มือการใช้งาน & ฟีเจอร์ทั้งหมดของ Auralis" : "Auralis Guide & Features")
                        .font(uiFont(16, weight: .bold))
                    Text(isTH ? "เวอร์ชัน \(version) — คู่มือละเอียด, การตั้งค่า, คีย์ลัด & ทิปสำคัญ" : "Version \(version) — Manual, features, setup tips & keyboard shortcuts")
                        .font(uiFont(11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()

                YTMSegmentedPill(
                    items: HelpGuideLang.allCases.map { YTMSegmentedItem(id: $0, label: $0.rawValue, icon: nil) },
                    selection: $lang,
                    height: 24
                )
                .frame(width: 82)

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    TextField(isTH ? "ค้นหาคู่มือ…" : "Search guide…", text: $searchQuery)
                        .textFieldStyle(.plain)
                        .font(uiFont(12))
                        .frame(width: 155)
                    if !searchQuery.isEmpty {
                        Button { searchQuery = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.primary.opacity(0.06))
                .clipShape(Capsule())
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)

            Divider().opacity(0.45)

            // Category Filter Chips
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    categoryChip(id: "all", label: isTH ? "ทั้งหมด" : "All")
                    ForEach(Self.sections) { sec in
                        categoryChip(id: sec.id, label: isTH ? sec.chipTH : sec.chipEN)
                    }
                    categoryChip(id: "shortcuts", label: isTH ? "คีย์ลัด" : "Shortcuts")
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 9)
            }

            Divider().opacity(0.35)

            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(filteredSections) { section in
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 7) {
                                Image(systemName: section.icon)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(section.color)
                                Text(isTH ? section.titleTH : section.titleEN)
                                    .font(uiFont(13.5, weight: .bold))
                                Spacer()
                                if let sectionKeys = section.keys {
                                    ShortcutKeycapsView(combo: sectionKeys)
                                }
                            }

                            ForEach(Array(section.items.enumerated()), id: \.element.id) { idx, item in
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 8) {
                                        Text(isTH ? item.nameTH : item.nameEN)
                                            .font(uiFont(12.2, weight: .semibold))
                                        if let itemKeys = item.keys {
                                            ShortcutKeycapsView(combo: itemKeys)
                                        }
                                    }
                                    Text(isTH ? item.detailTH : item.detailEN)
                                        .font(uiFont(11.3))
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)

                                    if let tip = (isTH ? item.tipTH : item.tipEN) {
                                        HStack(alignment: .top, spacing: 5) {
                                            Image(systemName: "lightbulb.fill")
                                                .font(.system(size: 9.5))
                                                .foregroundStyle(.orange)
                                                .padding(.top, 2)
                                            Text(tip)
                                                .font(uiFont(10.5, weight: .medium))
                                                .foregroundStyle(.orange)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                        .padding(.top, 2)
                                    }
                                }
                                if idx < section.items.count - 1 {
                                    Divider().opacity(0.32)
                                }
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(cardBg)
                        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(cardBorder, lineWidth: 1))
                    }

                    if !filteredShortcuts.isEmpty {
                        VStack(alignment: .leading, spacing: 9) {
                            HStack(spacing: 7) {
                                Image(systemName: "keyboard.fill")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(YTMTheme.red)
                                Text(isTH ? "คีย์ลัดทั้งหมด (Keyboard Shortcuts)" : "Keyboard Shortcuts")
                                    .font(uiFont(13.5, weight: .bold))
                            }

                            LazyVGrid(
                                columns: [
                                    GridItem(.flexible(), spacing: 28),
                                    GridItem(.flexible(), spacing: 28)
                                ],
                                spacing: 10
                            ) {
                                ForEach(filteredShortcuts, id: \.actionEN) { sc in
                                    HStack(spacing: 10) {
                                        Text(isTH ? sc.actionTH : sc.actionEN)
                                            .font(uiFont(11.3))
                                            .foregroundStyle(.primary.opacity(0.88))
                                            .lineLimit(1)
                                        Spacer(minLength: 8)
                                        ShortcutKeycapsView(combo: sc.keys)
                                    }
                                }
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(cardBg)
                        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(cardBorder, lineWidth: 1))
                    }

                    if filteredSections.isEmpty && filteredShortcuts.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 24))
                                .foregroundStyle(.secondary.opacity(0.5))
                            Text(isTH ? "ไม่พบหัวข้อที่ค้นหา" : "No matching guide items")
                                .font(uiFont(12.5))
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                    }
                }
                .padding(16)
            }

            Divider().opacity(0.45)

            // Footer links
            HStack(spacing: 10) {
                linkButton("GitHub", icon: "link", url: "https://github.com/NonBytes/auralis")
                linkButton(isTH ? "แจ้งปัญหา" : "Report Issue", icon: "exclamationmark.bubble", url: "https://github.com/NonBytes/auralis/issues")
                linkButton(isTH ? "ความเป็นส่วนตัว & ความปลอดภัย" : "Privacy & Security", icon: "lock.shield", url: "https://github.com/NonBytes/auralis/blob/main/SECURITY.md")
                Spacer()
                YTMPillButton(title: isTH ? "ปิด" : "Close", icon: nil, isAccent: true, height: 26, action: onClose)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
        }
        .frame(minWidth: 620, minHeight: 500)
        .background(YTMTheme.canvas(colorScheme))
        .tint(YTMTheme.red)
    }

    private func categoryChip(id: String, label: String) -> some View {
        let active = selectedCategory == id
        return Button {
            selectedCategory = id
        } label: {
            Text(label)
                .font(uiFont(10.5, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? Color.white : Color.primary)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 4.5)
                .background(active ? YTMTheme.red : Color.primary.opacity(0.065))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func linkButton(_ title: String, icon: String, url: String) -> some View {
        Button {
            if let u = URL(string: url) {
                NSWorkspace.shared.open(u)
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .semibold))
                Text(title)
                    .font(uiFont(11.5, weight: .medium))
            }
            .foregroundStyle(YTMTheme.red)
        }
        .buttonStyle(.plain)
    }
}
