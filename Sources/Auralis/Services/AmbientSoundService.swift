import Foundation
import AVFoundation
import Combine

enum AmbientChannel: String, CaseIterable, Identifiable, Codable {
    case rain = "rain"
    case brownNoise = "brownNoise"
    case pinkNoise = "pinkNoise"
    case wind = "wind"
    case ocean = "ocean"
    case fireplace = "fireplace"

    var id: String { rawValue }

    var index: Int {
        switch self {
        case .rain: return 0
        case .brownNoise: return 1
        case .pinkNoise: return 2
        case .wind: return 3
        case .ocean: return 4
        case .fireplace: return 5
        }
    }

    var displayName: String {
        switch self {
        case .rain: return "Rain"
        case .brownNoise: return "Brown Noise"
        case .pinkNoise: return "Pink Noise"
        case .wind: return "Wind"
        case .ocean: return "Ocean"
        case .fireplace: return "Fireplace"
        }
    }

    var icon: String {
        switch self {
        case .rain: return "cloud.rain.fill"
        case .brownNoise: return "waveform.low"
        case .pinkNoise: return "waveform"
        case .wind: return "wind"
        case .ocean: return "water.waves"
        case .fireplace: return "flame.fill"
        }
    }
}

struct AmbientScene: Identifiable {
    let id: String
    let name: String
    let icon: String
    let levels: [AmbientChannel: Double]

    static let presets: [AmbientScene] = [
        AmbientScene(
            id: "focus-rain",
            name: "Focus Rain",
            icon: "cloud.rain.fill",
            levels: [.rain: 0.55, .brownNoise: 0.25]
        ),
        AmbientScene(
            id: "deep-study",
            name: "Deep Study",
            icon: "brain.head.profile",
            levels: [.brownNoise: 0.50, .pinkNoise: 0.22]
        ),
        AmbientScene(
            id: "cozy-night",
            name: "Cozy Night",
            icon: "flame.fill",
            levels: [.fireplace: 0.55, .rain: 0.30]
        ),
        AmbientScene(
            id: "ocean-breeze",
            name: "Ocean Breeze",
            icon: "water.waves",
            levels: [.ocean: 0.60, .wind: 0.25]
        )
    ]
}

struct CustomAmbientPreset: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var name: String
    var levels: [String: Double]
}

/// Lock-free, zero-allocation procedural stereo DSP engine with resonant filters, pitched droplets,
/// asymmetric surf/foam envelopes, flickering hearth, and short stereo early reflections for real depth.
final class AmbientDSPState: @unchecked Sendable {
    var masterGain: Float = 0.65
    var gRain: Float = 0
    var gBrown: Float = 0
    var gPink: Float = 0
    var gWind: Float = 0
    var gOcean: Float = 0
    var gFire: Float = 0

    // Deterministic fast xorshift64 PRNG (zero locks, zero heap allocations)
    private var rngState: UInt64 = 0x9E37_79B9_7F4A_7C15

    // Paul Kellet pink noise states (stereo decorrelated)
    private var pk0L: Float = 0, pk1L: Float = 0, pk2L: Float = 0, pk3L: Float = 0
    private var pk0R: Float = 0, pk1R: Float = 0, pk2R: Float = 0, pk3R: Float = 0

    // Velvet Brown noise 2-pole states
    private var br1L: Float = 0, br2L: Float = 0
    private var br1R: Float = 0, br2R: Float = 0

    // Pink soft low-pass smoothing
    private var pSmoothL: Float = 0, pSmoothR: Float = 0

    // Rain dual-band + 4 pitched resonant water droplets
    private var rainLowL: Float = 0, rainLowR: Float = 0
    private var rainAirL: Float = 0, rainAirR: Float = 0
    private var dropPhase: (Float, Float, Float, Float) = (0, 0, 0, 0)
    private var dropInc: (Float, Float, Float, Float) = (0, 0, 0, 0)
    private var dropAmp: (Float, Float, Float, Float) = (0, 0, 0, 0)
    private var dropPanL: (Float, Float, Float, Float) = (0.5, 0.5, 0.5, 0.5)
    private var dropPanR: (Float, Float, Float, Float) = (0.5, 0.5, 0.5, 0.5)

    // Wind dual resonant state-variable bandpass filters (stereo moving gusts)
    private var windLpL: Float = 0, windBpL: Float = 0
    private var windLpR: Float = 0, windBpR: Float = 0

    // Ocean deep surf swell + receding foam layer
    private var oceanSubL: Float = 0, oceanSubR: Float = 0
    private var oceanFoamL: Float = 0, oceanFoamR: Float = 0
    private var oceanFoamHpL: Float = 0, oceanFoamHpR: Float = 0

    // Fireplace warm flame roar + pitched wood snaps
    private var fireRoarL: Float = 0, fireRoarR: Float = 0
    private var fireFlicker: Float = 0.7
    private var fireFlickerTarget: Float = 0.8
    private var fireCrackPhase: Float = 0
    private var fireCrackInc: Float = 0
    private var fireCrackAmp: Float = 0
    private var fireCrackPanL: Float = 0.5
    private var fireCrackPanR: Float = 0.5
    private var fireSnapL: Float = 0, fireSnapR: Float = 0

    // Control-rate LFOs (updated every 32 samples for low CPU)
    private var phaseRainL: Float = 0, phaseRainR: Float = 0.35
    private var phaseWindL: Float = 0, phaseWindR: Float = 0.28
    private var phaseOcean: Float = 0
    private var phaseBrown: Float = 0
    private var lfoCountdown: Int = 0
    private var rainGustL: Float = 0.85, rainGustR: Float = 0.85
    private var windCutL: Float = 0.06, windCutR: Float = 0.08
    private var windGainL: Float = 0.6, windGainR: Float = 0.6
    private var oceanSwell: Float = 0.3, oceanFoam: Float = 0.15, oceanPan: Float = 0.5
    private var brownBreath: Float = 0.9

    // Compact pre-allocated stereo cross-reflection diffuser (~33ms L, ~49ms R at 48kHz)
    private static let revSizeL = 1607
    private static let revSizeR = 2371
    private var revBufL = [Float](repeating: 0, count: 1607)
    private var revBufR = [Float](repeating: 0, count: 2371)
    private var revIdxL: Int = 0
    private var revIdxR: Int = 0
    private var revLpL: Float = 0
    private var revLpR: Float = 0

    @inline(__always)
    private func nextUnit() -> Float {
        var x = rngState
        x ^= x << 13
        x ^= x >> 7
        x ^= x << 17
        rngState = x
        return Float(x >> 40) * (1.0 / 16_777_216.0) // [0, 1)
    }

    @inline(__always)
    private func nextWhite() -> Float {
        nextUnit() * 2.0 - 1.0
    }

    @inline(__always)
    private func updateLFOs(sampleRate sr: Float) {
        let step = 32.0 / max(sr, 8_000)

        phaseRainL += 0.11 * step
        if phaseRainL >= 1.0 { phaseRainL -= 1.0 }
        phaseRainR += 0.14 * step
        if phaseRainR >= 1.0 { phaseRainR -= 1.0 }
        rainGustL = 0.78 + 0.22 * sinf(phaseRainL * 2.0 * .pi)
        rainGustR = 0.78 + 0.22 * sinf(phaseRainR * 2.0 * .pi)

        phaseWindL += 0.065 * step
        if phaseWindL >= 1.0 { phaseWindL -= 1.0 }
        phaseWindR += 0.095 * step
        if phaseWindR >= 1.0 { phaseWindR -= 1.0 }
        let wl = 0.5 + 0.5 * sinf(phaseWindL * 2.0 * .pi)
        let wr = 0.5 + 0.5 * sinf(phaseWindR * 2.0 * .pi)
        let freqL: Float = 210.0 + 540.0 * (wl * wl)
        let freqR: Float = 260.0 + 620.0 * (wr * wr)
        windCutL = min(0.65, 2.0 * sinf(.pi * freqL / max(sr, 8_000)))
        windCutR = min(0.65, 2.0 * sinf(.pi * freqR / max(sr, 8_000)))
        windGainL = 0.40 + 0.60 * wl
        windGainR = 0.40 + 0.60 * wr

        // Asymmetric ocean wave: slow gentle build, rolling crest, lingering foamy recession
        phaseOcean += 0.085 * step
        if phaseOcean >= 1.0 { phaseOcean -= 1.0 }
        let o = phaseOcean
        let swellEnv: Float
        if o < 0.45 {
            let t = o / 0.45
            swellEnv = t * t * (3.0 - 2.0 * t)
        } else {
            let t = (o - 0.45) / 0.55
            swellEnv = (1.0 - t) * (1.0 - t)
        }
        oceanSwell = 0.18 + 0.82 * swellEnv
        // Foam peaks slightly after the wave breaks (~0.52)
        let foamDist = (o - 0.54)
        let foamEnv = expf(-(foamDist * foamDist) / 0.032)
        oceanFoam = 0.08 + 0.92 * foamEnv
        oceanPan = 0.5 + 0.30 * sinf(o * 2.0 * .pi)

        phaseBrown += 0.05 * step
        if phaseBrown >= 1.0 { phaseBrown -= 1.0 }
        brownBreath = 0.88 + 0.12 * sinf(phaseBrown * 2.0 * .pi)

        // Hearth flame flicker drift
        if nextUnit() < 0.08 {
            fireFlickerTarget = 0.52 + 0.48 * nextUnit()
        }
        fireFlicker += 0.09 * (fireFlickerTarget - fireFlicker)
    }

    @inline(__always)
    func renderSample(sampleRate: Float) -> (Float, Float) {
        let m = masterGain
        let totalGain = gRain + gBrown + gPink + gWind + gOcean + gFire
        if m <= 0.001 || totalGain <= 0.001 {
            return (0, 0)
        }

        if lfoCountdown <= 0 {
            lfoCountdown = 32
            updateLFOs(sampleRate: sampleRate)
        }
        lfoCountdown -= 1

        let wL = nextWhite()
        let wR = nextWhite()
        var outL: Float = 0
        var outR: Float = 0
        var wetSendL: Float = 0
        var wetSendR: Float = 0

        // Shared Paul Kellet 4-pole pink noise when rain / pink / ocean foam needs silky spectrum
        var pL: Float = 0
        var pR: Float = 0
        if gPink > 0.001 || gRain > 0.001 || gOcean > 0.001 {
            pk0L = 0.99886 * pk0L + wL * 0.0555179
            pk1L = 0.99332 * pk1L + wL * 0.0750759
            pk2L = 0.96900 * pk2L + wL * 0.1538520
            pk3L = 0.86650 * pk3L + wL * 0.3104856
            pL = (pk0L + pk1L + pk2L + pk3L + wL * 0.5362) * 0.085

            pk0R = 0.99886 * pk0R + wR * 0.0555179
            pk1R = 0.99332 * pk1R + wR * 0.0750759
            pk2R = 0.96900 * pk2R + wR * 0.1538520
            pk3R = 0.86650 * pk3R + wR * 0.3104856
            pR = (pk0R + pk1R + pk2R + pk3R + wR * 0.5362) * 0.085
        }

        // 1. Rain: soft low body + airy mist + stereo pitched resonant droplets
        if gRain > 0.001 {
            rainLowL += 0.045 * (pL - rainLowL)
            rainLowR += 0.045 * (pR - rainLowR)
            rainAirL += 0.28 * (pL - rainAirL)
            rainAirR += 0.28 * (pR - rainAirR)
            let bedL = (rainLowL * 0.95 + (rainAirL - rainLowL) * 0.42) * rainGustL
            let bedR = (rainLowR * 0.95 + (rainAirR - rainLowR) * 0.42) * rainGustR

            // Trigger sparse pitched water droplets on 4 independent voices
            let triggerProb: Float = 0.00055
            if dropAmp.0 <= 0.002 && nextUnit() < triggerProb {
                let hz = 950.0 + 2100.0 * nextUnit()
                dropInc.0 = hz / max(sampleRate, 8_000)
                dropPhase.0 = 0
                dropAmp.0 = 0.06 + 0.11 * nextUnit()
                let pan = 0.15 + 0.7 * nextUnit()
                dropPanL.0 = 1.0 - pan
                dropPanR.0 = pan
            }
            if dropAmp.1 <= 0.002 && nextUnit() < triggerProb {
                let hz = 1200.0 + 2400.0 * nextUnit()
                dropInc.1 = hz / max(sampleRate, 8_000)
                dropPhase.1 = 0
                dropAmp.1 = 0.05 + 0.10 * nextUnit()
                let pan = 0.1 + 0.8 * nextUnit()
                dropPanL.1 = 1.0 - pan
                dropPanR.1 = pan
            }
            if dropAmp.2 <= 0.002 && nextUnit() < triggerProb * 0.7 {
                let hz = 700.0 + 1100.0 * nextUnit()
                dropInc.2 = hz / max(sampleRate, 8_000)
                dropPhase.2 = 0
                dropAmp.2 = 0.07 + 0.10 * nextUnit()
                let pan = 0.2 + 0.6 * nextUnit()
                dropPanL.2 = 1.0 - pan
                dropPanR.2 = pan
            }
            if dropAmp.3 <= 0.002 && nextUnit() < triggerProb * 0.6 {
                let hz = 1800.0 + 2200.0 * nextUnit()
                dropInc.3 = hz / max(sampleRate, 8_000)
                dropPhase.3 = 0
                dropAmp.3 = 0.04 + 0.08 * nextUnit()
                let pan = 0.05 + 0.9 * nextUnit()
                dropPanL.3 = 1.0 - pan
                dropPanR.3 = pan
            }

            var dropsL: Float = 0
            var dropsR: Float = 0
            if dropAmp.0 > 0.002 {
                let s = sinf(dropPhase.0 * 2.0 * .pi) * dropAmp.0
                dropPhase.0 += dropInc.0; dropAmp.0 *= 0.9965
                dropsL += s * dropPanL.0; dropsR += s * dropPanR.0
            }
            if dropAmp.1 > 0.002 {
                let s = sinf(dropPhase.1 * 2.0 * .pi) * dropAmp.1
                dropPhase.1 += dropInc.1; dropAmp.1 *= 0.9960
                dropsL += s * dropPanL.1; dropsR += s * dropPanR.1
            }
            if dropAmp.2 > 0.002 {
                let s = sinf(dropPhase.2 * 2.0 * .pi) * dropAmp.2
                dropPhase.2 += dropInc.2; dropAmp.2 *= 0.9970
                dropsL += s * dropPanL.2; dropsR += s * dropPanR.2
            }
            if dropAmp.3 > 0.002 {
                let s = sinf(dropPhase.3 * 2.0 * .pi) * dropAmp.3
                dropPhase.3 += dropInc.3; dropAmp.3 *= 0.9958
                dropsL += s * dropPanL.3; dropsR += s * dropPanR.3
            }

            let rL = (bedL + dropsL) * gRain * 1.15
            let rR = (bedR + dropsR) * gRain * 1.15
            outL += rL; outR += rR
            wetSendL += (dropsL * 0.8 + bedL * 0.25) * gRain
            wetSendR += (dropsR * 0.8 + bedR * 0.25) * gRain
        }

        // 2. Velvet Brown Noise: warm deep 2-pole sub blanket with gentle breath
        if gBrown > 0.001 {
            br1L += 0.025 * (wL - br1L)
            br2L += 0.032 * (br1L - br2L)
            br1R += 0.025 * (wR - br1R)
            br2R += 0.032 * (br1R - br2R)
            let bL = br2L * 3.1 * brownBreath * gBrown
            let bR = br2R * 3.1 * brownBreath * gBrown
            outL += bL; outR += bR
        }

        // 3. Silky Pink Noise: softened high shelf + gentle spaciousness
        if gPink > 0.001 {
            pSmoothL += 0.30 * (pL - pSmoothL)
            pSmoothR += 0.30 * (pR - pSmoothR)
            outL += pSmoothL * gPink * 0.9
            outR += pSmoothR * gPink * 0.9
            wetSendL += pSmoothL * gPink * 0.2
            wetSendR += pSmoothR * gPink * 0.2
        }

        // 4. Wind: stereo resonant state-variable bandpass filters sweeping independently L/R
        if gWind > 0.001 {
            let damp: Float = 0.22 // resonant airy whistle without harsh ringing
            let hpL = wL - windLpL - damp * windBpL
            windBpL = min(max(windBpL + windCutL * hpL, -2.5), 2.5)
            windLpL = min(max(windLpL + windCutL * windBpL, -2.5), 2.5)

            let hpR = wR - windLpR - damp * windBpR
            windBpR = min(max(windBpR + windCutR * hpR, -2.5), 2.5)
            windLpR = min(max(windLpR + windCutR * windBpR, -2.5), 2.5)

            let wlOut = windBpL * 0.22 * windGainL * gWind
            let wrOut = windBpR * 0.22 * windGainR * gWind
            outL += wlOut; outR += wrOut
            wetSendL += wlOut * 0.55; wetSendR += wrOut * 0.55
        }

        // 5. Ocean: deep rolling shoreline swell + delayed panning foamy wash
        if gOcean > 0.001 {
            oceanSubL += 0.018 * (wL - oceanSubL)
            oceanSubR += 0.018 * (wR - oceanSubR)
            oceanFoamL += 0.22 * (pL - oceanFoamL)
            oceanFoamR += 0.22 * (pR - oceanFoamR)
            oceanFoamHpL += 0.04 * (oceanFoamL - oceanFoamHpL)
            oceanFoamHpR += 0.04 * (oceanFoamR - oceanFoamHpR)
            let foamL = (oceanFoamL - oceanFoamHpL) * oceanFoam * 1.15 * (1.15 - oceanPan)
            let foamR = (oceanFoamR - oceanFoamHpR) * oceanFoam * 1.15 * (0.15 + oceanPan)
            let subL = oceanSubL * oceanSwell * 3.0
            let subR = oceanSubR * oceanSwell * 3.0
            outL += (subL + foamL) * gOcean
            outR += (subR + foamR) * gOcean
            wetSendL += foamL * 0.45 * gOcean
            wetSendR += foamR * 0.45 * gOcean
        }

        // 6. Fireplace: flickering warm hearth roar + pitched wood snaps & ember crackles
        if gFire > 0.001 {
            fireRoarL += 0.024 * (wL - fireRoarL)
            fireRoarR += 0.024 * (wR - fireRoarR)
            let roarL = fireRoarL * 3.1 * fireFlicker
            let roarR = fireRoarR * 3.1 * fireFlicker

            // Crisp micro-ember snap
            if nextUnit() < 0.00075 {
                let amp: Float = 0.28 + 0.55 * nextUnit()
                if nextUnit() < 0.5 { fireSnapL = amp } else { fireSnapR = amp }
            }
            fireSnapL *= 0.90
            fireSnapR *= 0.90

            // Resonant woody pop
            if fireCrackAmp <= 0.002 && nextUnit() < 0.00022 {
                let hz = 420.0 + 980.0 * nextUnit()
                fireCrackInc = hz / max(sampleRate, 8_000)
                fireCrackPhase = 0
                fireCrackAmp = 0.14 + 0.18 * nextUnit()
                let pan = 0.2 + 0.6 * nextUnit()
                fireCrackPanL = 1.0 - pan
                fireCrackPanR = pan
            }
            var popL: Float = 0
            var popR: Float = 0
            if fireCrackAmp > 0.002 {
                let pop = sinf(fireCrackPhase * 2.0 * .pi) * fireCrackAmp
                fireCrackPhase += fireCrackInc
                fireCrackAmp *= 0.992
                popL = pop * fireCrackPanL
                popR = pop * fireCrackPanR
            }

            let crL = wL * fireSnapL + popL
            let crR = wR * fireSnapR + popR
            outL += (roarL + crL) * gFire
            outR += (roarR + crR) * gFire
            wetSendL += crL * 0.45 * gFire
            wetSendR += crR * 0.45 * gFire
        }

        // Cross-fed damped early reflections for spacious stereo depth (zero allocations)
        let tapL = revBufL[revIdxL]
        let tapR = revBufR[revIdxR]
        revLpL += 0.22 * (tapL - revLpL)
        revLpR += 0.22 * (tapR - revLpR)
        revBufL[revIdxL] = wetSendL + revLpR * 0.36
        revBufR[revIdxR] = wetSendR + revLpL * 0.36
        revIdxL += 1
        if revIdxL >= Self.revSizeL { revIdxL = 0 }
        revIdxR += 1
        if revIdxR >= Self.revSizeR { revIdxR = 0 }

        outL += revLpR * 0.38
        outR += revLpL * 0.38

        // Soft tanh safety limiter so stacking all 6 channels stays smooth and never clips
        return (tanhf(outL * m) * 0.7, tanhf(outR * m) * 0.7)
    }
}

/// Ambient soundscapes mixer (Rain, Brown/Pink Noise, Wind, Ocean, Fireplace).
/// Streams real bundled MP3 loops (`Resources/Ambient/*.mp3`) via `AVAudioPlayer` for authentic quality
/// and tiny RAM usage, with automatic fallback to the procedural `AmbientDSPState` synth if any file is absent.
@MainActor
final class AmbientSoundService: ObservableObject {
    @Published private(set) var isPlaying: Bool = false
    @Published var masterVolume: Double = 0.65 {
        didSet {
            let clamped = Float(min(max(masterVolume, 0), 1))
            dsp.masterGain = clamped
            updateAllPlayerVolumes()
        }
    }
    @Published private(set) var levels: [AmbientChannel: Double] = [:]
    @Published private(set) var customPresets: [CustomAmbientPreset] = []

    private static let customPresetsDefaultsKey = "ambient.customPresets"
    private let dsp = AmbientDSPState()
    private var engine: AVAudioEngine?
    private var sourceNode: AVAudioSourceNode?
    private var filePlayers: [AmbientChannel: AVAudioPlayer] = [:]
    private var fileURLs: [AmbientChannel: URL] = [:]
    private var isPausedManually: Bool = false

    private static func fileName(for channel: AmbientChannel) -> String {
        switch channel {
        case .rain: return "rain.mp3"
        case .brownNoise: return "brown.mp3"
        case .pinkNoise: return "pink.mp3"
        case .wind: return "wind.mp3"
        case .ocean: return "ocean.mp3"
        case .fireplace: return "fireplace.mp3"
        }
    }

    private static func resolveAudioURL(for channel: AmbientChannel) -> URL? {
        let name = fileName(for: channel)
        let fm = FileManager.default
        if let resURL = Bundle.main.resourceURL?.appendingPathComponent("Ambient/\(name)"),
           fm.fileExists(atPath: resURL.path) {
            return resURL
        }
        let cwdURL = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("Ambient/\(name)")
        if fm.fileExists(atPath: cwdURL.path) {
            return cwdURL
        }
        return nil
    }

    init() {
        for ch in AmbientChannel.allCases {
            levels[ch] = 0.0
            if let url = Self.resolveAudioURL(for: ch) {
                fileURLs[ch] = url
            }
        }
        dsp.masterGain = Float(masterVolume)
        if let data = UserDefaults.standard.data(forKey: Self.customPresetsDefaultsKey),
           let decoded = try? JSONDecoder().decode([CustomAmbientPreset].self, from: data) {
            customPresets = decoded
        }
    }

    @discardableResult
    func saveCurrentAsPreset(name: String) -> CustomAmbientPreset? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, activeCount > 0 else { return nil }
        var savedLevels: [String: Double] = [:]
        for ch in AmbientChannel.allCases {
            let v = levels[ch] ?? 0
            if v > 0.01 { savedLevels[ch.rawValue] = v }
        }
        let preset = CustomAmbientPreset(name: trimmed, levels: savedLevels)
        customPresets.append(preset)
        persistCustomPresets()
        return preset
    }

    func applyCustomPreset(_ preset: CustomAmbientPreset) {
        isPausedManually = false
        for ch in AmbientChannel.allCases {
            let v = min(max(preset.levels[ch.rawValue] ?? 0.0, 0.0), 1.0)
            levels[ch] = v
            syncChannelOutput(ch, level: v)
        }
        refreshPlaybackState()
    }

    func deleteCustomPreset(id: UUID) {
        customPresets.removeAll { $0.id == id }
        persistCustomPresets()
    }

    func replaceCustomPresets(_ presets: [CustomAmbientPreset]) {
        customPresets = presets
        persistCustomPresets()
    }

    private func persistCustomPresets() {
        if let data = try? JSONEncoder().encode(customPresets) {
            UserDefaults.standard.set(data, forKey: Self.customPresetsDefaultsKey)
        }
    }

    var activeCount: Int {
        levels.values.filter { $0 > 0.01 }.count
    }

    func level(for channel: AmbientChannel) -> Double {
        levels[channel] ?? 0.0
    }

    func setLevel(_ value: Double, for channel: AmbientChannel) {
        let clamped = min(max(value, 0.0), 1.0)
        levels[channel] = clamped
        if clamped > 0.01 {
            isPausedManually = false
        }
        syncChannelOutput(channel, level: clamped)
        refreshPlaybackState()
    }

    func applyScene(_ scene: AmbientScene) {
        isPausedManually = false
        for ch in AmbientChannel.allCases {
            let v = scene.levels[ch] ?? 0.0
            levels[ch] = v
            syncChannelOutput(ch, level: v)
        }
        refreshPlaybackState()
    }

    func stopAll() {
        isPausedManually = false
        for ch in AmbientChannel.allCases {
            levels[ch] = 0.0
            syncGain(ch, value: 0)
        }
        // Release AVAudioPlayer decode buffers & open file handles when fully stopped
        for player in filePlayers.values {
            player.stop()
        }
        filePlayers.removeAll()
        stopProceduralEngine()
        isPlaying = false
    }

    func togglePlayPause() {
        if isPlaying {
            isPausedManually = true
            for player in filePlayers.values where player.isPlaying {
                player.pause()
            }
            stopProceduralEngine()
            isPlaying = false
        } else {
            isPausedManually = false
            if activeCount == 0 {
                // Default to gentle rain if user hits play with nothing dialed up
                applyScene(AmbientScene.presets[0])
            } else {
                for ch in AmbientChannel.allCases {
                    syncChannelOutput(ch, level: levels[ch] ?? 0.0)
                }
                refreshPlaybackState()
            }
        }
    }

    private func updateAllPlayerVolumes() {
        let master = Float(min(max(masterVolume, 0), 1))
        for (ch, player) in filePlayers {
            let lvl = Float(levels[ch] ?? 0.0)
            player.volume = lvl * master
        }
    }

    private func syncChannelOutput(_ channel: AmbientChannel, level: Double) {
        if let url = fileURLs[channel] {
            // Use real bundled MP3 loop (zero synth gain for this channel)
            syncGain(channel, value: 0)
            if level > 0.01 && !isPausedManually {
                let player = filePlayers[channel] ?? makePlayer(url: url, channel: channel)
                if let player {
                    player.volume = Float(level * masterVolume)
                    if !player.isPlaying {
                        player.play()
                    }
                }
            } else if isPausedManually {
                filePlayers[channel]?.pause()
            } else if let unused = filePlayers.removeValue(forKey: channel) {
                unused.stop()
            }
        } else {
            // Fallback to procedural synthesis when no MP3 file is present
            syncGain(channel, value: Float(level))
        }
    }

    private func makePlayer(url: URL, channel: AmbientChannel) -> AVAudioPlayer? {
        guard let player = try? AVAudioPlayer(contentsOf: url) else { return nil }
        player.numberOfLoops = -1
        player.volume = 0
        player.prepareToPlay()
        filePlayers[channel] = player
        return player
    }

    private func refreshPlaybackState() {
        let hasSynthActive = !isPausedManually && AmbientChannel.allCases.contains { ch in
            fileURLs[ch] == nil && (levels[ch] ?? 0.0) > 0.01
        }
        if hasSynthActive {
            startProceduralEngine()
        } else {
            stopProceduralEngine()
        }

        let hasFileActive = filePlayers.values.contains(where: \.isPlaying)
        isPlaying = hasFileActive || (engine?.isRunning == true)
    }

    private func syncGain(_ channel: AmbientChannel, value: Float) {
        switch channel {
        case .rain: dsp.gRain = value
        case .brownNoise: dsp.gBrown = value
        case .pinkNoise: dsp.gPink = value
        case .wind: dsp.gWind = value
        case .ocean: dsp.gOcean = value
        case .fireplace: dsp.gFire = value
        }
    }

    private func startProceduralEngine() {
        guard engine == nil else {
            if engine?.isRunning == false {
                try? engine?.start()
            }
            return
        }

        let eng = AVAudioEngine()
        let outFormat = eng.outputNode.outputFormat(forBus: 0)
        let sr = outFormat.sampleRate > 8_000 ? outFormat.sampleRate : 48_000
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2) else { return }
        let sampleRateFloat = Float(sr)
        let state = dsp

        let node = AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList -> OSStatus in
            let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
            guard abl.count >= 2,
                  let left = abl[0].mData?.assumingMemoryBound(to: Float.self),
                  let right = abl[1].mData?.assumingMemoryBound(to: Float.self) else {
                return noErr
            }
            for i in 0..<Int(frameCount) {
                let (l, r) = state.renderSample(sampleRate: sampleRateFloat)
                left[i] = l
                right[i] = r
            }
            return noErr
        }

        eng.attach(node)
        eng.connect(node, to: eng.mainMixerNode, format: format)
        do {
            try eng.start()
            self.engine = eng
            self.sourceNode = node
        } catch {
            // Stay silent if hardware output unavailable
        }
    }

    private func stopProceduralEngine() {
        engine?.stop()
        if let node = sourceNode {
            engine?.detach(node)
        }
        sourceNode = nil
        engine = nil
    }
}
