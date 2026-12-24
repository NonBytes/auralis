import SwiftUI

enum ABXTargetMode: String, CaseIterable, Identifiable {
    case peqOnOff = "PEQ ON vs OFF"
    case slotAB = "Slot A vs Slot B"
    case spatialOnOff = "Spatial ON vs OFF"

    var id: String { rawValue }
}

private enum ABXListeningChoice: String {
    case a = "A"
    case b = "B"
    case x = "X"
}

/// Audiophile Double-Blind ABX Test with exact one-tailed binomial p-value calculation.
struct ABXTestView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var peqStore: PEQStore
    @ObservedObject var settings: AppSettings
    let dspService: NativeAudioDSPService
    let onClose: () -> Void

    @State private var targetMode: ABXTargetMode = .peqOnOff
    @State private var totalTrials: Int = 10
    @State private var currentTrial: Int = 0
    @State private var correctCount: Int = 0
    @State private var hiddenXIsA: Bool = Bool.random()
    @State private var listening: ABXListeningChoice = .a
    @State private var isRunning: Bool = false
    @State private var isFinished: Bool = false
    @State private var lastTrialNote: String? = nil

    // Original user DSP state snapshot (always restored cleanly on finish/close)
    @State private var savedPEQEnabled: Bool = false
    @State private var savedSlot: PEQSlot = .a
    @State private var savedSpatialMode: SpatialAudioMode = .off

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header
            HStack {
                HStack(spacing: 8) {
                    ZStack {
                        Circle()
                            .fill(YTMTheme.red)
                            .frame(width: 28, height: 28)
                        Image(systemName: "ear.and.waveform")
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(.white)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Double-Blind ABX Test")
                            .font(.system(size: 14.5, weight: .bold))
                        Text("Prove statistically whether you can hear the difference")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                YTMPillIconButton(icon: "xmark", isDestructive: true, help: "Close & Restore") {
                    restoreOriginalStateIfNeeded()
                    onClose()
                }
            }

            if !isRunning && !isFinished {
                setupStage
            } else if isRunning {
                activeTrialStage
            } else {
                resultsStage
            }
        }
        .padding(18)
        .frame(width: 470)
        .background(YTMTheme.canvas(colorScheme))
        .tint(YTMTheme.red)
        .onDisappear {
            restoreOriginalStateIfNeeded()
        }
    }

    // MARK: - Setup

    private var setupStage: some View {
        VStack(alignment: .leading, spacing: 12) {
            YTMCard(padding: 12) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Comparison Target")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)

                    YTMSegmentedPill(
                        items: ABXTargetMode.allCases.map { YTMSegmentedItem(id: $0, label: $0.rawValue, icon: nil) },
                        selection: $targetMode,
                        height: 28
                    )

                    Text(targetSummary)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }

            YTMCard(padding: 12) {
                HStack {
                    Text("Number of Trials")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    YTMSegmentedPill(
                        items: [8, 10, 16].map { YTMSegmentedItem(id: $0, label: "\($0) Trials", icon: nil) },
                        selection: $totalTrials,
                        height: 26
                    )
                    .frame(width: 220)
                }
            }

            if targetMode != .spatialOnOff {
                YTMCard(padding: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Equal-Loudness Match")
                                .font(.system(size: 12, weight: .semibold))
                            Text(loudnessMatchSummary)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        YTMToggleChip(
                            title: settings.abEqualLoudnessMatch ? "Matched" : "Off",
                            icon: "equal.circle",
                            isOn: $settings.abEqualLoudnessMatch
                        )
                    }
                }
            }

            HStack {
                Text("Play a song first, then listen closely to A, B, and mystery X.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                YTMPillButton(title: "Start ABX Test", icon: "play.fill", isAccent: true, height: 30) {
                    startTest()
                }
            }
        }
    }

    // MARK: - Active Blind Trial

    private var activeTrialStage: some View {
        VStack(spacing: 14) {
            // Progress bar
            HStack {
                Text("TRIAL \(currentTrial + 1) OF \(totalTrials)")
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(YTMTheme.red)
                Spacer()
                Text(targetMode.rawValue)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.10))
                    Capsule()
                        .fill(YTMTheme.red)
                        .frame(width: geo.size.width * CGFloat(currentTrial) / CGFloat(max(1, totalTrials)))
                }
            }
            .frame(height: 5)

            // Listen buttons: A | B | X
            YTMCard(padding: 14) {
                VStack(spacing: 12) {
                    Text("Switch freely while listening:")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 10) {
                        abxListenButton(.a, title: "Listen A", subtitle: labelForA)
                        abxListenButton(.b, title: "Listen B", subtitle: labelForB)
                        abxListenButton(.x, title: "Listen X", subtitle: "Mystery")
                    }
                }
            }

            // Decision buttons
            HStack(spacing: 10) {
                Button {
                    submitGuess(guessedA: true)
                } label: {
                    Text("X is A")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 36)
                        .background(YTMTheme.red)
                        .clipShape(Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    submitGuess(guessedA: false)
                } label: {
                    Text("X is B")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 36)
                        .background(Color.primary.opacity(0.10))
                        .clipShape(Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }

            HStack {
                if let note = lastTrialNote {
                    Text(note)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Abort Test") {
                    restoreOriginalStateIfNeeded()
                    isRunning = false
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            }
        }
    }

    private func abxListenButton(_ choice: ABXListeningChoice, title: String, subtitle: String) -> some View {
        let isSel = listening == choice
        return Button {
            selectListening(choice)
        } label: {
            VStack(spacing: 3) {
                Text(title)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(isSel ? .white : .primary)
                Text(subtitle)
                    .font(.system(size: 9.5))
                    .foregroundStyle(isSel ? .white.opacity(0.82) : .secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            .background(isSel ? YTMTheme.red : Color.primary.opacity(0.07))
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Statistical Results

    private var resultsStage: some View {
        let pct = Double(correctCount) / Double(max(1, totalTrials)) * 100.0
        let pVal = Self.binomialPValue(hits: correctCount, trials: totalTrials)
        let significant = pVal < 0.05

        return VStack(spacing: 14) {
            YTMCard(padding: 16) {
                VStack(spacing: 10) {
                    Text("\(correctCount) / \(totalTrials)")
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .foregroundStyle(significant ? YTMTheme.green : YTMTheme.red)

                    Text(String(format: "%.0f%% Accuracy • p = %.4f", pct, pVal))
                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.primary)

                    Text(significant
                         ? "Statistically significant (p < 0.05)! Your ears reliably detected the difference."
                         : "Not statistically significant (p ≥ 0.05). The difference was close to random guessing.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
            }

            HStack {
                Spacer()
                YTMPillButton(title: "Run Again", icon: "arrow.counterclockwise") {
                    isFinished = false
                }
                YTMPillButton(title: "Done", icon: "checkmark", isAccent: true) {
                    onClose()
                }
            }
        }
    }

    // MARK: - Logic

    private var labelForA: String {
        switch targetMode {
        case .peqOnOff: return "PEQ ON"
        case .slotAB: return peqStore.slotAProfile.name
        case .spatialOnOff: return savedSpatialMode == .off ? "Spatial Cinema" : "Spatial \(savedSpatialMode.displayName)"
        }
    }

    private var labelForB: String {
        switch targetMode {
        case .peqOnOff: return "PEQ OFF"
        case .slotAB: return peqStore.slotBProfile.name
        case .spatialOnOff: return "Spatial OFF"
        }
    }

    private var targetSummary: String {
        switch targetMode {
        case .peqOnOff:
            return "A = \(peqStore.activeProfile.name) (ON)  vs  B = Bypass (OFF)"
        case .slotAB:
            return "A = \(peqStore.slotAProfile.name)  vs  B = \(peqStore.slotBProfile.name)"
        case .spatialOnOff:
            let sp = settings.spatialAudioMode == .off ? SpatialAudioMode.cinema : settings.spatialAudioMode
            return "A = Spatial \(sp.displayName)  vs  B = Spatial OFF"
        }
    }

    private var loudnessMatchSummary: String {
        let sr = dspService.liveSampleRate
        switch targetMode {
        case .peqOnOff:
            let eqLoud = peqStore.activeProfile.estimatedLoudnessDB(sampleRate: sr)
            let trim = min(max(-eqLoud, -12.0), 6.0)
            return String(format: "Auto-trims PEQ ON by %+.1f dB to prevent loudness bias", trim)
        case .slotAB:
            let aLoud = peqStore.slotAProfile.estimatedLoudnessDB(sampleRate: sr)
            let bLoud = peqStore.slotBProfile.estimatedLoudnessDB(sampleRate: sr)
            let diff = abs(aLoud - bLoud)
            let louder = aLoud > bLoud ? "Slot A" : "Slot B"
            return diff < 0.1
                ? "Slot A and Slot B are already within 0.1 dB"
                : String(format: "Auto-trims %@ by -%.1f dB to match perceived volume", louder, diff)
        case .spatialOnOff:
            return ""
        }
    }

    private func startTest() {
        savedPEQEnabled = peqStore.isEnabled
        savedSlot = peqStore.activeSlot
        savedSpatialMode = settings.spatialAudioMode

        currentTrial = 0
        correctCount = 0
        hiddenXIsA = Bool.random()
        lastTrialNote = nil
        isRunning = true
        isFinished = false
        selectListening(.a)
    }

    private func selectListening(_ choice: ABXListeningChoice) {
        listening = choice
        let useA: Bool
        switch choice {
        case .a: useA = true
        case .b: useA = false
        case .x: useA = hiddenXIsA
        }

        switch targetMode {
        case .peqOnOff:
            peqStore.isEnabled = useA
            if settings.abEqualLoudnessMatch && useA {
                let eqLoud = peqStore.activeProfile.estimatedLoudnessDB(sampleRate: dspService.liveSampleRate)
                dspService.abxLoudnessTrimOverrideDB = min(max(-eqLoud, -12.0), 6.0)
            } else {
                dspService.abxLoudnessTrimOverrideDB = 0.0
            }
        case .slotAB:
            peqStore.isEnabled = true
            peqStore.switchSlot(useA ? .a : .b)
            if settings.abEqualLoudnessMatch {
                dspService.abxLoudnessTrimOverrideDB = peqStore.loudnessMatchTrimDB(sampleRate: dspService.liveSampleRate)
            } else {
                dspService.abxLoudnessTrimOverrideDB = 0.0
            }
        case .spatialOnOff:
            dspService.abxLoudnessTrimOverrideDB = nil
            let activeSp = savedSpatialMode == .off ? SpatialAudioMode.cinema : savedSpatialMode
            settings.spatialAudioMode = useA ? activeSp : .off
        }
    }

    private func submitGuess(guessedA: Bool) {
        if guessedA == hiddenXIsA {
            correctCount += 1
        }
        currentTrial += 1
        lastTrialNote = "Recorded trial \(currentTrial) (blind — results revealed at end)"

        if currentTrial >= totalTrials {
            restoreOriginalStateIfNeeded()
            isRunning = false
            isFinished = true
        } else {
            hiddenXIsA = Bool.random()
            selectListening(.x)
        }
    }

    private func restoreOriginalStateIfNeeded() {
        guard isRunning else { return }
        dspService.abxLoudnessTrimOverrideDB = nil
        peqStore.isEnabled = savedPEQEnabled
        peqStore.switchSlot(savedSlot)
        settings.spatialAudioMode = savedSpatialMode
        isRunning = false
    }

    /// Exact one-tailed binomial probability P(K >= hits | n, p = 0.5).
    private static func binomialPValue(hits: Int, trials: Int) -> Double {
        guard trials > 0 else { return 1.0 }
        let clampedHits = max(0, min(hits, trials))
        let denom = pow(2.0, Double(trials))
        var sum = 0.0
        for k in clampedHits...trials {
            sum += binomialCoeff(trials, k)
        }
        return min(1.0, sum / denom)
    }

    private static func binomialCoeff(_ n: Int, _ k: Int) -> Double {
        if k < 0 || k > n { return 0 }
        let r = min(k, n - k)
        if r == 0 { return 1 }
        var result = 1.0
        for i in 1...r {
            result = result * Double(n - r + i) / Double(i)
        }
        return result
    }
}
