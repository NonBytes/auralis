import SwiftUI

/// HiBy-inspired MageSound Eight-Ball (MSEB) perceptual sound-character tuner.
/// Uses pure SwiftUI bipolar sliders (zero AppKit `NSSlider` layout overhead) so the sheet opens instantaneously.
struct MSEBSheetView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var settings: AppSettings
    let onClose: () -> Void

    private struct SliderSpec: Identifiable {
        let id: String
        let title: String
        let leftLabel: String
        let rightLabel: String
        let keyPath: WritableKeyPath<MSEBSettings, Double>
        let help: String
    }

    private static let specs: [SliderSpec] = [
        .init(id: "temp", title: "Overall Temperature", leftLabel: "Cool", rightLabel: "Warm", keyPath: \.temperature, help: "Broad tonal tilt between crisp cool clarity and warm analog richness"),
        .init(id: "bext", title: "Bass Extension", leftLabel: "Light", rightLabel: "Deep", keyPath: \.bassExtension, help: "Sub-bass rumble and low-end reach (~58 Hz shelf)"),
        .init(id: "btex", title: "Bass Texture", leftLabel: "Soft", rightLabel: "Fast", keyPath: \.bassTexture, help: "Mid-bass slam, speed, and kick punch (~115 Hz)"),
        .init(id: "thick", title: "Note Thickness", leftLabel: "Thin", rightLabel: "Thick", keyPath: \.noteThickness, help: "Lower-mid body and instrument weight (~280 Hz)"),
        .init(id: "vocal", title: "Vocals", leftLabel: "Recessed", rightLabel: "Forward", keyPath: \.vocals, help: "Vocal presence and center intimacy (~1.9 kHz)"),
        .init(id: "female", title: "Female Overtones", leftLabel: "Soft", rightLabel: "Sparkly", keyPath: \.femaleOvertones, help: "Upper-mid vocal shimmer and violin brilliance (~3.6 kHz)"),
        .init(id: "sibLF", title: "Sibilance LF", leftLabel: "Soft", rightLabel: "Crisp", keyPath: \.sibilanceLF, help: "Lower sibilance / consonant bite (~5.6 kHz)"),
        .init(id: "sibHF", title: "Sibilance HF", leftLabel: "Soft", rightLabel: "Crisp", keyPath: \.sibilanceHF, help: "Upper sibilance / cymbal edge (~8.5 kHz)"),
        .init(id: "imp", title: "Impulse Response", leftLabel: "Slow", rightLabel: "Fast", keyPath: \.impulseResponse, help: "Perceived transient snap and attack speed (~2.8 kHz)"),
        .init(id: "air", title: "Air", leftLabel: "Closed", rightLabel: "Airy", keyPath: \.air, help: "Top-octave openness and room sparkle (~14 kHz shelf)")
    ]

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(YTMTheme.red.opacity(0.15))
                        .frame(width: 36, height: 36)
                    Image(systemName: "slider.vertical.3")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(YTMTheme.red)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("MSEB — Sound Character Tuner")
                        .font(.system(size: 15, weight: .bold))
                    Text("HiBy-style 10-band perceptual shaping · 64-bit cascaded biquads with auto-headroom")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Toggle("", isOn: $settings.msebEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .help("Enable or bypass MSEB globally across all sources")

                YTMPillButton(title: "Reset", icon: "arrow.counterclockwise", height: 26) {
                    settings.msebSettings.reset()
                }
                .disabled(settings.msebSettings.isNeutral)

                YTMPillButton(title: "Done", icon: nil, isAccent: true, height: 26, action: onClose)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)

            Divider().opacity(0.45)

            // Quick Character Presets
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(MSEBSettings.presets, id: \.name) { preset in
                        let active = (settings.msebSettings == preset.settings)
                        Button {
                            settings.msebSettings = preset.settings
                            if !preset.settings.isNeutral && !settings.msebEnabled {
                                settings.msebEnabled = true
                            }
                        } label: {
                            Text(preset.name)
                                .font(.system(size: 11, weight: active ? .semibold : .medium))
                                .foregroundStyle(active ? Color.white : Color.primary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(active ? YTMTheme.red : Color.primary.opacity(0.065))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
            }

            Divider().opacity(0.35)

            // 10 Lightweight Pure-SwiftUI Bipolar Sliders (no NSSlider stall on sheet open)
            VStack(spacing: 7) {
                ForEach(Self.specs) { spec in
                    let current = settings.msebSettings[keyPath: spec.keyPath]
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(spec.title)
                                .font(.system(size: 12, weight: .semibold))
                            Text("\(spec.leftLabel) ↔ \(spec.rightLabel)")
                                .font(.system(size: 9.5))
                                .foregroundStyle(.secondary)
                        }
                        .frame(width: 148, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) {
                            if settings.msebSettings[keyPath: spec.keyPath] != 0 {
                                settings.msebSettings[keyPath: spec.keyPath] = 0
                            }
                        }
                        .help("\(spec.help) (double-click to reset)")

                        Text(spec.leftLabel)
                            .font(.system(size: 9.5, weight: current < -5 ? .bold : .regular))
                            .foregroundStyle(current < -5 ? YTMTheme.red : .secondary)
                            .frame(width: 52, alignment: .trailing)

                        MSEBBipolarSlider(value: current) { newVal in
                            let rounded = round(min(max(newVal, -100), 100))
                            guard settings.msebSettings[keyPath: spec.keyPath] != rounded else { return }
                            settings.msebSettings[keyPath: spec.keyPath] = rounded
                            if abs(rounded) > 0 && !settings.msebEnabled {
                                settings.msebEnabled = true
                            }
                        } onReset: {
                            if settings.msebSettings[keyPath: spec.keyPath] != 0 {
                                settings.msebSettings[keyPath: spec.keyPath] = 0
                            }
                        }
                        .frame(height: 18)

                        Text(spec.rightLabel)
                            .font(.system(size: 9.5, weight: current > 5 ? .bold : .regular))
                            .foregroundStyle(current > 5 ? YTMTheme.red : .secondary)
                            .frame(width: 52, alignment: .leading)

                        Text(current == 0 ? "0" : String(format: "%+.0f", current))
                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(abs(current) < 1 ? .secondary : YTMTheme.red)
                            .frame(width: 36, alignment: .trailing)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6.5)
                    .background(YTMTheme.card(colorScheme))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(YTMTheme.cardBorder(colorScheme), lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
            .padding(14)
        }
        .frame(width: 610, height: 590)
        .background(YTMTheme.canvas(colorScheme))
        .tint(YTMTheme.red)
    }
}

/// Zero-AppKit-overhead bipolar (-100 .. +100) slider filling outward from center zero.
private struct MSEBBipolarSlider: View {
    let value: Double
    let onChange: (Double) -> Void
    let onReset: () -> Void

    var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width)
            let midX = width * 0.5
            let norm = CGFloat(min(max(value / 100.0, -1.0), 1.0))
            let knobX = midX + norm * (midX - 6)
            let fillStart = min(midX, knobX)
            let fillWidth = abs(knobX - midX)
            let active = abs(value) >= 1.0

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.10))
                    .frame(height: 4)

                // Center zero notch
                Rectangle()
                    .fill(Color.primary.opacity(0.28))
                    .frame(width: 1.5, height: 10)
                    .offset(x: midX - 0.75)

                if active {
                    Capsule()
                        .fill(YTMTheme.red)
                        .frame(width: fillWidth, height: 4)
                        .offset(x: fillStart)
                }

                Circle()
                    .fill(Color.white)
                    .frame(width: 12, height: 12)
                    .overlay(Circle().stroke(active ? YTMTheme.red : Color.primary.opacity(0.32), lineWidth: active ? 2 : 1))
                    .shadow(color: Color.black.opacity(0.15), radius: 2, y: 1)
                    .offset(x: knobX - 6)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        let clampedX = min(max(drag.location.x, 6), width - 6)
                        let ratio = Double((clampedX - midX) / max(1, midX - 6))
                        // Subtle magnetic snap to center 0 within ±3 units
                        let raw = ratio * 100.0
                        onChange(abs(raw) < 3.0 ? 0.0 : raw)
                    }
            )
            .onTapGesture(count: 2, perform: onReset)
        }
    }
}
