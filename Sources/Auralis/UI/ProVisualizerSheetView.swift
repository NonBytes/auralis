import SwiftUI
import AppKit
import AVFoundation
import UniformTypeIdentifiers

/// Compact safe L/R sine generator strictly for the Ear-Safety / Hearing Balance Test (-18 dBFS ceiling).
@MainActor
private final class BalanceTonePlayer: ObservableObject {
    enum Channel: String, CaseIterable, Identifiable {
        case left = "L"
        case center = "L+R"
        case right = "R"
        var id: String { rawValue }
    }

    @Published var isPlaying: Bool = false
    @Published var channel: Channel = .center
    @Published var frequencyHz: Double = 1_000

    private var engine: AVAudioEngine?

    func toggle(channel: Channel? = nil, freq: Double? = nil) {
        if let c = channel { self.channel = c }
        if let f = freq { self.frequencyHz = f }
        if isPlaying && channel == nil && freq == nil {
            stop()
        } else {
            start()
        }
    }

    func start() {
        stop()
        let eng = AVAudioEngine()
        let sr = 48_000.0
        guard let fmt = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2) else { return }
        let freq = frequencyHz
        let ch = channel
        let amp: Float = 0.125 // ~ -18 dBFS safe comfortable level
        var localPhase = 0.0
        let inc = (2.0 * Double.pi * freq) / sr
        let node = AVAudioSourceNode(format: fmt) { _, _, frameCount, abl -> OSStatus in
            let bufs = UnsafeMutableAudioBufferListPointer(abl)
            guard bufs.count >= 2,
                  let pL = bufs[0].mData?.assumingMemoryBound(to: Float.self),
                  let pR = bufs[1].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            for i in 0..<Int(frameCount) {
                let s = Float(sin(localPhase)) * amp
                localPhase += inc
                if localPhase > 2.0 * Double.pi { localPhase -= 2.0 * Double.pi }
                pL[i] = (ch == .right) ? 0 : s
                pR[i] = (ch == .left) ? 0 : s
            }
            return noErr
        }
        eng.attach(node)
        eng.connect(node, to: eng.mainMixerNode, format: fmt)
        do {
            try eng.start()
            self.engine = eng
            self.isPlaying = true
        } catch {
            self.isPlaying = false
        }
    }

    func stop() {
        engine?.stop()
        engine = nil
        isPlaying = false
    }

    deinit {
        engine?.stop()
    }
}

/// Live Vectorscope / Goniometer + Waterfall Spectrogram + Hearing Balance Test.
struct ProVisualizerSheetView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var settings: AppSettings
    @ObservedObject var dspService: NativeAudioDSPService
    @ObservedObject var meter: DSPMeterState
    let onClose: () -> Void

    @StateObject private var tonePlayer = BalanceTonePlayer()
    @State private var selectedFreq: Double = 1_000

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                HStack(spacing: 8) {
                    ZStack {
                        Circle()
                            .fill(YTMTheme.red.opacity(0.14))
                            .frame(width: 30, height: 30)
                        Image(systemName: "scope")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(YTMTheme.red)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Pro Scope, Spectrogram & Balance Check")
                            .font(.system(size: 14.5, weight: .bold))
                        Text("Vectorscope (Goniometer) • Rolling FFT Heatmap • Safe L/R Balance")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                YTMPillIconButton(icon: "xmark", isDestructive: true, help: "Close", action: {
                    tonePlayer.stop()
                    onClose()
                })
            }

            HStack(spacing: 12) {
                // Vectorscope / Goniometer (M/S Lissajous)
                YTMCard(padding: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Vectorscope / Goniometer")
                                .font(.system(size: 11.5, weight: .bold))
                            Spacer()
                            Text(String(format: "Corr %+.2f", meter.phaseCorrelation))
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .foregroundStyle(meter.phaseCorrelation < 0 ? .orange : YTMTheme.green)
                        }
                        Canvas { ctx, size in
                            let cx = size.width * 0.5
                            let cy = size.height * 0.5
                            let r = min(cx, cy) * 0.92
                            var grid = Path()
                            grid.move(to: CGPoint(x: cx, y: cy - r))
                            grid.addLine(to: CGPoint(x: cx, y: cy + r))
                            grid.move(to: CGPoint(x: cx - r, y: cy))
                            grid.addLine(to: CGPoint(x: cx + r, y: cy))
                            grid.move(to: CGPoint(x: cx - r * 0.7, y: cy - r * 0.7))
                            grid.addLine(to: CGPoint(x: cx + r * 0.7, y: cy + r * 0.7))
                            grid.move(to: CGPoint(x: cx + r * 0.7, y: cy - r * 0.7))
                            grid.addLine(to: CGPoint(x: cx - r * 0.7, y: cy + r * 0.7))
                            ctx.stroke(grid, with: .color(.primary.opacity(0.10)), lineWidth: 1)

                            let ls = meter.scopeL
                            let rs = meter.scopeR
                            let n = min(ls.count, rs.count)
                            guard n > 1 else { return }
                            var path = Path()
                            for i in 0..<n {
                                // Rotate 45° so Mid is vertical, Side is horizontal
                                let mid = (ls[i] + rs[i]) * 0.7071
                                let side = (ls[i] - rs[i]) * 0.7071
                                let px = cx + CGFloat(max(-1.0, min(1.0, side * 1.45))) * r
                                let py = cy - CGFloat(max(-1.0, min(1.0, mid * 1.45))) * r
                                if i == 0 { path.move(to: CGPoint(x: px, y: py)) }
                                else { path.addLine(to: CGPoint(x: px, y: py)) }
                            }
                            ctx.stroke(path, with: .color(YTMTheme.red.opacity(0.88)), lineWidth: 1.5)
                        }
                        .frame(width: 248, height: 196)
                        .background(Color.black.opacity(colorScheme == .dark ? 0.35 : 0.06))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }

                // Rolling Waterfall Spectrogram
                YTMCard(padding: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Waterfall Spectrogram")
                                .font(.system(size: 11.5, weight: .bold))
                            Spacer()
                            Text("20 Hz – 20 kHz")
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        Canvas { ctx, size in
                            let rows = meter.waterfallRows
                            guard !rows.isEmpty else { return }
                            let maxRows = DSPMeterState.maxWaterfallRows
                            let rowH = size.height / CGFloat(maxRows)
                            let cols = rows[0].count
                            let colW = size.width / CGFloat(max(1, cols))
                            let bucketCount = 16
                            var buckets = Array(repeating: Path(), count: bucketCount)
                            for (rIdx, row) in rows.enumerated() {
                                let y = CGFloat(rows.count - 1 - rIdx) * rowH
                                for c in 0..<row.count {
                                    let v = max(0, min(1, row[c]))
                                    guard v > 0.04 else { continue }
                                    let bi = min(bucketCount - 1, Int(v * Float(bucketCount)))
                                    buckets[bi].addRect(CGRect(x: CGFloat(c) * colW, y: y, width: colW + 0.5, height: rowH + 0.5))
                                }
                            }
                            for bi in 0..<bucketCount where !buckets[bi].isEmpty {
                                let v = (Double(bi) + 0.5) / Double(bucketCount)
                                let color = Color(
                                    hue: max(0.0, 0.72 - v * 0.72),
                                    saturation: 0.85,
                                    brightness: 0.28 + v * 0.72
                                )
                                ctx.fill(buckets[bi], with: .color(color))
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 196)
                        .background(Color.black.opacity(colorScheme == .dark ? 0.45 : 0.88))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
            }

            // Safe L/R Hearing & Driver Balance Test
            YTMCard(padding: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Image(systemName: "ear.trianglebadge.exclamationmark")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(YTMTheme.red)
                            Text("Safe L/R Balance Test (-18 dBFS)")
                                .font(.system(size: 12, weight: .bold))
                            Spacer()
                            if tonePlayer.isPlaying {
                                Button("Stop") { tonePlayer.stop() }
                                    .buttonStyle(.plain)
                                    .font(.system(size: 10.5, weight: .bold))
                                    .foregroundStyle(YTMTheme.red)
                            }
                        }

                        HStack(spacing: 8) {
                            YTMSegmentedPill(
                                items: [
                                    YTMSegmentedItem(id: 250.0, label: "250Hz", icon: nil),
                                    YTMSegmentedItem(id: 1_000.0, label: "1kHz", icon: nil),
                                    YTMSegmentedItem(id: 4_000.0, label: "4kHz", icon: nil)
                                ],
                                selection: $selectedFreq,
                                height: 22
                            )
                            .frame(width: 150)

                            ForEach(BalanceTonePlayer.Channel.allCases) { ch in
                                Button {
                                    tonePlayer.toggle(channel: ch, freq: selectedFreq)
                                } label: {
                                    Text(ch.rawValue)
                                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                                        .foregroundStyle(tonePlayer.isPlaying && tonePlayer.channel == ch ? Color.white : Color.primary)
                                        .padding(.horizontal, 9)
                                        .frame(height: 22)
                                        .background(tonePlayer.isPlaying && tonePlayer.channel == ch ? YTMTheme.red : Color.primary.opacity(0.08))
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }

                            Spacer()
                        }

                        HStack(spacing: 8) {
                            Text("L/R")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                            YTMSlimSlider(value: $settings.stereoBalance, range: -0.5...0.5, bipolarCenter: 0)
                            Text(String(format: "%+.0f%%", settings.stereoBalance * 100))
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .frame(width: 38, alignment: .trailing)
                            Button("0%") { settings.stereoBalance = 0 }
                                .buttonStyle(.plain)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
        }
        .padding(18)
        .frame(width: 720)
        .background(YTMTheme.canvas(colorScheme))
        .tint(YTMTheme.red)
        .onAppear { dspService.isScopeVisible = true }
        .onDisappear {
            dspService.isScopeVisible = false
            tonePlayer.stop()
        }
    }
}

/// Share & Import PEQ Profile via QR Code or `auralis://eq?data=...` link (zero third-party deps).
struct PEQShareSheetView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var peqStore: PEQStore
    let onClose: () -> Void
    let onImported: (String) -> Void

    @State private var importText: String = ""
    @State private var statusText: String? = nil
    @State private var cachedShareURL: String = ""
    @State private var cachedQRImage: NSImage? = nil

    private var shareURL: String { cachedShareURL }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Share / Import EQ Profile")
                        .font(.system(size: 14.5, weight: .bold))
                    Text("Compressed `auralis://eq?data=z.…` link & QR PNG for instant sharing")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                YTMPillIconButton(icon: "xmark", isDestructive: true, help: "Close", action: onClose)
            }

            YTMCard(padding: 14) {
                HStack(spacing: 16) {
                    if let qr = cachedQRImage {
                        Image(nsImage: qr)
                            .interpolation(.none)
                            .resizable()
                            .frame(width: 144, height: 144)
                            .padding(8)
                            .background(Color.white)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text(peqStore.activeProfile.name)
                            .font(.system(size: 13.5, weight: .bold))
                        Text("\(peqStore.activeProfile.bands.count) bands • Preamp \(String(format: "%+.1f dB", peqStore.activeProfile.preamp)) • \(shareURL.count) chars")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                        Text(shareURL)
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                            .truncationMode(.middle)
                        HStack(spacing: 6) {
                            YTMPillButton(title: "Copy Link", icon: "doc.on.doc", isAccent: true, height: 26) {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(shareURL, forType: .string)
                                statusText = "Copied compressed share link!"
                            }
                            YTMPillButton(title: "Save QR PNG…", icon: "square.and.arrow.down", height: 26) {
                                saveQRPNG()
                            }
                        }
                    }
                }
            }

            YTMCard(padding: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Import from Link or QR Image")
                            .font(.system(size: 11.5, weight: .bold))
                        Spacer()
                        YTMPillButton(title: "Import QR Image…", icon: "qrcode.viewfinder", height: 22) {
                            importQRImage()
                        }
                    }
                    HStack(spacing: 8) {
                        TextField("Paste auralis://eq?data=... link", text: $importText)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11, design: .monospaced))
                        YTMPillButton(title: "Import", icon: "square.and.arrow.down", height: 26) {
                            guard let profile = PEQShareLinkCodec.decode(from: importText) else {
                                statusText = "Invalid share link"
                                return
                            }
                            peqStore.selectProfile(profile)
                            peqStore.saveAsCustomProfile(name: profile.name)
                            peqStore.isEnabled = true
                            onImported("Imported EQ: \(profile.name)")
                        }
                    }
                }
            }

            if let s = statusText {
                Text(s)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(18)
        .frame(width: 510)
        .background(YTMTheme.canvas(colorScheme))
        .tint(YTMTheme.red)
        .onAppear {
            let encoded = PEQShareLinkCodec.encode(profile: peqStore.activeProfile) ?? ""
            cachedShareURL = encoded
            cachedQRImage = PEQShareLinkCodec.generateQRCode(for: encoded, size: 150)
        }
    }

    private func saveQRPNG() {
        guard let png = PEQShareLinkCodec.renderQRPNGData(for: shareURL, pixelSize: 640) else {
            statusText = "Could not render QR image"
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        let safe = peqStore.activeProfile.name
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        panel.nameFieldStringValue = "Auralis-EQ-\(safe.isEmpty ? "Preset" : safe).png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try png.write(to: url, options: .atomic)
            statusText = "Saved QR PNG to \(url.lastPathComponent)"
        } catch {
            statusText = "Failed to save QR PNG"
        }
    }

    private func importQRImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .image]
        panel.allowsMultipleSelection = false
        panel.prompt = "Scan QR"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        statusText = "Scanning QR image…"
        Task {
            let profile = await Task.detached(priority: .userInitiated) {
                PEQShareLinkCodec.decodeFromQRImage(at: url)
            }.value
            guard let profile else {
                statusText = "No valid Auralis EQ QR code found in image"
                return
            }
            peqStore.selectProfile(profile)
            peqStore.saveAsCustomProfile(name: profile.name)
            peqStore.isEnabled = true
            onImported("Imported EQ from QR: \(profile.name)")
        }
    }
}
