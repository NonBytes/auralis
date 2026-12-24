import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct FIRConvolutionSheetView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var settings: AppSettings
    @ObservedObject var dspService: NativeAudioDSPService
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                HStack(spacing: 8) {
                    ZStack {
                        Circle()
                            .fill(settings.firConvolutionEnabled && dspService.firMetadata != nil ? YTMTheme.red : Color.primary.opacity(0.10))
                            .frame(width: 28, height: 28)
                        Image(systemName: "waveform.path.badge.plus")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(settings.firConvolutionEnabled && dspService.firMetadata != nil ? .white : .primary)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("FIR Convolution Engine")
                            .font(.system(size: 14.5, weight: .bold))
                        Text("Uniform Partitioned FFT (.wav / .aif / .flac IR • up to 8,192 taps)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                YTMPillIconButton(icon: "xmark", isDestructive: true, help: "Close", action: onClose)
            }

            if let err = dspService.firError {
                Text(err)
                    .font(.system(size: 11))
                    .foregroundStyle(YTMTheme.red)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(YTMTheme.red.opacity(0.10))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            if let meta = dspService.firMetadata {
                YTMCard(padding: 12) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(meta.fileName)
                                    .font(.system(size: 12.5, weight: .bold))
                                    .lineLimit(1)
                                Text(String(format: "%d taps • %d ch • %d Hz • %.1f ms", meta.tapCount, meta.channels, meta.sampleRate, meta.durationMs))
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            YTMToggleChip(
                                title: settings.firConvolutionEnabled ? "Active" : "Bypassed",
                                icon: "power",
                                isOn: $settings.firConvolutionEnabled
                            )
                        }

                        // Mini IR envelope waveform preview
                        Canvas { context, size in
                            let bins = meta.previewSamples
                            guard !bins.isEmpty else { return }
                            let w = size.width
                            let midY = size.height * 0.5
                            let step = w / CGFloat(max(1, bins.count - 1))
                            var p = Path()
                            for (i, v) in bins.enumerated() {
                                let x = CGFloat(i) * step
                                let h = CGFloat(v) * (size.height * 0.44)
                                p.move(to: CGPoint(x: x, y: midY - max(1, h)))
                                p.addLine(to: CGPoint(x: x, y: midY + max(1, h)))
                            }
                            context.stroke(
                                p,
                                with: .color((settings.firConvolutionEnabled ? YTMTheme.red : Color.secondary).opacity(0.85)),
                                style: StrokeStyle(lineWidth: 2.0, lineCap: .round)
                            )
                        }
                        .frame(height: 58)
                        .padding(8)
                        .background(Color.primary.opacity(0.05))
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                        HStack(spacing: 10) {
                            Text("Wet / Dry")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 64, alignment: .leading)
                            YTMSlimSlider(
                                value: Binding(
                                    get: { settings.firConvolutionMix },
                                    set: { settings.firConvolutionMix = round($0 * 100) / 100 }
                                ),
                                range: 0.0...1.0
                            )
                            Text("\(Int(round(settings.firConvolutionMix * 100)))%")
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .frame(width: 40, alignment: .trailing)
                        }
                    }
                }
            } else {
                YTMCard(padding: 20) {
                    VStack(spacing: 8) {
                        Image(systemName: "waveform.and.magnifyingglass")
                            .font(.system(size: 26))
                            .foregroundStyle(.secondary)
                        Text("No Impulse Response Loaded")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Load a headphone linear-phase FIR or room correction .wav/.flac impulse response (automatically resampled to \(Int(round(dspService.liveSampleRate / 1000))) kHz).")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                }
            }

            HStack {
                if dspService.firMetadata != nil {
                    YTMPillButton(title: "Clear IR", icon: "trash") {
                        dspService.clearFIRImpulseResponse()
                    }
                }
                Spacer()
                YTMPillButton(title: "Load IR File…", icon: "folder.badge.plus", isAccent: true, height: 28) {
                    chooseIRFile()
                }
            }
        }
        .padding(18)
        .frame(width: 500)
        .background(YTMTheme.canvas(colorScheme))
        .tint(YTMTheme.red)
    }

    private func chooseIRFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.wav, .aiff, .audio]
        panel.allowsMultipleSelection = false
        panel.prompt = "Load IR"
        panel.message = "Select a mono or stereo impulse response (.wav, .aif, .flac) for 64-bit FFT convolution."
        if panel.runModal() == .OK, let url = panel.url {
            dspService.loadFIRImpulseResponse(from: url)
        }
    }
}
