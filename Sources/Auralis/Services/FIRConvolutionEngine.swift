import Foundation
import AVFoundation
import Accelerate
import os

struct FIRImpulseMetadata: Equatable {
    let fileName: String
    let path: String
    let sampleRate: Int
    let tapCount: Int
    let channels: Int
    let durationMs: Double
    let previewSamples: [Float] // normalized 0...1 peak envelope for mini waveform view
}

/// Real-time safe stereo Uniform Partitioned Overlap-Save FFT Convolution Engine
/// using Apple Accelerate (`vDSP_fft_zrip`).
/// - Block size: 512 samples (10.7 ms latency @ 48 kHz)
/// - FFT size: 1024 samples
/// - Max partitions: 16 (8,192 taps = ~170 ms @ 48 kHz — ideal for headphone FIR & tight room correction)
/// - Performs ZERO heap allocations inside the CoreAudio IOProc callback.
final class FIRConvolutionEngine: @unchecked Sendable {
    static let blockSize = 512
    static let fftSize = 1024
    static let halfFFT = 512
    static let log2N: vDSP_Length = 10
    static let maxPartitions = 16
    static let partitionMask = maxPartitions - 1 // 15 (power-of-2 bitmask)
    static let maxTaps = blockSize * maxPartitions // 8,192

    private struct PartitionBuffer {
        var real: UnsafeMutableBufferPointer<Float>
        var imag: UnsafeMutableBufferPointer<Float>

        init() {
            real = .allocate(capacity: halfFFT)
            imag = .allocate(capacity: halfFFT)
            real.initialize(repeating: 0)
            imag.initialize(repeating: 0)
        }

        func deallocate() {
            real.deallocate()
            imag.deallocate()
        }

        func clear() {
            real.initialize(repeating: 0)
            imag.initialize(repeating: 0)
        }
    }

    private let fftSetup: FFTSetup
    private var lock = os_unfair_lock()
    private var hasPendingIR = false

    // Double-buffered partitioned IR spectra (O(1) array swap on audio thread, zero memcpy!)
    private var activeCount: Int = 0
    private var pendingCount: Int = 0
    private var activeMix: Float = 1.0
    private var pendingMix: Float = 1.0
    private var activeEnabled: Bool = false
    private var pendingEnabled: Bool = false
    private var hasPendingIRSwap: Bool = false

    private var activeIRL: [PartitionBuffer]
    private var activeIRR: [PartitionBuffer]
    private var pendingIRL: [PartitionBuffer]
    private var pendingIRR: [PartitionBuffer]

    // Audio-thread frequency delay line (FDL)
    private let fdlL: [PartitionBuffer]
    private let fdlR: [PartitionBuffer]
    private var fdlIndex: Int = 0

    // Audio-thread overlap-save time-domain buffers (fixed capacity)
    private let inRingL: UnsafeMutableBufferPointer<Float>
    private let inRingR: UnsafeMutableBufferPointer<Float>
    private let outBlockL: UnsafeMutableBufferPointer<Float>
    private let outBlockR: UnsafeMutableBufferPointer<Float>
    private let timeScratch: UnsafeMutableBufferPointer<Float>
    private let accumReal: UnsafeMutableBufferPointer<Float>
    private let accumImag: UnsafeMutableBufferPointer<Float>
    private let workReal: UnsafeMutableBufferPointer<Float>
    private let workImag: UnsafeMutableBufferPointer<Float>
    private var blockPos: Int = 0
    private var hasPrimedBlock: Bool = false

    init() {
        fftSetup = vDSP_create_fftsetup(Self.log2N, FFTRadix(kFFTRadix2))!
        activeIRL = (0..<Self.maxPartitions).map { _ in PartitionBuffer() }
        activeIRR = (0..<Self.maxPartitions).map { _ in PartitionBuffer() }
        pendingIRL = (0..<Self.maxPartitions).map { _ in PartitionBuffer() }
        pendingIRR = (0..<Self.maxPartitions).map { _ in PartitionBuffer() }
        fdlL = (0..<Self.maxPartitions).map { _ in PartitionBuffer() }
        fdlR = (0..<Self.maxPartitions).map { _ in PartitionBuffer() }

        inRingL = .allocate(capacity: Self.fftSize)
        inRingR = .allocate(capacity: Self.fftSize)
        outBlockL = .allocate(capacity: Self.blockSize)
        outBlockR = .allocate(capacity: Self.blockSize)
        timeScratch = .allocate(capacity: Self.fftSize)
        accumReal = .allocate(capacity: Self.halfFFT)
        accumImag = .allocate(capacity: Self.halfFFT)
        workReal = .allocate(capacity: Self.halfFFT)
        workImag = .allocate(capacity: Self.halfFFT)

        inRingL.initialize(repeating: 0)
        inRingR.initialize(repeating: 0)
        outBlockL.initialize(repeating: 0)
        outBlockR.initialize(repeating: 0)
        timeScratch.initialize(repeating: 0)
        accumReal.initialize(repeating: 0)
        accumImag.initialize(repeating: 0)
        workReal.initialize(repeating: 0)
        workImag.initialize(repeating: 0)
    }

    deinit {
        for p in activeIRL { p.deallocate() }
        for p in activeIRR { p.deallocate() }
        for p in pendingIRL { p.deallocate() }
        for p in pendingIRR { p.deallocate() }
        for p in fdlL { p.deallocate() }
        for p in fdlR { p.deallocate() }
        inRingL.deallocate()
        inRingR.deallocate()
        outBlockL.deallocate()
        outBlockR.deallocate()
        timeScratch.deallocate()
        accumReal.deallocate()
        accumImag.deallocate()
        workReal.deallocate()
        workImag.deallocate()
        vDSP_destroy_fftsetup(fftSetup)
    }

    func setEnabled(_ enabled: Bool, mix: Double) {
        os_unfair_lock_lock(&lock)
        pendingEnabled = enabled
        pendingMix = Float(min(max(mix, 0.0), 1.0))
        hasPendingIR = true
        os_unfair_lock_unlock(&lock)
    }

    func clearIR() {
        os_unfair_lock_lock(&lock)
        pendingCount = 0
        pendingEnabled = false
        for i in 0..<Self.maxPartitions {
            pendingIRL[i].clear()
            pendingIRR[i].clear()
        }
        hasPendingIRSwap = true
        hasPendingIR = true
        os_unfair_lock_unlock(&lock)
    }

    func resetStates() {
        os_unfair_lock_lock(&lock)
        for p in fdlL { p.clear() }
        for p in fdlR { p.clear() }
        inRingL.initialize(repeating: 0)
        inRingR.initialize(repeating: 0)
        outBlockL.initialize(repeating: 0)
        outBlockR.initialize(repeating: 0)
        fdlIndex = 0
        blockPos = 0
        hasPrimedBlock = false
        os_unfair_lock_unlock(&lock)
    }

    /// Loads a `.wav` / `.aif` / `.flac` impulse response file off the audio thread,
    /// resamples to `targetSampleRate` if needed, normalizes peak energy safely, and partitions for FFT.
    func loadImpulseResponse(from url: URL, targetSampleRate: Double) throws -> FIRImpulseMetadata {
        let file = try AVAudioFile(forReading: url)
        let srcFormat = file.processingFormat
        let srcFrames = Int(file.length)
        guard srcFrames > 0 else {
            throw NSError(domain: "AuralisFIR", code: 1, userInfo: [NSLocalizedDescriptionKey: "Impulse response file is empty"])
        }

        let targetSR = max(targetSampleRate, 8_000)
        let dstChannels = min(max(Int(srcFormat.channelCount), 1), 2)
        guard let srcBuffer = AVAudioPCMBuffer(pcmFormat: srcFormat, frameCapacity: AVAudioFrameCount(min(srcFrames, 192_000))) else {
            throw NSError(domain: "AuralisFIR", code: 2, userInfo: [NSLocalizedDescriptionKey: "Could not allocate audio buffer"])
        }
        try file.read(into: srcBuffer)

        var leftSamples: [Float]
        var rightSamples: [Float]

        if abs(srcFormat.sampleRate - targetSR) > 1.0,
           let dstFormat = AVAudioFormat(standardFormatWithSampleRate: targetSR, channels: AVAudioChannelCount(dstChannels)),
           let converter = AVAudioConverter(from: srcFormat, to: dstFormat) {
            let ratio = targetSR / srcFormat.sampleRate
            let estOut = max(16, min(Self.maxTaps, Int(ceil(Double(srcBuffer.frameLength) * ratio)) + 16))
            guard let dstBuffer = AVAudioPCMBuffer(pcmFormat: dstFormat, frameCapacity: AVAudioFrameCount(estOut)) else {
                throw NSError(domain: "AuralisFIR", code: 3, userInfo: [NSLocalizedDescriptionKey: "Could not allocate resampled buffer"])
            }
            var inputConsumed = false
            var convErr: NSError?
            converter.convert(to: dstBuffer, error: &convErr) { _, outStatus in
                if inputConsumed {
                    outStatus.pointee = .endOfStream
                    return nil
                }
                inputConsumed = true
                outStatus.pointee = .haveData
                return srcBuffer
            }
            if let convErr { throw convErr }
            let n = min(Int(dstBuffer.frameLength), Self.maxTaps)
            guard let ch0 = dstBuffer.floatChannelData?[0] else {
                throw NSError(domain: "AuralisFIR", code: 4, userInfo: [NSLocalizedDescriptionKey: "Missing float channel data"])
            }
            leftSamples = Array(UnsafeBufferPointer(start: ch0, count: n))
            if dstChannels > 1, let ch1 = dstBuffer.floatChannelData?[1] {
                rightSamples = Array(UnsafeBufferPointer(start: ch1, count: n))
            } else {
                rightSamples = leftSamples
            }
        } else {
            let n = min(Int(srcBuffer.frameLength), Self.maxTaps)
            guard let ch0 = srcBuffer.floatChannelData?[0] else {
                throw NSError(domain: "AuralisFIR", code: 4, userInfo: [NSLocalizedDescriptionKey: "Missing float channel data"])
            }
            leftSamples = Array(UnsafeBufferPointer(start: ch0, count: n))
            if srcFormat.channelCount > 1, let ch1 = srcBuffer.floatChannelData?[1] {
                rightSamples = Array(UnsafeBufferPointer(start: ch1, count: n))
            } else {
                rightSamples = leftSamples
            }
        }

        guard !leftSamples.isEmpty else {
            throw NSError(domain: "AuralisFIR", code: 5, userInfo: [NSLocalizedDescriptionKey: "No usable impulse samples"])
        }

        // Normalize IR safely using L1/RMS energy clamp so unity-gain music stays around 0 dB change
        var sumSqL: Double = 0
        var sumSqR: Double = 0
        for s in leftSamples { sumSqL += Double(s) * Double(s) }
        for s in rightSamples { sumSqR += Double(s) * Double(s) }
        let maxEnergy = max(sqrt(sumSqL), sqrt(sumSqR))
        if maxEnergy > 1e-6 {
            // Leave gentle IRs untouched if already unity; scale down hot IRs to prevent clipping
            let norm: Float = maxEnergy > 1.15 ? Float(1.0 / maxEnergy) : 1.0
            if norm != 1.0 {
                for i in leftSamples.indices { leftSamples[i] *= norm }
                for i in rightSamples.indices { rightSamples[i] *= norm }
            }
        }

        // Build mini peak preview (64 bins) for UI
        let previewBins = 64
        let binStep = max(1, leftSamples.count / previewBins)
        var preview: [Float] = []
        preview.reserveCapacity(previewBins)
        var globalMax: Float = 1e-6
        for b in 0..<previewBins {
            let start = b * binStep
            if start >= leftSamples.count { preview.append(0); continue }
            let end = min(leftSamples.count, start + binStep)
            var pk: Float = 0
            for idx in start..<end {
                let v = max(abs(leftSamples[idx]), abs(rightSamples[idx]))
                if v > pk { pk = v }
            }
            if pk > globalMax { globalMax = pk }
            preview.append(pk)
        }
        for i in preview.indices { preview[i] /= globalMax }

        let partCount = min(Self.maxPartitions, (leftSamples.count + Self.blockSize - 1) / Self.blockSize)
        var padded = [Float](repeating: 0, count: Self.fftSize)
        let fwdSetup = vDSP_create_fftsetup(Self.log2N, FFTRadix(kFFTRadix2))!
        defer { vDSP_destroy_fftsetup(fwdSetup) }

        os_unfair_lock_lock(&lock)
        for p in 0..<Self.maxPartitions {
            pendingIRL[p].clear()
            pendingIRR[p].clear()
        }

        for p in 0..<partCount {
            let start = p * Self.blockSize
            let count = min(Self.blockSize, leftSamples.count - start)

            // Left partition FFT
            for i in 0..<Self.fftSize { padded[i] = 0 }
            for i in 0..<count { padded[i] = leftSamples[start + i] }
            computeRealFFT(setup: fwdSetup, timeInput: padded, realOut: pendingIRL[p].real, imagOut: pendingIRL[p].imag)

            // Right partition FFT
            for i in 0..<Self.fftSize { padded[i] = 0 }
            for i in 0..<count { padded[i] = rightSamples[start + i] }
            computeRealFFT(setup: fwdSetup, timeInput: padded, realOut: pendingIRR[p].real, imagOut: pendingIRR[p].imag)
        }

        pendingCount = partCount
        pendingEnabled = true
        hasPendingIRSwap = true
        hasPendingIR = true
        os_unfair_lock_unlock(&lock)

        return FIRImpulseMetadata(
            fileName: url.lastPathComponent,
            path: url.path,
            sampleRate: Int(round(targetSR)),
            tapCount: leftSamples.count,
            channels: Int(srcFormat.channelCount),
            durationMs: Double(leftSamples.count) / targetSR * 1000.0,
            previewSamples: preview
        )
    }

    /// Call ONCE per IOProc audio block (not per sample!) to swap pending IR buffers in O(1) time.
    /// Returns true if FIR convolution is currently active and needs per-sample processing.
    @inline(__always)
    func applyPendingIRIfNeeded() -> Bool {
        if os_unfair_lock_trylock(&lock) {
            if hasPendingIR {
                let countChanged = (pendingCount != activeCount)
                activeMix = pendingMix
                activeEnabled = pendingEnabled
                if hasPendingIRSwap {
                    activeCount = pendingCount
                    swap(&activeIRL, &pendingIRL)
                    swap(&activeIRR, &pendingIRR)
                    hasPendingIRSwap = false
                }
                if countChanged || !activeEnabled {
                    if countChanged {
                        for p in fdlL { p.clear() }
                        for p in fdlR { p.clear() }
                        inRingL.initialize(repeating: 0)
                        inRingR.initialize(repeating: 0)
                        outBlockL.initialize(repeating: 0)
                        outBlockR.initialize(repeating: 0)
                        fdlIndex = 0
                        blockPos = 0
                        hasPrimedBlock = false
                    }
                }
                hasPendingIR = false
            }
            os_unfair_lock_unlock(&lock)
        }
        return activeEnabled && activeCount > 0
    }

    /// Processes a single stereo sample inside CoreAudio's IOProc (lock-free, zero heap allocations).
    /// Caller must invoke `applyPendingIRIfNeeded()` once per block beforehand.
    @inline(__always)
    func processSample(xL: inout Double, xR: inout Double) {
        let dryL = Float(xL)
        let dryR = Float(xR)
        inRingL[Self.blockSize + blockPos] = dryL
        inRingR[Self.blockSize + blockPos] = dryR

        let wetL = hasPrimedBlock ? outBlockL[blockPos] : dryL
        let wetR = hasPrimedBlock ? outBlockR[blockPos] : dryR
        let mix = activeMix
        let dryMix = 1.0 - mix

        xL = Double(dryL * dryMix + wetL * mix)
        xR = Double(dryR * dryMix + wetR * mix)

        blockPos += 1
        if blockPos >= Self.blockSize {
            blockPos = 0
            processPartitionBlock()
            hasPrimedBlock = true
        }
    }

    private func processPartitionBlock() {
        let count = activeCount
        let bs = Self.blockSize
        let n = Self.fftSize
        let half = Self.halfFFT
        let scale = Float(1.0 / Double(4 * n))

        // Forward FFT of [prev 512 | new 512] into current FDL slot
        let curSlot = fdlIndex
        computeRealFFT(setup: fftSetup, buffer: inRingL.baseAddress!, realOut: fdlL[curSlot].real, imagOut: fdlL[curSlot].imag)
        computeRealFFT(setup: fftSetup, buffer: inRingR.baseAddress!, realOut: fdlR[curSlot].real, imagOut: fdlR[curSlot].imag)

        // Slide overlap window: copy second half to first half
        inRingL.baseAddress!.update(from: inRingL.baseAddress!.advanced(by: bs), count: bs)
        inRingR.baseAddress!.update(from: inRingR.baseAddress!.advanced(by: bs), count: bs)

        // Convolve Left channel across all active partitions
        convolveChannel(
            fdl: fdlL,
            ir: activeIRL,
            count: count,
            curSlot: curSlot,
            half: half,
            scale: scale,
            outDest: outBlockL.baseAddress!
        )

        // Convolve Right channel across all active partitions
        convolveChannel(
            fdl: fdlR,
            ir: activeIRR,
            count: count,
            curSlot: curSlot,
            half: half,
            scale: scale,
            outDest: outBlockR.baseAddress!
        )

        fdlIndex = (fdlIndex + 1) & Self.partitionMask
    }

    private func convolveChannel(
        fdl: [PartitionBuffer],
        ir: [PartitionBuffer],
        count: Int,
        curSlot: Int,
        half: Int,
        scale: Float,
        outDest: UnsafeMutablePointer<Float>
    ) {
        let aR = accumReal.baseAddress!
        let aI = accumImag.baseAddress!
        let wR = workReal.baseAddress!
        let wI = workImag.baseAddress!
        vDSP_vclr(aR, 1, vDSP_Length(half))
        vDSP_vclr(aI, 1, vDSP_Length(half))

        for p in 0..<count {
            let slot = (curSlot - p) & Self.partitionMask
            let fR = fdl[slot].real.baseAddress!
            let fI = fdl[slot].imag.baseAddress!
            let hR = ir[p].real.baseAddress!
            let hI = ir[p].imag.baseAddress!

            // DC (bin 0) and Nyquist (packed in imag[0]) are purely real in vDSP packed format
            aR[0] += fR[0] * hR[0]
            aI[0] += fI[0] * hI[0]

            // Complex multiply bins 1..<halfFFT
            var fSplit = DSPSplitComplex(realp: fR.advanced(by: 1), imagp: fI.advanced(by: 1))
            var hSplit = DSPSplitComplex(realp: hR.advanced(by: 1), imagp: hI.advanced(by: 1))
            var wSplit = DSPSplitComplex(realp: wR.advanced(by: 1), imagp: wI.advanced(by: 1))
            vDSP_zvmul(&fSplit, 1, &hSplit, 1, &wSplit, 1, vDSP_Length(half - 1), 1)
            vDSP_vadd(aR.advanced(by: 1), 1, wR.advanced(by: 1), 1, aR.advanced(by: 1), 1, vDSP_Length(half - 1))
            vDSP_vadd(aI.advanced(by: 1), 1, wI.advanced(by: 1), 1, aI.advanced(by: 1), 1, vDSP_Length(half - 1))
        }

        // Inverse FFT back into timeScratch (valid output is second half: [blockSize ..< fftSize])
        var split = DSPSplitComplex(realp: aR, imagp: aI)
        vDSP_fft_zrip(fftSetup, &split, 1, Self.log2N, FFTDirection(FFT_INVERSE))
        timeScratch.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) { complexPtr in
            vDSP_ztoc(&split, 1, complexPtr, 2, vDSP_Length(half))
        }
        var s = scale
        vDSP_vsmul(timeScratch.baseAddress!.advanced(by: Self.blockSize), 1, &s, outDest, 1, vDSP_Length(Self.blockSize))
    }

    private func computeRealFFT(setup: FFTSetup, timeInput: [Float], realOut: UnsafeMutableBufferPointer<Float>, imagOut: UnsafeMutableBufferPointer<Float>) {
        timeInput.withUnsafeBufferPointer { ptr in
            computeRealFFT(setup: setup, buffer: ptr.baseAddress!, realOut: realOut, imagOut: imagOut)
        }
    }

    private func computeRealFFT(setup: FFTSetup, buffer: UnsafePointer<Float>, realOut: UnsafeMutableBufferPointer<Float>, imagOut: UnsafeMutableBufferPointer<Float>) {
        var split = DSPSplitComplex(realp: realOut.baseAddress!, imagp: imagOut.baseAddress!)
        buffer.withMemoryRebound(to: DSPComplex.self, capacity: Self.halfFFT) { complexPtr in
            vDSP_ctoz(complexPtr, 2, &split, 1, vDSP_Length(Self.halfFFT))
        }
        vDSP_fft_zrip(setup, &split, 1, Self.log2N, FFTDirection(FFT_FORWARD))
    }
}
