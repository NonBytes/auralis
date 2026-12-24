import Foundation
import AVFoundation
import Combine
import os

enum TestToneWaveform: String, CaseIterable, Identifiable {
    case sine = "Sine"
    case pinkNoise = "Pink Noise"
    case sweep = "Log Sweep"
    case leftOnly = "Left Check"
    case rightOnly = "Right Check"

    var id: String { rawValue }
}

/// Real-time safe 64-bit signal generator (Sine, Paul Kellet Pink Noise, Log Sweep, L/R Channel Check)
/// powered by AVAudioSourceNode so it works anytime—even when YouTube Music is paused.
@MainActor
final class TestToneGeneratorService: ObservableObject {
    @Published var isPlaying: Bool = false
    @Published var waveform: TestToneWaveform = .sine { didSet { syncKernel() } }
    @Published var frequencyHz: Double = 1000.0 { didSet { syncKernel() } }
    @Published var levelDB: Double = -20.0 { didSet { syncKernel() } }
    @Published var routeThroughPEQ: Bool = true { didSet { syncPEQState() } }

    /// Connected at app startup so test tones audition the exact active PEQ curve & solo band
    /// without depending on the self-excluded CoreAudio Process Tap.
    private weak var peqStore: PEQStore?
    private var peqCancellables: [AnyCancellable] = []

    func attachPEQStore(_ store: PEQStore) {
        self.peqStore = store
        peqCancellables.removeAll()
        let c1 = store.$isEnabled.sink { [weak self] _ in self?.syncPEQState() }
        let c2 = store.$activeProfile.sink { [weak self] _ in self?.syncPEQState() }
        let c3 = store.$soloBandID.sink { [weak self] _ in self?.syncPEQState() }
        peqCancellables = [c1, c2, c3]
        syncPEQState()
    }

    private final class ToneKernel: @unchecked Sendable {
        private static let twoPi = 2.0 * Double.pi
        private static let minLog = log10(20.0)
        private static let logSpan = log10(20_000.0) - log10(20.0)

        private var lock = os_unfair_lock()
        private var active: Bool = false
        private var mode: TestToneWaveform = .sine
        private var freq: Double = 1000.0
        private var targetGain: Double = 0.1
        private var smoothedGain: Double = 0.0
        private var phase: Double = 0.0
        private var pulsePhase: Double = 0.0
        private var sweepT: Double = 0.0
        private var rngState: UInt64 = 0x9E37_79B9_7F4A_7C15
        // Paul Kellet 7-pole Pink Noise filter state
        private var b0: Double = 0, b1: Double = 0, b2: Double = 0
        private var b3: Double = 0, b4: Double = 0, b5: Double = 0, b6: Double = 0

        // Real-time safe PEQ mirror (up to 24 cascaded stages + Solo Band + safety limiter)
        private static let maxStages = 24
        private struct StageState {
            var z1L: Double = 0, z2L: Double = 0
            var z1R: Double = 0, z2R: Double = 0
        }
        private var peqEnabled: Bool = false
        private var peqPreampLinear: Double = 1.0
        private var peqBandCount: Int = 0
        private var peqSoloActive: Bool = false
        private var peqSoloCoeffs: BiquadCoefficients = .identity
        private var peqSoloMask: UInt8 = 0b11
        private var peqCoeffs = [BiquadCoefficients](repeating: .identity, count: 24)
        private var peqMasks = [UInt8](repeating: 0b11, count: 24)
        private var peqStates = [StageState](repeating: StageState(), count: 24)
        private var peqSoloState = StageState()
        private var limiterGain: Double = 1.0
        private var lastSampleRate: Double = 48_000

        func configurePEQ(enabled: Bool, preampDB: Double, bands: [PEQBand], soloBandID: UUID?, sampleRate: Double) {
            let sr = max(sampleRate, 8_000)
            var stages: [(BiquadCoefficients, UInt8)] = []
            stages.reserveCapacity(Self.maxStages)
            if enabled {
                for band in bands where band.enabled {
                    let c = BiquadCoefficients.compute(band: band, sampleRate: sr)
                    let mode = band.channel.dspMode
                    for _ in 0..<band.stageCount {
                        guard stages.count < Self.maxStages else { break }
                        stages.append((c, mode))
                    }
                }
            }
            var soloActive = false
            var soloCoeffs: BiquadCoefficients = .identity
            var soloMask: UInt8 = 0
            if let sid = soloBandID, let target = bands.first(where: { $0.id == sid }) {
                soloActive = true
                soloCoeffs = BiquadCoefficients.computeBandPass(frequency: target.frequency, q: max(target.q, 1.2), sampleRate: sr)
                soloMask = target.channel.dspMode
            }

            os_unfair_lock_lock(&lock)
            self.lastSampleRate = sr
            self.peqEnabled = enabled
            self.peqPreampLinear = enabled ? pow(10.0, preampDB / 20.0) : 1.0
            self.peqSoloActive = soloActive
            self.peqSoloCoeffs = soloCoeffs
            self.peqSoloMask = soloMask
            let newCount = stages.count
            if newCount != self.peqBandCount {
                for i in 0..<Self.maxStages { self.peqStates[i] = StageState() }
            }
            for i in 0..<newCount {
                self.peqCoeffs[i] = stages[i].0
                self.peqMasks[i] = stages[i].1
            }
            self.peqBandCount = newCount
            os_unfair_lock_unlock(&lock)
        }

        func configure(active: Bool, mode: TestToneWaveform, freq: Double, levelDB: Double) {
            let clampedDB = min(max(levelDB, -42.0), -6.0)
            let lin = active ? pow(10.0, clampedDB / 20.0) : 0.0
            os_unfair_lock_lock(&lock)
            self.active = active
            self.mode = mode
            self.freq = min(max(freq, 20.0), 20_000.0)
            self.targetGain = lin
            os_unfair_lock_unlock(&lock)
        }

        private func nextWhiteNoise() -> Double {
            rngState ^= rngState << 13
            rngState ^= rngState >> 7
            rngState ^= rngState << 17
            return Double(Int64(bitPattern: rngState)) / Double(Int64.max)
        }

        func render(frameCount: Int, sampleRate: Double, outL: UnsafeMutablePointer<Float>, outR: UnsafeMutablePointer<Float>?) {
            var curMode: TestToneWaveform = .sine
            var curFreq: Double = 1000.0
            var curTargetGain: Double = 0.0
            var usePEQ = false
            var preamp = 1.0
            var stageCount = 0
            var soloOn = false
            var soloC = BiquadCoefficients.identity
            var soloMask: UInt8 = 0b11

            if os_unfair_lock_trylock(&lock) {
                curMode = mode
                curFreq = freq
                curTargetGain = targetGain
                usePEQ = peqEnabled
                preamp = peqPreampLinear
                stageCount = peqBandCount
                soloOn = peqSoloActive
                soloC = peqSoloCoeffs
                soloMask = peqSoloMask
                os_unfair_lock_unlock(&lock)
            }

            let sr = max(sampleRate, 8_000)
            let twoPi = Self.twoPi
            let twoPiOverSR = twoPi / sr
            let invSweepSamples = 1.0 / (8.0 * sr)
            let minLog = Self.minLog
            let logSpan = Self.logSpan
            let limRelease = exp(-1.0 / (0.060 * sr))
            let ceiling = 0.944 // -0.5 dBFS safety ceiling

            for i in 0..<frameCount {
                smoothedGain += (curTargetGain - smoothedGain) * 0.0025
                if smoothedGain < 1e-6 {
                    outL[i] = 0
                    outR?[i] = 0
                    continue
                }

                var sL: Double = 0
                var sR: Double = 0

                switch curMode {
                case .sine:
                    let s = sin(phase) * smoothedGain
                    phase += twoPiOverSR * curFreq
                    if phase >= twoPi { phase -= twoPi }
                    sL = s
                    sR = s

                case .sweep:
                    // Smooth 8-second 20 Hz -> 20 kHz logarithmic sweep
                    sweepT += invSweepSamples
                    if sweepT >= 1.0 { sweepT -= 1.0 }
                    let instFreq = pow(10.0, minLog + sweepT * logSpan)
                    let s = sin(phase) * smoothedGain
                    phase += twoPiOverSR * instFreq
                    if phase >= twoPi { phase -= twoPi }
                    sL = s
                    sR = s

                case .pinkNoise:
                    let white = nextWhiteNoise()
                    b0 = 0.99886 * b0 + white * 0.0555179
                    b1 = 0.99332 * b1 + white * 0.0750759
                    b2 = 0.96900 * b2 + white * 0.1538520
                    b3 = 0.86650 * b3 + white * 0.3104856
                    b4 = 0.55000 * b4 + white * 0.5329522
                    b5 = -0.7616 * b5 - white * 0.0168980
                    let pink = (b0 + b1 + b2 + b3 + b4 + b5 + b6 + white * 0.5362) * 0.11
                    b6 = white * 0.115926
                    sL = pink * smoothedGain
                    sR = pink * smoothedGain

                case .leftOnly:
                    pulsePhase += 1.4 / sr
                    if pulsePhase >= 1.0 { pulsePhase -= 1.0 }
                    let env = pulsePhase < 0.45 ? sin(Double.pi * pulsePhase / 0.45) : 0.0
                    let s = sin(phase) * smoothedGain * env
                    phase += twoPi * 440.0 / sr
                    if phase >= twoPi { phase -= twoPi }
                    sL = s
                    sR = 0

                case .rightOnly:
                    pulsePhase += 1.4 / sr
                    if pulsePhase >= 1.0 { pulsePhase -= 1.0 }
                    let env = pulsePhase < 0.45 ? sin(Double.pi * pulsePhase / 0.45) : 0.0
                    let s = sin(phase) * smoothedGain * env
                    phase += twoPi * 660.0 / sr
                    if phase >= twoPi { phase -= twoPi }
                    sL = 0
                    sR = s
                }

                // Apply active PEQ curve or Solo Band audition (when Route Through PEQ is ON)
                if usePEQ {
                    sL *= preamp
                    sR *= preamp
                    if soloOn {
                        switch soloMask {
                        case 1:
                            let yL = soloC.b0 * sL + peqSoloState.z1L
                            peqSoloState.z1L = soloC.b1 * sL - soloC.a1 * yL + peqSoloState.z2L
                            peqSoloState.z2L = soloC.b2 * sL - soloC.a2 * yL
                            sL = yL; sR = 0
                        case 2:
                            let yR = soloC.b0 * sR + peqSoloState.z1R
                            peqSoloState.z1R = soloC.b1 * sR - soloC.a1 * yR + peqSoloState.z2R
                            peqSoloState.z2R = soloC.b2 * sR - soloC.a2 * yR
                            sR = yR; sL = 0
                        case 3:
                            let m = 0.5 * (sL + sR)
                            let yM = soloC.b0 * m + peqSoloState.z1L
                            peqSoloState.z1L = soloC.b1 * m - soloC.a1 * yM + peqSoloState.z2L
                            peqSoloState.z2L = soloC.b2 * m - soloC.a2 * yM
                            sL = yM; sR = yM
                        case 4:
                            let s = 0.5 * (sL - sR)
                            let yS = soloC.b0 * s + peqSoloState.z1R
                            peqSoloState.z1R = soloC.b1 * s - soloC.a1 * yS + peqSoloState.z2R
                            peqSoloState.z2R = soloC.b2 * s - soloC.a2 * yS
                            sL = yS; sR = -yS
                        default:
                            let yL = soloC.b0 * sL + peqSoloState.z1L
                            peqSoloState.z1L = soloC.b1 * sL - soloC.a1 * yL + peqSoloState.z2L
                            peqSoloState.z2L = soloC.b2 * sL - soloC.a2 * yL
                            sL = yL
                            let yR = soloC.b0 * sR + peqSoloState.z1R
                            peqSoloState.z1R = soloC.b1 * sR - soloC.a1 * yR + peqSoloState.z2R
                            peqSoloState.z2R = soloC.b2 * sR - soloC.a2 * yR
                            sR = yR
                        }
                    } else if stageCount > 0 {
                        for b in 0..<stageCount {
                            let c = peqCoeffs[b]
                            switch peqMasks[b] {
                            case 1:
                                let yL = c.b0 * sL + peqStates[b].z1L
                                peqStates[b].z1L = c.b1 * sL - c.a1 * yL + peqStates[b].z2L
                                peqStates[b].z2L = c.b2 * sL - c.a2 * yL
                                sL = yL
                            case 2:
                                let yR = c.b0 * sR + peqStates[b].z1R
                                peqStates[b].z1R = c.b1 * sR - c.a1 * yR + peqStates[b].z2R
                                peqStates[b].z2R = c.b2 * sR - c.a2 * yR
                                sR = yR
                            case 3:
                                let mid = 0.5 * (sL + sR); let side = 0.5 * (sL - sR)
                                let yM = c.b0 * mid + peqStates[b].z1L
                                peqStates[b].z1L = c.b1 * mid - c.a1 * yM + peqStates[b].z2L
                                peqStates[b].z2L = c.b2 * mid - c.a2 * yM
                                sL = yM + side; sR = yM - side
                            case 4:
                                let mid = 0.5 * (sL + sR); let side = 0.5 * (sL - sR)
                                let yS = c.b0 * side + peqStates[b].z1R
                                peqStates[b].z1R = c.b1 * side - c.a1 * yS + peqStates[b].z2R
                                peqStates[b].z2R = c.b2 * side - c.a2 * yS
                                sL = mid + yS; sR = mid - yS
                            default:
                                let yL = c.b0 * sL + peqStates[b].z1L
                                peqStates[b].z1L = c.b1 * sL - c.a1 * yL + peqStates[b].z2L
                                peqStates[b].z2L = c.b2 * sL - c.a2 * yL
                                sL = yL
                                let yR = c.b0 * sR + peqStates[b].z1R
                                peqStates[b].z1R = c.b1 * sR - c.a1 * yR + peqStates[b].z2R
                                peqStates[b].z2R = c.b2 * sR - c.a2 * yR
                                sR = yR
                            }
                        }
                    }
                }

                // Safety brickwall limiter (-0.5 dBFS) so high EQ boosts never clip ears/IEMs
                let peak = max(abs(sL), abs(sR))
                let targetLim = peak > ceiling ? (ceiling / peak) : 1.0
                if targetLim < limiterGain {
                    limiterGain = targetLim
                } else {
                    limiterGain = limRelease * limiterGain + (1.0 - limRelease) * targetLim
                }
                sL *= limiterGain
                sR *= limiterGain
                if !sL.isFinite || !sR.isFinite { sL = 0; sR = 0 }

                outL[i] = Float(sL)
                outR?[i] = Float(sR)
            }
        }
    }

    private let kernel = ToneKernel()
    private var engine: AVAudioEngine?
    private var activeSampleRate: Double = 48_000

    func toggle() {
        isPlaying ? stop() : start()
    }

    func start() {
        guard !isPlaying else { return }
        let eng = AVAudioEngine()
        let outFormat = eng.outputNode.outputFormat(forBus: 0)
        let sr = outFormat.sampleRate >= 8_000 ? outFormat.sampleRate : 48_000
        let format = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2)!

        let k = self.kernel
        let srcNode = AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList -> OSStatus in
            let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
            guard let buf0 = abl.first, let ptr0 = buf0.mData?.assumingMemoryBound(to: Float.self) else {
                return noErr
            }
            let ptr1 = abl.count > 1 ? abl[1].mData?.assumingMemoryBound(to: Float.self) : nil
            k.render(frameCount: Int(frameCount), sampleRate: sr, outL: ptr0, outR: ptr1)
            return noErr
        }

        eng.attach(srcNode)
        eng.connect(srcNode, to: eng.mainMixerNode, format: format)

        do {
            try eng.start()
            self.engine = eng
            self.activeSampleRate = sr
            self.isPlaying = true
            syncKernel()
            syncPEQState()
        } catch {
            eng.stop()
            self.engine = nil
            self.isPlaying = false
        }
    }

    func stop() {
        kernel.configure(active: false, mode: waveform, freq: frequencyHz, levelDB: levelDB)
        isPlaying = false
        let eng = engine
        engine = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            eng?.stop()
        }
    }

    private func syncKernel() {
        kernel.configure(active: isPlaying, mode: waveform, freq: frequencyHz, levelDB: levelDB)
    }

    private func syncPEQState() {
        guard let store = peqStore else { return }
        kernel.configurePEQ(
            enabled: routeThroughPEQ && store.isEnabled,
            preampDB: store.activeProfile.preamp,
            bands: store.activeProfile.bands,
            soloBandID: routeThroughPEQ ? store.soloBandID : nil,
            sampleRate: activeSampleRate
        )
    }
}
