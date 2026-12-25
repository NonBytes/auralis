import SwiftUI

/// Friendly, zero-jargon 10-Band Graphic Equalizer + 1-Click Presets view backed by the exact same
/// 64-bit CoreAudio DSP kernel and `PEQStore` profile used by Pro PEQ Studio.
struct SimpleEQView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var peqStore: PEQStore
    @ObservedObject var settings: AppSettings
    @ObservedObject var dspService: NativeAudioDSPService
    let onFlashStatus: (String) -> Void
    let onSwitchToPro: () -> Void

    private var isDark: Bool { colorScheme == .dark }
    private var cardBackground: Color { YTMTheme.card(colorScheme) }
    private var cardBorder: Color { YTMTheme.cardBorder(colorScheme) }

    private var isGraphicActive: Bool { peqStore.activeProfile.isSimple10BandGraphic }
    private var currentGains: [Double] {
        if isGraphicActive {
            return peqStore.activeProfile.bands.map(\.gain)
        }
        // Sample the active Pro curve at the 10 ISO center frequencies for visual readout
        let items = peqStore.activeProfile.precomputedEnabledBands(sampleRate: dspService.liveSampleRate)
        guard !items.isEmpty else { return Array(repeating: 0.0, count: 10) }
        let sr = max(dspService.liveSampleRate, 8_000)
        return PEQProfile.simpleEQFrequencies.map { freq in
            let w0 = 2.0 * Double.pi * min(freq, sr * 0.49) / sr
            let sample = LogFrequencySample(
                t: 0,
                freq: freq,
                cos1: cos(w0),
                sin1: sin(w0),
                cos2: cos(2.0 * w0),
                sin2: sin(2.0 * w0)
            )
            var db = 0.0
            for (band, c) in items where band.channel != .side {
                db += band.magnitudeDB(coeffs: c, sample: sample)
            }
            return min(max(db, -12.0), 12.0)
        }
    }

    private var presetColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 8), count: 6)
    }

    var body: some View {
        VStack(spacing: 12) {
            presetsCard
            graphicEQCard
            quickToneAndSpaceRow
        }
    }

    // MARK: - 1-Click Presets Card

    private var presetsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(YTMTheme.red)
                Text("Sound Presets")
                    .font(.system(size: 12.5, weight: .bold))
                Text("Click any preset to apply instantly")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                if !isGraphicActive {
                    Button {
                        onSwitchToPro()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "slider.horizontal.3")
                                .font(.system(size: 10, weight: .semibold))
                            Text("Pro: \(peqStore.activeProfile.name)")
                                .font(.system(size: 10.5, weight: .medium))
                                .lineLimit(1)
                        }
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(Color.orange.opacity(0.12))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Currently using a Pro PEQ profile — click to view it in Pro mode")
                }
            }

            LazyVGrid(columns: presetColumns, spacing: 8) {
                ForEach(SimpleEQPreset.all) { preset in
                    let isSelected = preset.matches(peqStore.activeProfile) && peqStore.isEnabled
                    Button {
                        applyPreset(preset)
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: preset.icon)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(isSelected ? .white : YTMTheme.red)
                                .frame(width: 22, height: 22)
                                .background(
                                    Circle().fill(isSelected ? Color.white.opacity(0.20) : YTMTheme.red.opacity(0.10))
                                )

                            VStack(alignment: .leading, spacing: 0.5) {
                                Text(preset.name)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(isSelected ? .white : .primary)
                                    .lineLimit(1)
                                Text(preset.subtitle)
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(isSelected ? .white.opacity(0.82) : .secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(isSelected ? YTMTheme.red : Color.primary.opacity(isDark ? 0.06 : 0.04))
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .stroke(isSelected ? YTMTheme.red : cardBorder, lineWidth: 1)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(preset.name) EQ preset, \(preset.subtitle)")
                }
            }
        }
        .padding(14)
        .background(cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(cardBorder, lineWidth: 1))
    }

    // MARK: - 10-Band Classic Graphic EQ Card

    private var graphicEQCard: some View {
        let gains = currentGains
        let preamp = peqStore.activeProfile.preamp
        let isFlat = gains.allSatisfy { abs($0) < 0.05 }

        return VStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "slider.vertical.3")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(YTMTheme.red)
                Text("10-Band Equalizer")
                    .font(.system(size: 12.5, weight: .bold))
                Text(isGraphicActive ? "Drag up to boost, down to cut • double-click to reset band" : "Showing curve preview — drag any slider to customize in 10-band mode")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Spacer()

                // Auto-headroom badge reassuring normal users their audio won't distort
                HStack(spacing: 4) {
                    Image(systemName: preamp < -0.05 ? "shield.checkered" : "checkmark.shield.fill")
                        .font(.system(size: 10, weight: .semibold))
                    Text(preamp < -0.05 ? String(format: "Anti-clip %.1f dB", preamp) : "Safe 0.0 dB")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                }
                .foregroundStyle(preamp < -0.05 ? Color.orange : YTMTheme.green)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background((preamp < -0.05 ? Color.orange : YTMTheme.green).opacity(0.12))
                .clipShape(Capsule())
                .help("Auralis automatically adjusts preamp headroom to prevent distortion when boosting bands")

                YTMPillButton(title: "Reset", icon: "arrow.counterclockwise", height: 24) {
                    resetToFlat()
                }
                .disabled(isFlat && isGraphicActive)
                .opacity(isFlat && isGraphicActive ? 0.45 : 1.0)
            }

            // Sliders + subtle live spectrum & smooth curve backdrop
            ZStack {
                SimpleEQSpectrumBackdrop(meter: dspService.meter, isDark: isDark)
                    .padding(.top, 30)
                    .padding(.bottom, 44)
                    .padding(.horizontal, 12)
                    .allowsHitTesting(false)

                SimpleEQCurveBackdrop(
                    gains: gains,
                    isEnabled: peqStore.isEnabled,
                    isDark: isDark
                )
                .padding(.top, 30)
                .padding(.bottom, 44)
                .padding(.horizontal, 12)
                .allowsHitTesting(false)

                HStack(spacing: 6) {
                    // dB scale column aligned exactly to slider thumb travel (top: 21+9, bottom: 35+9)
                    VStack {
                        Text("+12")
                        Spacer()
                        Text("+6")
                        Spacer()
                        Text("0")
                            .fontWeight(.bold)
                            .foregroundStyle(.primary.opacity(0.55))
                        Spacer()
                        Text("-6")
                        Spacer()
                        Text("-12")
                    }
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary.opacity(0.7))
                    .frame(width: 24)
                    .padding(.top, 26)
                    .padding(.bottom, 40)

                    ForEach(0..<10, id: \.self) { index in
                        SimpleEQBandSlider(
                            label: PEQProfile.simpleEQLabels[index],
                            role: PEQProfile.simpleEQRoles[index],
                            gain: gains[index],
                            isEnabled: peqStore.isEnabled,
                            isDark: isDark,
                            onBeginEdit: {
                                peqStore.recordUndoCheckpoint(force: true)
                            },
                            onChange: { newGain in
                                updateBand(index: index, gain: newGain)
                            },
                            onReset: {
                                peqStore.recordUndoCheckpoint(force: true)
                                updateBand(index: index, gain: 0.0)
                                onFlashStatus("\(PEQProfile.simpleEQLabels[index]) Hz → 0 dB")
                            }
                        )
                    }
                }
                .padding(.horizontal, 6)
            }
            .frame(maxHeight: .infinity)
            .background(Color.primary.opacity(isDark ? 0.035 : 0.025))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(cardBorder.opacity(0.7), lineWidth: 1)
            )
        }
        .padding(14)
        .frame(maxHeight: .infinity)
        .background(cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(cardBorder, lineWidth: 1))
    }

    // MARK: - Bottom Quick Tone & Spatial Audio Row

    private var quickToneAndSpaceRow: some View {
        HStack(spacing: 12) {
            // Quick Bass / Treble Tone Card (reuses AppSettings.toneBassDB & toneTrebleDB directly)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "dial.low.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(YTMTheme.red)
                    Text("Quick Tone")
                        .font(.system(size: 12.5, weight: .bold))
                    Spacer()
                    if abs(settings.toneBassDB) > 0.05 || abs(settings.toneTrebleDB) > 0.05 {
                        Button("Reset") {
                            settings.toneBassDB = 0
                            settings.toneTrebleDB = 0
                        }
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(YTMTheme.red)
                        .buttonStyle(.plain)
                    }
                }

                quickToneSlider(
                    title: "Bass",
                    value: Binding(
                        get: { settings.toneBassDB },
                        set: { settings.toneBassDB = abs($0) < 0.2 ? 0.0 : round($0 * 2) / 2 }
                    ),
                    onReset: { settings.toneBassDB = 0 }
                )

                quickToneSlider(
                    title: "Treble",
                    value: Binding(
                        get: { settings.toneTrebleDB },
                        set: { settings.toneTrebleDB = abs($0) < 0.2 ? 0.0 : round($0 * 2) / 2 }
                    ),
                    onReset: { settings.toneTrebleDB = 0 }
                )
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(cardBorder, lineWidth: 1))

            // Friendly Spatial Sound Card
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(YTMTheme.red)
                    Text("Spatial Sound")
                        .font(.system(size: 12.5, weight: .bold))
                    Spacer()
                    Text(settings.spatialAudioMode.subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                HStack(spacing: 6) {
                    ForEach(SpatialAudioMode.allCases) { mode in
                        let isSel = settings.spatialAudioMode == mode
                        Button {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                settings.spatialAudioMode = mode
                            }
                        } label: {
                            Text(mode.displayName)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(isSel ? .white : .primary.opacity(0.82))
                                .frame(maxWidth: .infinity)
                                .frame(height: 28)
                                .background(isSel ? YTMTheme.red : Color.primary.opacity(isDark ? 0.07 : 0.05))
                                .clipShape(Capsule())
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Spatial Audio \(mode.displayName)")
                    }
                }

                HStack(spacing: 8) {
                    Text("Depth")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .leading)
                    Slider(value: $settings.spatialAudioDepth, in: 0.0...1.0)
                        .disabled(settings.spatialAudioMode == .off)
                        .opacity(settings.spatialAudioMode == .off ? 0.45 : 1.0)
                    Text("\(Int(round(settings.spatialAudioDepth * 100)))%")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(settings.spatialAudioMode == .off ? .secondary : .primary)
                        .frame(width: 36, alignment: .trailing)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(cardBorder, lineWidth: 1))
        }
    }

    private func quickToneSlider(title: String, value: Binding<Double>, onReset: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.primary.opacity(0.85))
                .frame(width: 46, alignment: .leading)
            Slider(value: value, in: -6.0...6.0)
                .accessibilityLabel("Quick \(title) tone control")
            Button(action: onReset) {
                Text(String(format: "%+.1f", value.wrappedValue))
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(abs(value.wrappedValue) > 0.05 ? YTMTheme.red : .secondary)
                    .frame(width: 42, alignment: .trailing)
            }
            .buttonStyle(.plain)
            .help("Click to reset \(title) to 0.0 dB")
        }
    }

    // MARK: - Actions

    private func applyPreset(_ preset: SimpleEQPreset) {
        peqStore.recordUndoCheckpoint(force: true)
        let profile = preset.makeProfile(sampleRate: dspService.liveSampleRate)
        peqStore.activeProfile = profile
        peqStore.isEnabled = true
        onFlashStatus("Preset: \(preset.name)")
    }

    private func resetToFlat() {
        peqStore.recordUndoCheckpoint(force: true)
        let flat = SimpleEQPreset.all[0].makeProfile(sampleRate: dspService.liveSampleRate)
        peqStore.activeProfile = flat
        onFlashStatus("Reset to Flat (0 dB)")
    }

    private func updateBand(index: Int, gain: Double) {
        let clamped = min(max(gain, -12.0), 12.0)
        var updated: PEQProfile
        if peqStore.activeProfile.isSimple10BandGraphic {
            updated = peqStore.activeProfile
        } else {
            // Convert seamlessly from any Pro curve onto a fresh editable 10-band graphic EQ
            updated = PEQProfile.makeSimpleGraphic(
                name: "Custom Simple EQ",
                gains: currentGains,
                isBuiltIn: false,
                sampleRate: dspService.liveSampleRate
            )
        }
        updated.bands[index].gain = clamped
        updated.preamp = updated.recommendedPreamp(sampleRate: dspService.liveSampleRate)
        peqStore.activeProfile = updated
        if !peqStore.isEnabled {
            peqStore.isEnabled = true
        }
    }
}

// MARK: - Individual Vertical Band Slider

private struct SimpleEQBandSlider: View {
    let label: String
    let role: String
    let gain: Double
    let isEnabled: Bool
    let isDark: Bool
    let onBeginEdit: () -> Void
    let onChange: (Double) -> Void
    let onReset: () -> Void

    @State private var isDragging = false

    var body: some View {
        VStack(spacing: 5) {
            Button(action: onReset) {
                Text(gainText)
                    .font(.system(size: 10, weight: abs(gain) > 0.05 ? .bold : .medium, design: .monospaced))
                    .foregroundStyle(abs(gain) > 0.05 && isEnabled ? YTMTheme.red : .secondary)
                    .frame(height: 16)
            }
            .buttonStyle(.plain)
            .help("Click to reset \(label) Hz to 0 dB")

            GeometryReader { geo in
                let h = max(geo.size.height, 40)
                let thumbSize: CGFloat = 18
                let usableH = max(h - thumbSize, 1)
                let norm = CGFloat((12.0 - gain) / 24.0) // 0 = +12 dB (top), 1 = -12 dB (bottom)
                let thumbY = norm * usableH
                let centerY = h * 0.5
                let fillTop = min(centerY, thumbY + thumbSize * 0.5)
                let fillHeight = abs(centerY - (thumbY + thumbSize * 0.5))

                ZStack(alignment: .top) {
                    // Track rail
                    Capsule()
                        .fill(Color.primary.opacity(isDark ? 0.12 : 0.09))
                        .frame(width: 5, height: h)

                    // Active boost/cut fill from 0 dB center
                    Capsule()
                        .fill(isEnabled ? YTMTheme.red.opacity(0.85) : Color.secondary.opacity(0.45))
                        .frame(width: 5, height: max(0, fillHeight))
                        .offset(y: fillTop)

                    // 0 dB notch tick
                    Capsule()
                        .fill(Color.primary.opacity(0.28))
                        .frame(width: 14, height: 1.5)
                        .offset(y: centerY - 0.75)

                    // Tactile circular thumb
                    Circle()
                        .fill(isDark ? Color(white: 0.96) : Color.white)
                        .frame(width: thumbSize, height: thumbSize)
                        .overlay(
                            Circle()
                                .stroke(isEnabled && (abs(gain) > 0.05 || isDragging) ? YTMTheme.red : Color.primary.opacity(0.25), lineWidth: isDragging ? 2.5 : 1.75)
                        )
                        .shadow(color: .black.opacity(isDark ? 0.40 : 0.16), radius: isDragging ? 5 : 2.5, x: 0, y: 1.5)
                        .offset(y: thumbY)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture(count: 2, perform: onReset)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if !isDragging {
                                isDragging = true
                                onBeginEdit()
                            }
                            let clampedY = min(max(value.location.y - thumbSize * 0.5, 0), usableH)
                            let rawGain = 12.0 - Double(clampedY / usableH) * 24.0
                            let snapped = abs(rawGain) < 0.35 ? 0.0 : (round(rawGain * 2.0) / 2.0)
                            onChange(snapped)
                        }
                        .onEnded { _ in
                            isDragging = false
                        }
                )
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(label) Hz \(role) band")
            .accessibilityValue(gainText)

            VStack(spacing: 1) {
                Text(label)
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary.opacity(0.88))
                Text(role)
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
            }
            .frame(height: 30)
        }
        .frame(maxWidth: .infinity)
    }

    private var gainText: String {
        if abs(gain) < 0.05 { return "0.0" }
        return String(format: "%+.1f", gain)
    }
}

// MARK: - Subtle Live Spectrum & Curve Backdrops (Single-Path, Zero Per-Frame Allocations)

private struct SimpleEQSpectrumBackdrop: View {
    @ObservedObject var meter: DSPMeterState
    let isDark: Bool

    var body: some View {
        Canvas { context, size in
            let bins = meter.spectrumBins
            let count = bins.count
            guard count >= 2, size.width > 0, size.height > 0 else { return }

            let spacing: CGFloat = 3
            let barW = max(1.5, (size.width - spacing * CGFloat(count - 1)) / CGFloat(count))
            let color = YTMTheme.red.opacity(isDark ? 0.13 : 0.08)

            var path = Path()
            for i in 0..<count {
                let lvl = CGFloat(min(max(bins[i], 0), 1))
                let h = max(1, lvl * size.height * 0.85)
                let rect = CGRect(x: CGFloat(i) * (barW + spacing), y: size.height - h, width: barW, height: h)
                path.addRoundedRect(in: rect, cornerSize: CGSize(width: 1.5, height: 1.5))
            }
            context.fill(path, with: .color(color))
        }
    }
}

private struct SimpleEQCurveBackdrop: View {
    let gains: [Double]
    let isEnabled: Bool
    let isDark: Bool

    var body: some View {
        Canvas { context, size in
            guard size.width > 0, size.height > 0 else { return }

            // Subtle horizontal grid lines at +6, 0, -6 dB
            let guideColor = Color.primary.opacity(isDark ? 0.09 : 0.07)
            var guides = Path()
            for frac in [0.25, 0.5, 0.75] {
                let y = size.height * frac
                guides.move(to: CGPoint(x: 0, y: y))
                guides.addLine(to: CGPoint(x: size.width, y: y))
            }
            context.stroke(guides, with: .color(guideColor), lineWidth: 1)

            // Smooth Catmull-Rom-like quadratic curve through the 10 slider points
            guard gains.count == 10 else { return }
            let leadInset: CGFloat = 34 // leave room for dB labels column
            let usableW = max(size.width - leadInset, 1)
            let step = usableW / CGFloat(gains.count)

            let points: [CGPoint] = gains.enumerated().map { idx, db in
                let x = leadInset + step * (CGFloat(idx) + 0.5)
                let y = CGFloat((12.0 - db) / 24.0) * size.height
                return CGPoint(x: x, y: y)
            }

            var curve = Path()
            curve.move(to: CGPoint(x: leadInset, y: points[0].y))
            curve.addLine(to: points[0])
            for i in 1..<points.count {
                let prev = points[i - 1]
                let curr = points[i]
                let midX = (prev.x + curr.x) * 0.5
                curve.addCurve(
                    to: curr,
                    control1: CGPoint(x: midX, y: prev.y),
                    control2: CGPoint(x: midX, y: curr.y)
                )
            }
            curve.addLine(to: CGPoint(x: size.width, y: points[points.count - 1].y))

            let strokeColor = isEnabled ? YTMTheme.red.opacity(0.45) : Color.secondary.opacity(0.28)
            context.stroke(curve, with: .color(strokeColor), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))

            // Fill softly toward 0 dB center line
            var fillPath = curve
            let zeroY = size.height * 0.5
            fillPath.addLine(to: CGPoint(x: size.width, y: zeroY))
            fillPath.addLine(to: CGPoint(x: leadInset, y: zeroY))
            fillPath.closeSubpath()
            context.fill(fillPath, with: .color(strokeColor.opacity(0.18)))
        }
    }
}
