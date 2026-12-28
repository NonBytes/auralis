import Foundation
import AppKit
import CoreAudio
import AudioToolbox
import Accelerate
import Darwin
import Combine
import os

// MARK: - Allocation-Free Real-Time 64-bit CoreAudio DSP Kernel

private struct StereoBiquadState {
    var z1L: Double = 0
    var z2L: Double = 0
    var z1R: Double = 0
    var z2R: Double = 0
}

private struct DynamicStageConfig {
    var isDynamic: Bool = false
    var filterType: UInt8 = 0 // 0 = PK, 1 = LSQ, 2 = HSQ
    var baseGainDB: Double = 0
    var dynRangeDB: Double = 0
    var threshDB: Double = -18
    var cosW0: Double = 1
    var sinW0: Double = 0
    var alpha: Double = 0.5
    var detCoeffs: BiquadCoefficients = .identity
}

private struct DynamicStageState {
    var detZ1: Double = 0
    var detZ2: Double = 0
    var env: Double = 0
    var currentOffsetDB: Double = 0
    var lastAppliedOffsetDB: Double = 0
}

/// Hardware-accelerated 2048-point real FFT spectrum analyzer (64 log-spaced bands from 20 Hz to 20 kHz).
private final class AccelerateSpectrumAnalyzer {
    static let fftSize = 2048
    static let log2N: vDSP_Length = 11 // 2^11 = 2048
    static let halfN = 1024
    static let displayBands = 64

    private struct BinRange {
        let i0: Int
        let i1: Int
        let tiltDB: Float
    }

    private let fftSetup: FFTSetup
    private var window: [Float]
    private var windowed: [Float]
    private var realParts: [Float]
    private var imagParts: [Float]
    private var magnitudes: [Float]
    private var smoothedBands: [Float]
    private var cachedSampleRate: Double = 0
    private var binTable: [BinRange] = []

    init() {
        fftSetup = vDSP_create_fftsetup(Self.log2N, FFTRadix(kFFTRadix2))!
        window = [Float](repeating: 0, count: Self.fftSize)
        vDSP_hann_window(&window, vDSP_Length(Self.fftSize), Int32(vDSP_HANN_NORM))
        windowed = [Float](repeating: 0, count: Self.fftSize)
        realParts = [Float](repeating: 0, count: Self.halfN)
        imagParts = [Float](repeating: 0, count: Self.halfN)
        magnitudes = [Float](repeating: 0, count: Self.halfN)
        smoothedBands = [Float](repeating: 0, count: Self.displayBands)
        rebuildBinTableIfNeeded(sampleRate: 48_000)
    }

    deinit {
        vDSP_destroy_fftsetup(fftSetup)
    }

    func reset() {
        for i in 0..<Self.displayBands { smoothedBands[i] = 0 }
    }

    private func rebuildBinTableIfNeeded(sampleRate: Double) {
        let sr = max(sampleRate, 8_000)
        guard abs(sr - cachedSampleRate) > 1.0 || binTable.isEmpty else { return }
        cachedSampleRate = sr

        let binHz = sr / Double(Self.fftSize)
        let minLog = log10(20.0)
        let maxLog = log10(20_000.0)
        let span = maxLog - minLog

        var table: [BinRange] = []
        table.reserveCapacity(Self.displayBands)
        for b in 0..<Self.displayBands {
            let t0 = Double(b) / Double(Self.displayBands)
            let t1 = Double(b + 1) / Double(Self.displayBands)
            let f0 = pow(10.0, minLog + t0 * span)
            let f1 = pow(10.0, minLog + t1 * span)
            let i0 = max(1, min(Self.halfN - 1, Int(floor(f0 / binHz))))
            let i1 = max(i0, min(Self.halfN - 1, Int(ceil(f1 / binHz))))
            // Subtle tilt (+2.5 dB/octave visual compensation like FabFilter Pro-Q)
            table.append(BinRange(i0: i0, i1: i1, tiltDB: Float(t0) * 14.0))
        }
        binTable = table
    }

    func computeBands(samples: [Float], sampleRate: Double) -> [Float] {
        guard samples.count == Self.fftSize else { return smoothedBands }
        rebuildBinTableIfNeeded(sampleRate: sampleRate)

        // Apply Hann window
        vDSP_vmul(samples, 1, window, 1, &windowed, 1, vDSP_Length(Self.fftSize))

        // Pack into split complex and run hardware-accelerated real FFT
        realParts.withUnsafeMutableBufferPointer { realBuf in
            imagParts.withUnsafeMutableBufferPointer { imagBuf in
                var split = DSPSplitComplex(realp: realBuf.baseAddress!, imagp: imagBuf.baseAddress!)
                windowed.withUnsafeBytes { rawBytes in
                    let complexPtr = rawBytes.bindMemory(to: DSPComplex.self).baseAddress!
                    vDSP_ctoz(complexPtr, 2, &split, 1, vDSP_Length(Self.halfN))
                }
                vDSP_fft_zrip(fftSetup, &split, 1, Self.log2N, FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&split, 1, &magnitudes, 1, vDSP_Length(Self.halfN))
            }
        }

        // Convert squared magnitudes into 64 cached log-spaced frequency bins (zero pow() calls per frame)
        let normScale = Float(4.0 / Double(Self.fftSize * Self.fftSize))
        let floorDB: Float = -72.0
        let invNegFloor: Float = 1.0 / -floorDB

        for b in 0..<Self.displayBands {
            let range = binTable[b]
            var peakMagSq: Float = 0
            for idx in range.i0...range.i1 {
                let m = magnitudes[idx]
                if m > peakMagSq { peakMagSq = m }
            }

            let power = max(peakMagSq * normScale, 1e-12)
            let db = 10.0 * log10f(power)
            let normalized = min(max((db + range.tiltDB - floorDB) * invNegFloor, 0), 1)

            // Fast attack, smooth exponential decay
            let prev = smoothedBands[b]
            let coeff: Float = normalized > prev ? 0.55 : 0.78
            smoothedBands[b] = prev * coeff + normalized * (1.0 - coeff)
        }

        return smoothedBands
    }
}

/// Real-time safe stereo 64-bit DSP kernel executed inside CoreAudio's IOProc callback.
/// Uses pre-allocated fixed-capacity buffers so the audio thread performs ZERO heap allocations.
final class RealTimeDSPKernel: @unchecked Sendable {
    static let maxBands = 24
    static let crossfeedDelayCap = 64
    static let spatialRingCap = 8192
    static let spatialRingMask = 8191
    static let fftRingSize = AccelerateSpectrumAnalyzer.fftSize
    static let fftRingMask = AccelerateSpectrumAnalyzer.fftSize - 1

    private var lock = os_unfair_lock()
    private var hasPendingUpdate = false

    // Double-buffered fixed-size coefficient storage (plus per-stage routing mode: 0=L+R, 1=L, 2=R, 3=M, 4=S)
    private let pendingCoeffs: UnsafeMutableBufferPointer<BiquadCoefficients>
    private let activeCoeffs: UnsafeMutableBufferPointer<BiquadCoefficients>
    private let pendingMasks: UnsafeMutableBufferPointer<UInt8>
    private let activeMasks: UnsafeMutableBufferPointer<UInt8>
    private let pendingDynConfigs: UnsafeMutableBufferPointer<DynamicStageConfig>
    private let activeDynConfigs: UnsafeMutableBufferPointer<DynamicStageConfig>
    private let dynStates: UnsafeMutableBufferPointer<DynamicStageState>
    private let states: UnsafeMutableBufferPointer<StereoBiquadState>

    // Integrated zero-allocation uniform partitioned FFT FIR Convolution engine
    let firEngine = FIRConvolutionEngine()

    // Fixed-size crossfeed interaural delay buffers (zero heap allocations)
    private let cfDelayL: UnsafeMutableBufferPointer<Double>
    private let cfDelayR: UnsafeMutableBufferPointer<Double>
    private var cfDelayIdx: Int = 0
    private var cfLpL: Double = 0
    private var cfLpR: Double = 0

    // Fixed-size 64-bit Binaural Spatial Audio buffers (early reflections + 4-line Hadamard FDN)
    private let spErL: UnsafeMutableBufferPointer<Double>
    private let spErR: UnsafeMutableBufferPointer<Double>
    private let fdn0: UnsafeMutableBufferPointer<Double>
    private let fdn1: UnsafeMutableBufferPointer<Double>
    private let fdn2: UnsafeMutableBufferPointer<Double>
    private let fdn3: UnsafeMutableBufferPointer<Double>
    private var spWriteIdx: Int = 0
    private var spErLpL: Double = 0
    private var spErLpR: Double = 0
    private var fdnLp0: Double = 0
    private var fdnLp1: Double = 0
    private var fdnLp2: Double = 0
    private var fdnLp3: Double = 0

    // Fixed-size FFT ring buffers (written only when PEQ Studio / deck spectrum is visible)
    static let fftBlockScratchCap = 4096
    private let fftRing: UnsafeMutableBufferPointer<Float>
    private let fftBlockScratch: UnsafeMutableBufferPointer<Float>
    private let preFFTRing: UnsafeMutableBufferPointer<Float>
    private let preFFTBlockScratch: UnsafeMutableBufferPointer<Float>
    private var fftWriteIdx: Int = 0
    private var fftLock = os_unfair_lock()
    private var captureFFTEnabled: Bool = false
    private var pendingCaptureFFT: Bool = false
    private var activeCaptureFFT: Bool = false
    private var capturePreFFTEnabled: Bool = false
    private var pendingCapturePreFFT: Bool = false
    private var activeCapturePreFFT: Bool = false

    private var pendingBandCount: Int = 0
    private var activeBandCount: Int = 0
    private var pendingHasDynamic: Bool = false
    private var activeHasDynamic: Bool = false
    private var pendingPEQEnabled: Bool = false
    private var activePEQEnabled: Bool = false
    private var pendingSoloActive: Bool = false
    private var activeSoloActive: Bool = false
    private var pendingSoloCoeffs: BiquadCoefficients = .identity
    private var activeSoloCoeffs: BiquadCoefficients = .identity
    private var pendingSoloMask: UInt8 = 0b11
    private var activeSoloMask: UInt8 = 0b11
    private var soloState = StereoBiquadState()
    private var pendingPreampLinear: Double = 1.0
    private var activePreampLinear: Double = 1.0
    private var pendingLoudnessEnabled: Bool = false
    private var activeLoudnessEnabled: Bool = false
    private var pendingNightModeEnabled: Bool = false
    private var activeNightModeEnabled: Bool = false

    // Crossfeed, Balance, Mono, Tone Shelving
    private var pendingCrossfeedFeed: Double = 0.0
    private var activeCrossfeedFeed: Double = 0.0
    private var pendingCrossfeedLPAlpha: Double = 0.09
    private var activeCrossfeedLPAlpha: Double = 0.09
    private var pendingCrossfeedDelaySamples: Int = 12
    private var activeCrossfeedDelaySamples: Int = 12
    private var pendingCrossfeedNorm: Double = 1.0
    private var activeCrossfeedNorm: Double = 1.0
    private var pendingBalance: Double = 0.0
    private var activeBalance: Double = 0.0
    private var pendingMono: Bool = false
    private var activeMono: Bool = false
    private var pendingChannelSwap: Bool = false
    private var activeChannelSwap: Bool = false
    private var pendingMonoMakerEnabled: Bool = false
    private var activeMonoMakerEnabled: Bool = false
    private var pendingMonoMakerAlpha: Double = 0.013
    private var activeMonoMakerAlpha: Double = 0.013
    private var monoMakerLpState: Double = 0.0
    private var pendingPolarityMode: UInt8 = 0
    private var activePolarityMode: UInt8 = 0
    private var pendingDitherAmplitude: Double = 0.0
    private var activeDitherAmplitude: Double = 0.0
    private var ditherPRNG = FastTPDFPRNG()

    static let maxExtraStages = 28 // up to 11 MSEB + 3 ISO 226 + 2 Tilt + 4 Antialiasing LPF + spare
    private let pendingExtraCoeffs: UnsafeMutablePointer<BiquadCoefficients>
    private let activeExtraCoeffs: UnsafeMutablePointer<BiquadCoefficients>
    private let extraStates: UnsafeMutablePointer<StereoBiquadState>
    private var pendingExtraCount: Int = 0
    private var activeExtraCount: Int = 0
    private var pendingExtraPreamp: Double = 1.0
    private var activeExtraPreamp: Double = 1.0

    // 3-Band Stereo Imager (1-pole crossovers @ 220 Hz and 3.2 kHz)
    private var pendingImagerLow: Double = 1.0
    private var pendingImagerMid: Double = 1.0
    private var pendingImagerHigh: Double = 1.0
    private var activeImagerLow: Double = 1.0
    private var activeImagerMid: Double = 1.0
    private var activeImagerHigh: Double = 1.0
    private var pendingImagerLoAlpha: Double = 0.028
    private var pendingImagerHiAlpha: Double = 0.34
    private var activeImagerLoAlpha: Double = 0.028
    private var activeImagerHiAlpha: Double = 0.34
    private var imgLoStateL: Double = 0, imgLoStateR: Double = 0
    private var imgHiStateL: Double = 0, imgHiStateR: Double = 0

    // Transient Shaper (fast vs slow envelope differential)
    private var pendingTransientAtk: Double = 0.0
    private var pendingTransientSus: Double = 0.0
    private var activeTransientAtk: Double = 0.0
    private var activeTransientSus: Double = 0.0
    private var trFastEnv: Double = 0.0
    private var trSlowEnv: Double = 0.0
    private var pendingTrFastAtk: Double = 0.08
    private var pendingTrFastRel: Double = 0.002
    private var pendingTrSlowAtk: Double = 0.004
    private var pendingTrSlowRel: Double = 0.0005
    private var activeTrFastAtk: Double = 0.08
    private var activeTrFastRel: Double = 0.002
    private var activeTrSlowAtk: Double = 0.004
    private var activeTrSlowRel: Double = 0.0005

    // Loudness Normalization target offset (relative to -14 LUFS)
    private var pendingLoudnessTargetOffset: Double = 1.0
    private var activeLoudnessTargetOffset: Double = 1.0

    // Lightweight stereo Vectorscope / Goniometer ring buffer (256 frames)
    static let scopeSize = 256
    static let scopeMask = 255
    private let scopeRingL: UnsafeMutablePointer<Float>
    private let scopeRingR: UnsafeMutablePointer<Float>
    private var scopeWriteIdx: Int = 0
    private var scopeLock = os_unfair_lock()
    private var captureScopeEnabled: Bool = false

    // Adjustable True-Peak Limiter ceiling (default -0.5 dBTP)
    private var pendingLimiterCeiling: Double = 0.9440608762859234
    private var activeLimiterCeiling: Double = 0.9440608762859234

    // Dedicated Dynamic De-Esser (~6.5 kHz band-pass sidechain detector)
    private var pendingDeEsserAmount: Double = 0.0
    private var activeDeEsserAmount: Double = 0.0
    private var pendingDeEssDetCoeffs: BiquadCoefficients = .identity
    private var activeDeEssDetCoeffs: BiquadCoefficients = .identity
    private var pendingDeEssAttack: Double = 0.986
    private var activeDeEssAttack: Double = 0.986
    private var pendingDeEssRelease: Double = 0.99965
    private var activeDeEssRelease: Double = 0.99965
    private var deEssDetState = StereoBiquadState()
    private var deEssEnv: Double = 0.0
    private var deEssGain: Double = 1.0
    private var deEssHpStateL: Double = 0.0
    private var deEssHpStateR: Double = 0.0
    private var pendingDeEssSplitAlpha: Double = 0.45
    private var activeDeEssSplitAlpha: Double = 0.45

    // Psychoacoustic Sub-Bass Harmonic Exciter (synthesizes 2nd/3rd harmonics from <95 Hz, band-limited 95–260 Hz)
    private var pendingExciterAmount: Double = 0.0
    private var activeExciterAmount: Double = 0.0
    private var pendingExciterLPAlpha: Double = 0.012
    private var activeExciterLPAlpha: Double = 0.012
    private var pendingExciterBPAlpha: Double = 0.034
    private var activeExciterBPAlpha: Double = 0.034
    private var excSubLpL: Double = 0.0
    private var excSubLpR: Double = 0.0
    private var excHarmLpL: Double = 0.0
    private var excHarmLpR: Double = 0.0
    private var excDcPrevInL: Double = 0.0
    private var excDcPrevOutL: Double = 0.0
    private var excDcPrevInR: Double = 0.0
    private var excDcPrevOutR: Double = 0.0

    // ITU-R BS.1770-4 K-weighting + 4× True Peak + Phase Correlation state (audio thread only)
    private var pendingKS1 = AudiophileMeterMath.KFilterCoeffs()
    private var pendingKS2 = AudiophileMeterMath.KFilterCoeffs()
    private var activeKS1 = AudiophileMeterMath.KFilterCoeffs()
    private var activeKS2 = AudiophileMeterMath.KFilterCoeffs()
    private var k1StateL = StereoBiquadState()
    private var k2StateL = StereoBiquadState()
    private var tpPrevL0: Double = 0, tpPrevL1: Double = 0, tpPrevL2: Double = 0
    private var tpPrevR0: Double = 0, tpPrevR1: Double = 0, tpPrevR2: Double = 0
    private var pendingStereoWidth: Double = 1.0
    private var activeStereoWidth: Double = 1.0
    private var pendingTubeWarmth: Double = 0.0
    private var activeTubeWarmth: Double = 0.0
    private var pendingBassActive: Bool = false
    private var activeBassActive: Bool = false
    private var pendingBassCoeffs: BiquadCoefficients = .identity
    private var activeBassCoeffs: BiquadCoefficients = .identity
    private var pendingTrebleActive: Bool = false
    private var activeTrebleActive: Bool = false
    private var pendingTrebleCoeffs: BiquadCoefficients = .identity
    private var activeTrebleCoeffs: BiquadCoefficients = .identity
    private var bassState = StereoBiquadState()
    private var trebleState = StereoBiquadState()

    // Spatial Audio parameters (double-buffered)
    private var pendingSpatialMix: Double = 0.0
    private var activeSpatialMix: Double = 0.0
    private var pendingSpatialEarlyGain: Double = 0.0
    private var activeSpatialEarlyGain: Double = 0.0
    private var pendingSpatialFDNGain: Double = 0.0
    private var activeSpatialFDNGain: Double = 0.0
    private var pendingSpatialFDNFeedback: Double = 0.0
    private var activeSpatialFDNFeedback: Double = 0.0
    private var pendingSpatialWallAlpha: Double = 0.45
    private var activeSpatialWallAlpha: Double = 0.45
    private var pendingSpatialDampAlpha: Double = 0.35
    private var activeSpatialDampAlpha: Double = 0.35
    private var pendingSpatialWidthBoost: Double = 1.0
    private var activeSpatialWidthBoost: Double = 1.0
    private var pendingSpatialVocalFocus: Double = 0.5
    private var activeSpatialVocalFocus: Double = 0.5
    private var pendingEr1L: Int = 340
    private var pendingEr1R: Int = 412
    private var pendingEr2L: Int = 640
    private var pendingEr2R: Int = 730
    private var pendingEr3L: Int = 980
    private var pendingEr3R: Int = 1120
    private var pendingFdnD0: Int = 1399
    private var pendingFdnD1: Int = 1777
    private var pendingFdnD2: Int = 2111
    private var pendingFdnD3: Int = 2543
    private var activeEr1L: Int = 340
    private var activeEr1R: Int = 412
    private var activeEr2L: Int = 640
    private var activeEr2R: Int = 730
    private var activeEr3L: Int = 980
    private var activeEr3R: Int = 1120
    private var activeFdnD0: Int = 1399
    private var activeFdnD1: Int = 1777
    private var activeFdnD2: Int = 2111
    private var activeFdnD3: Int = 2543
    private var smoothedSpatialMix: Double = 0.0

    // Precomputed sample-rate-dependent compressor/limiter constants
    private var pendingAttackCoeff: Double = 0.9979
    private var pendingReleaseCoeff: Double = 0.99989
    private var pendingLimReleaseCoeff: Double = 0.99965
    private var activeAttackCoeff: Double = 0.9979
    private var activeReleaseCoeff: Double = 0.99989
    private var activeLimReleaseCoeff: Double = 0.99965

    private let makeupLinear: Double = pow(10.0, 3.2 / 20.0)

    // Smooth gain interpolation & dynamics state (audio thread only)
    private var smoothedPreamp: Double = 1.0
    private var smoothedBalance: Double = 0.0
    private var smoothedWidth: Double = 1.0
    private var smoothedTube: Double = 0.0
    private var cachedTubeLevel: Double = -1.0
    private var cachedTubeDrive: Double = 1.0
    private var cachedTubeBias: Double = 0.0
    private var cachedTubeInvNorm: Double = 1.0
    private var cachedTubeBiasTanh: Double = 0.0
    private var cachedTubeMix: Double = 0.0
    private var dcPrevInL: Double = 0.0
    private var dcPrevOutL: Double = 0.0
    private var dcPrevInR: Double = 0.0
    private var dcPrevOutR: Double = 0.0
    private var compEnvelope: Double = 0.0
    private var compGainCurrent: Double = 1.0
    private var limiterGain: Double = 1.0
    // Click-free 12 ms linear fade-in ramp after a CoreAudio Tap restart / resetStates()
    private var tapFadeInGain: Double = 1.0
    private var pendingTapFadeInStep: Double = 1.0 / 576.0
    private var activeTapFadeInStep: Double = 1.0 / 576.0

    // Live metering + Gain Reduction / Clipping
    private var peakLock = os_unfair_lock()
    private var _inputPeakL: Float = 0
    private var _inputPeakR: Float = 0
    private var _outputPeakL: Float = 0
    private var _outputPeakR: Float = 0
    private var _minLimiterGain: Float = 1.0
    private var _didClip: Bool = false
    private var _truePeak: Float = 0
    private var _kEnergySum: Double = 0
    private var _kSampleCount: Int = 0
    private var _corrLR: Double = 0
    private var _corrL2: Double = 0
    private var _corrR2: Double = 0

    init() {
        pendingCoeffs = .allocate(capacity: Self.maxBands)
        activeCoeffs = .allocate(capacity: Self.maxBands)
        pendingMasks = .allocate(capacity: Self.maxBands)
        activeMasks = .allocate(capacity: Self.maxBands)
        pendingDynConfigs = .allocate(capacity: Self.maxBands)
        activeDynConfigs = .allocate(capacity: Self.maxBands)
        dynStates = .allocate(capacity: Self.maxBands)
        states = .allocate(capacity: Self.maxBands)
        pendingExtraCoeffs = .allocate(capacity: Self.maxExtraStages)
        activeExtraCoeffs = .allocate(capacity: Self.maxExtraStages)
        extraStates = .allocate(capacity: Self.maxExtraStages)
        cfDelayL = .allocate(capacity: Self.crossfeedDelayCap)
        cfDelayR = .allocate(capacity: Self.crossfeedDelayCap)
        spErL = .allocate(capacity: Self.spatialRingCap)
        spErR = .allocate(capacity: Self.spatialRingCap)
        fdn0 = .allocate(capacity: Self.spatialRingCap)
        fdn1 = .allocate(capacity: Self.spatialRingCap)
        fdn2 = .allocate(capacity: Self.spatialRingCap)
        fdn3 = .allocate(capacity: Self.spatialRingCap)
        fftRing = .allocate(capacity: Self.fftRingSize)
        fftBlockScratch = .allocate(capacity: Self.fftBlockScratchCap)
        preFFTRing = .allocate(capacity: Self.fftRingSize)
        preFFTBlockScratch = .allocate(capacity: Self.fftBlockScratchCap)
        scopeRingL = .allocate(capacity: Self.scopeSize)
        scopeRingR = .allocate(capacity: Self.scopeSize)

        pendingCoeffs.initialize(repeating: .identity)
        activeCoeffs.initialize(repeating: .identity)
        pendingMasks.initialize(repeating: 0)
        activeMasks.initialize(repeating: 0)
        pendingDynConfigs.initialize(repeating: DynamicStageConfig())
        activeDynConfigs.initialize(repeating: DynamicStageConfig())
        dynStates.initialize(repeating: DynamicStageState())
        states.initialize(repeating: StereoBiquadState())
        pendingExtraCoeffs.initialize(repeating: .identity, count: Self.maxExtraStages)
        activeExtraCoeffs.initialize(repeating: .identity, count: Self.maxExtraStages)
        extraStates.initialize(repeating: StereoBiquadState(), count: Self.maxExtraStages)
        cfDelayL.initialize(repeating: 0)
        cfDelayR.initialize(repeating: 0)
        spErL.initialize(repeating: 0)
        spErR.initialize(repeating: 0)
        fdn0.initialize(repeating: 0)
        fdn1.initialize(repeating: 0)
        fdn2.initialize(repeating: 0)
        fdn3.initialize(repeating: 0)
        fftRing.initialize(repeating: 0)
        fftBlockScratch.initialize(repeating: 0)
        preFFTRing.initialize(repeating: 0)
        preFFTBlockScratch.initialize(repeating: 0)
        scopeRingL.initialize(repeating: 0, count: Self.scopeSize)
        scopeRingR.initialize(repeating: 0, count: Self.scopeSize)
    }

    deinit {
        scopeRingL.deallocate()
        scopeRingR.deallocate()
        pendingCoeffs.deallocate()
        activeCoeffs.deallocate()
        pendingMasks.deallocate()
        activeMasks.deallocate()
        pendingDynConfigs.deallocate()
        activeDynConfigs.deallocate()
        dynStates.deallocate()
        states.deallocate()
        pendingExtraCoeffs.deallocate()
        activeExtraCoeffs.deallocate()
        extraStates.deallocate()
        cfDelayL.deallocate()
        cfDelayR.deallocate()
        spErL.deallocate()
        spErR.deallocate()
        fdn0.deallocate()
        fdn1.deallocate()
        fdn2.deallocate()
        fdn3.deallocate()
        fftRing.deallocate()
        fftBlockScratch.deallocate()
        preFFTRing.deallocate()
        preFFTBlockScratch.deallocate()
    }

    func setScopeCaptureEnabled(_ enabled: Bool) {
        os_unfair_lock_lock(&scopeLock)
        captureScopeEnabled = enabled
        os_unfair_lock_unlock(&scopeLock)
    }

    func snapshotScopeSamples(intoL destL: inout [Float], intoR destR: inout [Float]) -> Bool {
        if destL.count != Self.scopeSize { destL = [Float](repeating: 0, count: Self.scopeSize) }
        if destR.count != Self.scopeSize { destR = [Float](repeating: 0, count: Self.scopeSize) }
        os_unfair_lock_lock(&scopeLock)
        let enabled = captureScopeEnabled
        let wIdx = scopeWriteIdx
        if enabled {
            let tail = Self.scopeSize - wIdx
            destL.withUnsafeMutableBufferPointer { dst in
                dst.baseAddress!.update(from: scopeRingL.advanced(by: wIdx), count: tail)
                if wIdx > 0 { dst.baseAddress!.advanced(by: tail).update(from: scopeRingL, count: wIdx) }
            }
            destR.withUnsafeMutableBufferPointer { dst in
                dst.baseAddress!.update(from: scopeRingR.advanced(by: wIdx), count: tail)
                if wIdx > 0 { dst.baseAddress!.advanced(by: tail).update(from: scopeRingR, count: wIdx) }
            }
        }
        os_unfair_lock_unlock(&scopeLock)
        return enabled
    }

    func setFFTCaptureEnabled(_ enabled: Bool, preEQEnabled: Bool = false) {
        os_unfair_lock_lock(&fftLock)
        captureFFTEnabled = enabled
        capturePreFFTEnabled = enabled && preEQEnabled
        os_unfair_lock_unlock(&fftLock)

        os_unfair_lock_lock(&lock)
        pendingCaptureFFT = enabled
        pendingCapturePreFFT = enabled && preEQEnabled
        hasPendingUpdate = true
        os_unfair_lock_unlock(&lock)
    }

    func snapshotFFTSamples(into dest: inout [Float]) -> Bool {
        if dest.count != Self.fftRingSize {
            dest = [Float](repeating: 0, count: Self.fftRingSize)
        }
        os_unfair_lock_lock(&fftLock)
        let enabled = captureFFTEnabled
        let wIdx = fftWriteIdx
        if enabled {
            let tailCount = Self.fftRingSize - wIdx
            dest.withUnsafeMutableBufferPointer { dst in
                dst.baseAddress!.update(from: fftRing.baseAddress!.advanced(by: wIdx), count: tailCount)
                if wIdx > 0 {
                    dst.baseAddress!.advanced(by: tailCount).update(from: fftRing.baseAddress!, count: wIdx)
                }
            }
        }
        os_unfair_lock_unlock(&fftLock)
        return enabled
    }

    func snapshotPreFFTSamples(into dest: inout [Float]) -> Bool {
        if dest.count != Self.fftRingSize {
            dest = [Float](repeating: 0, count: Self.fftRingSize)
        }
        os_unfair_lock_lock(&fftLock)
        let enabled = capturePreFFTEnabled
        let wIdx = fftWriteIdx
        if enabled {
            let tailCount = Self.fftRingSize - wIdx
            dest.withUnsafeMutableBufferPointer { dst in
                dst.baseAddress!.update(from: preFFTRing.baseAddress!.advanced(by: wIdx), count: tailCount)
                if wIdx > 0 {
                    dst.baseAddress!.advanced(by: tailCount).update(from: preFFTRing.baseAddress!, count: wIdx)
                }
            }
        }
        os_unfair_lock_unlock(&fftLock)
        return enabled
    }

    func updateParameters(
        peqEnabled: Bool,
        preampDB: Double,
        bands: [PEQBand],
        soloBandID: UUID?,
        loudnessTrimDB: Double,
        loudnessEnabled: Bool,
        nightModeEnabled: Bool = false,
        crossfeedMode: CrossfeedMode,
        balance: Double,
        mono: Bool,
        channelSwap: Bool,
        monoMakerEnabled: Bool = false,
        monoMakerCutoffHz: Double = 100.0,
        polarityMode: PolarityInvertMode = .off,
        ditherMode: TPDFDitherMode = .off,
        msebEnabled: Bool = false,
        msebSettings: MSEBSettings = .neutral,
        iso226Enabled: Bool = false,
        iso226LevelPhon: Double = ISO226LoudnessContour.referencePhon,
        roomCondition: RoomCondition = .neutral,
        aaFilterMode: AntialiasingFilterMode = .off,
        limiterCeilingMode: LimiterCeilingMode = .db05,
        deEsserAmount: Double = 0.0,
        subBassExciterAmount: Double = 0.0,
        tiltEQDB: Double = 0.0,
        imagerLowWidth: Double = 1.0,
        imagerMidWidth: Double = 1.0,
        imagerHighWidth: Double = 1.0,
        transientAttack: Double = 0.0,
        transientSustain: Double = 0.0,
        loudnessTargetLUFS: LoudnessTargetLUFS = .db14,
        stereoWidth: Double,
        tubeWarmth: Double,
        spatialMode: SpatialAudioMode,
        spatialDepth: Double,
        spatialRoomSize: Double,
        spatialWidth: Double,
        spatialDecay: Double,
        spatialBrightness: Double,
        spatialVocalFocus: Double,
        toneBassDB: Double,
        toneTrebleDB: Double,
        sampleRate: Double
    ) {
        let sr = max(sampleRate, 8_000)
        let attack = exp(-1.0 / (0.010 * sr))
        let release = exp(-1.0 / (0.200 * sr))
        let limRelease = exp(-1.0 / (0.060 * sr))
        let enabledBands = bands.filter(\.enabled)

        var stageCoeffs: [(BiquadCoefficients, UInt8, DynamicStageConfig)] = []
        stageCoeffs.reserveCapacity(Self.maxBands)
        var anyDynamic = false
        for band in enabledBands {
            let c = BiquadCoefficients.compute(band: band, sampleRate: sr)
            let stages = band.stageCount
            let mode = band.channel.dspMode

            var dynCfg = DynamicStageConfig()
            if band.isDynamic && stages == 1 {
                anyDynamic = true
                let f0 = min(max(band.frequency, 20), sr * 0.49)
                let w0 = 2.0 * Double.pi * f0 / sr
                let qSafe = max(band.q, 0.1)
                let fType: UInt8
                switch band.type {
                case .lowShelf: fType = 1
                case .highShelf: fType = 2
                default: fType = 0
                }
                dynCfg = DynamicStageConfig(
                    isDynamic: true,
                    filterType: fType,
                    baseGainDB: band.gain,
                    dynRangeDB: band.dynamicRangeDB,
                    threshDB: band.dynamicThresholdDB,
                    cosW0: cos(w0),
                    sinW0: sin(w0),
                    alpha: sin(w0) / (2.0 * qSafe),
                    detCoeffs: BiquadCoefficients.computeBandPass(frequency: f0, q: max(0.7, min(qSafe, 3.0)), sampleRate: sr)
                )
            }

            for _ in 0..<stages {
                guard stageCoeffs.count < Self.maxBands else { break }
                stageCoeffs.append((c, mode, dynCfg))
            }
        }
        let count = stageCoeffs.count

        // Solo Band audition uses a narrow band-pass centered on the selected band
        var soloActive = false
        var soloCoeffs: BiquadCoefficients = .identity
        var soloMask: UInt8 = 0
        if let soloID = soloBandID, let target = bands.first(where: { $0.id == soloID }) {
            soloActive = true
            let listenQ = max(target.q, 1.2)
            soloCoeffs = BiquadCoefficients.computeBandPass(frequency: target.frequency, q: listenQ, sampleRate: sr)
            soloMask = target.channel.dspMode
        }

        let cf = crossfeedMode.parameters
        let cfLPAlpha = 1.0 - exp(-2.0 * Double.pi * cf.cutoffHz / sr)
        let cfDelaySamples = max(1, min(Self.crossfeedDelayCap - 1, Int(round(cf.delayMs * 0.001 * sr))))
        let cfNorm = 1.0 / (1.0 + cf.feedLinear * 0.65)

        let sp = spatialMode.parameters
        let depthClamped = min(max(spatialDepth, 0.0), 1.0)
        let roomClamped = min(max(spatialRoomSize, 0.5), 2.0)
        let widthClamped = min(max(spatialWidth, 0.0), 1.0)
        let decayClamped = min(max(spatialDecay, 0.0), 1.0)
        let brightClamped = min(max(spatialBrightness, 0.0), 1.0)
        let vocalClamped = min(max(spatialVocalFocus, 0.0), 1.0)

        let spMix = sp.baseMix * depthClamped
        // Wall & FDN damping smoothly spans Warm (2 kHz) -> Bright (10.5 kHz) biased by mode
        let brightScale = 0.42 + brightClamped * 1.15
        let wallHz = min(max(sp.wallCutoffHz * brightScale, 1_800), sr * 0.42)
        let dampHz = min(max(sp.dampCutoffHz * brightScale, 1_400), sr * 0.40)
        let spWallAlpha = 1.0 - exp(-2.0 * Double.pi * wallHz / sr)
        let spDampAlpha = 1.0 - exp(-2.0 * Double.pi * dampHz / sr)

        // Decay scales both FDN feedback (capped < 0.90 for guaranteed stability) and tail level
        let decayMult = 0.25 + decayClamped * 1.35
        let tunedFeedback = min(0.89, sp.fdnFeedback * (0.45 + decayClamped * 0.85))
        let tunedFDNGain = sp.fdnGain * decayMult

        // Stage Width scales side projection independently of reverb
        let tunedWidthBoost = 1.0 + (sp.widthBoost - 1.0) * (widthClamped / 0.65)

        let totalDelayScale = sp.delayScale * roomClamped
        let msToSamples: (Double) -> Int = { ms in
            max(16, min(Self.spatialRingCap - 16, Int(round(ms * totalDelayScale * 0.001 * sr))))
        }

        let bassOn = abs(toneBassDB) > 0.05
        let bassCoeffs = bassOn
            ? BiquadCoefficients.compute(band: PEQBand(type: .lowShelf, frequency: 105, gain: toneBassDB, q: 0.71), sampleRate: sr)
            : .identity
        let trebleOn = abs(toneTrebleDB) > 0.05
        let trebleCoeffs = trebleOn
            ? BiquadCoefficients.compute(band: PEQBand(type: .highShelf, frequency: 8500, gain: toneTrebleDB, q: 0.71), sampleRate: sr)
            : .identity

        os_unfair_lock_lock(&lock)
        for i in 0..<count {
            pendingCoeffs[i] = stageCoeffs[i].0
            pendingMasks[i] = stageCoeffs[i].1
            pendingDynConfigs[i] = stageCoeffs[i].2
        }
        pendingBandCount = count
        pendingHasDynamic = anyDynamic
        pendingPEQEnabled = peqEnabled
        pendingSoloActive = soloActive
        pendingSoloCoeffs = soloCoeffs
        pendingSoloMask = soloMask
        pendingPreampLinear = pow(10.0, (preampDB + loudnessTrimDB) / 20.0)
        pendingLoudnessEnabled = loudnessEnabled
        pendingNightModeEnabled = nightModeEnabled
        pendingCrossfeedFeed = cf.feedLinear
        pendingCrossfeedLPAlpha = cfLPAlpha
        pendingCrossfeedDelaySamples = cfDelaySamples
        pendingCrossfeedNorm = cfNorm
        pendingBalance = min(max(balance, -1.0), 1.0)
        pendingMono = mono
        pendingChannelSwap = channelSwap
        pendingStereoWidth = min(max(stereoWidth, 0.5), 1.5)
        pendingTubeWarmth = min(max(tubeWarmth, 0.0), 1.0)
        pendingSpatialMix = spMix
        pendingSpatialEarlyGain = sp.earlyGain
        pendingSpatialFDNGain = tunedFDNGain
        pendingSpatialFDNFeedback = tunedFeedback
        pendingSpatialWallAlpha = spWallAlpha
        pendingSpatialDampAlpha = spDampAlpha
        pendingSpatialWidthBoost = tunedWidthBoost
        pendingSpatialVocalFocus = vocalClamped
        pendingEr1L = msToSamples(7.3)
        pendingEr1R = msToSamples(8.9)
        pendingEr2L = msToSamples(13.7)
        pendingEr2R = msToSamples(15.6)
        pendingEr3L = msToSamples(21.4)
        pendingEr3R = msToSamples(24.1)
        pendingFdnD0 = msToSamples(29.3)
        pendingFdnD1 = msToSamples(37.1)
        pendingFdnD2 = msToSamples(43.9)
        pendingFdnD3 = msToSamples(53.3)
        pendingBassActive = bassOn
        pendingBassCoeffs = bassCoeffs
        pendingTrebleActive = trebleOn
        pendingTrebleCoeffs = trebleCoeffs
        pendingAttackCoeff = attack
        pendingReleaseCoeff = release
        pendingLimReleaseCoeff = limRelease
        pendingMonoMakerEnabled = monoMakerEnabled
        let mmCutoff = min(max(monoMakerCutoffHz, 60.0), 150.0)
        pendingMonoMakerAlpha = 1.0 - exp(-2.0 * Double.pi * mmCutoff / sr)
        switch polarityMode {
        case .off: pendingPolarityMode = 0
        case .both: pendingPolarityMode = 3
        case .left: pendingPolarityMode = 1
        case .right: pendingPolarityMode = 2
        }
        pendingDitherAmplitude = ditherMode.lsbAmplitude
        let kCoeffs = AudiophileMeterMath.kWeightingCoeffs(sampleRate: sr)
        pendingKS1 = kCoeffs.stage1
        pendingKS2 = kCoeffs.stage2

        // Compile HiBy-style MSEB (10 perceptual sliders) + ISO 226 Loudness Contour + Low-Pass Antialiasing Filter
        var extraCount = 0
        var extraPreamp = 1.0
        if msebEnabled && !msebSettings.isNeutral {
            let compiled = msebSettings.compile(sampleRate: sr)
            extraPreamp *= compiled.preampLinear
            for c in compiled.stages where extraCount < Self.maxExtraStages {
                pendingExtraCoeffs[extraCount] = c
                extraCount += 1
            }
        }
        if iso226Enabled {
            let iso = ISO226LoudnessContour.compile(levelPhon: iso226LevelPhon, sampleRate: sr)
            extraPreamp *= iso.preampLinear
            for c in iso.stages where extraCount < Self.maxExtraStages {
                pendingExtraCoeffs[extraCount] = c
                extraCount += 1
            }
        }
        if roomCondition != .neutral {
            let room = roomCondition.compile(sampleRate: sr)
            extraPreamp *= room.preampLinear
            for c in room.stages where extraCount < Self.maxExtraStages {
                pendingExtraCoeffs[extraCount] = c
                extraCount += 1
            }
        }
        if abs(tiltEQDB) > 0.05 {
            let tilt = TiltEQCompiler.compile(tiltDB: tiltEQDB, sampleRate: sr)
            extraPreamp *= tilt.preampLinear
            for c in tilt.stages where extraCount < Self.maxExtraStages {
                pendingExtraCoeffs[extraCount] = c
                extraCount += 1
            }
        }
        for c in aaFilterMode.biquadStages(sampleRate: sr) where extraCount < Self.maxExtraStages {
            pendingExtraCoeffs[extraCount] = c
            extraCount += 1
        }
        pendingExtraCount = extraCount
        pendingExtraPreamp = extraPreamp

        pendingLimiterCeiling = limiterCeilingMode.linearCeiling

        let deAmt = min(max(deEsserAmount.isFinite ? deEsserAmount : 0.0, 0.0), 1.0)
        pendingDeEsserAmount = deAmt
        pendingDeEssDetCoeffs = BiquadCoefficients.computeBandPass(frequency: min(6_500.0, sr * 0.42), q: 2.0, sampleRate: sr)
        pendingDeEssAttack = exp(-1.0 / (0.0015 * sr))
        pendingDeEssRelease = exp(-1.0 / (0.060 * sr))
        pendingDeEssSplitAlpha = 1.0 - exp(-2.0 * Double.pi * min(4_200.0, sr * 0.40) / sr)

        let exAmt = min(max(subBassExciterAmount.isFinite ? subBassExciterAmount : 0.0, 0.0), 1.0)
        pendingExciterAmount = exAmt
        pendingExciterLPAlpha = 1.0 - exp(-2.0 * Double.pi * 95.0 / sr)
        pendingExciterBPAlpha = 1.0 - exp(-2.0 * Double.pi * 260.0 / sr)

        pendingImagerLow = min(max(imagerLowWidth.isFinite ? imagerLowWidth : 1.0, 0.0), 2.0)
        pendingImagerMid = min(max(imagerMidWidth.isFinite ? imagerMidWidth : 1.0, 0.0), 2.0)
        pendingImagerHigh = min(max(imagerHighWidth.isFinite ? imagerHighWidth : 1.0, 0.0), 2.0)
        pendingImagerLoAlpha = 1.0 - exp(-2.0 * Double.pi * 220.0 / sr)
        pendingImagerHiAlpha = 1.0 - exp(-2.0 * Double.pi * min(3_200.0, sr * 0.40) / sr)

        pendingTransientAtk = min(max(transientAttack.isFinite ? transientAttack : 0.0, -1.0), 1.0)
        pendingTransientSus = min(max(transientSustain.isFinite ? transientSustain : 0.0, -1.0), 1.0)
        pendingTrFastAtk = 1.0 - exp(-1.0 / (0.002 * sr))
        pendingTrFastRel = 1.0 - exp(-1.0 / (0.035 * sr))
        pendingTrSlowAtk = 1.0 - exp(-1.0 / (0.025 * sr))
        pendingTrSlowRel = 1.0 - exp(-1.0 / (0.180 * sr))

        pendingLoudnessTargetOffset = loudnessTargetLUFS.makeupOffsetLinear
        pendingTapFadeInStep = 1.0 / max(1.0, 0.012 * sr)

        hasPendingUpdate = true
        os_unfair_lock_unlock(&lock)
    }

    func resetStates() {
        os_unfair_lock_lock(&lock)
        for i in 0..<Self.maxBands {
            states[i] = StereoBiquadState()
            dynStates[i] = DynamicStageState()
        }
        for i in 0..<Self.maxExtraStages {
            extraStates[i] = StereoBiquadState()
        }
        soloState = StereoBiquadState()
        firEngine.resetStates()
        bassState = StereoBiquadState()
        trebleState = StereoBiquadState()
        for i in 0..<Self.crossfeedDelayCap { cfDelayL[i] = 0; cfDelayR[i] = 0 }
        cfDelayIdx = 0
        cfLpL = 0
        cfLpR = 0
        for i in 0..<Self.spatialRingCap {
            spErL[i] = 0; spErR[i] = 0
            fdn0[i] = 0; fdn1[i] = 0; fdn2[i] = 0; fdn3[i] = 0
        }
        spWriteIdx = 0
        spErLpL = 0; spErLpR = 0
        fdnLp0 = 0; fdnLp1 = 0; fdnLp2 = 0; fdnLp3 = 0
        smoothedSpatialMix = 0
        dcPrevInL = 0
        dcPrevOutL = 0
        dcPrevInR = 0
        dcPrevOutR = 0
        deEssDetState = StereoBiquadState()
        deEssEnv = 0
        deEssGain = 1.0
        deEssHpStateL = 0
        deEssHpStateR = 0
        excSubLpL = 0
        excSubLpR = 0
        excHarmLpL = 0
        excHarmLpR = 0
        excDcPrevInL = 0
        excDcPrevOutL = 0
        excDcPrevInR = 0
        excDcPrevOutR = 0
        imgLoStateL = 0; imgLoStateR = 0
        imgHiStateL = 0; imgHiStateR = 0
        trFastEnv = 0; trSlowEnv = 0
        monoMakerLpState = 0
        k1StateL = StereoBiquadState()
        k2StateL = StereoBiquadState()
        tpPrevL0 = 0; tpPrevL1 = 0; tpPrevL2 = 0
        tpPrevR0 = 0; tpPrevR1 = 0; tpPrevR2 = 0
        compEnvelope = 0
        compGainCurrent = 1.0
        limiterGain = 1.0
        tapFadeInGain = 0.0
        os_unfair_lock_unlock(&lock)
    }

    func consumePeaks() -> (
        inL: Float, inR: Float, outL: Float, outR: Float,
        minLimGain: Float, didClip: Bool,
        truePeak: Float, kEnergySum: Double, kSampleCount: Int,
        corrLR: Double, corrL2: Double, corrR2: Double
    ) {
        os_unfair_lock_lock(&peakLock)
        let res = (
            _inputPeakL, _inputPeakR, _outputPeakL, _outputPeakR,
            _minLimiterGain, _didClip,
            _truePeak, _kEnergySum, _kSampleCount,
            _corrLR, _corrL2, _corrR2
        )
        _inputPeakL = 0
        _inputPeakR = 0
        _outputPeakL = 0
        _outputPeakR = 0
        _minLimiterGain = 1.0
        _didClip = false
        _truePeak = 0
        _kEnergySum = 0
        _kSampleCount = 0
        _corrLR = 0
        _corrL2 = 0
        _corrR2 = 0
        os_unfair_lock_unlock(&peakLock)
        return res
    }

    func process(input: UnsafePointer<AudioBufferList>, output: UnsafeMutablePointer<AudioBufferList>) {
        if os_unfair_lock_trylock(&lock) {
            if hasPendingUpdate {
                if pendingBandCount != activeBandCount {
                    for i in 0..<Self.maxBands {
                        states[i] = StereoBiquadState()
                        dynStates[i] = DynamicStageState()
                    }
                }
                for i in 0..<pendingBandCount {
                    activeCoeffs[i] = pendingCoeffs[i]
                    activeMasks[i] = pendingMasks[i]
                    activeDynConfigs[i] = pendingDynConfigs[i]
                }
                activeBandCount = pendingBandCount
                activeHasDynamic = pendingHasDynamic
                activePEQEnabled = pendingPEQEnabled
                activeSoloActive = pendingSoloActive
                activeSoloCoeffs = pendingSoloCoeffs
                activeSoloMask = pendingSoloMask
                activePreampLinear = pendingPreampLinear
                activeLoudnessEnabled = pendingLoudnessEnabled
                activeNightModeEnabled = pendingNightModeEnabled
                activeCrossfeedFeed = pendingCrossfeedFeed
                activeCrossfeedLPAlpha = pendingCrossfeedLPAlpha
                activeCrossfeedDelaySamples = pendingCrossfeedDelaySamples
                activeCrossfeedNorm = pendingCrossfeedNorm
                activeBalance = pendingBalance
                activeMono = pendingMono
                activeChannelSwap = pendingChannelSwap
                activeStereoWidth = pendingStereoWidth
                activeTubeWarmth = pendingTubeWarmth
                activeSpatialMix = pendingSpatialMix
                activeSpatialEarlyGain = pendingSpatialEarlyGain
                activeSpatialFDNGain = pendingSpatialFDNGain
                activeSpatialFDNFeedback = pendingSpatialFDNFeedback
                activeSpatialWallAlpha = pendingSpatialWallAlpha
                activeSpatialDampAlpha = pendingSpatialDampAlpha
                activeSpatialWidthBoost = pendingSpatialWidthBoost
                activeSpatialVocalFocus = pendingSpatialVocalFocus
                activeEr1L = pendingEr1L; activeEr1R = pendingEr1R
                activeEr2L = pendingEr2L; activeEr2R = pendingEr2R
                activeEr3L = pendingEr3L; activeEr3R = pendingEr3R
                activeFdnD0 = pendingFdnD0; activeFdnD1 = pendingFdnD1
                activeFdnD2 = pendingFdnD2; activeFdnD3 = pendingFdnD3
                activeBassActive = pendingBassActive
                activeBassCoeffs = pendingBassCoeffs
                activeTrebleActive = pendingTrebleActive
                activeTrebleCoeffs = pendingTrebleCoeffs
                activeAttackCoeff = pendingAttackCoeff
                activeReleaseCoeff = pendingReleaseCoeff
                activeLimReleaseCoeff = pendingLimReleaseCoeff
                activeMonoMakerEnabled = pendingMonoMakerEnabled
                activeMonoMakerAlpha = pendingMonoMakerAlpha
                activePolarityMode = pendingPolarityMode
                activeDitherAmplitude = pendingDitherAmplitude
                activeKS1 = pendingKS1
                activeKS2 = pendingKS2
                if pendingExtraCount != activeExtraCount {
                    for i in 0..<Self.maxExtraStages { extraStates[i] = StereoBiquadState() }
                }
                for i in 0..<pendingExtraCount {
                    activeExtraCoeffs[i] = pendingExtraCoeffs[i]
                }
                activeExtraCount = pendingExtraCount
                activeExtraPreamp = pendingExtraPreamp
                activeLimiterCeiling = pendingLimiterCeiling
                activeDeEsserAmount = pendingDeEsserAmount
                activeDeEssDetCoeffs = pendingDeEssDetCoeffs
                activeDeEssAttack = pendingDeEssAttack
                activeDeEssRelease = pendingDeEssRelease
                activeDeEssSplitAlpha = pendingDeEssSplitAlpha
                activeExciterAmount = pendingExciterAmount
                activeExciterLPAlpha = pendingExciterLPAlpha
                activeExciterBPAlpha = pendingExciterBPAlpha
                activeImagerLow = pendingImagerLow
                activeImagerMid = pendingImagerMid
                activeImagerHigh = pendingImagerHigh
                activeImagerLoAlpha = pendingImagerLoAlpha
                activeImagerHiAlpha = pendingImagerHiAlpha
                activeTransientAtk = pendingTransientAtk
                activeTransientSus = pendingTransientSus
                activeTrFastAtk = pendingTrFastAtk
                activeTrFastRel = pendingTrFastRel
                activeTrSlowAtk = pendingTrSlowAtk
                activeTrSlowRel = pendingTrSlowRel
                activeLoudnessTargetOffset = pendingLoudnessTargetOffset
                activeTapFadeInStep = pendingTapFadeInStep
                activeCaptureFFT = pendingCaptureFFT
                activeCapturePreFFT = pendingCapturePreFFT
                hasPendingUpdate = false
            }
            os_unfair_lock_unlock(&lock)
        }

        let inBuffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        let outBuffers = UnsafeMutableAudioBufferListPointer(output)

        guard let firstOut = outBuffers.first, let firstOutData = firstOut.mData else { return }
        let outIsInterleaved = (outBuffers.count == 1 && firstOut.mNumberChannels >= 2)
        let outChannels = Int(firstOut.mNumberChannels)
        let outFrameCount = outIsInterleaved
            ? Int(firstOut.mDataByteSize) / (MemoryLayout<Float>.size * max(outChannels, 1))
            : Int(firstOut.mDataByteSize) / MemoryLayout<Float>.size

        guard outFrameCount > 0 else { return }

        // Pick the CoreAudio Process Tap buffer safely: if the output subdevice also has an input stream
        // (e.g. AirPods / USB DAC with mic), the tap stereo mixdown is appended as the LAST buffer.
        let tapInBuf: AudioBuffer
        if inBuffers.count > 1, let lastIn = inBuffers.last, lastIn.mNumberChannels >= 2, lastIn.mData != nil {
            tapInBuf = lastIn
        } else if let firstIn = inBuffers.first, firstIn.mData != nil {
            tapInBuf = firstIn
        } else {
            for buf in outBuffers {
                if let ptr = buf.mData { memset(ptr, 0, Int(buf.mDataByteSize)) }
            }
            return
        }

        let tapInData = tapInBuf.mData!
        let inIsInterleaved = (tapInBuf.mNumberChannels >= 2)
        let inChannels = Int(tapInBuf.mNumberChannels)
        let inFrameCount = inIsInterleaved
            ? Int(tapInBuf.mDataByteSize) / (MemoryLayout<Float>.size * max(inChannels, 1))
            : Int(tapInBuf.mDataByteSize) / MemoryLayout<Float>.size

        let frames = min(inFrameCount, outFrameCount)
        let inPtr0 = tapInData.assumingMemoryBound(to: Float.self)
        let inPtr1: UnsafeMutablePointer<Float>? = (!inIsInterleaved && inBuffers.count > 1)
            ? inBuffers[1].mData?.assumingMemoryBound(to: Float.self)
            : nil

        let outPtr0 = firstOutData.assumingMemoryBound(to: Float.self)
        let outPtr1: UnsafeMutablePointer<Float>? = (!outIsInterleaved && outBuffers.count > 1)
            ? outBuffers[1].mData?.assumingMemoryBound(to: Float.self)
            : nil

        let peqEnabled = activePEQEnabled
        let soloActive = activeSoloActive
        let soloC = activeSoloCoeffs
        let soloMask = activeSoloMask
        let targetPreamp = peqEnabled ? activePreampLinear : 1.0
        let bandCount = (peqEnabled && !soloActive) ? activeBandCount : 0
        let hasAnyDynamic = activeHasDynamic
        let firActive = firEngine.applyPendingIRIfNeeded()
        let loudnessEnabled = activeLoudnessEnabled
        let nightModeEnabled = activeNightModeEnabled
        let cfFeed = activeCrossfeedFeed
        let cfAlpha = activeCrossfeedLPAlpha
        let cfDelay = activeCrossfeedDelaySamples
        let cfNorm = activeCrossfeedNorm
        let targetBalance = activeBalance
        let monoEnabled = activeMono
        let channelSwapEnabled = activeChannelSwap
        let monoMakerOn = activeMonoMakerEnabled
        let monoMakerAlpha = activeMonoMakerAlpha
        let polarityMode = activePolarityMode
        let ditherAmp = activeDitherAmplitude
        let ks1 = activeKS1
        let ks2 = activeKS2
        let extraCount = activeExtraCount
        let extraPreamp = activeExtraPreamp
        var blockTruePeak: Double = 0
        var blockKEnergy: Double = 0
        var blockCorrLR: Double = 0
        var blockCorrL2: Double = 0
        var blockCorrR2: Double = 0
        let targetWidth = activeStereoWidth
        let targetTube = activeTubeWarmth
        let targetSpatialMix = activeSpatialMix
        let spEarlyGain = activeSpatialEarlyGain
        let spFDNGain = activeSpatialFDNGain
        let spFDNFb = activeSpatialFDNFeedback
        let spWallAlpha = activeSpatialWallAlpha
        let spDampAlpha = activeSpatialDampAlpha
        let spWidthBoost = activeSpatialWidthBoost
        let spVocalFocus = activeSpatialVocalFocus
        let er1L = activeEr1L, er1R = activeEr1R
        let er2L = activeEr2L, er2R = activeEr2R
        let er3L = activeEr3L, er3R = activeEr3R
        let fdnD0 = activeFdnD0, fdnD1 = activeFdnD1
        let fdnD2 = activeFdnD2, fdnD3 = activeFdnD3
        let spMask = Self.spatialRingMask
        let bassOn = activeBassActive
        let bassC = activeBassCoeffs
        let trebleOn = activeTrebleActive
        let trebleC = activeTrebleCoeffs
        let attackCoeff = activeAttackCoeff
        let releaseCoeff = activeReleaseCoeff
        let limReleaseCoeff = activeLimReleaseCoeff
        let limOneMinusRelease = 1.0 - limReleaseCoeff
        let makeup = makeupLinear

        // Hoist loop-invariant constants & raw base pointers out of the 48kHz per-sample loop
        let haasTap = max(12, min(64, er1L / 10))
        let roomFeedMidScale = 1.0 - spVocalFocus * 0.62
        let vocalBoostFactor = spVocalFocus * 0.14
        let widthBoostDelta = spWidthBoost - 1.0

        let coeffsBase = activeCoeffs.baseAddress!
        let masksBase = activeMasks.baseAddress!
        let dynCfgBase = activeDynConfigs.baseAddress!
        let dynStBase = dynStates.baseAddress!
        let statesBase = states.baseAddress!
        let cfDelayLBase = cfDelayL.baseAddress!
        let cfDelayRBase = cfDelayR.baseAddress!
        let spErLBase = spErL.baseAddress!
        let spErRBase = spErR.baseAddress!
        let fdn0Base = fdn0.baseAddress!
        let fdn1Base = fdn1.baseAddress!
        let fdn2Base = fdn2.baseAddress!
        let fdn3Base = fdn3.baseAddress!

        let compThresholdDB = nightModeEnabled ? -26.0 : -20.0
        let compRatioSlope = nightModeEnabled ? (1.0 - (1.0 / 4.5)) : (1.0 - (1.0 / 3.5))
        let compKnee = nightModeEnabled ? 14.0 : 12.0
        let compHalfKnee = compKnee * 0.5
        let invTwoCompKnee = 1.0 / (2.0 * compKnee)
        let effectiveMakeup = (nightModeEnabled ? (makeup * 1.32) : makeup) * activeLoudnessTargetOffset
        let dynamicsEnabled = loudnessEnabled || nightModeEnabled
        let ceiling = activeLimiterCeiling
        let imgLoW = activeImagerLow, imgMidW = activeImagerMid, imgHiW = activeImagerHigh
        let imgActive = abs(imgLoW - 1.0) > 0.01 || abs(imgMidW - 1.0) > 0.01 || abs(imgHiW - 1.0) > 0.01
        let imgLoA = activeImagerLoAlpha, imgHiA = activeImagerHiAlpha
        let trAtkAmt = activeTransientAtk, trSusAmt = activeTransientSus
        let trActive = abs(trAtkAmt) > 0.01 || abs(trSusAmt) > 0.01
        let trFA = activeTrFastAtk, trFR = activeTrFastRel
        let trSA = activeTrSlowAtk, trSR = activeTrSlowRel
        let deEsserAmt = activeDeEsserAmount
        let deEsserOn = deEsserAmt >= 0.01
        let deEssThreshLin = deEsserOn ? pow(10.0, (-16.0 - deEsserAmt * 18.0) / 20.0) : 1.0
        let deEssInvSpan = 1.0 / max(deEssThreshLin * 3.0, 1e-5)
        let deEssMaxCutDB = -2.0 - deEsserAmt * 10.0
        let deEssLog2CutScale = deEssMaxCutDB * (3.321928094887362 / 20.0)
        let deEssC = activeDeEssDetCoeffs
        let deEssAtk = activeDeEssAttack
        let deEssRel = activeDeEssRelease
        let deEssAlpha = activeDeEssSplitAlpha
        var deEssTargetGain: Double = 1.0
        let exciterAmt = activeExciterAmount
        let exciterOn = exciterAmt >= 0.01
        let excDrive = 1.5 + exciterAmt * 2.2
        let excBlend = exciterAmt * 0.28
        let excLP = activeExciterLPAlpha
        let excBP = activeExciterBPAlpha
        let cfMask = Self.crossfeedDelayCap - 1

        var maxInL: Float = 0
        var maxInR: Float = 0
        var maxOutL: Float = 0
        var maxOutR: Float = 0
        var blockMinLimGainD: Double = 1.0
        var blockDidClip: Bool = false

        let shouldWriteFFT = activeCaptureFFT
        let shouldWritePreFFT = shouldWriteFFT && activeCapturePreFFT
        let fftCopyCount = shouldWriteFFT ? min(frames, Self.fftBlockScratchCap) : 0

        for i in 0..<frames {
            let rawL: Float
            let rawR: Float
            if inIsInterleaved {
                rawL = inPtr0[i * inChannels]
                rawR = inChannels > 1 ? inPtr0[i * inChannels + 1] : rawL
            } else {
                rawL = inPtr0[i]
                rawR = inPtr1 != nil ? inPtr1![i] : rawL
            }

            let absInL = abs(rawL)
            let absInR = abs(rawR)
            if absInL > maxInL { maxInL = absInL }
            if absInR > maxInR { maxInR = absInR }

            if i < fftCopyCount && shouldWritePreFFT {
                preFFTBlockScratch[i] = 0.5 * (rawL + rawR)
            }

            smoothedPreamp += (targetPreamp - smoothedPreamp) * 0.002

            var xL = Double(rawL) * smoothedPreamp
            var xR = Double(rawR) * smoothedPreamp

            // 1. 64-bit Parametric EQ biquad cascade (supports Stereo, L, R, Mid, Side + Dynamic EQ + Solo Band)
            if soloActive {
                switch soloMask {
                case 1: // Left
                    let yL = soloC.b0 * xL + soloState.z1L
                    soloState.z1L = soloC.b1 * xL - soloC.a1 * yL + soloState.z2L
                    soloState.z2L = soloC.b2 * xL - soloC.a2 * yL
                    xL = yL; xR = 0
                case 2: // Right
                    let yR = soloC.b0 * xR + soloState.z1R
                    soloState.z1R = soloC.b1 * xR - soloC.a1 * yR + soloState.z2R
                    soloState.z2R = soloC.b2 * xR - soloC.a2 * yR
                    xR = yR; xL = 0
                case 3: // Mid
                    let m = 0.5 * (xL + xR)
                    let yM = soloC.b0 * m + soloState.z1L
                    soloState.z1L = soloC.b1 * m - soloC.a1 * yM + soloState.z2L
                    soloState.z2L = soloC.b2 * m - soloC.a2 * yM
                    xL = yM; xR = yM
                case 4: // Side
                    let s = 0.5 * (xL - xR)
                    let yS = soloC.b0 * s + soloState.z1R
                    soloState.z1R = soloC.b1 * s - soloC.a1 * yS + soloState.z2R
                    soloState.z2R = soloC.b2 * s - soloC.a2 * yS
                    xL = yS; xR = -yS
                default: // Stereo
                    let yL = soloC.b0 * xL + soloState.z1L
                    soloState.z1L = soloC.b1 * xL - soloC.a1 * yL + soloState.z2L
                    soloState.z2L = soloC.b2 * xL - soloC.a2 * yL
                    xL = yL
                    let yR = soloC.b0 * xR + soloState.z1R
                    soloState.z1R = soloC.b1 * xR - soloC.a1 * yR + soloState.z2R
                    soloState.z2R = soloC.b2 * xR - soloC.a2 * yR
                    xR = yR
                }
            } else if bandCount > 0 {
                let updateDynThisSample = (i & 15) == 0
                for b in 0..<bandCount {
                    let mode = masksBase[b]
                    var c = coeffsBase[b]
                    let dCfg = dynCfgBase[b]

                    if hasAnyDynamic && dCfg.isDynamic {
                        var dst = dynStBase[b]
                        let scIn: Double
                        switch mode {
                        case 1: scIn = xL
                        case 2: scIn = xR
                        case 4: scIn = 0.5 * (xL - xR)
                        default: scIn = 0.5 * (xL + xR)
                        }
                        let dc = dCfg.detCoeffs
                        let scOut = dc.b0 * scIn + dst.detZ1
                        dst.detZ1 = dc.b1 * scIn - dc.a1 * scOut + dst.detZ2
                        dst.detZ2 = dc.b2 * scIn - dc.a2 * scOut
                        let scAbs = abs(scOut)
                        let envCoeff = scAbs > dst.env ? attackCoeff : releaseCoeff
                        dst.env = envCoeff * dst.env + (1.0 - envCoeff) * scAbs

                        if updateDynThisSample {
                            let envDB = 20.0 * log10(max(dst.env, 1e-6))
                            let overDB = envDB - dCfg.threshDB
                            let ratio = overDB <= 0 ? 0.0 : min(1.0, overDB / 18.0)
                            let targetOffset = dCfg.dynRangeDB * ratio
                            dst.currentOffsetDB += (targetOffset - dst.currentOffsetDB) * 0.25
                            // Skip expensive pow/sqrt RBJ recompute when envelope barely moved (< 0.02 dB)
                            if abs(dst.currentOffsetDB - dst.lastAppliedOffsetDB) >= 0.02 {
                                dst.lastAppliedOffsetDB = dst.currentOffsetDB
                                let effGain = min(max(dCfg.baseGainDB + dst.currentOffsetDB, -18.0), 18.0)
                                let A = pow(10.0, effGain / 40.0)
                                let rB0, rB1, rB2, rA0, rA1, rA2: Double
                                if dCfg.filterType == 0 {
                                    rB0 = 1.0 + dCfg.alpha * A; rB1 = -2.0 * dCfg.cosW0; rB2 = 1.0 - dCfg.alpha * A
                                    rA0 = 1.0 + dCfg.alpha / A; rA1 = -2.0 * dCfg.cosW0; rA2 = 1.0 - dCfg.alpha / A
                                } else if dCfg.filterType == 1 {
                                    let ts = 2.0 * sqrt(A) * dCfg.alpha
                                    rB0 = A * ((A + 1) - (A - 1) * dCfg.cosW0 + ts)
                                    rB1 = 2.0 * A * ((A - 1) - (A + 1) * dCfg.cosW0)
                                    rB2 = A * ((A + 1) - (A - 1) * dCfg.cosW0 - ts)
                                    rA0 = (A + 1) + (A - 1) * dCfg.cosW0 + ts
                                    rA1 = -2.0 * ((A - 1) + (A + 1) * dCfg.cosW0)
                                    rA2 = (A + 1) + (A - 1) * dCfg.cosW0 - ts
                                } else {
                                    let ts = 2.0 * sqrt(A) * dCfg.alpha
                                    rB0 = A * ((A + 1) + (A - 1) * dCfg.cosW0 + ts)
                                    rB1 = -2.0 * A * ((A - 1) + (A + 1) * dCfg.cosW0)
                                    rB2 = A * ((A + 1) + (A - 1) * dCfg.cosW0 - ts)
                                    rA0 = (A + 1) - (A - 1) * dCfg.cosW0 + ts
                                    rA1 = 2.0 * ((A - 1) - (A + 1) * dCfg.cosW0)
                                    rA2 = (A + 1) - (A - 1) * dCfg.cosW0 - ts
                                }
                                let invA0 = 1.0 / max(abs(rA0), 1e-12)
                                c = BiquadCoefficients(b0: rB0 * invA0, b1: rB1 * invA0, b2: rB2 * invA0, a1: rA1 * invA0, a2: rA2 * invA0)
                                coeffsBase[b] = c
                            }
                        }
                        dynStBase[b] = dst
                    }

                    var st = statesBase[b]
                    switch mode {
                    case 1: // Left only
                        let yL = c.b0 * xL + st.z1L
                        st.z1L = c.b1 * xL - c.a1 * yL + st.z2L
                        st.z2L = c.b2 * xL - c.a2 * yL
                        xL = yL
                    case 2: // Right only
                        let yR = c.b0 * xR + st.z1R
                        st.z1R = c.b1 * xR - c.a1 * yR + st.z2R
                        st.z2R = c.b2 * xR - c.a2 * yR
                        xR = yR
                    case 3: // Mid (Center)
                        let mid = 0.5 * (xL + xR)
                        let side = 0.5 * (xL - xR)
                        let yM = c.b0 * mid + st.z1L
                        st.z1L = c.b1 * mid - c.a1 * yM + st.z2L
                        st.z2L = c.b2 * mid - c.a2 * yM
                        xL = yM + side
                        xR = yM - side
                    case 4: // Side (Width)
                        let mid = 0.5 * (xL + xR)
                        let side = 0.5 * (xL - xR)
                        let yS = c.b0 * side + st.z1R
                        st.z1R = c.b1 * side - c.a1 * yS + st.z2R
                        st.z2R = c.b2 * side - c.a2 * yS
                        xL = mid + yS
                        xR = mid - yS
                    default: // Stereo (L+R)
                        let yL = c.b0 * xL + st.z1L
                        st.z1L = c.b1 * xL - c.a1 * yL + st.z2L
                        st.z2L = c.b2 * xL - c.a2 * yL
                        xL = yL

                        let yR = c.b0 * xR + st.z1R
                        st.z1R = c.b1 * xR - c.a1 * yR + st.z2R
                        st.z2R = c.b2 * xR - c.a2 * yR
                        xR = yR
                    }
                    statesBase[b] = st
                }
            }

            // 1a. Real-time Partitioned FFT FIR Convolution (lock-free; skipped completely when bypassed)
            if firActive {
                firEngine.processSample(xL: &xL, xR: &xR)
            }

            // 1b. Quick Overlay Tone Controls (Bass 105Hz & Treble 8.5kHz shelves — zero cost when 0 dB)
            if bassOn {
                let yL = bassC.b0 * xL + bassState.z1L
                bassState.z1L = bassC.b1 * xL - bassC.a1 * yL + bassState.z2L
                bassState.z2L = bassC.b2 * xL - bassC.a2 * yL
                xL = yL

                let yR = bassC.b0 * xR + bassState.z1R
                bassState.z1R = bassC.b1 * xR - bassC.a1 * yR + bassState.z2R
                bassState.z2R = bassC.b2 * xR - bassC.a2 * yR
                xR = yR
            }
            if trebleOn {
                let yL = trebleC.b0 * xL + trebleState.z1L
                trebleState.z1L = trebleC.b1 * xL - trebleC.a1 * yL + trebleState.z2L
                trebleState.z2L = trebleC.b2 * xL - trebleC.a2 * yL
                xL = yL

                let yR = trebleC.b0 * xR + trebleState.z1R
                trebleState.z1R = trebleC.b1 * xR - trebleC.a1 * yR + trebleState.z2R
                trebleState.z2R = trebleC.b2 * xR - trebleC.a2 * yR
                xR = yR
            }

            // 1c. HiBy-style MSEB Perceptual Tuner + Low-Pass Antialiasing / Reconstruction Filter (zero heap allocs)
            if extraCount > 0 {
                if extraPreamp < 0.9999 {
                    xL *= extraPreamp
                    xR *= extraPreamp
                }
                for e in 0..<extraCount {
                    let c = activeExtraCoeffs[e]
                    var st = extraStates[e]
                    let yL = c.b0 * xL + st.z1L
                    st.z1L = c.b1 * xL - c.a1 * yL + st.z2L
                    st.z2L = c.b2 * xL - c.a2 * yL
                    xL = yL

                    let yR = c.b0 * xR + st.z1R
                    st.z1R = c.b1 * xR - c.a1 * yR + st.z2R
                    st.z2R = c.b2 * xR - c.a2 * yR
                    xR = yR
                    extraStates[e] = st
                }
            }

            // 2. Binaural Headphone Crossfeed (low-passed opposite channel + ~250µs ITD delay)
            if cfFeed > 0.001 && !monoEnabled {
                cfLpL += cfAlpha * (xL - cfLpL)
                cfLpR += cfAlpha * (xR - cfLpR)

                cfDelayLBase[cfDelayIdx] = cfLpL
                cfDelayRBase[cfDelayIdx] = cfLpR
                let readIdx = (cfDelayIdx - cfDelay) & cfMask
                let delL = cfDelayLBase[readIdx]
                let delR = cfDelayRBase[readIdx]
                cfDelayIdx = (cfDelayIdx + 1) & cfMask

                xL = (xL + delR * cfFeed) * cfNorm
                xR = (xR + delL * cfFeed) * cfNorm
            }

            // 2b. 64-bit Binaural Spatial Audio (Haas Out-of-Head Projection + Early Reflections + 4-Line Hadamard FDN)
            smoothedSpatialMix += (targetSpatialMix - smoothedSpatialMix) * 0.002
            if !monoEnabled && smoothedSpatialMix > 0.0005 {
                let w = spWriteIdx
                // Vocal Focus keeps center/Mid vocals dry & forward while instruments expand into 3D room
                let baseMid = 0.5 * (xL + xR)
                let baseSide = 0.5 * (xL - xR)
                let roomFeedMid = baseMid * roomFeedMidScale
                let roomInL = roomFeedMid + baseSide
                let roomInR = roomFeedMid - baseSide

                spErLBase[w] = roomInL
                spErRBase[w] = roomInR

                // Asymmetric virtual room early reflections (side wall, opposite cross-bounce, ceiling)
                let rawErL = 0.52 * spErLBase[(w - er1L) & spMask]
                    + 0.36 * spErRBase[(w - er2R) & spMask]
                    + 0.26 * spErLBase[(w - er3L) & spMask]
                let rawErR = 0.52 * spErRBase[(w - er1R) & spMask]
                    + 0.36 * spErLBase[(w - er2L) & spMask]
                    + 0.26 * spErRBase[(w - er3R) & spMask]

                // Acoustic wall absorption low-pass
                spErLpL += spWallAlpha * (rawErL - spErLpL)
                spErLpR += spWallAlpha * (rawErR - spErLpR)

                // 4-channel Hadamard FDN late diffuse 3D air (mathematically unitary & ring-free)
                let r0 = fdn0Base[(w - fdnD0) & spMask]
                let r1 = fdn1Base[(w - fdnD1) & spMask]
                let r2 = fdn2Base[(w - fdnD2) & spMask]
                let r3 = fdn3Base[(w - fdnD3) & spMask]

                fdnLp0 += spDampAlpha * (r0 - fdnLp0)
                fdnLp1 += spDampAlpha * (r1 - fdnLp1)
                fdnLp2 += spDampAlpha * (r2 - fdnLp2)
                fdnLp3 += spDampAlpha * (r3 - fdnLp3)

                let t0 = fdnLp0, t1 = fdnLp1, t2 = fdnLp2, t3 = fdnLp3
                let h0 = 0.5 * (t0 + t1 + t2 + t3)
                let h1 = 0.5 * (t0 - t1 + t2 - t3)
                let h2 = 0.5 * (t0 + t1 - t2 - t3)
                let h3 = 0.5 * (t0 - t1 - t2 + t3)

                // Full-level decorrelated injection into the 4 orthogonal FDN lines
                let sideIn = roomInL - roomInR
                let midIn = roomInL + roomInR
                fdn0Base[w] = roomInL * 0.62 + spErLpL * 0.32 + h0 * spFDNFb
                fdn1Base[w] = roomInR * 0.62 + spErLpR * 0.32 + h1 * spFDNFb
                fdn2Base[w] = sideIn * 0.52 + h2 * spFDNFb
                fdn3Base[w] = midIn * 0.36 + h3 * spFDNFb

                // Subtle binaural Haas micro-decorrelation on the stereo side image (~0.8ms)
                let delayedSide = 0.5 * (spErLBase[(w - haasTap) & spMask] - spErRBase[(w - haasTap) & spMask])

                spWriteIdx = (w + 1) & spMask

                // Decorrelated stereo late ambience
                let tailL = (t0 + t2 * 0.70 - t1 * 0.35) * 0.52
                let tailR = (t1 - t2 * 0.70 + t3 * 0.35) * 0.52

                let wetL = spErLpL * spEarlyGain + tailL * spFDNGain
                let wetR = spErLpR * spEarlyGain + tailR * spFDNGain

                // Out-of-head stereo externalization + Vocal Focus center anchor + unity-gain blend
                let sideScale = 1.0 + widthBoostDelta * smoothedSpatialMix
                let projSide = baseSide * sideScale + delayedSide * (0.22 * smoothedSpatialMix)
                let vocalBoost = 1.0 + vocalBoostFactor * smoothedSpatialMix
                let dryScale = 1.0 - smoothedSpatialMix * 0.22

                xL = (baseMid * vocalBoost + projSide) * dryScale + wetL * smoothedSpatialMix
                xR = (baseMid * vocalBoost - projSide) * dryScale + wetR * smoothedSpatialMix
            }

            // 3. Mid/Side Stereo Width, Mono Sum & Smooth L/R Balance
            smoothedWidth += (targetWidth - smoothedWidth) * 0.002
            if monoEnabled {
                let m = 0.5 * (xL + xR)
                xL = m
                xR = m
            } else {
                if abs(smoothedWidth - 1.0) > 0.001 {
                    let mid = 0.5 * (xL + xR)
                    let side = 0.5 * (xL - xR) * smoothedWidth
                    xL = mid + side
                    xR = mid - side
                }
                // 3a. Sub-Bass Mono Maker (complementary HPF on Side channel — keeps highs wide, tightens bass < 60–150 Hz)
                if monoMakerOn {
                    let mid = 0.5 * (xL + xR)
                    let side = 0.5 * (xL - xR)
                    monoMakerLpState += monoMakerAlpha * (side - monoMakerLpState)
                    let hpSide = side - monoMakerLpState
                    xL = mid + hpSide
                    xR = mid - hpSide
                }
            }

            // 3b. Subtle Triode Tube Warmth (cached drive/bias constants halve per-sample tanh calls)
            smoothedTube += (targetTube - smoothedTube) * 0.002
            if smoothedTube > 0.001 {
                if abs(smoothedTube - cachedTubeLevel) > 1e-5 {
                    cachedTubeLevel = smoothedTube
                    cachedTubeDrive = 1.0 + smoothedTube * 1.4
                    cachedTubeBias = smoothedTube * 0.09
                    cachedTubeInvNorm = 1.0 / tanh(cachedTubeDrive)
                    cachedTubeBiasTanh = tanh(cachedTubeBias * cachedTubeDrive)
                    cachedTubeMix = smoothedTube * 0.68
                }

                let satL = (tanh((xL + cachedTubeBias) * cachedTubeDrive) - cachedTubeBiasTanh) * cachedTubeInvNorm
                let satR = (tanh((xR + cachedTubeBias) * cachedTubeDrive) - cachedTubeBiasTanh) * cachedTubeInvNorm

                // 1-pole DC blocker (~10Hz) removes tiny DC offset from asymmetric 2nd harmonic
                let dcL = satL - dcPrevInL + 0.9985 * dcPrevOutL
                dcPrevInL = satL
                dcPrevOutL = dcL

                let dcR = satR - dcPrevInR + 0.9985 * dcPrevOutR
                dcPrevInR = satR
                dcPrevOutR = dcR

                // Blend wet tube signal smoothly with dry for musical transparency
                let dry = 1.0 - cachedTubeMix
                xL = xL * dry + dcL * cachedTubeMix
                xR = xR * dry + dcR * cachedTubeMix
            }

            if channelSwapEnabled && !monoEnabled {
                let tmp = xL
                xL = xR
                xR = tmp
            }

            // 3c. Polarity Invert (0-latency 180° phase flip: L, R, or L+R)
            if (polarityMode & 1) != 0 { xL = -xL }
            if (polarityMode & 2) != 0 { xR = -xR }

            // 3c-2. 3-Band Stereo Imager (Low <220Hz, Mid 220Hz-3.2kHz, High >3.2kHz)
            if imgActive && !monoEnabled {
                imgLoStateL += imgLoA * (xL - imgLoStateL)
                imgLoStateR += imgLoA * (xR - imgLoStateR)
                imgHiStateL += imgHiA * (xL - imgHiStateL)
                imgHiStateR += imgHiA * (xR - imgHiStateR)
                let loL = imgLoStateL, loR = imgLoStateR
                let hiL = xL - imgHiStateL, hiR = xR - imgHiStateR
                let midL = xL - loL - hiL, midR = xR - loR - hiR
                let loM = 0.5 * (loL + loR), loS = 0.5 * (loL - loR) * imgLoW
                let mM = 0.5 * (midL + midR), mS = 0.5 * (midL - midR) * imgMidW
                let hiM = 0.5 * (hiL + hiR), hiS = 0.5 * (hiL - hiR) * imgHiW
                xL = (loM + loS) + (mM + mS) + (hiM + hiS)
                xR = (loM - loS) + (mM - mS) + (hiM - hiS)
            }

            // 3c-3. Transient Shaper (differential fast vs slow envelope attack/sustain control)
            if trActive {
                let det = max(abs(xL), abs(xR))
                trFastEnv += (det > trFastEnv ? trFA : trFR) * (det - trFastEnv)
                trSlowEnv += (det > trSlowEnv ? trSA : trSR) * (det - trSlowEnv)
                let diff = trFastEnv - trSlowEnv
                let norm = max(trSlowEnv, 0.02)
                var trGain = 1.0
                if diff > 0 {
                    trGain += trAtkAmt * min(1.0, diff / norm) * 0.75
                } else {
                    trGain += trSusAmt * max(-1.0, diff / norm) * 0.55
                }
                let clampedG = min(max(trGain, 0.25), 2.2)
                xL *= clampedG
                xR *= clampedG
            }

            // 3d. Psychoacoustic Sub-Bass Harmonic Exciter (synthesizes subtle 2nd/3rd harmonics from <95 Hz)
            if exciterOn {
                excSubLpL += excLP * (xL - excSubLpL)
                excSubLpR += excLP * (xR - excSubLpR)
                // Soft asymmetric waveshaper using smooth rational soft-clipper (exact ±1.0 saturation, zero slope at ±3)
                let drvL = excSubLpL * excDrive
                let drvR = excSubLpR * excDrive
                let rawWL = min(max(drvL + 0.14 * drvL * drvL, -3.0), 3.0)
                let rawWR = min(max(drvR + 0.14 * drvR * drvR, -3.0), 3.0)
                let wL2 = rawWL * rawWL
                let wR2 = rawWR * rawWR
                let harmL = rawWL * (27.0 + wL2) / (27.0 + 9.0 * wL2)
                let harmR = rawWR * (27.0 + wR2) / (27.0 + 9.0 * wR2)
                // DC blocker removes offset from 2nd-harmonic term
                let dcHL = harmL - excDcPrevInL + 0.996 * excDcPrevOutL
                excDcPrevInL = harmL
                excDcPrevOutL = dcHL
                let dcHR = harmR - excDcPrevInR + 0.996 * excDcPrevOutR
                excDcPrevInR = harmR
                excDcPrevOutR = dcHR
                // Low-pass at 260 Hz so generated harmonics sit in punchy upper-bass without harshness
                excHarmLpL += excBP * (dcHL - excHarmLpL)
                excHarmLpR += excBP * (dcHR - excHarmLpR)
                xL += excHarmLpL * excBlend
                xR += excHarmLpR * excBlend
            }

            // 3e. Dedicated Split-Band Dynamic De-Esser (~6.5 kHz sidechain detector, reduces harsh sibilance only)
            if deEsserOn {
                let scIn = 0.5 * (xL + xR)
                let scOut = deEssC.b0 * scIn + deEssDetState.z1L
                deEssDetState.z1L = deEssC.b1 * scIn - deEssC.a1 * scOut + deEssDetState.z2L
                deEssDetState.z2L = deEssC.b2 * scIn - deEssC.a2 * scOut
                let scAbs = abs(scOut)
                let eCoeff = scAbs > deEssEnv ? deEssAtk : deEssRel
                deEssEnv = eCoeff * deEssEnv + (1.0 - eCoeff) * scAbs
                // Update gain reduction target every 8 samples (saves ~85% of per-sample pow() CPU)
                if (i & 7) == 0 {
                    if deEssEnv > deEssThreshLin {
                        let overRatio = min(1.0, (deEssEnv - deEssThreshLin) * deEssInvSpan)
                        deEssTargetGain = exp2(deEssLog2CutScale * overRatio)
                    } else {
                        deEssTargetGain = 1.0
                    }
                }
                deEssGain += (deEssTargetGain - deEssGain) * (deEssTargetGain < deEssGain ? 0.18 : 0.012)
                // Split high band (>4.2 kHz) and attenuate only sibilant energy
                deEssHpStateL += deEssAlpha * (xL - deEssHpStateL)
                deEssHpStateR += deEssAlpha * (xR - deEssHpStateR)
                let hiL = xL - deEssHpStateL
                let hiR = xR - deEssHpStateR
                xL = deEssHpStateL + hiL * deEssGain
                xR = deEssHpStateR + hiR * deEssGain
            }

            smoothedBalance += (targetBalance - smoothedBalance) * 0.002
            if abs(smoothedBalance) > 0.0005 {
                let gainL = min(1.0, 1.0 - smoothedBalance)
                let gainR = min(1.0, 1.0 + smoothedBalance)
                xL *= gainL
                xR *= gainR
            }

            // 4. Soft-knee Loudness Normalization / Night Mode Late-Night Compressor
            if dynamicsEnabled {
                let peak = max(abs(xL), abs(xR))
                let coeff = peak > compEnvelope ? attackCoeff : releaseCoeff
                compEnvelope = coeff * compEnvelope + (1.0 - coeff) * peak

                if (i & 7) == 0 {
                    let envDB = 20.0 * log10(max(compEnvelope, 1e-6))
                    let over = envDB - compThresholdDB
                    let gainRedDB: Double
                    if over > compHalfKnee {
                        gainRedDB = over * compRatioSlope
                    } else if over > -compHalfKnee {
                        let x = over + compHalfKnee
                        gainRedDB = compRatioSlope * (x * x) * invTwoCompKnee
                    } else {
                        gainRedDB = 0.0
                    }
                    compGainCurrent = pow(10.0, -gainRedDB / 20.0) * effectiveMakeup
                }
                xL *= compGainCurrent
                xR *= compGainCurrent
            }

            // 5. Brickwall true-peak safety limiter at -0.5 dBFS (+ GR / clipping telemetry)
            let postPeak = max(abs(xL), abs(xR))
            let targetLim = postPeak > ceiling ? (ceiling / postPeak) : 1.0
            if postPeak > 0.995 { blockDidClip = true }
            if targetLim < limiterGain {
                limiterGain = targetLim
            } else {
                limiterGain = limReleaseCoeff * limiterGain + limOneMinusRelease * targetLim
            }
            if limiterGain < blockMinLimGainD { blockMinLimGainD = limiterGain }
            xL *= limiterGain
            xR *= limiterGain

            // Click-free ~12 ms soft fade-in after CoreAudio Tap start/restart (deferred until nonzero audio arrives)
            if tapFadeInGain < 1.0 && (tapFadeInGain > 0.0 || abs(xL) > 1e-5 || abs(xR) > 1e-5) {
                tapFadeInGain = min(1.0, tapFadeInGain + activeTapFadeInStep)
                xL *= tapFadeInGain
                xR *= tapFadeInGain
            }

            // Optional Triangular PDF dither (16-bit / 24-bit) right before Float32 output
            if ditherAmp > 0 {
                xL += ditherPRNG.nextTriangular() * ditherAmp
                xR += ditherPRNG.nextTriangular() * ditherAmp
            }

            // Guard against NaN/Inf from stream discontinuities so filter states never poison into static
            if !xL.isFinite || !xR.isFinite {
                xL = 0
                xR = 0
                for b in 0..<Self.maxBands { statesBase[b] = StereoBiquadState() }
                bassState = StereoBiquadState()
                trebleState = StereoBiquadState()
                monoMakerLpState = 0
                k1StateL = StereoBiquadState()
                k2StateL = StereoBiquadState()
                spErLpL = 0; spErLpR = 0
                fdnLp0 = 0; fdnLp1 = 0; fdnLp2 = 0; fdnLp3 = 0
            }

            // 4× Hermite oversampled True Peak (dBTP), K-weighted LUFS & Phase Correlation telemetry
            let tpL = AudiophileMeterMath.truePeak4x(ym1: tpPrevL0, y0: tpPrevL1, y1: tpPrevL2, y2: xL)
            let tpR = AudiophileMeterMath.truePeak4x(ym1: tpPrevR0, y0: tpPrevR1, y1: tpPrevR2, y2: xR)
            tpPrevL0 = tpPrevL1; tpPrevL1 = tpPrevL2; tpPrevL2 = xL
            tpPrevR0 = tpPrevR1; tpPrevR1 = tpPrevR2; tpPrevR2 = xR
            let tpMax = max(tpL, tpR)
            if tpMax > blockTruePeak { blockTruePeak = tpMax }

            // K-weighted stage 1 -> stage 2 (direct form II transposed)
            let k1L = ks1.b0 * xL + k1StateL.z1L
            k1StateL.z1L = ks1.b1 * xL - ks1.a1 * k1L + k1StateL.z2L
            k1StateL.z2L = ks1.b2 * xL - ks1.a2 * k1L
            let k2L = ks2.b0 * k1L + k2StateL.z1L
            k2StateL.z1L = ks2.b1 * k1L - ks2.a1 * k2L + k2StateL.z2L
            k2StateL.z2L = ks2.b2 * k1L - ks2.a2 * k2L

            let k1R = ks1.b0 * xR + k1StateL.z1R
            k1StateL.z1R = ks1.b1 * xR - ks1.a1 * k1R + k1StateL.z2R
            k1StateL.z2R = ks1.b2 * xR - ks1.a2 * k1R
            let k2R = ks2.b0 * k1R + k2StateL.z1R
            k2StateL.z1R = ks2.b1 * k1R - ks2.a1 * k2R + k2StateL.z2R
            k2StateL.z2R = ks2.b2 * k1R - ks2.a2 * k2R
            blockKEnergy += (k2L * k2L + k2R * k2R)

            blockCorrLR += xL * xR
            blockCorrL2 += xL * xL
            blockCorrR2 += xR * xR

            let outL = Float(xL)
            let outR = Float(xR)
            let absOutL = abs(outL)
            let absOutR = abs(outR)
            if absOutL > maxOutL { maxOutL = absOutL }
            if absOutR > maxOutR { maxOutR = absOutR }

            if i < fftCopyCount {
                fftBlockScratch[i] = 0.5 * (outL + outR)
            }

            if outIsInterleaved {
                outPtr0[i * outChannels] = outL
                if outChannels > 1 { outPtr0[i * outChannels + 1] = outR }
                if outChannels > 2 {
                    for ch in 2..<outChannels { outPtr0[i * outChannels + ch] = 0 }
                }
            } else {
                outPtr0[i] = outL
                if let p1 = outPtr1 { p1[i] = outR }
                if outBuffers.count > 2 {
                    for idx in 2..<outBuffers.count {
                        if let ptr = outBuffers[idx].mData?.assumingMemoryBound(to: Float.self) {
                            ptr[i] = 0
                        }
                    }
                }
            }
        }

        // Zero any trailing output frames if input frame count was smaller than output frame count
        if frames < outFrameCount {
            if outIsInterleaved {
                for i in frames..<outFrameCount {
                    for ch in 0..<outChannels { outPtr0[i * outChannels + ch] = 0 }
                }
            } else {
                for i in frames..<outFrameCount {
                    outPtr0[i] = 0
                    outPtr1?[i] = 0
                }
            }
        }

        // Bulk-copy FFT scratch into ring under a microsecond lock (never held during DSP math)
        if frames >= 2 && os_unfair_lock_trylock(&scopeLock) {
            if captureScopeEnabled && frames >= 2 {
                let step = max(1, frames / 64)
                var idx = 0
                var w = scopeWriteIdx
                while idx < frames {
                    let sL: Float
                    let sR: Float
                    if outIsInterleaved {
                        sL = outPtr0[idx * outChannels]
                        sR = outChannels > 1 ? outPtr0[idx * outChannels + 1] : sL
                    } else {
                        sL = outPtr0[idx]
                        sR = outPtr1 != nil ? outPtr1![idx] : sL
                    }
                    scopeRingL[w] = sL
                    scopeRingR[w] = sR
                    w = (w + 1) & Self.scopeMask
                    idx += step
                }
                scopeWriteIdx = w
            }
            os_unfair_lock_unlock(&scopeLock)
        }
        if fftCopyCount > 0 && os_unfair_lock_trylock(&fftLock) {
            if captureFFTEnabled {
                let count = min(fftCopyCount, Self.fftRingSize)
                let srcStart = fftCopyCount - count
                let firstPart = min(count, Self.fftRingSize - fftWriteIdx)
                fftRing.baseAddress!.advanced(by: fftWriteIdx)
                    .update(from: fftBlockScratch.baseAddress!.advanced(by: srcStart), count: firstPart)
                let secondPart = count - firstPart
                if secondPart > 0 {
                    fftRing.baseAddress!
                        .update(from: fftBlockScratch.baseAddress!.advanced(by: srcStart + firstPart), count: secondPart)
                }
                if shouldWritePreFFT && capturePreFFTEnabled {
                    preFFTRing.baseAddress!.advanced(by: fftWriteIdx)
                        .update(from: preFFTBlockScratch.baseAddress!.advanced(by: srcStart), count: firstPart)
                    if secondPart > 0 {
                        preFFTRing.baseAddress!
                            .update(from: preFFTBlockScratch.baseAddress!.advanced(by: srcStart + firstPart), count: secondPart)
                    }
                }
                fftWriteIdx = (fftWriteIdx + count) & Self.fftRingMask
            }
            os_unfair_lock_unlock(&fftLock)
        }

        let blockMinLimGain = Float(blockMinLimGainD)
        if os_unfair_lock_trylock(&peakLock) {
            if maxInL > _inputPeakL { _inputPeakL = maxInL }
            if maxInR > _inputPeakR { _inputPeakR = maxInR }
            if maxOutL > _outputPeakL { _outputPeakL = maxOutL }
            if maxOutR > _outputPeakR { _outputPeakR = maxOutR }
            if blockMinLimGain < _minLimiterGain { _minLimiterGain = blockMinLimGain }
            if blockDidClip { _didClip = true }
            let tpF = Float(blockTruePeak)
            if tpF > _truePeak { _truePeak = tpF }
            _kEnergySum += blockKEnergy
            _kSampleCount += frames
            _corrLR += blockCorrLR
            _corrL2 += blockCorrL2
            _corrR2 += blockCorrR2
            os_unfair_lock_unlock(&peakLock)
        }
    }

    /// Read-only passive peak + FFT capture for Bit-Perfect Bypass mode.
    /// Never modifies a single output sample in `bufferList`.
    func captureMonitorOnly(bufferList: UnsafePointer<AudioBufferList>) {
        let abl = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: bufferList))
        guard abl.count >= 2,
              let ptrL = abl[0].mData?.assumingMemoryBound(to: Float.self),
              let ptrR = abl[1].mData?.assumingMemoryBound(to: Float.self) else { return }
        let frames = Int(abl[0].mDataByteSize) / MemoryLayout<Float>.size
        guard frames > 0 else { return }

        var maxL: Float = 0
        var maxR: Float = 0
        var blockTruePeak: Double = 0
        var blockKEnergy: Double = 0
        var blockCorrLR: Double = 0
        var blockCorrL2: Double = 0
        var blockCorrR2: Double = 0
        let ks1 = activeKS1
        let ks2 = activeKS2
        var shouldWriteFFT = false
        if os_unfair_lock_trylock(&fftLock) {
            shouldWriteFFT = captureFFTEnabled
            os_unfair_lock_unlock(&fftLock)
        }
        let fftCopyCount = shouldWriteFFT ? min(frames, Self.fftBlockScratchCap) : 0

        for i in 0..<frames {
            let l = ptrL[i]
            let r = ptrR[i]
            let al = abs(l)
            let ar = abs(r)
            if al > maxL { maxL = al }
            if ar > maxR { maxR = ar }
            let xL = Double(l)
            let xR = Double(r)
            let tpL = AudiophileMeterMath.truePeak4x(ym1: tpPrevL0, y0: tpPrevL1, y1: tpPrevL2, y2: xL)
            let tpR = AudiophileMeterMath.truePeak4x(ym1: tpPrevR0, y0: tpPrevR1, y1: tpPrevR2, y2: xR)
            tpPrevL0 = tpPrevL1; tpPrevL1 = tpPrevL2; tpPrevL2 = xL
            tpPrevR0 = tpPrevR1; tpPrevR1 = tpPrevR2; tpPrevR2 = xR
            let tpMax = max(tpL, tpR)
            if tpMax > blockTruePeak { blockTruePeak = tpMax }
            let k1L = ks1.b0 * xL + k1StateL.z1L
            k1StateL.z1L = ks1.b1 * xL - ks1.a1 * k1L + k1StateL.z2L
            k1StateL.z2L = ks1.b2 * xL - ks1.a2 * k1L
            let k2L = ks2.b0 * k1L + k2StateL.z1L
            k2StateL.z1L = ks2.b1 * k1L - ks2.a1 * k2L + k2StateL.z2L
            k2StateL.z2L = ks2.b2 * k1L - ks2.a2 * k2L
            let k1R = ks1.b0 * xR + k1StateL.z1R
            k1StateL.z1R = ks1.b1 * xR - ks1.a1 * k1R + k1StateL.z2R
            k1StateL.z2R = ks1.b2 * xR - ks1.a2 * k1R
            let k2R = ks2.b0 * k1R + k2StateL.z1R
            k2StateL.z1R = ks2.b1 * k1R - ks2.a1 * k2R + k2StateL.z2R
            k2StateL.z2R = ks2.b2 * k1R - ks2.a2 * k2R
            blockKEnergy += (k2L * k2L + k2R * k2R)
            blockCorrLR += xL * xR
            blockCorrL2 += xL * xL
            blockCorrR2 += xR * xR
            if i < fftCopyCount {
                fftBlockScratch[i] = 0.5 * (l + r)
            }
        }

        if frames >= 2 && os_unfair_lock_trylock(&scopeLock) {
            if captureScopeEnabled {
                let step = max(1, frames / 64)
                var idx = 0
                var w = scopeWriteIdx
                while idx < frames {
                    scopeRingL[w] = ptrL[idx]
                    scopeRingR[w] = ptrR[idx]
                    w = (w + 1) & Self.scopeMask
                    idx += step
                }
                scopeWriteIdx = w
            }
            os_unfair_lock_unlock(&scopeLock)
        }

        if shouldWriteFFT && os_unfair_lock_trylock(&fftLock) {
            if captureFFTEnabled {
                let count = min(fftCopyCount, Self.fftRingSize)
                let srcStart = fftCopyCount - count
                let firstPart = min(count, Self.fftRingSize - fftWriteIdx)
                fftRing.baseAddress!.advanced(by: fftWriteIdx)
                    .update(from: fftBlockScratch.baseAddress!.advanced(by: srcStart), count: firstPart)
                let secondPart = count - firstPart
                if secondPart > 0 {
                    fftRing.baseAddress!
                        .update(from: fftBlockScratch.baseAddress!.advanced(by: srcStart + firstPart), count: secondPart)
                }
                fftWriteIdx = (fftWriteIdx + count) & Self.fftRingMask
            }
            os_unfair_lock_unlock(&fftLock)
        }

        if (maxL > 0 || maxR > 0), os_unfair_lock_trylock(&peakLock) {
            if maxL > _inputPeakL { _inputPeakL = maxL }
            if maxR > _inputPeakR { _inputPeakR = maxR }
            if maxL > _outputPeakL { _outputPeakL = maxL }
            if maxR > _outputPeakR { _outputPeakR = maxR }
            let tpF = Float(blockTruePeak)
            if tpF > _truePeak { _truePeak = tpF }
            _kEnergySum += blockKEnergy
            _kSampleCount += frames
            _corrLR += blockCorrLR
            _corrL2 += blockCorrL2
            _corrR2 += blockCorrR2
            os_unfair_lock_unlock(&peakLock)
        }
    }
}

// MARK: - Native CoreAudio Process Tap Service

enum NativeDSPStatus: Equatable {
    case bypassed
    case waitingForPlayback
    case active(sampleRate: Int, outputName: String)
    case permissionRequired
    case error(String)

    var label: String {
        switch self {
        case .bypassed: return "Bypassed (Native Audio)"
        case .waitingForPlayback: return "Armed — Play a song to engage CoreAudio DSP"
        case .active(let sr, let out): return "CoreAudio 64-bit DSP Active • \(sr / 1000)kHz → \(out)"
        case .permissionRequired: return "Audio Capture Permission Required"
        case .error(let msg): return "DSP Error: \(msg)"
        }
    }

    var isHealthyActive: Bool {
        if case .active = self { return true }
        return false
    }
}

struct AudioOutputDevice: Identifiable, Equatable {
    let uid: String
    let id: AudioDeviceID
    let name: String
}

struct DiscoverableAudioApp: Identifiable, Hashable {
    let bundleID: String
    let name: String
    let isPlayingAudio: Bool
    let appURL: URL?

    var id: String { bundleID }
}

/// Isolated high-frequency (~22 Hz) DSP meter & RTA spectrum state so observing
/// `NativeAudioDSPService` for status/device info never triggers full-window PEQ Studio re-renders.
@MainActor
final class DSPMeterState: ObservableObject {
    static let emptySpectrum = [Float](repeating: 0, count: AccelerateSpectrumAnalyzer.displayBands)
    static let emptyScope = [Float](repeating: 0, count: RealTimeDSPKernel.scopeSize)
    static let maxWaterfallRows = 32

    @Published var levelL: Float = 0
    @Published var levelR: Float = 0
    @Published var gainReductionDB: Float = 0
    @Published var isClipping: Bool = false
    @Published var truePeakDBTP: Float = -96
    @Published var shortTermLUFS: Float = -70
    @Published var dynamicRangeDB: Float = 0
    @Published var phaseCorrelation: Float = 1.0
    @Published var spectrumBins: [Float] = emptySpectrum
    @Published var preSpectrumBins: [Float] = emptySpectrum
    @Published var peakHoldBins: [Float] = emptySpectrum
    @Published var scopeL: [Float] = emptyScope
    @Published var scopeR: [Float] = emptyScope
    @Published var waterfallRows: [[Float]] = []

    func resetLevels() {
        if levelL != 0 { levelL = 0 }
        if levelR != 0 { levelR = 0 }
        if gainReductionDB != 0 { gainReductionDB = 0 }
        if isClipping { isClipping = false }
        if truePeakDBTP != -96 { truePeakDBTP = -96 }
        if shortTermLUFS != -70 { shortTermLUFS = -70 }
        if dynamicRangeDB != 0 { dynamicRangeDB = 0 }
        if phaseCorrelation != 1.0 { phaseCorrelation = 1.0 }
    }

    func resetSpectrumIfNeeded() {
        if spectrumBins.contains(where: { $0 > 0.001 }) {
            spectrumBins = Self.emptySpectrum
        }
        if preSpectrumBins.contains(where: { $0 > 0.001 }) {
            preSpectrumBins = Self.emptySpectrum
        }
        if peakHoldBins.contains(where: { $0 > 0.001 }) {
            peakHoldBins = Self.emptySpectrum
        }
    }
}

@MainActor
final class NativeAudioDSPService: ObservableObject {
    let meter = DSPMeterState()

    @Published private(set) var status: NativeDSPStatus = .bypassed
    @Published private(set) var isRequestingAudioPermission: Bool = false
    @Published private(set) var currentOutputDeviceUID: String = ""
    @Published private(set) var currentOutputDeviceName: String = "System Output"
    @Published private(set) var isBluetoothOutputActive: Bool = false
    @Published private(set) var availableOutputDevices: [AudioOutputDevice] = []
    @Published private(set) var liveSampleRate: Double = 48_000
    @Published private(set) var firMetadata: FIRImpulseMetadata? = nil
    @Published private(set) var firError: String? = nil

    /// Optional temporary loudness trim override (dB) used by ABXTestView for blind equal-loudness matching.
    var abxLoudnessTrimOverrideDB: Double? = nil {
        didSet { pushDSPParameters() }
    }

    /// Non-destructive live-audition override used while previewing a profile in AutoEQ Cloud Database.
    /// Temporarily swaps the active PEQ preamp & bands in the DSP kernel without touching saved profiles or slots.
    var previewProfileOverride: PEQProfile? = nil {
        didSet {
            guard previewProfileOverride != oldValue else { return }
            pushDSPParameters()
            reconcilePipeline()
        }
    }

    /// 64-bit software gain / mute applied strictly while viewing the TIDAL tab (0.0 dB = Unity bypass).
    @Published private(set) var tidalDSPGainDB: Double = 0.0
    @Published private(set) var tidalDSPMuted: Bool = false
    /// Effective ISO 226 listening level in phon (either manual slider or live volume-linked value).
    @Published private(set) var effectiveISO226Phon: Double = ISO226LoudnessContour.referencePhon

    func setTidalDSPGain(db: Double) {
        guard db.isFinite else { return }
        let clamped = min(max(db, -48.0), 0.0)
        if clamped > -47.95 && tidalDSPMuted { tidalDSPMuted = false }
        if abs(tidalDSPGainDB - clamped) >= 0.05 {
            tidalDSPGainDB = clamped
        }
        pushDSPParameters()
    }

    func toggleTidalDSPMute() {
        tidalDSPMuted.toggle()
        pushDSPParameters()
    }

    var onOutputDeviceChanged: ((_ oldUID: String, _ newUID: String, _ newName: String) -> Void)?
    var onActiveCustomAppChanged: ((_ bundleID: String, _ appName: String) -> Void)?
    var onTrailingSilenceDetected: (() -> Void)?
    private var lastAutoMatchedExternalBundle: String = ""
    private var externalAppPollTicks: Int = 0

    /// Runs high-rate UI metering & FFT ONLY while PEQ Studio or Cinema Mode is visible.
    var isMeteringVisible: Bool = false {
        didSet {
            guard isMeteringVisible != oldValue else { return }
            syncFFTCaptureFlag()
            updateMeterTimerSchedule()
        }
    }

    var isCinemaSpectrumVisible: Bool = false {
        didSet {
            guard isCinemaSpectrumVisible != oldValue else { return }
            syncFFTCaptureFlag()
            updateMeterTimerSchedule()
        }
    }

    /// Set by the Spotify/Apple Music deck's ambient spectrum visualizer while it's on screen.
    var isExternalDeckSpectrumVisible: Bool = false {
        didSet {
            guard isExternalDeckSpectrumVisible != oldValue else { return }
            syncFFTCaptureFlag()
            updateMeterTimerSchedule()
        }
    }

    /// Set while the Vectorscope / Waterfall Spectrogram sheet is open.
    var isScopeVisible: Bool = false {
        didSet {
            guard isScopeVisible != oldValue else { return }
            syncFFTCaptureFlag()
            updateMeterTimerSchedule()
        }
    }

    private var anyVisualizerVisible: Bool {
        isMeteringVisible || isCinemaSpectrumVisible || isExternalDeckSpectrumVisible || isScopeVisible
    }

    private var scopeScratchL = [Float](repeating: 0, count: RealTimeDSPKernel.scopeSize)
    private var scopeScratchR = [Float](repeating: 0, count: RealTimeDSPKernel.scopeSize)

    private let peqStore: PEQStore
    private let settings: AppSettings
    private let playbackState: PlaybackState
    private let kernel = RealTimeDSPKernel()
    /// Lazy dedicated 64-bit DSP kernel for Direct-to-DSP Local Lossless playback (zero Process Tap overhead).
    private var directKernel: RealTimeDSPKernel?
    private var directKernelSampleRate: Double = 48_000
    private let spectrumAnalyzer = AccelerateSpectrumAnalyzer()
    private let preSpectrumAnalyzer = AccelerateSpectrumAnalyzer()
    private var fftScratchBuffer = [Float](repeating: 0, count: AccelerateSpectrumAnalyzer.fftSize)
    private var preFFTScratchBuffer = [Float](repeating: 0, count: AccelerateSpectrumAnalyzer.fftSize)
    private var peakHoldWork = [Float](repeating: 0, count: AccelerateSpectrumAnalyzer.displayBands)

    private var tapID: AudioObjectID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateDeviceID: AudioObjectID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID? = nil
    private var activeTapMode: DSPAudioScope = .selectedApps
    private var tappedProcessObjects: Set<AudioObjectID> = []
    private var currentSampleRate: Double = 48_000 {
        didSet {
            if abs(liveSampleRate - currentSampleRate) > 1.0 {
                liveSampleRate = currentSampleRate
            }
        }
    }

    private var meterTimer: Timer?
    private var emptyProcessTeardownTask: Task<Void, Never>?
    private var safeRestartTask: Task<Void, Never>?
    private var restartGeneration: UInt64 = 0
    private var processListDebounceTask: Task<Void, Never>?
    private var sourceSwitchHealAttempts: Int = 0
    private var startRetryAttempts: Int = 0
    private var externalTrackSilentTicks: Int = 0
    private var silentTicksWhilePlaying: Int = 0
    private var trailingSilenceSeconds: Double = 0
    private var lastSkipSilenceAt: Date = .distantPast
    private var clipHoldUntil: Date = .distantPast
    private var hasVerifiedSignalOnce: Bool = false
    private var cancellables = Set<AnyCancellable>()

    private typealias RespFn = @convention(c) (pid_t) -> pid_t
    private let responsiblePidFn: RespFn? = {
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else {
            return nil
        }
        return unsafeBitCast(sym, to: RespFn.self)
    }()

    private var needsDSP: Bool {
        // Local Lossless plays through its own Direct-to-DSP kernel (no Process Tap required).
        if settings.activeMusicSource == .localFiles && settings.dspAudioScope == .selectedApps {
            return false
        }
        return peqStore.isEnabled
            || previewProfileOverride != nil
            || settings.firConvolutionEnabled
            || settings.loudnessNormalizationEnabled
            || settings.nightModeEnabled
            || settings.crossfeedMode != .off
            || abs(settings.stereoBalance) > 0.005
            || settings.monoAudioEnabled
            || settings.channelSwapEnabled
            || settings.monoMakerEnabled
            || settings.polarityInvertMode != .off
            || settings.tpdfDitherMode != .off
            || (settings.msebEnabled && !settings.msebSettings.isNeutral)
            || settings.iso226Enabled
            || settings.roomCondition != .neutral
            || settings.aaFilterMode != .off
            || settings.deEsserAmount >= 0.01
            || settings.subBassExciterAmount >= 0.01
            || abs(settings.tiltEQDB) > 0.05
            || abs(settings.imagerLowWidth - 1.0) > 0.01
            || abs(settings.imagerMidWidth - 1.0) > 0.01
            || abs(settings.imagerHighWidth - 1.0) > 0.01
            || abs(settings.transientAttack) > 0.01
            || abs(settings.transientSustain) > 0.01
            || isScopeVisible
            || abs(settings.stereoWidth - 1.0) > 0.005
            || settings.tubeWarmth > 0.005
            || settings.spatialAudioMode != .off
            || abs(settings.toneBassDB) > 0.05
            || abs(settings.toneTrebleDB) > 0.05
            || settings.skipSilenceEnabled
            || isCinemaSpectrumVisible
            || isExternalDeckSpectrumVisible
    }

    init(peqStore: PEQStore, settings: AppSettings, playbackState: PlaybackState) {
        self.peqStore = peqStore
        self.settings = settings
        self.playbackState = playbackState
        self.effectiveISO226Phon = settings.iso226VolumeLinked
            ? ISO226LoudnessContour.phonForVolume(playbackState.volume)
            : settings.iso226LevelPhon

        if let outInfo = defaultOutputDeviceInfo() {
            self.currentOutputDeviceUID = outInfo.uid
            self.currentOutputDeviceName = outInfo.name
            self.isBluetoothOutputActive = isBluetoothDevice(outInfo.id)
        }
        refreshAvailableOutputDevices()

        bindState()
        installCoreAudioListeners()
        reloadSavedFIRIfNeeded()

        // Re-check DSP automatically when the user returns from macOS System Settings or dismisses a TCC prompt
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self = self, self.settings.audioCapturePermissionConfirmed, self.needsDSP else { return }
                if case .permissionRequired = self.status {
                    self.retryActivation()
                }
            }
            .store(in: &cancellables)
    }

    /// Explicitly triggers the macOS "would like access to record your system audio" permission prompt
    /// right after the user clicks "Grant" on our Permissions onboarding screen — even when no song is playing yet.
    func requestAudioCaptureAccess() {
        settings.audioCapturePermissionConfirmed = true
        guard #available(macOS 14.2, *) else {
            status = .error("Requires macOS 14.2 or newer")
            return
        }
        guard !isRequestingAudioPermission else { return }
        isRequestingAudioPermission = true

        let ownObj = ownProcessObjectID()
        let outUID = defaultOutputDeviceInfo()?.uid

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            // Use an unmuted private global probe tap excluding our own PID so no audio is muted or glitched,
            // while reliably invoking macOS's CoreAudio System Audio Capture permission dialog.
            let excluded = ownObj != AudioObjectID(kAudioObjectUnknown) ? [ownObj] : []
            let probeDesc = CATapDescription(stereoGlobalTapButExcludeProcesses: excluded)
            probeDesc.name = "AuralisPermissionProbeTap"
            probeDesc.isPrivate = true
            probeDesc.muteBehavior = .unmuted

            var probeTapID = AudioObjectID(kAudioObjectUnknown)
            let tapStatus = AudioHardwareCreateProcessTap(probeDesc, &probeTapID)
            var probeAggID = AudioObjectID(kAudioObjectUnknown)
            var probeIOProcID: AudioDeviceIOProcID? = nil

            if tapStatus == noErr, probeTapID != AudioObjectID(kAudioObjectUnknown), let uid = outUID {
                let aggDict: [String: Any] = [
                    kAudioAggregateDeviceNameKey: "Auralis Permission Probe",
                    kAudioAggregateDeviceUIDKey: "com.nonbytes.auralis.probe.\(UUID().uuidString)",
                    kAudioAggregateDeviceMainSubDeviceKey: uid,
                    kAudioAggregateDeviceClockDeviceKey: uid,
                    kAudioAggregateDeviceIsPrivateKey: true,
                    kAudioAggregateDeviceIsStackedKey: false,
                    kAudioAggregateDeviceTapAutoStartKey: true,
                    kAudioAggregateDeviceSubDeviceListKey: [
                        [
                            kAudioSubDeviceUIDKey: uid,
                            kAudioSubDeviceDriftCompensationKey: false
                        ]
                    ],
                    kAudioAggregateDeviceTapListKey: [
                        [
                            kAudioSubTapUIDKey: probeDesc.uuid.uuidString,
                            kAudioSubTapDriftCompensationKey: false
                        ]
                    ]
                ]

                if AudioHardwareCreateAggregateDevice(aggDict as CFDictionary, &probeAggID) == noErr,
                   probeAggID != AudioObjectID(kAudioObjectUnknown) {
                    let createStatus = AudioDeviceCreateIOProcIDWithBlock(&probeIOProcID, probeAggID, nil) { _, _, _, _, _ in }
                    if createStatus == noErr, let procID = probeIOProcID {
                        if AudioDeviceStart(probeAggID, procID) == noErr {
                            Thread.sleep(forTimeInterval: 0.25)
                            AudioDeviceStop(probeAggID, procID)
                        }
                        AudioDeviceDestroyIOProcID(probeAggID, procID)
                    }
                    AudioHardwareDestroyAggregateDevice(probeAggID)
                }
                AudioHardwareDestroyProcessTap(probeTapID)
            } else if probeTapID != AudioObjectID(kAudioObjectUnknown) {
                AudioHardwareDestroyProcessTap(probeTapID)
            }

            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.isRequestingAudioPermission = false
                if tapStatus != noErr {
                    self.status = .permissionRequired
                } else {
                    self.silentTicksWhilePlaying = 0
                    self.externalTrackSilentTicks = 0
                    self.sourceSwitchHealAttempts = 0
                    self.startRetryAttempts = 0
                    self.hasVerifiedSignalOnce = false
                    self.reconcilePipeline()
                    self.updateMeterTimerSchedule()
                }
            }
        }
    }

    // MARK: - Linear-Phase FIR / Convolution (.wav IR)

    func loadFIRImpulseResponse(from url: URL) {
        firError = nil
        let targetSR = currentSampleRate
        Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            do {
                let meta = try self.kernel.firEngine.loadImpulseResponse(from: url, targetSampleRate: targetSR)
                await MainActor.run {
                    self.firMetadata = meta
                    self.settings.firConvolutionPath = url.path
                    self.settings.firConvolutionEnabled = true
                    self.kernel.firEngine.setEnabled(true, mix: self.settings.firConvolutionMix)
                    self.reconcilePipeline()
                }
            } catch {
                await MainActor.run {
                    self.firError = error.localizedDescription
                }
            }
        }
    }

    func clearFIRImpulseResponse() {
        kernel.firEngine.clearIR()
        firMetadata = nil
        firError = nil
        settings.firConvolutionPath = ""
        settings.firConvolutionEnabled = false
        reconcilePipeline()
    }

    private func reloadSavedFIRIfNeeded() {
        let path = settings.firConvolutionPath
        guard !path.isEmpty, FileManager.default.fileExists(atPath: path) else { return }
        let url = URL(fileURLWithPath: path)
        let shouldEnable = settings.firConvolutionEnabled
        let targetSR = currentSampleRate
        let mix = settings.firConvolutionMix
        Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            if let meta = try? self.kernel.firEngine.loadImpulseResponse(from: url, targetSampleRate: targetSR) {
                self.kernel.firEngine.setEnabled(shouldEnable, mix: mix)
                await MainActor.run {
                    self.firMetadata = meta
                }
            }
        }
    }

    private func checkExternalAppBindingsIfNeeded() {
        let extBindings = peqStore.externalAppBindings
        guard !extBindings.isEmpty else {
            lastAutoMatchedExternalBundle = ""
            return
        }
        let targetIDs = Set(extBindings.map(\.sourceID))
        var respCache: [pid_t: String] = [:]
        var activeBundle: String? = nil

        for entry in allCoreAudioProcessObjects() where entry.isRunningOutput {
            if targetIDs.contains(entry.bundleID) {
                activeBundle = entry.bundleID
                break
            }
            if let hit = targetIDs.first(where: { entry.bundleID.hasPrefix($0 + ".") }) {
                activeBundle = hit
                break
            }
            if let fn = responsiblePidFn {
                let rpid = fn(entry.pid)
                if rpid > 0 {
                    let bid = respCache[rpid] ?? (NSRunningApplication(processIdentifier: rpid)?.bundleIdentifier ?? "")
                    respCache[rpid] = bid
                    if targetIDs.contains(bid) {
                        activeBundle = bid
                        break
                    }
                }
            }
        }

        if let bid = activeBundle, bid != lastAutoMatchedExternalBundle {
            lastAutoMatchedExternalBundle = bid
            if let binding = extBindings.first(where: { $0.sourceID == bid }) {
                onActiveCustomAppChanged?(bid, binding.appName)
            }
        } else if activeBundle == nil {
            lastAutoMatchedExternalBundle = ""
        }
    }

    func refreshAvailableOutputDevices() {
        availableOutputDevices = enumerateOutputDevices()
    }

    @discardableResult
    func setDefaultOutputDevice(uid: String) -> Bool {
        guard let target = availableOutputDevices.first(where: { $0.uid == uid }) else { return false }
        var devID = target.id
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectSetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &addr,
            0,
            nil,
            UInt32(MemoryLayout<AudioDeviceID>.size),
            &devID
        )
        return status == noErr
    }

    func applyInitialDeviceBindingIfNeeded() {
        guard settings.autoSwitchPEQByDevice, !currentOutputDeviceUID.isEmpty else { return }
        _ = peqStore.applyBindingIfPresent(forDeviceUID: currentOutputDeviceUID)
    }

    func stopAndCleanup() {
        cancelPendingRestart()
        processListDebounceTask?.cancel()
        processListDebounceTask = nil
        emptyProcessTeardownTask?.cancel()
        emptyProcessTeardownTask = nil
        teardownTapPipeline()
        status = .bypassed
    }

    func retryActivation() {
        silentTicksWhilePlaying = 0
        externalTrackSilentTicks = 0
        sourceSwitchHealAttempts = 0
        startRetryAttempts = 0
        hasVerifiedSignalOnce = false
        scheduleSafeTapRestart(delayMs: 120)
    }

    private func syncFFTCaptureFlag() {
        let hasAudioPipeline = (aggregateDeviceID != AudioObjectID(kAudioObjectUnknown))
            || (settings.activeMusicSource == .localFiles && directKernel != nil)
        let shouldCapture = (isCinemaSpectrumVisible || isExternalDeckSpectrumVisible || isScopeVisible || (isMeteringVisible && settings.showSpectrumAnalyzer))
            && hasAudioPipeline
        let shouldCapturePre = shouldCapture && isMeteringVisible && settings.showPreEQSpectrum
        kernel.setFFTCaptureEnabled(shouldCapture, preEQEnabled: shouldCapturePre)
        directKernel?.setFFTCaptureEnabled(shouldCapture, preEQEnabled: shouldCapturePre)
        kernel.setScopeCaptureEnabled(isScopeVisible && hasAudioPipeline)
        directKernel?.setScopeCaptureEnabled(isScopeVisible && hasAudioPipeline)
        if !shouldCapture {
            spectrumAnalyzer.reset()
            preSpectrumAnalyzer.reset()
            for i in 0..<peakHoldWork.count { peakHoldWork[i] = 0 }
            meter.resetSpectrumIfNeeded()
        } else if !shouldCapturePre {
            preSpectrumAnalyzer.reset()
            if meter.preSpectrumBins.contains(where: { $0 > 0.001 }) {
                meter.preSpectrumBins = DSPMeterState.emptySpectrum
            }
        }
        if isCinemaSpectrumVisible {
            reconcilePipeline()
        }
    }

    private func bindState() {
        settings.$nightModeEnabled
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.pushDSPParameters()
                self?.reconcilePipeline()
            }
            .store(in: &cancellables)

        Publishers.CombineLatest3(
            peqStore.$isEnabled,
            peqStore.$activeProfile,
            settings.$loudnessNormalizationEnabled
        )
        .combineLatest(
            Publishers.CombineLatest4(
                settings.$crossfeedMode,
                settings.$stereoBalance,
                settings.$monoAudioEnabled,
                settings.$channelSwapEnabled
            )
        )
        .combineLatest(
            Publishers.CombineLatest4(
                settings.$stereoWidth,
                settings.$tubeWarmth,
                settings.$toneBassDB,
                settings.$toneTrebleDB
            )
        )
        .combineLatest(
            Publishers.CombineLatest(
                settings.$skipSilenceEnabled,
                settings.$spatialAudioMode
            )
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _, _ in
            guard let self = self else { return }
            self.pushDSPParameters()
            self.reconcilePipeline()
            self.updateMeterTimerSchedule()
        }
        .store(in: &cancellables)

        // Continuous spatial tuning sliders only update kernel parameters (never affect needsDSP or tap membership).
        Publishers.CombineLatest4(
            settings.$spatialAudioDepth,
            settings.$spatialRoomSize,
            settings.$spatialWidth,
            settings.$spatialDecay
        )
        .combineLatest(
            Publishers.CombineLatest(
                settings.$spatialBrightness,
                settings.$spatialVocalFocus
            )
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _, _ in
            self?.pushDSPParameters()
        }
        .store(in: &cancellables)

        settings.$showSpectrumAnalyzer
            .combineLatest(settings.$showPreEQSpectrum)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _ in
                self?.syncFFTCaptureFlag()
            }
            .store(in: &cancellables)

        peqStore.$soloBandID
            .combineLatest(settings.$abEqualLoudnessMatch)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _ in
                self?.pushDSPParameters()
            }
            .store(in: &cancellables)

        settings.$firConvolutionEnabled
            .combineLatest(settings.$firConvolutionMix)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] enabled, mix in
                guard let self else { return }
                self.kernel.firEngine.setEnabled(enabled && self.firMetadata != nil, mix: mix)
                self.reconcilePipeline()
            }
            .store(in: &cancellables)

        settings.$dspAudioScope
            .dropFirst()
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self = self else { return }
                self.silentTicksWhilePlaying = 0
                self.externalTrackSilentTicks = 0
                self.sourceSwitchHealAttempts = 0
                self.reconcilePipeline()
                self.updateMeterTimerSchedule()
            }
            .store(in: &cancellables)

        Publishers.CombineLatest(
            settings.$customAudioApps,
            settings.$excludedSystemAudioApps
        )
        .dropFirst()
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _, _ in
            guard let self = self else { return }
            self.silentTicksWhilePlaying = 0
            self.externalTrackSilentTicks = 0
            self.sourceSwitchHealAttempts = 0
            // Explicit capture/exclusion list edits must force-sync live tap membership
            // so removing an app takes effect immediately even while another app is playing.
            self.reconcilePipeline(forceMembershipSync: true)
            self.updateMeterTimerSchedule()
        }
        .store(in: &cancellables)

        settings.$activeMusicSource
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self = self else { return }
                self.silentTicksWhilePlaying = 0
                self.externalTrackSilentTicks = 0
                self.sourceSwitchHealAttempts = 0
                if self.needsDSP {
                    // Never force-rebuild a live Process Tap just for browsing another tab;
                    // only sync membership when a new app actually starts outputting audio.
                    self.reconcilePipeline()
                    self.updateMeterTimerSchedule()
                    self.pushDSPParameters()
                }
            }
            .store(in: &cancellables)

        Publishers.CombineLatest4(
            settings.$monoMakerEnabled,
            settings.$monoMakerCutoffHz,
            settings.$polarityInvertMode,
            settings.$tpdfDitherMode
        )
        .dropFirst()
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _, _, _, _ in
            guard let self else { return }
            self.reconcilePipeline()
            self.pushDSPParameters()
        }
        .store(in: &cancellables)

        Publishers.CombineLatest3(
            settings.$msebEnabled,
            settings.$msebSettings,
            settings.$aaFilterMode
        )
        .dropFirst()
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _, _, _ in
            guard let self else { return }
            self.reconcilePipeline()
            self.pushDSPParameters()
        }
        .store(in: &cancellables)

        Publishers.CombineLatest4(
            settings.$iso226Enabled,
            settings.$iso226LevelPhon,
            settings.$iso226VolumeLinked,
            settings.$roomCondition
        )
        .dropFirst()
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _, _, _, _ in
            guard let self else { return }
            self.reconcilePipeline()
            self.pushDSPParameters()
        }
        .store(in: &cancellables)

        Publishers.CombineLatest(
            settings.$deEsserAmount,
            settings.$subBassExciterAmount
        )
        .dropFirst()
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _, _ in
            guard let self else { return }
            self.reconcilePipeline()
            self.pushDSPParameters()
        }
        .store(in: &cancellables)

        playbackState.$volume
            .removeDuplicates { abs($0 - $1) < 1.5 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.settings.iso226Enabled, self.settings.iso226VolumeLinked else { return }
                self.pushDSPParameters()
            }
            .store(in: &cancellables)

        settings.$limiterCeilingMode
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.pushDSPParameters()
            }
            .store(in: &cancellables)

        Publishers.CombineLatest4(
            settings.$tiltEQDB,
            settings.$imagerLowWidth,
            settings.$imagerMidWidth,
            settings.$imagerHighWidth
        )
        .dropFirst()
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _, _, _, _ in
            guard let self else { return }
            self.reconcilePipeline()
            self.pushDSPParameters()
        }
        .store(in: &cancellables)

        Publishers.CombineLatest3(
            settings.$transientAttack,
            settings.$transientSustain,
            settings.$loudnessTargetLUFS
        )
        .dropFirst()
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _, _, _ in
            guard let self else { return }
            self.reconcilePipeline()
            self.pushDSPParameters()
        }
        .store(in: &cancellables)

        playbackState.$isPlaying
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isPlaying in
                guard let self = self else { return }
                if isPlaying && self.needsDSP {
                    if self.aggregateDeviceID == AudioObjectID(kAudioObjectUnknown) {
                        self.reconcilePipeline()
                    } else if case .permissionRequired = self.status {
                        self.scheduleSafeTapRestart(delayMs: 120)
                    }
                }
                self.syncFFTCaptureFlag()
                self.updateMeterTimerSchedule()
            }
            .store(in: &cancellables)
    }

    private func pushDSPParameters() {
        let preview = previewProfileOverride
        let activePEQEnabled = (preview != nil) ? true : peqStore.isEnabled
        let activePreamp = preview?.preamp ?? peqStore.activeProfile.preamp
        let activeBands = preview?.bands ?? peqStore.activeProfile.bands
        let activeSoloID: UUID? = (preview != nil) ? nil : peqStore.soloBandID

        let trimDB: Double
        if let override = abxLoudnessTrimOverrideDB {
            trimDB = override
        } else if preview == nil && settings.abEqualLoudnessMatch && peqStore.isEnabled && peqStore.soloBandID == nil {
            trimDB = peqStore.loudnessMatchTrimDB(sampleRate: currentSampleRate)
        } else {
            trimDB = 0.0
        }

        // Apply TIDAL's 64-bit software gain/mute strictly on the Process Tap kernel (never Local Lossless).
        let processTapTrimDB: Double
        if settings.activeMusicSource == .tidal {
            processTapTrimDB = tidalDSPMuted ? -96.0 : (trimDB + tidalDSPGainDB)
        } else {
            processTapTrimDB = trimDB
        }

        let effectivePhon = settings.iso226VolumeLinked
            ? ISO226LoudnessContour.phonForVolume(playbackState.volume)
            : settings.iso226LevelPhon
        if abs(effectiveISO226Phon - effectivePhon) >= 0.4 {
            effectiveISO226Phon = effectivePhon
        }

        func applyParams(to target: RealTimeDSPKernel, trim: Double, sampleRate: Double) {
            target.updateParameters(
                peqEnabled: activePEQEnabled,
                preampDB: activePreamp,
                bands: activeBands,
                soloBandID: activeSoloID,
                loudnessTrimDB: trim,
                loudnessEnabled: settings.loudnessNormalizationEnabled,
                nightModeEnabled: settings.nightModeEnabled,
                crossfeedMode: settings.crossfeedMode,
                balance: settings.stereoBalance,
                mono: settings.monoAudioEnabled,
                channelSwap: settings.channelSwapEnabled,
                monoMakerEnabled: settings.monoMakerEnabled,
                monoMakerCutoffHz: settings.monoMakerCutoffHz,
                polarityMode: settings.polarityInvertMode,
                ditherMode: settings.tpdfDitherMode,
                msebEnabled: settings.msebEnabled,
                msebSettings: settings.msebSettings,
                iso226Enabled: settings.iso226Enabled,
                iso226LevelPhon: effectivePhon,
                roomCondition: settings.roomCondition,
                aaFilterMode: settings.aaFilterMode,
                limiterCeilingMode: settings.limiterCeilingMode,
                deEsserAmount: settings.deEsserAmount,
                subBassExciterAmount: settings.subBassExciterAmount,
                tiltEQDB: settings.tiltEQDB,
                imagerLowWidth: settings.imagerLowWidth,
                imagerMidWidth: settings.imagerMidWidth,
                imagerHighWidth: settings.imagerHighWidth,
                transientAttack: settings.transientAttack,
                transientSustain: settings.transientSustain,
                loudnessTargetLUFS: settings.loudnessTargetLUFS,
                stereoWidth: settings.stereoWidth,
                tubeWarmth: settings.tubeWarmth,
                spatialMode: settings.spatialAudioMode,
                spatialDepth: settings.spatialAudioDepth,
                spatialRoomSize: settings.spatialRoomSize,
                spatialWidth: settings.spatialWidth,
                spatialDecay: settings.spatialDecay,
                spatialBrightness: settings.spatialBrightness,
                spatialVocalFocus: settings.spatialVocalFocus,
                toneBassDB: settings.toneBassDB,
                toneTrebleDB: settings.toneTrebleDB,
                sampleRate: sampleRate
            )
        }

        applyParams(to: kernel, trim: processTapTrimDB, sampleRate: currentSampleRate)
        if let dk = directKernel {
            applyParams(to: dk, trim: trimDB, sampleRate: directKernelSampleRate)
        }
    }

    /// Creates (if needed) and returns the dedicated Direct-to-DSP 64-bit kernel for Local Lossless playback.
    func makeDirectKernel(sampleRate: Double) -> RealTimeDSPKernel {
        if directKernel == nil {
            directKernel = RealTimeDSPKernel()
        }
        directKernelSampleRate = max(8_000, sampleRate)
        pushDSPParameters()
        syncFFTCaptureFlag()
        updateMeterTimerSchedule()
        return directKernel!
    }

    func updateDirectKernelSampleRate(_ sampleRate: Double) {
        let sr = max(8_000, sampleRate)
        guard directKernel != nil, abs(directKernelSampleRate - sr) > 1.0 else { return }
        directKernelSampleRate = sr
        directKernel?.resetStates()
        pushDSPParameters()
        syncFFTCaptureFlag()
        updateMeterTimerSchedule()
    }

    func handleExternalTrackChanged() {
        // Do NOT call kernel.resetStates() on live track transitions — zeroing active biquad, FIR,
        // crossfeed, and spatial FDN buffers while TIDAL/Spotify/Apple Music audio is already flowing
        // (especially gapless/crossfaded intros) causes audible pops/crackles on every song change.
        externalTrackSilentTicks = 0
        silentTicksWhilePlaying = 0
        if needsDSP {
            if aggregateDeviceID == AudioObjectID(kAudioObjectUnknown) {
                reconcilePipeline()
            } else {
                // Only attaches a new Process Tap if another app genuinely started outputting audio.
                reconcilePipeline()
                // Ensure sample rate matches in case Apple Music / TIDAL Lossless changed output rate
                let newSR = nominalSampleRate(of: aggregateDeviceID)
                if newSR >= 8_000, abs(newSR - currentSampleRate) > 1.0 {
                    currentSampleRate = newSR
                    pushDSPParameters()
                }
                updateMeterTimerSchedule()
            }
        }
    }

    private func cancelPendingRestart() {
        restartGeneration &+= 1
        safeRestartTask?.cancel()
        safeRestartTask = nil
    }

    private func scheduleSafeTapRestart(delayMs: UInt64 = 120) {
        cancelPendingRestart()
        guard needsDSP else {
            teardownTapPipeline()
            status = .bypassed
            return
        }
        guard settings.audioCapturePermissionConfirmed else {
            teardownTapPipeline()
            status = .permissionRequired
            return
        }
        let gen = restartGeneration
        // Coalesce overlapping CoreAudio listener triggers: keep task ownership until completion
        // and guard every await with `restartGeneration` so two pipelines can never overlap.
        safeRestartTask = Task { [weak self] in
            defer {
                if let self, self.restartGeneration == gen {
                    self.safeRestartTask = nil
                }
            }
            if delayMs > 0 {
                try? await Task.sleep(nanoseconds: delayMs * 1_000_000)
            }
            guard !Task.isCancelled, let self = self, self.restartGeneration == gen else { return }
            guard self.needsDSP else {
                self.teardownTapPipeline()
                self.status = .bypassed
                return
            }
            let mode = self.settings.dspAudioScope
            let switchingTopology = (self.aggregateDeviceID != AudioObjectID(kAudioObjectUnknown))
                && (self.activeTapMode != mode)
            self.teardownTapPipeline()
            // When flipping between System-Wide (global tap) and Selected Apps (mixdown tap),
            // give coreaudiod a brief settle window to release the old CATapDescription cleanly
            // before registering the new topology; otherwise audio can bypass until PEQ is toggled.
            if switchingTopology {
                try? await Task.sleep(nanoseconds: 150_000_000)
                guard !Task.isCancelled,
                      self.restartGeneration == gen,
                      self.needsDSP,
                      self.settings.audioCapturePermissionConfirmed else {
                    return
                }
            }
            // Guard against starting a duplicate pipeline if another call raced ahead.
            guard self.aggregateDeviceID == AudioObjectID(kAudioObjectUnknown) else { return }
            let currentMode = self.settings.dspAudioScope
            switch currentMode {
            case .systemWide:
                let excluded = self.findExcludedSystemAudioProcesses()
                self.startTapPipeline(mode: .systemWide, processObjects: excluded)
            case .selectedApps:
                let targets = self.findSelectedAudioProcessesDetailed().map(\.objID)
                guard !targets.isEmpty else {
                    self.status = .waitingForPlayback
                    return
                }
                self.startTapPipeline(mode: .selectedApps, processObjects: targets)
            }
        }
    }

    private func reconcilePipeline(forceMembershipSync: Bool = false) {
        guard needsDSP else {
            cancelPendingRestart()
            emptyProcessTeardownTask?.cancel()
            emptyProcessTeardownTask = nil
            teardownTapPipeline()
            status = .bypassed
            return
        }

        // Wait until the user explicitly approves via our Permissions screen before triggering macOS's TCC popup.
        guard settings.audioCapturePermissionConfirmed else {
            cancelPendingRestart()
            emptyProcessTeardownTask?.cancel()
            emptyProcessTeardownTask = nil
            teardownTapPipeline()
            status = .permissionRequired
            return
        }

        let mode = settings.dspAudioScope
        switch mode {
        case .systemWide:
            emptyProcessTeardownTask?.cancel()
            emptyProcessTeardownTask = nil

            let excluded = findExcludedSystemAudioProcesses()
            let excludedSet = Set(excluded)
            if aggregateDeviceID != AudioObjectID(kAudioObjectUnknown)
                && activeTapMode == .systemWide
                && excludedSet == tappedProcessObjects {
                pushDSPParameters()
                return
            }

            if aggregateDeviceID != AudioObjectID(kAudioObjectUnknown) {
                scheduleSafeTapRestart(delayMs: 120)
            } else {
                cancelPendingRestart()
                startTapPipeline(mode: .systemWide, processObjects: excluded)
            }

        case .selectedApps:
            let detailed = findSelectedAudioProcessesDetailed()
            let targetProcesses = detailed.map(\.objID)
            guard !targetProcesses.isEmpty else {
                // Debounce teardown so brief HAL resets during track switches never drop the tap
                if aggregateDeviceID != AudioObjectID(kAudioObjectUnknown) {
                    if emptyProcessTeardownTask == nil {
                        emptyProcessTeardownTask = Task { [weak self] in
                            try? await Task.sleep(nanoseconds: 1_500_000_000)
                            guard !Task.isCancelled, let self = self else { return }
                            self.emptyProcessTeardownTask = nil
                            if self.settings.dspAudioScope == .selectedApps && self.findSelectedAudioProcessesDetailed().isEmpty {
                                self.teardownTapPipeline()
                                self.status = .waitingForPlayback
                            }
                        }
                    }
                } else {
                    status = .waitingForPlayback
                }
                return
            }

            emptyProcessTeardownTask?.cancel()
            emptyProcessTeardownTask = nil

            let targetSet = Set(targetProcesses)
            if aggregateDeviceID != AudioObjectID(kAudioObjectUnknown) && activeTapMode == .selectedApps {
                if targetSet == tappedProcessObjects {
                    pushDSPParameters()
                    return
                }
                // Only rebuild a live Process Tap when membership sync is explicitly requested
                // (e.g. tab switch) or a genuinely new *actively playing* process appears.
                let newActive = detailed.filter { $0.isRunningOutput && !tappedProcessObjects.contains($0.objID) }
                if !forceMembershipSync && newActive.isEmpty {
                    pushDSPParameters()
                    return
                }
            }

            if aggregateDeviceID != AudioObjectID(kAudioObjectUnknown) {
                scheduleSafeTapRestart(delayMs: 120)
            } else {
                cancelPendingRestart()
                startTapPipeline(mode: .selectedApps, processObjects: targetProcesses)
            }
        }
    }

    // MARK: - CoreAudio Multi-App & System-Wide Process Discovery

    private static let coreMusicBundleIDs: Set<String> = [
        "com.spotify.client",
        "com.apple.Music",
        "com.apple.iTunes",
        "com.tidal.desktop"
    ]

    private func ownProcessObjectID() -> AudioObjectID {
        var pid = getpid()
        var objID = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let st = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &addr,
            UInt32(MemoryLayout<pid_t>.size),
            &pid,
            &size,
            &objID
        )
        if st == noErr && objID != AudioObjectID(kAudioObjectUnknown) {
            return objID
        }
        return AudioObjectID(kAudioObjectUnknown)
    }

    private func allCoreAudioProcessObjects() -> [(objID: AudioObjectID, pid: pid_t, bundleID: String, isRunningOutput: Bool)] {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr,
              size > 0 else { return [] }

        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        var ids = [AudioObjectID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else {
            return []
        }

        var result: [(AudioObjectID, pid_t, String, Bool)] = []
        result.reserveCapacity(ids.count)

        for objID in ids {
            var pidAddr = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyPID,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var pid: pid_t = 0
            var pidSize = UInt32(MemoryLayout<pid_t>.size)
            guard AudioObjectGetPropertyData(objID, &pidAddr, 0, nil, &pidSize, &pid) == noErr else { continue }

            var bidAddr = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyBundleID,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var cfStr: Unmanaged<CFString>?
            var bidSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            AudioObjectGetPropertyData(objID, &bidAddr, 0, nil, &bidSize, &cfStr)
            let bundleID = (cfStr?.takeRetainedValue() as String?) ?? ""

            var runAddr = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyIsRunningOutput,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var running: UInt32 = 0
            var runSize = UInt32(MemoryLayout<UInt32>.size)
            AudioObjectGetPropertyData(objID, &runAddr, 0, nil, &runSize, &running)

            result.append((objID, pid, bundleID, running != 0))
        }
        return result
    }

    /// Resolves whether a CoreAudio process (including WebKit/Chromium/Electron audio helpers) belongs to any bundleID in `targetBundleIDs`.
    private func processMatchesBundleIDs(
        pid: pid_t,
        bundleID: String,
        targetBundleIDs: Set<String>,
        respCache: inout [pid_t: String]
    ) -> Bool {
        guard !targetBundleIDs.isEmpty else { return false }
        if !bundleID.isEmpty {
            if targetBundleIDs.contains(bundleID) { return true }
            if targetBundleIDs.contains(where: { bundleID.hasPrefix($0 + ".") }) { return true }
        }
        if let fn = responsiblePidFn {
            let respPID = fn(pid)
            if respPID > 0 {
                let parentBID: String
                if let cached = respCache[respPID] {
                    parentBID = cached
                } else {
                    let resolved = NSRunningApplication(processIdentifier: respPID)?.bundleIdentifier ?? ""
                    respCache[respPID] = resolved
                    parentBID = resolved
                }
                if !parentBID.isEmpty && targetBundleIDs.contains(parentBID) {
                    return true
                }
            }
        }
        return false
    }

    private func findSelectedAudioProcessesDetailed() -> [(objID: AudioObjectID, bundleID: String, isRunningOutput: Bool)] {
        let myPID = getpid()
        let activeSource = settings.activeMusicSource
        let customIDs = Set(settings.customAudioApps.map(\.bundleID))
        var respCache: [pid_t: String] = [:]
        var matched: [(AudioObjectID, String, Bool)] = []

        for entry in allCoreAudioProcessObjects() {
            if entry.pid == myPID { continue }

            // 1. Built-in 4-App Music Hub: only include the currently active tab (pre-armed for instant Play)
            //    or a hub process actively outputting audio (`isRunningOutput`). Idle background music apps
            //    are excluded so CATapDescription(stereoMixdownOfProcesses:) never sums/interferes with them.
            if entry.bundleID == "com.apple.WebKit.GPU" || entry.bundleID == "com.apple.WebKit.WebContent" {
                if (activeSource == .youtubeMusic || entry.isRunningOutput),
                   let fn = responsiblePidFn, fn(entry.pid) == myPID {
                    matched.append((entry.objID, entry.bundleID, entry.isRunningOutput))
                    continue
                }
            } else if entry.bundleID == "com.spotify.client" || entry.bundleID.hasPrefix("com.spotify.client.") {
                if activeSource == .spotify || entry.isRunningOutput {
                    matched.append((entry.objID, entry.bundleID, entry.isRunningOutput))
                }
                continue
            } else if entry.bundleID == "com.apple.Music" || entry.bundleID == "com.apple.iTunes" {
                if activeSource == .appleMusic || entry.isRunningOutput {
                    matched.append((entry.objID, entry.bundleID, entry.isRunningOutput))
                }
                continue
            } else if entry.bundleID == "com.tidal.desktop" || entry.bundleID.hasPrefix("com.tidal.desktop.") {
                if activeSource == .tidal || entry.isRunningOutput {
                    matched.append((entry.objID, entry.bundleID, entry.isRunningOutput))
                }
                continue
            }

            // 2. User-selected Custom Apps (including Safari/Chrome/Arc/TIDAL/Discord helper processes)
            if processMatchesBundleIDs(pid: entry.pid, bundleID: entry.bundleID, targetBundleIDs: customIDs, respCache: &respCache) {
                matched.append((entry.objID, entry.bundleID, entry.isRunningOutput))
            }
        }

        return matched
    }

    private func findExcludedSystemAudioProcesses() -> [AudioObjectID] {
        let myPID = getpid()
        let excludedIDs = Set(settings.excludedSystemAudioApps.map(\.bundleID))
        var respCache: [pid_t: String] = [:]
        var excluded: Set<AudioObjectID> = []

        // CRITICAL: Always exclude our own app's audio output process to guarantee zero feedback loop!
        let ownObj = ownProcessObjectID()
        if ownObj != AudioObjectID(kAudioObjectUnknown) {
            excluded.insert(ownObj)
        }

        for entry in allCoreAudioProcessObjects() {
            if entry.pid == myPID {
                excluded.insert(entry.objID)
                continue
            }
            if processMatchesBundleIDs(pid: entry.pid, bundleID: entry.bundleID, targetBundleIDs: excludedIDs, respCache: &respCache) {
                excluded.insert(entry.objID)
            }
        }

        return Array(excluded).sorted()
    }

    /// Discovers running & audio-capable macOS apps (resolving browser/Electron helpers to their real parent app)
    /// so the user can toggle Custom Apps or System-Wide Exclusions in 1 click.
    func discoverAvailableAudioApps(includeCoreMusicApps: Bool) -> [DiscoverableAudioApp] {
        let myPID = getpid()
        let myBundleID = Bundle.main.bundleIdentifier ?? "com.nonbytes.auralis"
        var playingByBundle: [String: Bool] = [:]
        var appByBundle: [String: (name: String, url: URL?)] = [:]

        // 1. Scan active CoreAudio processes & resolve helpers (WebKit, Chrome Helper, etc.) to parent GUI apps
        for entry in allCoreAudioProcessObjects() {
            guard entry.pid != myPID else { continue }
            let respPID = responsiblePidFn?(entry.pid) ?? entry.pid
            if respPID == myPID { continue }

            let app = NSRunningApplication(processIdentifier: respPID) ?? NSRunningApplication(processIdentifier: entry.pid)
            guard let runningApp = app,
                  runningApp.activationPolicy == .regular,
                  let bid = runningApp.bundleIdentifier,
                  bid != myBundleID else { continue }
            if !includeCoreMusicApps && Self.coreMusicBundleIDs.contains(bid) { continue }

            let displayName = runningApp.localizedName ?? bid
            appByBundle[bid] = (displayName, runningApp.bundleURL)
            if entry.isRunningOutput {
                playingByBundle[bid] = true
            }
        }

        // 2. Include all regular running macOS apps so users can pick apps before pressing play
        for app in NSWorkspace.shared.runningApplications {
            guard app.activationPolicy == .regular,
                  let bid = app.bundleIdentifier,
                  bid != myBundleID else { continue }
            if !includeCoreMusicApps && Self.coreMusicBundleIDs.contains(bid) { continue }
            if appByBundle[bid] == nil {
                appByBundle[bid] = (app.localizedName ?? bid, app.bundleURL)
            }
        }

        // 3. Include already-saved Custom / Excluded apps even if currently closed so user can remove them
        let savedList = includeCoreMusicApps ? settings.excludedSystemAudioApps : settings.customAudioApps
        for saved in savedList {
            if appByBundle[saved.bundleID] == nil {
                let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: saved.bundleID)
                appByBundle[saved.bundleID] = (saved.name, url)
            }
        }

        let selectedIDs = Set(savedList.map(\.bundleID))
        return appByBundle.map { bid, info in
            DiscoverableAudioApp(
                bundleID: bid,
                name: info.name,
                isPlayingAudio: playingByBundle[bid] ?? false,
                appURL: info.url
            )
        }
        .sorted { a, b in
            if a.isPlayingAudio != b.isPlayingAudio { return a.isPlayingAudio }
            let aSel = selectedIDs.contains(a.bundleID)
            let bSel = selectedIDs.contains(b.bundleID)
            if aSel != bSel { return aSel }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    /// Detects headphones / Bluetooth / USB DAC outputs accurately via CoreAudio transport & data source properties.
    func currentOutputIsLikelyHeadphone() -> Bool {
        guard let info = defaultOutputDeviceInfo() else { return false }
        var transport: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var transportAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectGetPropertyData(info.id, &transportAddr, 0, nil, &size, &transport) == noErr {
            switch transport {
            case kAudioDeviceTransportTypeBluetooth,
                 kAudioDeviceTransportTypeBluetoothLE,
                 kAudioDeviceTransportTypeUSB:
                return true
            case kAudioDeviceTransportTypeBuiltIn:
                var dataSource: UInt32 = 0
                var dsSize = UInt32(MemoryLayout<UInt32>.size)
                var dsAddr = AudioObjectPropertyAddress(
                    mSelector: kAudioDevicePropertyDataSource,
                    mScope: kAudioDevicePropertyScopeOutput,
                    mElement: kAudioObjectPropertyElementMain
                )
                if AudioObjectGetPropertyData(info.id, &dsAddr, 0, nil, &dsSize, &dataSource) == noErr {
                    // FourCC 'hdpn' = 0x6864706e (wired 3.5mm headphones on Mac built-in jack)
                    if dataSource == 0x6864706e {
                        return true
                    }
                    // FourCC 'ispk' = 0x6973706b (built-in speakers)
                    if dataSource == 0x6973706b {
                        return false
                    }
                }
            default:
                break
            }
        }
        return SafeListeningService.isLikelyHeadphoneDevice(name: info.name)
    }

    private func defaultOutputDeviceInfo() -> (id: AudioDeviceID, uid: String, name: String)? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var devID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &devID) == noErr,
              devID != AudioDeviceID(kAudioObjectUnknown) else {
            return nil
        }

        var uidAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceUID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var cfUID: Unmanaged<CFString>?
        var uidSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(devID, &uidAddr, 0, nil, &uidSize, &cfUID) == noErr,
              let uid = cfUID?.takeRetainedValue() as String? else {
            return nil
        }

        var nameAddr = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var cfName: Unmanaged<CFString>?
        var nameSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        AudioObjectGetPropertyData(devID, &nameAddr, 0, nil, &nameSize, &cfName)
        let name = (cfName?.takeRetainedValue() as String?) ?? "Output"

        return (devID, uid, name)
    }

    private func enumerateOutputDevices() -> [AudioOutputDevice] {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr,
              size > 0 else { return [] }

        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else {
            return []
        }

        var devices: [AudioOutputDevice] = []
        for devID in ids {
            if devID == aggregateDeviceID { continue }
            var streamAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyStreams,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            var streamSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(devID, &streamAddr, 0, nil, &streamSize) == noErr,
                  streamSize > 0 else { continue }

            var uidAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDeviceUID,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var cfUID: Unmanaged<CFString>?
            var uidSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            guard AudioObjectGetPropertyData(devID, &uidAddr, 0, nil, &uidSize, &cfUID) == noErr,
                  let uid = cfUID?.takeRetainedValue() as String?,
                  !uid.hasPrefix("com.nonbytes.auralis.peq.agg."),
                  !uid.hasPrefix("com.nonbytes.ytm.peq.agg.") else { continue }

            var nameAddr = AudioObjectPropertyAddress(
                mSelector: kAudioObjectPropertyName,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var cfName: Unmanaged<CFString>?
            var nameSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            AudioObjectGetPropertyData(devID, &nameAddr, 0, nil, &nameSize, &cfName)
            let name = (cfName?.takeRetainedValue() as String?) ?? "Output"
            if name == "Auralis PEQ Engine" || name == "YouTube Music PEQ Engine" { continue }

            devices.append(AudioOutputDevice(uid: uid, id: devID, name: name))
        }
        return devices.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func nominalSampleRate(of deviceID: AudioDeviceID) -> Double {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var rate: Float64 = 48_000
        var size = UInt32(MemoryLayout<Float64>.size)
        if AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &rate) == noErr && rate >= 8_000 {
            return rate
        }
        return 48_000
    }

    private func isBluetoothDevice(_ deviceID: AudioDeviceID) -> Bool {
        var transport: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &transport) == noErr else {
            return false
        }
        return transport == kAudioDeviceTransportTypeBluetooth
            || transport == kAudioDeviceTransportTypeBluetoothLE
    }

    /// Requests a larger IO buffer on Bluetooth outputs to reduce CoreAudio Process Tap dropouts
    /// (especially when macOS Spatialize Stereo / Head Tracking is active).
    private func setPreferredBufferFrameSize(_ targetFrames: UInt32, on deviceID: AudioDeviceID) {
        var rangeAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyBufferFrameSizeRange,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var range = AudioValueRange()
        var rangeSize = UInt32(MemoryLayout<AudioValueRange>.size)
        var clamped = targetFrames
        if AudioObjectGetPropertyData(deviceID, &rangeAddr, 0, nil, &rangeSize, &range) == noErr,
           range.mMaximum >= range.mMinimum, range.mMinimum > 0 {
            clamped = UInt32(max(range.mMinimum, min(range.mMaximum, Double(targetFrames))))
        }

        var bufAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyBufferFrameSize,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var isSettable: DarwinBoolean = false
        guard AudioObjectIsPropertySettable(deviceID, &bufAddr, &isSettable) == noErr,
              isSettable.boolValue else { return }
        _ = AudioObjectSetPropertyData(
            deviceID,
            &bufAddr,
            0,
            nil,
            UInt32(MemoryLayout<UInt32>.size),
            &clamped
        )
    }

    /// Selects the exact matching sample rate when supported by the DAC, otherwise falls back
    /// to the closest supported rate in the same integer family (e.g. 44.1→88.2 before 96) or overall nearest.
    nonisolated static func nearestSupportedSampleRate(
        target: Double,
        supportedRanges: [(min: Double, max: Double)]
    ) -> Double? {
        guard target.isFinite, target >= 8_000, !supportedRanges.isEmpty else { return nil }
        for r in supportedRanges where target >= r.min - 0.5 && target <= r.max + 0.5 {
            return target
        }
        let candidates = supportedRanges.flatMap { [$0.min, $0.max] }.filter { $0 >= 8_000 }
        guard !candidates.isEmpty else { return nil }
        let is44kFamily = abs(target.truncatingRemainder(dividingBy: 44_100)) < 1.0
        if is44kFamily,
           let sameFamily = candidates
            .filter({ abs($0.truncatingRemainder(dividingBy: 44_100)) < 1.0 && $0 >= target })
            .min() {
            return sameFamily
        }
        return candidates.min { abs($0 - target) < abs($1 - target) }
    }

    private func supportedSampleRateRanges(of deviceID: AudioDeviceID) -> [(min: Double, max: Double)] {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyAvailableNominalSampleRates,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &addr, 0, nil, &dataSize) == noErr,
              dataSize >= MemoryLayout<AudioValueRange>.size else { return [] }
        let count = Int(dataSize) / MemoryLayout<AudioValueRange>.size
        var rawRanges = [AudioValueRange](repeating: AudioValueRange(mMinimum: 0, mMaximum: 0), count: count)
        guard AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &dataSize, &rawRanges) == noErr else { return [] }
        return rawRanges.map { (min: $0.mMinimum, max: $0.mMaximum) }
    }

    private var cachedCommonRatesDeviceID: AudioDeviceID = AudioDeviceID(kAudioObjectUnknown)
    private var cachedCommonRates: [Double] = []

    /// Returns standard audiophile DAC sample rates supported by the current default output device (cached per device).
    func supportedCommonSampleRates() -> [Double] {
        guard let info = defaultOutputDeviceInfo() else { return [] }
        if info.id == cachedCommonRatesDeviceID && !cachedCommonRates.isEmpty {
            return cachedCommonRates
        }
        let ranges = supportedSampleRateRanges(of: info.id)
        let standards: [Double] = [44_100, 48_000, 88_200, 96_000, 176_400, 192_000]
        let supported = standards.filter { target in
            ranges.contains { target >= $0.min - 1.0 && target <= $0.max + 1.0 }
        }
        cachedCommonRatesDeviceID = info.id
        cachedCommonRates = supported
        return supported
    }

    /// Returns the AudioDeviceID of the current macOS default output device (for Exclusive Hog Mode).
    func currentDefaultOutputDeviceID() -> AudioDeviceID {
        defaultOutputDeviceInfo()?.id ?? AudioObjectID(kAudioObjectUnknown)
    }

    /// Switches the current default output DAC sample rate to match a hi-res lossless track (when supported),
    /// and updates DSP filter coefficients to the new clock. Returns true when a match or switch succeeds.
    @discardableResult
    func matchOutputSampleRateIfNeeded(targetSampleRate: Double) -> Bool {
        guard let info = defaultOutputDeviceInfo() else { return false }
        let current = nominalSampleRate(of: info.id)
        if abs(current - targetSampleRate) <= 1.0 {
            if abs(currentSampleRate - current) > 1.0 {
                currentSampleRate = current
                pushDSPParameters()
            }
            return true
        }
        let ranges = supportedSampleRateRanges(of: info.id)
        guard let chosen = Self.nearestSupportedSampleRate(target: targetSampleRate, supportedRanges: ranges) else {
            return false
        }
        if abs(chosen - current) <= 1.0 { return true }
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var newRate = Float64(chosen)
        let status = AudioObjectSetPropertyData(info.id, &addr, 0, nil, UInt32(MemoryLayout<Float64>.size), &newRate)
        if status == noErr {
            currentSampleRate = chosen
            pushDSPParameters()
            return true
        }
        return false
    }

    // MARK: - Tap + Aggregate Device Lifecycle

    private func startTapPipeline(mode: DSPAudioScope, processObjects: [AudioObjectID]) {
        guard aggregateDeviceID == AudioObjectID(kAudioObjectUnknown),
              tapID == AudioObjectID(kAudioObjectUnknown) else {
            return
        }
        guard #available(macOS 14.2, *) else {
            status = .error("Requires macOS 14.2 or newer")
            return
        }
        guard let outInfo = defaultOutputDeviceInfo() else {
            status = .error("No default audio output device found")
            return
        }

        let tapDesc: CATapDescription
        switch mode {
        case .systemWide:
            tapDesc = CATapDescription(stereoGlobalTapButExcludeProcesses: processObjects)
            tapDesc.name = "AuralisSystemWideTap"
        case .selectedApps:
            tapDesc = CATapDescription(stereoMixdownOfProcesses: processObjects)
            tapDesc.name = "AuralisPEQTap"
        }
        tapDesc.isPrivate = true
        tapDesc.muteBehavior = .mutedWhenTapped

        var newTapID = AudioObjectID(kAudioObjectUnknown)
        let tapStatus = AudioHardwareCreateProcessTap(tapDesc, &newTapID)
        guard tapStatus == noErr, newTapID != AudioObjectID(kAudioObjectUnknown) else {
            handleTransientStartFailure("Process tap failed (\(tapStatus))")
            return
        }
        // Validate Process Tap ASBD before assuming stereo Float32 layout in the IOProc.
        var fmtAddr = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var tapASBD = AudioStreamBasicDescription()
        var fmtSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        if AudioObjectGetPropertyData(newTapID, &fmtAddr, 0, nil, &fmtSize, &tapASBD) == noErr {
            let isFloat32 = (tapASBD.mFormatID == kAudioFormatLinearPCM)
                && ((tapASBD.mFormatFlags & kAudioFormatFlagIsFloat) != 0)
                && (tapASBD.mBitsPerChannel == 32)
            guard isFloat32, tapASBD.mChannelsPerFrame >= 1, tapASBD.mSampleRate >= 8_000 else {
                AudioHardwareDestroyProcessTap(newTapID)
                handleTransientStartFailure("Unsupported tap audio format")
                return
            }
        }
        self.tapID = newTapID
        self.activeTapMode = mode
        self.tappedProcessObjects = Set(processObjects)

        let tapUUID = tapDesc.uuid.uuidString
        let aggUID = "com.nonbytes.auralis.peq.agg.\(UUID().uuidString)"
        let aggDict: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Auralis PEQ Engine",
            kAudioAggregateDeviceUIDKey: aggUID,
            kAudioAggregateDeviceMainSubDeviceKey: outInfo.uid,
            kAudioAggregateDeviceClockDeviceKey: outInfo.uid,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [
                [
                    kAudioSubDeviceUIDKey: outInfo.uid,
                    kAudioSubDeviceDriftCompensationKey: false
                ]
            ],
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapUIDKey: tapUUID,
                    // Tap shares the exact HAL clock of outInfo.uid; disabling redundant drift-SRC prevents crackling
                    kAudioSubTapDriftCompensationKey: false
                ]
            ]
        ]

        var newAggID = AudioObjectID(kAudioObjectUnknown)
        let aggStatus = AudioHardwareCreateAggregateDevice(aggDict as CFDictionary, &newAggID)
        guard aggStatus == noErr, newAggID != AudioObjectID(kAudioObjectUnknown) else {
            handleTransientStartFailure("Aggregate device failed (\(aggStatus))")
            return
        }
        self.aggregateDeviceID = newAggID

        // Give Bluetooth outputs extra IO buffer headroom (1024 frames ≈ 21 ms @ 48 kHz)
        // to minimize CoreAudio Process Tap dropouts on track starts and head-tracked links.
        let isBT = isBluetoothDevice(outInfo.id)
        self.isBluetoothOutputActive = isBT
        if isBT {
            setPreferredBufferFrameSize(1024, on: newAggID)
        }

        currentSampleRate = nominalSampleRate(of: newAggID)
        kernel.resetStates()
        pushDSPParameters()
        syncFFTCaptureFlag()

        let dspKernel = self.kernel
        var newIOProcID: AudioDeviceIOProcID?
        let procStatus = AudioDeviceCreateIOProcIDWithBlock(
            &newIOProcID,
            newAggID,
            nil
        ) { _, inInputData, _, outOutputData, _ in
            dspKernel.process(input: inInputData, output: outOutputData)
        }

        guard procStatus == noErr, let validProcID = newIOProcID else {
            handleTransientStartFailure("IOProc creation failed (\(procStatus))")
            return
        }
        self.ioProcID = validProcID

        let startStatus = AudioDeviceStart(newAggID, validProcID)
        guard startStatus == noErr else {
            handleTransientStartFailure("AudioDeviceStart failed (\(startStatus))")
            return
        }

        startRetryAttempts = 0
        silentTicksWhilePlaying = 0
        status = .active(sampleRate: Int(round(currentSampleRate)), outputName: outInfo.name)
        updateMeterTimerSchedule()
    }

    private func handleTransientStartFailure(_ message: String) {
        teardownTapPipeline()
        if needsDSP && startRetryAttempts < 3 {
            startRetryAttempts += 1
            status = .waitingForPlayback
            scheduleSafeTapRestart(delayMs: 450)
        } else {
            status = .error(message)
        }
    }

    private func teardownTapPipeline() {
        let keepDirectLocalMeter = (settings.activeMusicSource == .localFiles && directKernel != nil)
        kernel.setFFTCaptureEnabled(false, preEQEnabled: false)
        if !keepDirectLocalMeter {
            meterTimer?.invalidate()
            meterTimer = nil
            directKernel?.setFFTCaptureEnabled(false, preEQEnabled: false)
            spectrumAnalyzer.reset()
            preSpectrumAnalyzer.reset()
            for i in 0..<peakHoldWork.count { peakHoldWork[i] = 0 }
            meter.resetLevels()
            meter.resetSpectrumIfNeeded()
        }
        silentTicksWhilePlaying = 0

        if aggregateDeviceID != AudioObjectID(kAudioObjectUnknown) {
            if let procID = ioProcID {
                AudioDeviceStop(aggregateDeviceID, procID)
                AudioDeviceDestroyIOProcID(aggregateDeviceID, procID)
                ioProcID = nil
            }
            AudioHardwareDestroyAggregateDevice(aggregateDeviceID)
            aggregateDeviceID = AudioObjectID(kAudioObjectUnknown)
        }

        if tapID != AudioObjectID(kAudioObjectUnknown) {
            if #available(macOS 14.2, *) {
                AudioHardwareDestroyProcessTap(tapID)
            }
            tapID = AudioObjectID(kAudioObjectUnknown)
        }

        tappedProcessObjects.removeAll()
    }

    // MARK: - Power-Aware Live Metering & FFT Updates

    private func updateMeterTimerSchedule() {
        meterTimer?.invalidate()
        meterTimer = nil

        let hasAudioPipeline = (aggregateDeviceID != AudioObjectID(kAudioObjectUnknown))
            || (settings.activeMusicSource == .localFiles && directKernel != nil)
        guard hasAudioPipeline else { return }

        if anyVisualizerVisible {
            // Smooth ~22 fps metering + RTA FFT while PEQ Studio or Cinema Mode is open
            // (stays live even if Spotify / Apple Music is playing while browsing another tab)
            let interval = playbackState.isPlaying ? 0.045 : 0.08
            meterTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.pollMetersAndFFT(intervalSeconds: interval) }
            }
            meterTimer?.tolerance = 0.015
        } else if playbackState.isPlaying {
            // Keep a lightweight 0.5s watchdog active for every playing source (including YouTube Music)
            // so a dead/stale Process Tap can always self-heal even when visualizers & skip-silence are off.
            meterTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.pollMetersAndFFT(intervalSeconds: 0.5) }
            }
            meterTimer?.tolerance = 0.12
        } else {
            trailingSilenceSeconds = 0
            externalTrackSilentTicks = 0
            meter.resetLevels()
        }
    }

    private func pollMetersAndFFT(intervalSeconds: Double) {
        let activeKernel = (settings.activeMusicSource == .localFiles ? directKernel : nil) ?? kernel
        let peaks = activeKernel.consumePeaks()
        // Keep compact status-bar meters (LUFS, dBTP, GR) updated even on the 0.5s watchdog tick.
        let grThreshold: Float = anyVisualizerVisible ? 0.04 : 0.08
        let levelThreshold: Float = anyVisualizerVisible ? 0.15 : 0.25
        let grDB: Float = peaks.minLimGain < 0.999 ? max(0, -20.0 * log10f(max(peaks.minLimGain, 1e-4))) : 0
        let nextGR = grDB > meter.gainReductionDB ? grDB : (meter.gainReductionDB * 0.72 + grDB * 0.28)
        let settledGR: Float = nextGR < 0.02 ? 0 : nextGR
        if abs(meter.gainReductionDB - settledGR) > grThreshold || (settledGR == 0 && meter.gainReductionDB != 0) {
            meter.gainReductionDB = settledGR
        }

        let tpDB: Float = peaks.truePeak > 0.00002 ? max(-96, 20.0 * log10f(peaks.truePeak)) : -96
        let smoothedTP: Float = tpDB > meter.truePeakDBTP ? tpDB : (meter.truePeakDBTP * 0.88 + tpDB * 0.12)
        if abs(meter.truePeakDBTP - smoothedTP) > levelThreshold {
            meter.truePeakDBTP = smoothedTP
        }
        if peaks.kSampleCount > 0 {
            let meanSq = peaks.kEnergySum / Double(peaks.kSampleCount)
            let blockLUFS: Float = meanSq > 1e-10 ? Float(max(-70.0, -0.691 + 10.0 * log10(meanSq))) : -70.0
            let alpha: Float = blockLUFS > meter.shortTermLUFS ? 0.18 : 0.05
            let nextLUFS = meter.shortTermLUFS * (1 - alpha) + blockLUFS * alpha
            if abs(meter.shortTermLUFS - nextLUFS) > levelThreshold {
                meter.shortTermLUFS = nextLUFS
            }
            if anyVisualizerVisible {
                let nextDR = max(0, min(40, smoothedTP - nextLUFS))
                if abs(meter.dynamicRangeDB - nextDR) > 0.2 {
                    meter.dynamicRangeDB = nextDR
                }
            }
        }

        if anyVisualizerVisible {
            let newL = min(max(peaks.outL, 0), 1)
            let newR = min(max(peaks.outR, 0), 1)
            if abs(meter.levelL - newL) > 0.004 || (newL == 0 && meter.levelL != 0) {
                meter.levelL = newL
            }
            if abs(meter.levelR - newR) > 0.004 || (newR == 0 && meter.levelR != 0) {
                meter.levelR = newR
            }

            if peaks.didClip {
                clipHoldUntil = Date().addingTimeInterval(1.5)
                if !meter.isClipping { meter.isClipping = true }
            } else if meter.isClipping && Date() > clipHoldUntil {
                meter.isClipping = false
            }

            let denom = sqrt(peaks.corrL2 * peaks.corrR2)
            if denom > 1e-9 {
                let corr = Float(max(-1.0, min(1.0, peaks.corrLR / denom)))
                let nextCorr = meter.phaseCorrelation * 0.72 + corr * 0.28
                if abs(meter.phaseCorrelation - nextCorr) > 0.015 {
                    meter.phaseCorrelation = nextCorr
                }
            }

            if (isCinemaSpectrumVisible || isExternalDeckSpectrumVisible || isScopeVisible || settings.showSpectrumAnalyzer),
               activeKernel.snapshotFFTSamples(into: &fftScratchBuffer) {
                let fftSR = (settings.activeMusicSource == .localFiles && directKernel != nil) ? directKernelSampleRate : currentSampleRate
                let bands = spectrumAnalyzer.computeBands(samples: fftScratchBuffer, sampleRate: fftSR)
                let hasEnergy = bands.contains(where: { $0 > 0.002 })
                if hasEnergy {
                    meter.spectrumBins = bands
                    if isScopeVisible {
                        var rows = meter.waterfallRows
                        rows.append(bands)
                        if rows.count > DSPMeterState.maxWaterfallRows {
                            rows.removeFirst(rows.count - DSPMeterState.maxWaterfallRows)
                        }
                        meter.waterfallRows = rows
                    }
                    if isMeteringVisible && settings.showSpectrumPeakHold {
                        var changed = false
                        for i in 0..<bands.count {
                            if bands[i] >= peakHoldWork[i] {
                                peakHoldWork[i] = bands[i]
                                changed = true
                            } else {
                                let decayed = max(0, peakHoldWork[i] - 0.012)
                                if abs(decayed - peakHoldWork[i]) > 0.002 {
                                    peakHoldWork[i] = decayed
                                    changed = true
                                }
                            }
                        }
                        if changed { meter.peakHoldBins = peakHoldWork }
                    }
                } else {
                    for i in 0..<peakHoldWork.count { peakHoldWork[i] = max(0, peakHoldWork[i] - 0.025) }
                    meter.resetSpectrumIfNeeded()
                }

                if isMeteringVisible && settings.showPreEQSpectrum,
                   activeKernel.snapshotPreFFTSamples(into: &preFFTScratchBuffer) {
                    let preBands = preSpectrumAnalyzer.computeBands(samples: preFFTScratchBuffer, sampleRate: currentSampleRate)
                    if preBands.contains(where: { $0 > 0.002 }) {
                        meter.preSpectrumBins = preBands
                    } else if meter.preSpectrumBins.contains(where: { $0 > 0.001 }) {
                        meter.preSpectrumBins = DSPMeterState.emptySpectrum
                    }
                }
            }
            if isScopeVisible,
               activeKernel.snapshotScopeSamples(intoL: &scopeScratchL, intoR: &scopeScratchR) {
                meter.scopeL = scopeScratchL
                meter.scopeR = scopeScratchR
            }
        }

        // Lightweight periodic check for playing external apps with per-app PEQ bindings
        externalAppPollTicks += 1
        if Double(externalAppPollTicks) * intervalSeconds >= 1.5 {
            externalAppPollTicks = 0
            checkExternalAppBindingsIfNeeded()
        }

        // Smart Skip Silence (long trailing silence or dead hidden-track gaps)
        if settings.skipSilenceEnabled
            && playbackState.isPlaying
            && !playbackState.isMuted
            && playbackState.volume > 5
            && playbackState.duration > 30
            && playbackState.currentTime > 15
            && hasVerifiedSignalOnce {
            let maxIn = max(peaks.inL, peaks.inR)
            if maxIn < 0.002 { // below -54 dBFS
                trailingSilenceSeconds += intervalSeconds
                let nearEnd = playbackState.currentTime >= playbackState.duration * 0.65
                let threshold: Double = nearEnd ? 3.5 : 5.5
                if trailingSilenceSeconds >= threshold && Date().timeIntervalSince(lastSkipSilenceAt) > 6.0 {
                    trailingSilenceSeconds = 0
                    lastSkipSilenceAt = Date()
                    onTrailingSilenceDetected?()
                }
            } else {
                trailingSilenceSeconds = 0
            }
        } else {
            trailingSilenceSeconds = 0
        }

        if playbackState.isPlaying && !playbackState.isMuted && playbackState.volume > 5 {
            if peaks.inL < 0.00005 && peaks.inR < 0.00005 {
                let dur = playbackState.duration
                let pos = playbackState.currentTime
                // Skip auto-heal only during natural track-end fade-outs; never block healing at song start
                // so a stale/dead tap after switching YouTube Music tracks recovers fast instead of staying silent.
                let inOutroFade = dur > 10.0 && pos >= dur - 4.0
                silentTicksWhilePlaying += 1
                if !inOutroFade && (hasVerifiedSignalOnce || sourceSwitchHealAttempts < 2) {
                    externalTrackSilentTicks += 1
                    let healThreshold: Double = hasVerifiedSignalOnce ? 2.5 : 1.8
                    if Double(externalTrackSilentTicks) * intervalSeconds >= healThreshold {
                        externalTrackSilentTicks = 0
                        silentTicksWhilePlaying = 0
                        if !hasVerifiedSignalOnce {
                            sourceSwitchHealAttempts += 1
                        }
                        scheduleSafeTapRestart(delayMs: 120)
                        return
                    }
                } else if !hasVerifiedSignalOnce && Double(silentTicksWhilePlaying) * intervalSeconds >= 3.0 {
                    status = .permissionRequired
                }
            } else {
                silentTicksWhilePlaying = 0
                externalTrackSilentTicks = 0
                sourceSwitchHealAttempts = 0
                hasVerifiedSignalOnce = true
                if case .permissionRequired = status {
                    let outName = defaultOutputDeviceInfo()?.name ?? "Output"
                    status = .active(sampleRate: Int(round(currentSampleRate)), outputName: outName)
                }
            }
        } else {
            silentTicksWhilePlaying = 0
            externalTrackSilentTicks = 0
        }
    }

    // MARK: - CoreAudio System Listeners

    private func installCoreAudioListeners() {
        var devAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &devAddr,
            DispatchQueue.main
        ) { [weak self] _, _ in
            Task { @MainActor in
                guard let self = self else { return }
                let oldUID = self.currentOutputDeviceUID
                if let newInfo = self.defaultOutputDeviceInfo() {
                    let changed = (!oldUID.isEmpty && newInfo.uid != oldUID)
                    self.currentOutputDeviceUID = newInfo.uid
                    self.currentOutputDeviceName = newInfo.name
                    self.isBluetoothOutputActive = self.isBluetoothDevice(newInfo.id)
                    if changed {
                        self.onOutputDeviceChanged?(oldUID, newInfo.uid, newInfo.name)
                    }
                }
                if self.needsDSP {
                    self.startRetryAttempts = 0
                    self.scheduleSafeTapRestart(delayMs: 150)
                }
            }
        }

        var devicesAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &devicesAddr,
            DispatchQueue.main
        ) { [weak self] _, _ in
            Task { @MainActor in
                self?.refreshAvailableOutputDevices()
            }
        }

        var procAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &procAddr,
            DispatchQueue.main
        ) { [weak self] _, _ in
            Task { @MainActor in
                guard let self = self, self.needsDSP, self.settings.audioCapturePermissionConfirmed else { return }
                // In System-Wide mode with no user exclusions, our excluded set is always just our own PID —
                // skip redundant CoreAudio process enumeration whenever unrelated macOS apps open/close audio.
                if self.aggregateDeviceID != AudioObjectID(kAudioObjectUnknown),
                   self.activeTapMode == .systemWide,
                   self.settings.dspAudioScope == .systemWide,
                   self.settings.excludedSystemAudioApps.isEmpty {
                    return
                }
                self.processListDebounceTask?.cancel()
                self.processListDebounceTask = Task { [weak self] in
                    // Debounce briefly (300ms) so track-switch churn settles without leaving new streams silent
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    guard !Task.isCancelled, let self = self, self.needsDSP else { return }
                    self.reconcilePipeline()
                }
            }
        }
    }
}
