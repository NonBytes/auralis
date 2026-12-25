import AppKit
import SwiftUI

/// Non-modal standalone window for the PEQ Studio & Audio Guide so users can drag it
/// beside PEQ Studio and read while tweaking EQ, MSEB, FIR, or Spatial controls live.
@MainActor
final class PEQGuideWindowController: NSWindowController {
    static let shared = PEQGuideWindowController()
    private var hasPositionedOnce = false

    private init() {
        let window = EscClosableWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 680),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "PEQ Studio & Audio Guide"
        window.minSize = NSSize(width: 480, height: 460)
        window.isReleasedWhenClosed = false
        super.init(window: window)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func showAndFocus(beside anchorWindow: NSWindow? = nil) {
        guard let window else { return }
        if window.contentViewController == nil {
            let view = PEQGuideSheetView(onClose: { [weak self] in
                self?.window?.orderOut(nil)
            })
            window.setContentViewControllerPreservingFrame(NSHostingController(rootView: view))
        }
        if !hasPositionedOnce {
            hasPositionedOnce = true
            if let anchor = anchorWindow ?? NSApp.keyWindow,
               let screen = anchor.screen ?? NSScreen.main {
                let vf = screen.visibleFrame
                var frame = window.frame
                let rightX = anchor.frame.maxX + 12
                let leftX = anchor.frame.minX - frame.width - 12
                if rightX + frame.width <= vf.maxX {
                    frame.origin.x = rightX
                } else if leftX >= vf.minX {
                    frame.origin.x = leftX
                } else {
                    frame.origin.x = max(vf.minX, min(vf.maxX - frame.width, vf.midX - frame.width * 0.5))
                }
                frame.origin.y = max(vf.minY, min(vf.maxY - frame.height, anchor.frame.maxY - frame.height))
                window.setFrame(frame, display: false)
            } else {
                window.center()
            }
        }
        window.bringToFrontAndFocus(forceFront: false)
    }
}

/// Dedicated interactive Guide for Audio & Parametric EQ Studio.
/// Explains every control, filter type, mastering tool, and spatial knob —
/// what it is, what changes when you turn it up/down, and practical recipes (EN / TH).
struct PEQGuideSheetView: View {
    @Environment(\.colorScheme) private var colorScheme
    let onClose: () -> Void

    enum GuideLang: String, CaseIterable, Identifiable {
        case en = "EN"
        case th = "TH"
        var id: String { rawValue }
    }

    private struct Entry: Identifiable {
        let id: String
        let badge: String
        let titleEN: String
        let titleTH: String
        let whatEN: String
        let whatTH: String
        let effectEN: String
        let effectTH: String
        let tipEN: String?
        let tipTH: String?

        init(
            _ id: String,
            badge: String,
            titleEN: String,
            titleTH: String,
            whatEN: String,
            whatTH: String,
            effectEN: String,
            effectTH: String,
            tipEN: String? = nil,
            tipTH: String? = nil
        ) {
            self.id = id
            self.badge = badge
            self.titleEN = titleEN
            self.titleTH = titleTH
            self.whatEN = whatEN
            self.whatTH = whatTH
            self.effectEN = effectEN
            self.effectTH = effectTH
            self.tipEN = tipEN
            self.tipTH = tipTH
        }
    }

    private struct Section: Identifiable {
        let id: String
        let icon: String
        let color: Color
        let titleEN: String
        let titleTH: String
        let entries: [Entry]
    }

    @State private var lang: GuideLang = .en
    @State private var selectedSectionID: String = "all"
    @State private var searchQuery: String = ""

    private var isTH: Bool { lang == .th }

    private static let sections: [Section] = [
        Section(
            id: "header",
            icon: "waveform.path.ecg",
            color: YTMTheme.red,
            titleEN: "Top Bar & Graph",
            titleTH: "แถบด้านบน & กราฟความถี่",
            entries: [
                Entry("peq_on", badge: "DSP", titleEN: "PEQ ON / Bypass", titleTH: "PEQ ON / ปิดเสียงปรุงแต่ง",
                      whatEN: "Master switch for the 64-bit Parametric EQ curve.",
                      whatTH: "สวิตช์หลักสำหรับเปิด/ปิดเส้น EQ แบบ 64-bit ทั้งหมด",
                      effectEN: "OFF = flat EQ curve (instant A/B comparison against raw sound).",
                      effectTH: "ปิด = เสียงเดิมไม่ผ่าน EQ (เหมาะไว้กดเทียบก่อน/หลังจูนแบบเร็วๆ)"),
                Entry("simple_pro", badge: "MODE", titleEN: "Simple / Pro", titleTH: "Simple / Pro",
                      whatEN: "Switch between 10-band classic sliders and full 20-band Parametric EQ.",
                      whatTH: "สลับระหว่าง EQ 10 แบนด์ใช้ง่าย กับโหมด Pro 20 แบนด์ละเอียด",
                      effectEN: "Both share the exact same 64-bit CoreAudio engine.",
                      effectTH: "ทั้งสองโหมดใช้ 64-bit engine ตัวเดียวกัน สลับได้เสียงไม่สะดุด"),
                Entry("ab_eql", badge: "A/B/C", titleEN: "Slot A / B / C & EQ-L", titleTH: "Slot A / B / C และ EQ-L",
                      whatEN: "Three independent EQ profiles for instant comparison, plus Equal-Loudness Match.",
                      whatTH: "ช่องเทียบ EQ 3 โปรไฟล์ และปุ่ม EQ-L ปรับความดังให้เท่ากันอัตโนมัติ",
                      effectEN: "Prevents louder EQ curves from tricking your ears into sounding 'better'.",
                      effectTH: "ป้องกันการหลงคิดว่าเสียงที่ดังกว่าแปลว่าดีกว่า เวลาเทียบโปรไฟล์ A, B และ C",
                      tipEN: "Press ⌘B to cycle A → B → C instantly.", tipTH: "กด ⌘B เพื่อวนเทียบ A → B → C ทันที"),
                Entry("cloud_eq", badge: "8,850+", titleEN: "Cloud EQ", titleTH: "Cloud EQ (AutoEQ)",
                      whatEN: "Built-in browser of 8,850+ measured headphone/IEM correction profiles.",
                      whatTH: "คลังโปรไฟล์จูนหูฟัง/IEM ฟรีกว่า 8,850 รุ่น (oratory1990, crinacle ฯลฯ)",
                      effectEN: "Corrects your specific headphone toward a balanced Harman target in 1 click.",
                      effectTH: "ปรับโทนหูฟังรุ่นที่ใช้ให้สมดุลขึ้นทันทีในคลิกเดียว",
                      tipEN: "Click Auto-Preamp after editing any bands.", tipTH: "ถ้าปรับเพิ่ม/ลดแบนด์เอง ควรกด Auto-Preamp กันแตก"),
                Entry("graph_chips", badge: "VIEW", titleEN: "Harman · Phase · Slot B · Pre · Peak · RTA", titleTH: "Harman · Phase · Slot B · Pre · Peak · RTA",
                      whatEN: "Graph overlays for visual debugging while tuning.",
                      whatTH: "เส้นแสดงผลเสริมบนกราฟสำหรับช่วยเช็คเสียง",
                      effectEN: "Harman = ideal reference target; Phase = ±180° shift; Pre = input FFT before EQ; Peak = peak-hold line; RTA = live spectrum.",
                      effectTH: "Harman = เส้นเป้าอ้างอิง · Phase = การเลื่อนเฟส · Pre = กราฟเสียงก่อนเข้า EQ · Peak = เส้นค้างยอดเสียง · RTA = สเปกตรัมสด")
            ]
        ),
        Section(
            id: "bands",
            icon: "slider.horizontal.3",
            color: .orange,
            titleEN: "Parametric Bands",
            titleTH: "แถบความถี่ (Parametric Bands)",
            entries: [
                Entry("filter_type", badge: "TYPE", titleEN: "Filter Types (PK, LSQ, HSQ, LPF, HPF, BP, NO, AP)", titleTH: "ชนิดฟิลเตอร์ (PK, LSQ, HSQ, LPF, HPF, BP, NO, AP)",
                      whatEN: "Shape of each EQ band on the frequency curve.",
                      whatTH: "รูปทรงการดัดเสียงของแต่ละแบนด์",
                      effectEN: "PK (Peak) = bump/dip one region; LSQ/HSQ (Low/High Shelf) = lift or cut entire bass/treble; LPF/HPF = cut highs or sub-rumble (12/24/48 dB/oct); NO (Notch) = surgically remove ringing.",
                      effectTH: "PK = ดัน/กดเฉพาะจุด · LSQ/HSQ = ยก/ลดเบสหรือแหลมทั้งย่าน · LPF/HPF = ตัดความถี่สูง/ต่ำทิ้ง (12/24/48 dB/oct) · NO = เจาะลบเสียงหอนจุดแคบๆ"),
                Entry("freq", badge: "Hz", titleEN: "Frequency (20 Hz – 20 kHz)", titleTH: "ความถี่ Frequency (20 Hz – 20 kHz)",
                      whatEN: "Where on the spectrum this band operates.",
                      whatTH: "ตำแหน่งย่านเสียงที่ต้องการปรับ",
                      effectEN: "20–60 Hz sub-bass rumble · 60–200 Hz punch · 200–500 Hz warmth/mud · 1–3 kHz vocals · 4–8 kHz crisp/sibilance · 10–16 kHz air/sparkle.",
                      effectTH: "20–60 Hz เบสลึก/สั่น · 60–200 Hz แรงกระแทก/คิก · 200–500 Hz ความอุ่น/ขุ่น · 1–3 kHz เสียงร้อง · 4–8 kHz คม/ซิบิแลนซ์ · 10–16 kHz ความโปร่ง/ประกาย"),
                Entry("gain", badge: "dB", titleEN: "Gain (-18 to +18 dB)", titleTH: "ระดับ Gain (-18 ถึง +18 dB)",
                      whatEN: "How much louder (+) or quieter (−) that band becomes.",
                      whatTH: "ปรับให้ย่านนั้นดังขึ้น (+) หรือเบาลง (−)",
                      effectEN: "±1–2 dB subtle polish · ±3–5 dB clear tonal change · >6 dB dramatic correction (always keep Preamp safe!).",
                      effectTH: "±1–2 dB ปรับละเอียด · ±3–5 dB เปลี่ยนชัดเจน · >6 dB ดัดหนัก (อย่าลืมลด Preamp กันเสียงแตก)"),
                Entry("q_factor", badge: "Q", titleEN: "Q Factor (Width)", titleTH: "ค่า Q (ความแคบ/กว้าง)",
                      whatEN: "Controls how wide or surgical the filter affects neighboring frequencies.",
                      whatTH: "คุมว่าฟิลเตอร์จะกินพื้นที่กว้างหรือเจาะจงแค่ไหน",
                      effectEN: "Low Q (0.5–1.0) = wide, smooth, musical · High Q (3.0–10+) = narrow, surgical fix for harsh peaks.",
                      effectTH: "Q ต่ำ (0.5–1.0) = กว้าง นุ่ม เป็นธรรมชาติ · Q สูง (3.0–10+) = แคบ เจาะแก้เสียงแหลมบาดหูเฉพาะจุด",
                      tipEN: "Hold ⌥-Drag or scroll on a graph node to adjust Q.", tipTH: "กด ⌥ ค้างแล้วลาก หรือหมุนลูกกลิ้งเมาส์บนจุดกราฟเพื่อปรับ Q"),
                Entry("ch_mode", badge: "CH", titleEN: "Channel Mode (L+R / L / R / M / S)", titleTH: "ช่องสัญญาณ (L+R / L / R / M / S)",
                      whatEN: "Choose which part of the stereo image a band shapes.",
                      whatTH: "เลือกว่าแบนด์นี้จะแก้เสียงส่วนไหนของสเตอริโอ",
                      effectEN: "L/R = fix driver imbalance · M (Mid) = vocals/bass in center · S (Side) = widen/tame ambience without touching vocals.",
                      effectTH: "L/R = แก้หูฟังดังไม่เท่ากัน · M (Mid) = ปรับเสียงร้อง/เบสตรงกลาง · S (Side) = ขยาย/ลดความกว้างเวทีเสียงโดยไม่แตะเสียงร้อง"),
                Entry("solo_dyn", badge: "S / D", titleEN: "Solo (S) & Dynamic EQ (D)", titleTH: "Solo (S) และ Dynamic EQ (D)",
                      whatEN: "Solo isolates one frequency band; Dynamic EQ only cuts/boosts when loud enough.",
                      whatTH: "S = ฟังเฉพาะย่านนั้น · D = EQ ทำงานเฉพาะตอนเสียงดังเกิน threshold",
                      effectEN: "Perfect for taming harsh 'S' sounds or booming bass only during loud sections while keeping quiet music natural.",
                      effectTH: "เหมาะมากไว้กดเสียงซิบิแลนซ์ 'ซ/ส' หรือเบสบวมเฉพาะท่อนดัง โดยท่อนเบายังใสเป็นธรรมชาติ")
            ]
        ),
        Section(
            id: "tools",
            icon: "wand.and.stars",
            color: .purple,
            titleEN: "Pro Studio Tools",
            titleTH: "เครื่องมือระดับโปร",
            entries: [
                Entry("abx", badge: "TEST", titleEN: "ABX Test", titleTH: "ABX Test (ทดสอบจับต่างแบบปิดตา)",
                      whatEN: "Randomized double-blind listening test between two EQ states.",
                      whatTH: "สุ่มให้ฟังเสียง A / B / X โดยไม่เฉลย เพื่อเช็คว่าหูเราแยกความต่างออกจริงไหม",
                      effectEN: "Includes Equal-Loudness Match so results are scientifically honest.",
                      effectTH: "ปรับความดังให้เท่ากันก่อนเทียบ ผลลัพธ์เชื่อถือได้ไม่หลอกตัวเอง"),
                Entry("tone", badge: "GEN", titleEN: "Test Tone Generator", titleTH: "Test Tone (สร้างสัญญาณทดสอบ)",
                      whatEN: "64-bit Sine, Pink Noise, 20 Hz–20 kHz Log Sweep, and L/R check.",
                      whatTH: "ปล่อยคลื่น Sine, Pink Noise, Sweep และเช็คซ้าย/ขวา",
                      effectEN: "Spot headphone resonances, rattle, or reversed earcup cables quickly.",
                      effectTH: "ช่วยหาจุดเสียงก้อง เสียงซ่า หรือสายหูฟังเสียบสลับข้าง"),
                Entry("fir", badge: "FIR", titleEN: "FIR Convolution Engine", titleTH: "FIR Convolution (.wav / .flac IR)",
                      whatEN: "Uniform Partitioned FFT convolution (up to 8,192 taps, auto-resampled).",
                      whatTH: "โหลดไฟล์ Impulse Response (.wav/.aif/.flac) สูงสุด 8,192 taps",
                      effectEN: "Use AutoEq.app 'Convolution Eq' WAVs for linear-phase headphone correction or room/reverb IRs.",
                      effectTH: "โหลดไฟล์จาก AutoEq.app (เลือก Convolution Eq) เพื่อแก้เฟสตรงเป๊ะ หรือจำลองห้องฟัง"),
                Entry("match", badge: "AUTO", titleEN: "Auto-EQ Curve Matcher", titleTH: "Match (สร้าง EQ จากกราฟวัด)",
                      whatEN: "Fits peaking filters automatically from REW / squig.link CSV/TXT data.",
                      whatTH: "นำเข้าไฟล์กราฟวัดเสียง CSV/TXT แล้วให้ระบบคำนวณแบนด์ EQ ให้อัตโนมัติ",
                      effectEN: "Matches measurements to Harman Over-Ear, Flat, or Warm Tilt.",
                      effectTH: "เลือกเป้าหมายได้ทั้ง Harman, Flat หรือ Warm Tilt"),
                Entry("mseb", badge: "HiBy", titleEN: "MSEB (MageSound Eight-Ball)", titleTH: "MSEB (ปรับคาแร็กเตอร์เสียงแบบ HiBy)",
                      whatEN: "10 intuitive perceptual sliders instead of Hz numbers (Temperature, Bass Extension, Note Thickness, Vocals, Air, etc.).",
                      whatTH: "10 แถบปรับ 'ความรู้สึกเสียง' เช่น อุ่น/เย็น, เบสลึก, ความหนานุ่ม, เสียงร้องพุ่ง, ความโปร่ง",
                      effectEN: "Stacks cleanly alongside PEQ with automatic headroom protection — works even if PEQ is OFF.",
                      effectTH: "ทำงานซ้อนคู่กับ PEQ ได้พร้อมลด headroom กันแตกอัตโนมัติ (เปิดใช้ได้แม้ปิด PEQ)"),
                Entry("auto_preamp", badge: "SAFE", titleEN: "Auto-Preamp", titleTH: "Auto-Preamp (กันเสียงแตก)",
                      whatEN: "Calculates the highest peak on your EQ curve and sets safe negative Preamp.",
                      whatTH: "คำนวณยอดที่ดังสุดของกราฟแล้วลด Preamp ให้อัตโนมัติ",
                      effectEN: "Eliminates digital clipping when boosting bass/treble without changing tonal balance.",
                      effectTH: "ป้องกันเสียงแตกดิจิทัลเวลาดันเบส/แหลม โดยโทนเสียงยังคงเดิมเป๊ะ")
            ]
        ),
        Section(
            id: "mastering",
            icon: "dial.medium.fill",
            color: .teal,
            titleEN: "Stereo & Mastering Toolkit",
            titleTH: "ปรับแต่งสเตอริโอ & มาสเตอริง",
            entries: [
                Entry("preamp_norm", badge: "dB", titleEN: "Preamp & Loudness Normalization", titleTH: "Preamp & Loudness Normalization",
                      whatEN: "Global input headroom trim + soft-knee dynamic leveling.",
                      whatTH: "ลดความดังก่อนเข้า DSP และปรับระดับเพลงให้ใกล้เคียงกัน",
                      effectEN: "Orange badge warns if curve peak > 0 dB; Loudness Norm keeps quiet/loud songs balanced.",
                      effectTH: "ป้ายสีส้มเตือนเมื่อยอดกราฟเกิน 0 dB (เสี่ยงแตก) · Loudness ช่วยไม่ให้เพลงเบา-ดังต่างกันมาก"),
                Entry("crossfeed", badge: "BS2B", titleEN: "Crossfeed (Off / Light / Medium / Studio)", titleTH: "Crossfeed (ลดความล้าหูฟัง)",
                      whatEN: "Blends a tiny delayed, low-passed signal from the opposite ear.",
                      whatTH: "ผสมเสียงอีกข้างแบบดีเลย์สั้นๆ และตัดแหลมเบาๆ คล้ายเสียงจากลำโพงจริง",
                      effectEN: "Higher setting = more natural, speaker-like imaging and less listening fatigue on hard-panned stereo tracks.",
                      effectTH: "ยิ่งสูงยิ่งฟังสบายเหมือนนั่งฟังลำโพง ลดความล้าเวลาฟังเพลงเก่าที่แพนซ้าย/ขวาสุด"),
                Entry("balance_swap_mono", badge: "L/R", titleEN: "Balance · L↔R Swap · Mono", titleTH: "Balance · สลับซ้ายขวา · Mono",
                      whatEN: "Fine L/R volume offset, channel swap, and full mono fold-down.",
                      whatTH: "ปรับเอียงซ้าย-ขวา, สลับช่อง L↔R และรวมเสียงเป็นโมโน",
                      effectEN: "Useful for checking mix balance, driver matching, or fixing backwards cables.",
                      effectTH: "ใช้แก้หูฟังดังไม่เท่ากัน ฟังเช็คบาลานซ์ หรือแก้สายกลับข้าง"),
                Entry("mono_maker", badge: "SUB", titleEN: "Mono Maker (60 – 150 Hz)", titleTH: "Mono Maker (รวบเบสเข้ากลาง)",
                      whatEN: "Sums only stereo bass below the chosen cutoff into mono.",
                      whatTH: "รวมเฉพาะเสียงเบสต่ำกว่าความถี่ที่ตั้งให้เป็นโมโน",
                      effectEN: "Tightens punch and focus in low frequencies while keeping mids and highs wide and airy.",
                      effectTH: "เบสแน่น คม ไม่อื้อ แต่เสียงกลาง-แหลมยังกว้างโปร่งเหมือนเดิม"),
                Entry("polarity", badge: "Ø", titleEN: "Polarity Invert (Off / L+R / L / R)", titleTH: "Polarity Invert (กลับเฟส 180°)",
                      whatEN: "Zero-latency phase inversion on Both, Left, or Right channel.",
                      whatTH: "กลับขั้วคลื่นเสียง 180° ทันที (ทั้งคู่ หรือแยกซ้าย/ขวา)",
                      effectEN: "If flipping L or R makes bass suddenly fuller and centered, one side/track was out of phase.",
                      effectTH: "เอาไว้เช็คสายหรือแทร็กกลับเฟส — ถ้ากลับข้างเดียวแล้วเบสกลับมาแน่นตรงกลาง แสดงว่าต้นทางกลับเฟสอยู่"),
                Entry("aa_filter", badge: "LPF", titleEN: "AA Filter (Off / Steep / Soft / NOS)", titleTH: "AA Filter (Low-Pass กัน Aliasing)",
                      whatEN: "Selectable reconstruction low-pass filter near Nyquist / ultrasonic edge.",
                      whatTH: "ฟิลเตอร์ตัดความถี่เหนือย่านการได้ยินแบบเลือกคาแร็กเตอร์ได้",
                      effectEN: "Steep = 48 dB/oct clean cut · Soft = 24 dB/oct smooth min-phase · NOS = gentle 12 dB/oct warm roll-off.",
                      effectTH: "Steep = ตัดชัน 48 dB/oct คมกริบ · Soft = 24 dB/oct นุ่มลื่น · NOS = ค่อยๆ ลาดลง 12 dB/oct โทนอุ่น"),
                Entry("dither", badge: "BIT", titleEN: "TPDF Dither (Off / 24-bit / 16-bit)", titleTH: "TPDF Dither (ลด Quantization Noise)",
                      whatEN: "Adds ultra-quiet triangular PDF noise before output conversion.",
                      whatTH: "ใส่ noise แบบ Triangular ละเอียดมากก่อนส่งออก DAC",
                      effectEN: "Smooths quiet reverb tails when using heavy software attenuation; keep OFF for strict bit-perfect.",
                      effectTH: "ช่วยเก็บรายละเอียดช่วงเสียงเบาๆ เวลาลด volume ในซอฟต์แวร์ (ปิดไว้ถ้าเน้น bit-perfect)"),
                Entry("iso226", badge: "ISO", titleEN: "ISO 226 Equal-Loudness Contour (45–83 phon)", titleTH: "ISO 226 Equal-Loudness (ฟังเบาให้ยังอิ่ม)",
                      whatEN: "Fletcher-Munson / ISO 226 perceptual bass and air compensation scaled by listening volume.",
                      whatTH: "ชดเชยเสียงเบสและแหลมตามสรีระการได้ยินของหูมนุษย์เวลาเปิดเพลงเบาๆ",
                      effectEN: "83p = flat reference · Lower phon (e.g. 55–65p) gently lifts sub-bass & sparkle so late-night music stays rich.",
                      effectTH: "83p = เสียงตรงปกติ · ลด phon (เช่น 55–65p) จะเติมเบสและแหลมให้อิ่มคมแม้ฟังเสียงเบาตอนกลางคืน"),
                Entry("de_esser", badge: "DE-ES", titleEN: "Dynamic De-Esser (~6.5 kHz)", titleTH: "De-Esser (ลดเสียงซิบิแลนซ์ ซ/ส อัตโนมัติ)",
                      whatEN: "Split-band dynamic attenuator triggered strictly by harsh 6.5 kHz sibilance peaks.",
                      whatTH: "ตัวกดความแหลมบาดหูแบบไดนามิก ทำงานเฉพาะตอนมีเสียง ซ/ส หรือฉาบจี๊ด",
                      effectEN: "0% = off · Higher % softens piercing vocals and hi-hats without dulling airy shimmer.",
                      effectTH: "0% = ปิด · ยิ่งเพิ่ม % เสียง ซ/ส จะนุ่มลง โดยที่ความโปร่งใสของเพลงยังไม่ทึบ"),
                Entry("sub_exciter", badge: "SUB+", titleEN: "Sub-Bass Harmonic Exciter (<95 Hz)", titleTH: "Sub-Bass Exciter (เติมมิติเบสด้วยฮาร์โมนิก)",
                      whatEN: "Synthesizes subtle warm 2nd/3rd harmonics from sub-95 Hz into the 95–260 Hz band.",
                      whatTH: "สร้างฮาร์โมนิกคู่/คี่อุ่นๆ จากย่านเบสลึก (<95 Hz) ไปเสริมช่วง 95–260 Hz",
                      effectEN: "Makes bass feel fuller and punchier on small speakers and open-back headphones without muddying mids.",
                      effectTH: "ช่วยให้ลำโพงเล็กหรือหูฟัง Open-back รู้สึกได้เบสที่อิ่มและเป็นลูกชัดขึ้นโดยไม่บวมกลบเสียงกลาง"),
                Entry("limiter_ceiling", badge: "dBTP", titleEN: "True-Peak Limiter Ceiling (-0.1 / -0.5 / -1.0 / -2.0 dBTP)", titleTH: "Limiter Ceiling (เพดานกันคลิป dBTP)",
                      whatEN: "Sets the maximum output level of the brickwall safety limiter.",
                      whatTH: "กำหนดระดับยอดสูงสุดที่ Limiter จะยอมให้ผ่านออกไป DAC/หูฟัง",
                      effectEN: "-1.0 dBTP is ideal for Bluetooth AAC / AirPods Max & hot masters; -0.1 dBTP gives max loudness.",
                      effectTH: "-1.0 dBTP เหมาะมากสำหรับ Bluetooth AAC / AirPods Max และเพลงมาสเตอร์ดังๆ · -0.1 dBTP ได้ความดังสูงสุด"),
                Entry("fir_export", badge: "FIR", titleEN: "Export Active EQ → Linear / Minimum-Phase .wav FIR", titleTH: "Export EQ เป็นไฟล์ .wav Linear / Minimum-Phase FIR",
                      whatEN: "Bakes your active PEQ, MSEB, ISO 226, Tone & AA filter into a stereo 32-bit float impulse response (Linear-Phase or Minimum-Phase).",
                      whatTH: "แปลงเส้น EQ/MSEB/ISO 226 ที่ใช้อยู่เป็นไฟล์ .wav Linear-Phase หรือ Minimum-Phase (44.1 / 48 / 96 kHz, 4096 หรือ 8192 taps)",
                      effectEN: "Linear = zero phase distortion; Minimum = ultra-low latency with zero pre-ringing. Load into Auralis FIR, Roon, HQPlayer, or EqualizerAPO.",
                      effectTH: "Linear = ไม่บิดเบือนเฟส · Minimum = latency ต่ำมาก ไม่มี pre-ringing นำไปใช้ใน Auralis FIR, Roon, HQPlayer หรือ EqualizerAPO ได้ทันที"),
                Entry("tilt_imager_trans", badge: "PRO", titleEN: "Tilt EQ · 3-Band Imager · Transient Shaper · LUFS Target", titleTH: "Tilt EQ · 3-Band Imager · Transient Shaper · เป้า LUFS",
                      whatEN: "Fast mastering controls for overall spectral tilt, per-band stereo width (L/M/H), drum punch (Attack/Sustain), and loudness normalization target (-14 / -16 / -18 / -23 LUFS).",
                      whatTH: "ชุดปรับเร็วระดับมาสเตอริง: Tilt เอียงอุ่น/สว่างทั้งย่าน, แยกความกว้าง Low/Mid/High, ดัน Attack/Sustain ของจังหวะ และเลือกเป้าระดับความดัง (-14/-16/-18/-23 LUFS)",
                      effectEN: "Tilt left = warmer/darker; Imager L at 0% tightens sub-bass; Transient +Attack adds crisp punch.",
                      effectTH: "Tilt ไปซ้าย = อุ่นนุ่มขึ้น · Imager L = 0% เบสตรงกลางแน่น · Transient +Attack เพิ่มแรงปะทะ"),
                Entry("scope_head_qr", badge: "SCOPE", titleEN: "Vectorscope · Waterfall Spectrogram · L/R Balance & QR Share", titleTH: "Vectorscope · Spectrogram · L/R Balance & แชร์ QR",
                      whatEN: "Open Scope inside PEQ Studio for live M/S Lissajous imaging, rolling FFT heatmap, and safe -18 dBFS L/R hearing balance test. Click QR to share/import profiles via `auralis://eq?data=...`.",
                      whatTH: "กด Scope ใน PEQ Studio เพื่อดูกราฟมิติ Vectorscope, Waterfall Spectrogram และทดสอบบาลานซ์หูซ้าย/ขวา (-18 dBFS) · กดไอคอน QR เพื่อแชร์หรือนำเข้าสูตร EQ ผ่านลิงก์ `auralis://eq?data=...`",
                      effectEN: "Spot out-of-phase tracks visually, calibrate driver/ear balance, and swap presets in one scan. Note: On AirPods/Beats, macOS Spatialize Stereo: Head Tracked can cause brief start-of-track crackle with Process Tap EQ (1024-frame Bluetooth buffer applied; macOS has no public API to detect the toggle, so switch to Fixed/Off).",
                      effectTH: "เช็คเฟสมิกซ์ ปรับบาลานซ์ซ้าย-ขวา และแชร์สูตรจูนได้ทันที · หมายเหตุ: บน AirPods/Beats โหมด Spatialize Stereo: Head Tracked ของ macOS อาจทำให้เกิดเสียงแตก/หายเสี้ยววิตรงต้นเพลงเมื่อใช้คู่กับ Process Tap EQ (Auralis ตั้ง Bluetooth buffer 1024 frames และแสดงแถบ Info ให้แล้ว แนะนำใช้ Fixed หรือ Off)")
            ]
        ),
        Section(
            id: "spatial",
            icon: "person.spatialaudio.fill",
            color: .blue,
            titleEN: "Spatial, Tone & Playback",
            titleTH: "มิติเสียง โทน & ความเร็ว",
            entries: [
                Entry("spatial", badge: "3D", titleEN: "Spatial Audio (Studio / Cinema / Concert) + Depth & Tune", titleTH: "Spatial Audio + Depth & Tune",
                      whatEN: "64-bit Haas externalization + early reflections + 4-line Hadamard FDN room.",
                      whatTH: "จำลองเวทีเสียงออกนอกหัวด้วย 64-bit Early Reflections + 4-line FDN",
                      effectEN: "Depth = room blend; Tune adjusts Room Size, Stage Width, Decay/Air, Wall Damping, and Vocal Focus.",
                      effectTH: "Depth = ความเข้มมิติ · Tune ปรับขนาดห้อง, ความกว้างเวที, หางเสียง, การซับเสียง และโฟกัสเสียงร้อง"),
                Entry("bass_treble", badge: "TONE", titleEN: "Bass & Treble Quick Shelves", titleTH: "Bass & Treble (ปรับด่วน)",
                      whatEN: "Instant ±dB tilt shelves at ~105 Hz and ~8.5 kHz.",
                      whatTH: "ยก/ลดเบส (~105 Hz) และแหลม (~8.5 kHz) แบบเร็วๆ",
                      effectEN: "Quickly season any song without modifying your saved headphone PEQ bands.",
                      effectTH: "ปรับรสนิยมตามเพลงได้ทันทีโดยไม่ต้องไปแก้แบนด์หูฟังหลัก"),
                Entry("width_tube", badge: "COLOR", titleEN: "Stereo Width & Triode Tube Warmth", titleTH: "Stereo Width & Tube Warmth",
                      whatEN: "Mid/Side width scaling + subtle asymmetric 2nd-harmonic triode saturation.",
                      whatTH: "ขยาย/หุบเวทีเสียง + เติมความอุ่นแบบหลอดสูญญากาศ (ฮาร์โมนิกคู่)",
                      effectEN: "Width >100% expands ambience; Tube 15–35% adds gentle analog body and smoother edges.",
                      effectTH: "Width >100% เวทีกว้างขึ้น · Tube 15–35% เพิ่มความหนานุ่มเนียนแบบแอมป์หลอด"),
                Entry("speed_pitch", badge: "PLAY", titleEN: "Speed · Pitch · A-B Loop", titleTH: "Speed · Pitch · A-B Loop",
                      whatEN: "Adjust playback tempo, toggle pitch preservation, and loop any song section.",
                      whatTH: "ปรับความเร็ว, ล็อก/ปล่อยคีย์เสียง และวนลูปท่อน A-B",
                      effectEN: "Great for podcasts, language study, practicing instruments, or replaying a favorite solo.",
                      effectTH: "เหมาะมากสำหรับฟังพอดแคสต์ แกะเพลง ฝึกเครื่องดนตรี หรือวนฟังท่อนโซโล่"),
                Entry("slider_scroll_guide", badge: "UX", titleEN: "Slider Scroll Wheel & Floating Guide", titleTH: "หมุนลูกกลิ้งบน Slider & คู่มือแยกหน้าต่าง",
                      whatEN: "Hover over any slider (PEQ, Spatial, MSEB, Simple EQ) and scroll with a mouse wheel or trackpad; hold Option (⌥) for 0.25× fine control. Moving outside the slider restores normal scrolling.",
                      whatTH: "ชี้เมาส์บน slider ตัวไหนก็ได้ (PEQ, Spatial, MSEB, Simple EQ) แล้วหมุนลูกกลิ้งหรือเลื่อน trackpad เพื่อปรับค่าได้เลย กด Option (⌥) ค้างเพื่อปรับละเอียด 0.25× พอออกจากกรอบจะกลับไป scroll หน้าปกติ",
                      effectEN: "This guide opens as its own draggable, resizable window so you can keep it beside PEQ Studio while tuning.",
                      effectTH: "หน้าต่างคู่มือนี้แยกออกมาอิสระ ลากไปวางข้างๆ และย่อ/ขยายได้ขณะปรับเสียงใน PEQ Studio")
            ]
        ),
        Section(
            id: "recipes",
            icon: "sparkles",
            color: YTMTheme.green,
            titleEN: "Quick Recipes (Cheat Sheet)",
            titleTH: "สูตรจูนด่วน (อยากได้แบบนี้ ปรับอะไร?)",
            entries: [
                Entry("rec_warm", badge: "WARM", titleEN: "Warm Analog Vinyl Feel", titleTH: "โทนอุ่นนุ่ม ฟังสบายยาวๆ",
                      whatEN: "MSEB preset 'Analog Warm' + Tube 20% + AA Filter 'NOS'.",
                      whatTH: "MSEB 'Analog Warm' + Tube ~20% + AA Filter 'NOS'",
                      effectEN: "Silky treble, fuller lower mids, relaxed attack with zero harshness.",
                      effectTH: "แหลมเนียนไม่บาดหู เนื้อเสียงอิ่มหนา ฟังต่อเนื่องได้นานไม่ล้า"),
                Entry("rec_vocal", badge: "VOCAL", titleEN: "Forward, Intimate Vocals", titleTH: "เสียงร้องเด่น ใกล้หู ชัดคำ",
                      whatEN: "MSEB 'Vocal Intimate' + Spatial 'Studio' (Vocal Focus 70%+).",
                      whatTH: "MSEB 'Vocal Intimate' + Spatial 'Studio' (ดัน Vocal Focus 70%+)",
                      effectEN: "Centers vocals clearly forward while gently opening instrument width.",
                      effectTH: "นักร้องยืนหน้าเวทีชัดเจน ชิ้นดนตรีแยกออกข้างๆ ไม่บังเสียงร้อง"),
                Entry("rec_bass", badge: "BASS", titleEN: "Tight, Punchy Bass (Not Muddy)", titleTH: "เบสแน่น กระชับ ไม่บวมกลบกลาง",
                      whatEN: "Mono Maker ON (90–100 Hz) + MSEB Bass Extension +35 / Texture +30.",
                      whatTH: "เปิด Mono Maker (90–100 Hz) + MSEB Bass Extension +35 / Texture +30",
                      effectEN: "Deep sub-bass slam with crisp kick definition and clean vocals.",
                      effectTH: "ลงลึก มีแรงกระแทกเป็นลูก ไม่ฟุ้ง ไม่ไปกลบเสียงร้อง"),
                Entry("rec_harsh", badge: "FIX", titleEN: "Tame Harsh 'S' / Bright Headphones", titleTH: "แก้เสียงซิบิแลนซ์ 'ซ/ส' หรือหูฟังแหลมจัด",
                      whatEN: "Add PK at 6–8 kHz, Gain -3 dB, Q 3.0, turn ON Dynamic (D) — or lower MSEB Sibilance LF/HF.",
                      whatTH: "เพิ่มแบนด์ PK ที่ 6–8 kHz, Gain -3 dB, Q 3.0, เปิด D (Dynamic) — หรือลด MSEB Sibilance LF/HF",
                      effectEN: "Softens piercing consonants only when loud while preserving airy shimmer.",
                      effectTH: "กดเสียงแหลมจี๊ดเฉพาะท่อนที่บาดหู แต่ความโปร่งใสของเพลงยังอยู่ครบ")
            ]
        )
    ]

    private var filteredSections: [Section] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return Self.sections.compactMap { section in
            if selectedSectionID != "all" && section.id != selectedSectionID { return nil }
            if q.isEmpty { return section }
            let hits = section.entries.filter { e in
                [e.badge, e.titleEN, e.titleTH, e.whatEN, e.whatTH, e.effectEN, e.effectTH, e.tipEN ?? "", e.tipTH ?? ""]
                    .contains { $0.lowercased().contains(q) }
            }
            guard !hits.isEmpty else { return nil }
            return Section(id: section.id, icon: section.icon, color: section.color, titleEN: section.titleEN, titleTH: section.titleTH, entries: hits)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(YTMTheme.red.opacity(0.14))
                        .frame(width: 38, height: 38)
                    Image(systemName: "book.pages.fill")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(YTMTheme.red)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(isTH ? "คู่มือ PEQ Studio & ระบบเสียง 64-bit" : "PEQ Studio & 64-bit Audio Guide")
                        .font(isTH ? AppFonts.thai(size: 15.5, weight: .bold) : .system(size: 15.5, weight: .bold))
                    Text(isTH ? "อธิบายทุกปุ่มว่าคืออะไร ปรับแล้วเสียงเปลี่ยนยังไง พร้อมสูตรจูนด่วน" : "What every control does, how it changes the sound, and quick tuning recipes")
                        .font(isTH ? AppFonts.thai(size: 11) : .system(size: 11))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                YTMSegmentedPill(
                    items: GuideLang.allCases.map { YTMSegmentedItem(id: $0, label: $0.rawValue, icon: nil) },
                    selection: $lang,
                    height: 24
                )
                .frame(width: 82)

                YTMPillButton(title: isTH ? "ปิด" : "Close", icon: nil, isAccent: true, height: 26, action: onClose)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)

            Divider().opacity(0.45)

            // Search + Category Filter Bar
            VStack(spacing: 8) {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    TextField(isTH ? "ค้นหา เช่น Q, Preamp, Crossfeed, MSEB, Mono Maker…" : "Search e.g. Q, Preamp, Crossfeed, MSEB, Mono Maker…", text: $searchQuery)
                        .textFieldStyle(.plain)
                        .font(isTH ? AppFonts.thai(size: 12) : .system(size: 12))
                    if !searchQuery.isEmpty {
                        Button { searchQuery = "" } label: {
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

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        filterChip(id: "all", label: isTH ? "ทั้งหมด" : "All")
                        ForEach(Self.sections) { sec in
                            filterChip(id: sec.id, label: isTH ? sec.titleTH : sec.titleEN)
                        }
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)

            Divider().opacity(0.35)

            // Content
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(filteredSections) { section in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 7) {
                                Image(systemName: section.icon)
                                    .font(.system(size: 12.5, weight: .bold))
                                    .foregroundStyle(section.color)
                                Text(isTH ? section.titleTH : section.titleEN)
                                    .font(isTH ? AppFonts.thai(size: 13.5, weight: .bold) : .system(size: 13.5, weight: .bold))
                            }

                            VStack(spacing: 8) {
                                ForEach(section.entries) { entry in
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(spacing: 7) {
                                            Text(entry.badge)
                                                .font(.system(size: 8.5, weight: .heavy, design: .monospaced))
                                                .foregroundStyle(section.color)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(section.color.opacity(0.13))
                                                .clipShape(Capsule())
                                            Text(isTH ? entry.titleTH : entry.titleEN)
                                                .font(isTH ? AppFonts.thai(size: 12.5, weight: .bold) : .system(size: 12.5, weight: .bold))
                                        }

                                        Text(isTH ? entry.whatTH : entry.whatEN)
                                            .font(isTH ? AppFonts.thai(size: 11.5) : .system(size: 11.5))
                                            .foregroundStyle(.primary.opacity(0.88))
                                            .fixedSize(horizontal: false, vertical: true)

                                        HStack(alignment: .top, spacing: 5) {
                                            Image(systemName: "arrow.triangle.2.circlepath")
                                                .font(.system(size: 9.5, weight: .semibold))
                                                .foregroundStyle(section.color)
                                                .padding(.top, 2)
                                            Text(isTH ? entry.effectTH : entry.effectEN)
                                                .font(isTH ? AppFonts.thai(size: 11) : .system(size: 11))
                                                .foregroundStyle(.secondary)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }

                                        if let tip = (isTH ? entry.tipTH : entry.tipEN) {
                                            HStack(spacing: 5) {
                                                Image(systemName: "lightbulb.fill")
                                                    .font(.system(size: 9.5))
                                                    .foregroundStyle(.orange)
                                                Text(tip)
                                                    .font(isTH ? AppFonts.thai(size: 10.5, weight: .medium) : .system(size: 10.5, weight: .medium))
                                                    .foregroundStyle(.orange)
                                            }
                                            .padding(.top, 1)
                                        }
                                    }
                                    .padding(11)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(YTMTheme.card(colorScheme))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .stroke(YTMTheme.cardBorder(colorScheme), lineWidth: 1)
                                    )
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                            }
                        }
                    }

                    if filteredSections.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 24))
                                .foregroundStyle(.secondary.opacity(0.5))
                            Text(isTH ? "ไม่พบหัวข้อที่ค้นหา" : "No matching guide items")
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                    }
                }
                .padding(18)
            }
        }
        .frame(minWidth: 460, minHeight: 440)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(YTMTheme.canvas(colorScheme))
        .tint(YTMTheme.red)
    }

    private func filterChip(id: String, label: String) -> some View {
        let active = selectedSectionID == id
        return Button {
            selectedSectionID = id
        } label: {
            Text(label)
                .font(isTH ? AppFonts.thai(size: 10.5, weight: active ? .semibold : .medium) : .system(size: 10.5, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? YTMTheme.accentForeground : Color.primary)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 4.5)
                .background(active ? YTMTheme.red : Color.primary.opacity(0.065))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}
