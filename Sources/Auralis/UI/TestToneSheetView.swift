import SwiftUI

struct TestToneSheetView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var generator: TestToneGeneratorService
    @ObservedObject var peqStore: PEQStore
    let onClose: () -> Void

    private let quickFreqs: [(Double, String)] = [
        (60, "60 Hz"), (250, "250 Hz"), (1000, "1 kHz"),
        (4000, "4 kHz"), (8000, "8 kHz"), (12000, "12 kHz")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header
            HStack {
                HStack(spacing: 8) {
                    ZStack {
                        Circle()
                            .fill(generator.isPlaying ? YTMTheme.red : Color.primary.opacity(0.10))
                            .frame(width: 28, height: 28)
                        Image(systemName: "waveform.path")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(generator.isPlaying ? .white : .primary)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Audiophile Test Tone Generator")
                            .font(.system(size: 14.5, weight: .bold))
                        Text("64-bit precision Sine, Pink Noise, Sweep & L/R Check")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                YTMPillIconButton(icon: "xmark", isDestructive: true, help: "Close") {
                    generator.stop()
                    onClose()
                }
            }

            // Waveform selector
            YTMSegmentedPill(
                items: TestToneWaveform.allCases.map { YTMSegmentedItem(id: $0, label: $0.rawValue, icon: nil) },
                selection: $generator.waveform,
                height: 28
            )

            // Sine frequency controls
            if generator.waveform == .sine {
                YTMCard(padding: 12) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Frequency")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(generator.frequencyHz >= 1000
                                 ? String(format: "%.2f kHz", generator.frequencyHz / 1000.0)
                                 : String(format: "%.0f Hz", generator.frequencyHz))
                                .font(.system(size: 13, weight: .bold, design: .monospaced))
                                .foregroundStyle(YTMTheme.red)
                        }

                        YTMSlimSlider(
                            value: Binding(
                                get: { log10(max(20, min(20_000, generator.frequencyHz))) },
                                set: {
                                    let hz = pow(10.0, $0)
                                    generator.frequencyHz = hz < 100 ? round(hz) : (hz < 1000 ? round(hz / 5) * 5 : round(hz / 10) * 10)
                                }
                            ),
                            range: log10(20.0)...log10(20_000.0)
                        )

                        HStack(spacing: 6) {
                            ForEach(quickFreqs, id: \.0) { hz, label in
                                let isSel = abs(generator.frequencyHz - hz) < max(2, hz * 0.02)
                                Button {
                                    generator.frequencyHz = hz
                                } label: {
                                    Text(label)
                                        .font(.system(size: 10.5, weight: isSel ? .bold : .medium, design: .monospaced))
                                        .foregroundStyle(isSel ? .white : .primary)
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 24)
                                        .background(isSel ? YTMTheme.red : Color.primary.opacity(0.07))
                                        .clipShape(Capsule())
                                        .contentShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            } else {
                YTMCard(padding: 12) {
                    Text(descriptionForWaveform(generator.waveform))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            // Safe output level slider
            YTMCard(padding: 12) {
                HStack(spacing: 10) {
                    Text("Output Level")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 82, alignment: .leading)

                    YTMSlimSlider(
                        value: Binding(
                            get: { generator.levelDB },
                            set: { generator.levelDB = round($0) }
                        ),
                        range: -42.0...(-6.0)
                    )

                    Text(String(format: "%.0f dBFS", generator.levelDB))
                        .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(generator.levelDB > -12 ? YTMTheme.red : .primary)
                        .frame(width: 66, alignment: .trailing)
                }
            }

            // Route through active PEQ curve toggle (works even when music is paused)
            YTMCard(padding: 12) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Process Through Active PEQ")
                            .font(.system(size: 12, weight: .semibold))
                        Text(generator.routeThroughPEQ
                             ? (peqStore.isEnabled
                                ? "Active: \(peqStore.activeProfile.name)\(peqStore.soloBandID != nil ? " (Solo Band)" : "")"
                                : "PEQ is currently OFF — tone plays flat")
                             : "Bypassed — raw headphone/driver response")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    YTMToggleChip(
                        title: generator.routeThroughPEQ ? "PEQ ON" : "Bypass",
                        icon: "slider.horizontal.3",
                        isOn: $generator.routeThroughPEQ
                    )
                }
            }

            HStack {
                Text("Safety cap at -6 dBFS + brickwall limiter (-0.5 dBFS).")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                Spacer()
                YTMPillButton(
                    title: generator.isPlaying ? "Stop Tone" : "Play Tone",
                    icon: generator.isPlaying ? "stop.fill" : "play.fill",
                    isAccent: true,
                    height: 30
                ) {
                    generator.toggle()
                }
            }
        }
        .padding(18)
        .frame(width: 470)
        .background(YTMTheme.canvas(colorScheme))
        .tint(YTMTheme.red)
        .onDisappear {
            generator.stop()
        }
    }

    private func descriptionForWaveform(_ wf: TestToneWaveform) -> String {
        switch wf {
        case .sine: return ""
        case .pinkNoise: return "Paul Kellet 7-pole Pink Noise (-3 dB/octave). Ideal for checking headphone tonal balance and smooth frequency transitions."
        case .sweep: return "Continuous 8-second logarithmic sweep (20 Hz → 20 kHz). Great for spotting resonance peaks, sibilance spikes, or driver rattle."
        case .leftOnly: return "Pulsed 440 Hz tone routed strictly to the LEFT earcup to verify cable polarity and L↔R channel orientation."
        case .rightOnly: return "Pulsed 660 Hz tone routed strictly to the RIGHT earcup to verify cable polarity and L↔R channel orientation."
        }
    }
}
