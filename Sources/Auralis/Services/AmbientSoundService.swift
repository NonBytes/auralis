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

/// Lock-free, zero-allocation procedural DSP state read on AVAudioSourceNode's real-time thread.
private final class AmbientDSPState: @unchecked Sendable {
    var masterGain: Float = 0.65
    var gRain: Float = 0
    var gBrown: Float = 0
    var gPink: Float = 0
    var gWind: Float = 0
    var gOcean: Float = 0
    var gFire: Float = 0

    // Deterministic fast xorshift64 PRNG (no locks, no heap allocations)
    private var rngState: UInt64 = 0x9E37_79B9_7F4A_7C15

    // Filter states for left/right channels
    private var pinkB0L: Float = 0, pinkB1L: Float = 0, pinkB2L: Float = 0
    private var pinkB0R: Float = 0, pinkB1R: Float = 0, pinkB2R: Float = 0
    private var brownL: Float = 0, brownR: Float = 0
    private var windL: Float = 0, windR: Float = 0
    private var oceanL: Float = 0, oceanR: Float = 0
    private var rainDropL: Float = 0, rainDropR: Float = 0
    private var fireRumbleL: Float = 0, fireRumbleR: Float = 0
    private var firePopL: Float = 0, firePopR: Float = 0
    private var phaseWind: Float = 0
    private var phaseOcean: Float = 0
    private var lfoCountdown: Int = 0
    private var cachedWindLfo: Float = 0.55
    private var cachedOceanWave: Float = 0.22

    @inline(__always)
    private func nextWhite() -> Float {
        var x = rngState
        x ^= x << 13
        x ^= x >> 7
        x ^= x << 17
        rngState = x
        let unit = Float(x >> 40) * (1.0 / 16_777_216.0) // [0, 1)
        return unit * 2.0 - 1.0
    }

    @inline(__always)
    func renderSample(sampleRate: Float) -> (Float, Float) {
        let m = masterGain
        if m <= 0.001 || (gRain + gBrown + gPink + gWind + gOcean + gFire) <= 0.001 {
            return (0, 0)
        }

        // Update ultra-slow modulation LFOs once per 32 samples (~0.67 ms at 48 kHz) instead of per sample
        if lfoCountdown <= 0 {
            lfoCountdown = 32
            let step = 32.0 / max(sampleRate, 8_000)
            phaseWind += 0.13 * step
            if phaseWind >= 1.0 { phaseWind -= 1.0 }
            cachedWindLfo = 0.55 + 0.45 * sinf(phaseWind * 2.0 * .pi)

            phaseOcean += 0.09 * step
            if phaseOcean >= 1.0 { phaseOcean -= 1.0 }
            let s = 0.5 + 0.5 * sinf(phaseOcean * 2.0 * .pi)
            cachedOceanWave = 0.22 + 0.78 * (s * s)
        }
        lfoCountdown -= 1

        let wL = nextWhite()
        let wR = nextWhite()
        var outL: Float = 0
        var outR: Float = 0

        // Shared Paul Kellet 3-pole pink noise approximation when rain or pink is active
        if gPink > 0.001 || gRain > 0.001 {
            pinkB0L = 0.99765 * pinkB0L + wL * 0.0990460
            pinkB1L = 0.96300 * pinkB1L + wL * 0.2965164
            pinkB2L = 0.57000 * pinkB2L + wL * 1.0526913
            let pL = (pinkB0L + pinkB1L + pinkB2L + wL * 0.1848) * 0.11

            pinkB0R = 0.99765 * pinkB0R + wR * 0.0990460
            pinkB1R = 0.96300 * pinkB1R + wR * 0.2965164
            pinkB2R = 0.57000 * pinkB2R + wR * 1.0526913
            let pR = (pinkB0R + pinkB1R + pinkB2R + wR * 0.1848) * 0.11

            if gPink > 0.001 {
                outL += pL * gPink * 0.65
                outR += pR * gPink * 0.65
            }
            if gRain > 0.001 {
                // Sparse droplet sparkle on top of soft pink rain bed
                if abs(nextWhite()) > 0.9965 { rainDropL = 0.28 }
                if abs(nextWhite()) > 0.9965 { rainDropR = 0.28 }
                rainDropL *= 0.96
                rainDropR *= 0.96
                outL += (pL * 0.85 + wL * rainDropL) * gRain
                outR += (pR * 0.85 + wR * rainDropR) * gRain
            }
        }

        if gBrown > 0.001 {
            brownL = (brownL + 0.02 * wL) * 0.985
            brownR = (brownR + 0.02 * wR) * 0.985
            outL += brownL * 2.2 * gBrown
            outR += brownR * 2.2 * gBrown
        }

        if gWind > 0.001 {
            let lfo = cachedWindLfo
            let coef: Float = 0.015 + 0.03 * lfo
            windL += coef * (wL - windL)
            windR += coef * (wR - windR)
            outL += windL * lfo * 1.35 * gWind
            outR += windR * lfo * 1.35 * gWind
        }

        if gOcean > 0.001 {
            let wave = cachedOceanWave
            let coef: Float = 0.01 + 0.06 * wave
            oceanL += coef * (wL - oceanL)
            oceanR += coef * (wR - oceanR)
            outL += oceanL * wave * 1.8 * gOcean
            outR += oceanR * wave * 1.8 * gOcean
        }

        if gFire > 0.001 {
            fireRumbleL = (fireRumbleL + 0.03 * wL) * 0.97
            fireRumbleR = (fireRumbleR + 0.03 * wR) * 0.97
            // Occasional crisp ember crackle
            if nextWhite() > 0.9992 { firePopL = 0.75 * abs(nextWhite()) }
            if nextWhite() > 0.9992 { firePopR = 0.75 * abs(nextWhite()) }
            firePopL *= 0.88
            firePopR *= 0.88
            outL += (fireRumbleL * 1.6 + wL * firePopL) * gFire
            outR += (fireRumbleR * 1.6 + wR * firePopR) * gFire
        }

        // Soft tanh safety limiter so stacking all 6 channels never clips
        let l = tanhf(outL * m) * 0.7
        let r = tanhf(outR * m) * 0.7
        return (l, r)
    }
}

/// Zero-dependency procedural ambient soundscapes mixer (Rain, Brown/Pink Noise, Wind, Ocean, Fireplace).
/// Synthesizes 100% offline in real time with zero bundled audio files and zero audio-thread allocations.
@MainActor
final class AmbientSoundService: ObservableObject {
    @Published private(set) var isPlaying: Bool = false
    @Published var masterVolume: Double = 0.65 {
        didSet { dsp.masterGain = Float(min(max(masterVolume, 0), 1)) }
    }
    @Published private(set) var levels: [AmbientChannel: Double] = [:]

    private let dsp = AmbientDSPState()
    private var engine: AVAudioEngine?
    private var sourceNode: AVAudioSourceNode?

    init() {
        for ch in AmbientChannel.allCases {
            levels[ch] = 0.0
        }
        dsp.masterGain = Float(masterVolume)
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
        syncGain(channel, value: Float(clamped))

        if activeCount > 0 && !isPlaying {
            startEngine()
        } else if activeCount == 0 && isPlaying {
            stopEngine()
        }
    }

    func applyScene(_ scene: AmbientScene) {
        for ch in AmbientChannel.allCases {
            let v = scene.levels[ch] ?? 0.0
            levels[ch] = v
            syncGain(ch, value: Float(v))
        }
        if activeCount > 0 {
            startEngine()
        } else {
            stopEngine()
        }
    }

    func stopAll() {
        for ch in AmbientChannel.allCases {
            levels[ch] = 0.0
            syncGain(ch, value: 0)
        }
        stopEngine()
    }

    func togglePlayPause() {
        if isPlaying {
            stopEngine()
        } else {
            if activeCount == 0 {
                // Default to gentle rain if user hits play with nothing dialed up
                applyScene(AmbientScene.presets[0])
            } else {
                startEngine()
            }
        }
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

    private func startEngine() {
        guard engine == nil else {
            if engine?.isRunning == false {
                try? engine?.start()
                isPlaying = engine?.isRunning ?? false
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
            self.isPlaying = true
        } catch {
            self.isPlaying = false
        }
    }

    private func stopEngine() {
        engine?.stop()
        if let node = sourceNode {
            engine?.detach(node)
        }
        sourceNode = nil
        engine = nil
        isPlaying = false
    }
}
