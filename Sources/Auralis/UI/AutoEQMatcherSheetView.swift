import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct AutoEQMatcherSheetView: View {
    @Environment(\.colorScheme) private var colorScheme
    let peqStore: PEQStore
    let sampleRate: Double
    let onClose: () -> Void
    let onApplied: (String) -> Void

    @State private var frText: String = ""
    @State private var profileName: String = "Auto-Matched PEQ"
    @State private var targetPreset: AutoEQTargetPreset = .harmanOE
    @State private var bandCount: Int = 8
    @State private var maxBoostDB: Double = 9.0
    @State private var result: AutoEQMatchResult? = nil
    @State private var isComputing: Bool = false
    @State private var statusMessage: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                HStack(spacing: 8) {
                    ZStack {
                        Circle()
                            .fill(YTMTheme.red)
                            .frame(width: 28, height: 28)
                        Image(systemName: "wand.and.rays")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Auto-EQ Curve Matcher")
                            .font(.system(size: 14.5, weight: .bold))
                        Text("Fit peaking filters automatically from measured FR data (REW / squig.link CSV/TXT)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                YTMPillIconButton(icon: "xmark", isDestructive: true, help: "Close", action: onClose)
            }

            HStack(spacing: 8) {
                YTMTextField(placeholder: "Profile Name", text: $profileName)
                YTMPillButton(title: "Load FR .txt/.csv…", icon: "doc.text", height: 28) {
                    openFRFile()
                }
            }

            HStack(spacing: 12) {
                Menu {
                    ForEach(AutoEQTargetPreset.allCases) { preset in
                        Button {
                            targetPreset = preset
                        } label: {
                            if targetPreset == preset {
                                Label(preset.rawValue, systemImage: "checkmark")
                            } else {
                                Text(preset.rawValue)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text("Target:")
                            .foregroundStyle(.secondary)
                        Text(targetPreset.rawValue)
                            .fontWeight(.semibold)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                    }
                    .font(.system(size: 11.5))
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background(Color.primary.opacity(0.07))
                    .clipShape(Capsule())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)

                HStack(spacing: 6) {
                    Text("Bands: \(bandCount)")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Stepper("", value: $bandCount, in: 3...15)
                        .labelsHidden()
                        .controlSize(.small)
                }

                HStack(spacing: 6) {
                    Text(String(format: "Max +%.0f dB", maxBoostDB))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                    YTMSlimSlider(
                        value: Binding(
                            get: { maxBoostDB },
                            set: { maxBoostDB = round($0) }
                        ),
                        range: 3...12
                    )
                    .frame(width: 72)
                }
            }

            TextEditor(text: $frText)
                .font(.system(size: 11, design: .monospaced))
                .frame(height: 110)
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(Color.primary.opacity(0.055))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.primary.opacity(0.10)))
                .overlay(alignment: .topLeading) {
                    if frText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("Paste Frequency, dB data (e.g.\n20, -2.5\n60, 3.2\n1000, 0.0\n4000, 5.1\n12000, -3.0)")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary.opacity(0.65))
                            .padding(12)
                            .allowsHitTesting(false)
                    }
                }

            if let res = result {
                YTMCard(padding: 10) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(String(format: "Error RMS: %.2f dB → %.2f dB", res.rmsErrorBeforeDB, res.rmsErrorAfterDB))
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundStyle(YTMTheme.green)
                            Spacer()
                            Text(String(format: "%d bands • Preamp %+.1f dB", res.profile.bands.count, res.profile.preamp))
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }

                        Canvas { context, size in
                            let rect = CGRect(x: 4, y: 4, width: size.width - 8, height: size.height - 8)
                            let zeroY = rect.midY
                            var z = Path()
                            z.move(to: CGPoint(x: rect.minX, y: zeroY))
                            z.addLine(to: CGPoint(x: rect.maxX, y: zeroY))
                            context.stroke(z, with: .color(.secondary.opacity(0.25)), lineWidth: 1)

                            drawCurve(res.errorBeforeCurve, color: .secondary.opacity(0.55), dash: [4, 3], width: 1.2, in: context, rect: rect)
                            drawCurve(res.residualAfterCurve, color: YTMTheme.green.opacity(0.85), dash: [], width: 1.6, in: context, rect: rect)
                        }
                        .frame(height: 82)
                    }
                }
            }

            if let msg = statusMessage {
                Text(msg)
                    .font(.system(size: 11))
                    .foregroundStyle(YTMTheme.red)
            }

            HStack {
                YTMPillButton(title: isComputing ? "Matching…" : "Compute Match", icon: "wand.and.stars", height: 28) {
                    runMatch()
                }
                .disabled(isComputing || frText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Spacer()

                YTMPillButton(title: "Cancel", icon: nil, height: 28, action: onClose)

                if let res = result {
                    YTMPillButton(title: "Apply Profile", icon: "checkmark", isAccent: true, height: 28) {
                        peqStore.upsertAndActivateImportedProfile(res.profile)
                        onApplied("Applied \(res.profile.name) (\(res.profile.bands.count) bands)")
                    }
                }
            }
        }
        .padding(18)
        .frame(width: 580)
        .background(YTMTheme.canvas(colorScheme))
        .tint(YTMTheme.red)
    }

    private func drawCurve(_ vals: [Double], color: Color, dash: [CGFloat], width: CGFloat, in context: GraphicsContext, rect: CGRect) {
        guard vals.count >= 2 else { return }
        let maxDB = 15.0
        var path = Path()
        for (i, v) in vals.enumerated() {
            let x = rect.minX + (CGFloat(i) / CGFloat(vals.count - 1)) * rect.width
            let clamped = max(-maxDB, min(maxDB, v))
            let y = rect.minY + CGFloat((maxDB - clamped) / (2.0 * maxDB)) * rect.height
            if i == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
        }
        context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, dash: dash))
    }

    private func openFRFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText, .commaSeparatedText]
        panel.allowsMultipleSelection = false
        panel.prompt = "Load FR"
        if panel.runModal() == .OK, let url = panel.url,
           let content = try? String(contentsOf: url, encoding: .utf8) {
            frText = content
            profileName = "\(url.deletingPathExtension().lastPathComponent) Match"
            runMatch()
        }
    }

    private func runMatch() {
        let pts = AutoEQMatcher.parseFRMeasurement(frText)
        guard pts.count >= 5 else {
            statusMessage = "Need at least 5 valid Frequency, dB data points."
            result = nil
            return
        }
        statusMessage = nil
        isComputing = true
        let name = profileName.trimmingCharacters(in: .whitespacesAndNewlines)
        let tgt = targetPreset
        let bc = bandCount
        let mb = maxBoostDB
        let sr = sampleRate

        Task.detached(priority: .userInitiated) {
            let computed = AutoEQMatcher.matchCurve(
                measuredPoints: pts,
                target: tgt,
                bandCount: bc,
                maxBoostDB: mb,
                sampleRate: sr,
                profileName: name.isEmpty ? "Auto-Matched PEQ" : name
            )
            await MainActor.run {
                isComputing = false
                result = computed
                if computed == nil {
                    statusMessage = "Could not fit curve to provided measurements."
                }
            }
        }
    }
}
