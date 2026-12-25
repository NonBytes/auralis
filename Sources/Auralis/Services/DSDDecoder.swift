import Foundation

/// Parsed metadata header for Sony DSF (`.dsf`) or Philips DSDIFF (`.dff`) 1-bit DSD files.
struct DSDFileInfo: Equatable, Sendable {
    enum Format: String, Sendable {
        case dsf = "DSF"
        case dff = "DFF"
    }

    let format: Format
    let channels: Int
    let dsdSampleRate: Int          // e.g. 2_822_400 (DSD64) or 5_644_800 (DSD128)
    let totalBitSamplesPerChannel: Int64
    let dataOffset: UInt64
    let dataByteCount: UInt64
    let blockSizePerChannel: Int    // 4096 for DSF, 1 for byte-interleaved DFF
    let lsbFirst: Bool              // true for DSF (bitsPerSample == 1), false for DFF

    var multiplier: Int {
        max(1, Int(round(Double(dsdSampleRate) / 44_100.0)))
    }

    var badgeLabel: String {
        switch multiplier {
        case 64: return "DSD64"
        case 128: return "DSD128"
        case 256: return "DSD256"
        default: return "DSD"
        }
    }

    var durationSeconds: Double {
        guard dsdSampleRate > 0 else { return 0 }
        return Double(totalBitSamplesPerChannel) / Double(dsdSampleRate)
    }

    /// Output PCM rate after decimation (always a clean integer division of DSD rate).
    var outputPCMSampleRate: Double {
        if dsdSampleRate % 88_200 == 0 { return 88_200 }
        if dsdSampleRate % 96_000 == 0 { return 96_000 }
        if dsdSampleRate % 44_100 == 0 { return 44_100 }
        return 48_000
    }
}

/// Zero-dependency 1-bit DSD (`.dsf` / `.dff`) → 64-bit Float PCM decimation decoder
/// with selectable SACD DSD Gain (`0 / +3 / +6 dB`) and ultrasonic noise-shaping LPF.
enum DSDDecoder {
    nonisolated static let supportedExtensions: Set<String> = ["dsf", "dff"]

    /// Parses DSF or DFF header without loading audio samples into memory.
    static func parseInfo(from url: URL) -> DSDFileInfo? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 4096), head.count >= 28 else { return nil }
        if head.starts(with: Data("DSD ".utf8)) {
            return parseDSFHeader(head)
        }
        if head.starts(with: Data("FRM8".utf8)) {
            return parseDFFHeader(head)
        }
        return nil
    }

    static func parseDSFHeader(_ data: Data) -> DSDFileInfo? {
        guard data.count >= 92, data.starts(with: Data("DSD ".utf8)) else { return nil }
        func u32LE(_ o: Int) -> UInt32 {
            UInt32(data[o]) | (UInt32(data[o + 1]) << 8) | (UInt32(data[o + 2]) << 16) | (UInt32(data[o + 3]) << 24)
        }
        func u64LE(_ o: Int) -> UInt64 {
            UInt64(u32LE(o)) | (UInt64(u32LE(o + 4)) << 32)
        }

        let dsdChunkSize = u64LE(4)
        guard dsdChunkSize == 28,
              data[28..<32].elementsEqual("fmt ".utf8) else { return nil }

        let fmtChunkSize = u64LE(32)
        guard fmtChunkSize >= 52 else { return nil }
        let formatID = u32LE(44)
        guard formatID == 0 else { return nil } // 0 = DSD raw

        let channels = Int(u32LE(52))
        let sampleRate = Int(u32LE(56))
        let bitsPerSample = Int(u32LE(60))
        let sampleCount = Int64(bitPattern: u64LE(64))
        let blockSize = Int(u32LE(72))

        guard (1...2).contains(channels),
              sampleRate >= 1_411_200,
              blockSize >= 1 && blockSize <= 65_536,
              data[80..<84].elementsEqual("data".utf8) else { return nil }

        let dataChunkSize = u64LE(84)
        let dataBytes = dataChunkSize >= 12 ? (dataChunkSize - 12) : 0
        let actualBits = sampleCount > 0 ? sampleCount : Int64((dataBytes / UInt64(max(channels, 1))) * 8)

        return DSDFileInfo(
            format: .dsf,
            channels: channels,
            dsdSampleRate: sampleRate,
            totalBitSamplesPerChannel: actualBits,
            dataOffset: 92,
            dataByteCount: dataBytes,
            blockSizePerChannel: blockSize,
            lsbFirst: (bitsPerSample == 1)
        )
    }

    static func parseDFFHeader(_ data: Data) -> DSDFileInfo? {
        guard data.count >= 32,
              data.starts(with: Data("FRM8".utf8)),
              data[12..<16].elementsEqual("DSD ".utf8) else { return nil }

        func u32BE(_ o: Int) -> UInt32 {
            (UInt32(data[o]) << 24) | (UInt32(data[o + 1]) << 16) | (UInt32(data[o + 2]) << 8) | UInt32(data[o + 3])
        }
        func u64BE(_ o: Int) -> UInt64 {
            (UInt64(u32BE(o)) << 32) | UInt64(u32BE(o + 4))
        }

        var channels = 2
        var sampleRate = 2_822_400
        var offset = 16
        while offset + 12 <= data.count {
            let chunkID = String(bytes: data[offset..<(offset + 4)], encoding: .ascii) ?? ""
            let size = u64BE(offset + 4)
            let payload = offset + 12
            if chunkID == "PROP" && payload + 4 <= data.count {
                var p = payload + 4 // skip "SND "
                let propEnd = min(data.count, payload + Int(min(size, UInt64(data.count))))
                while p + 12 <= propEnd {
                    let subID = String(bytes: data[p..<(p + 4)], encoding: .ascii) ?? ""
                    let subSize = u64BE(p + 4)
                    let subPayload = p + 12
                    if subID == "FS  " && subSize >= 4 && subPayload + 4 <= propEnd {
                        sampleRate = Int(u32BE(subPayload))
                    } else if subID == "CHNL" && subSize >= 2 && subPayload + 2 <= propEnd {
                        channels = Int((UInt16(data[subPayload]) << 8) | UInt16(data[subPayload + 1]))
                    } else if subID == "CMPR" && subSize >= 4 && subPayload + 4 <= propEnd {
                        let comp = String(bytes: data[subPayload..<(subPayload + 4)], encoding: .ascii) ?? ""
                        if comp != "DSD " { return nil } // DST compression unsupported
                    }
                    let step = Int(min(subSize + (subSize & 1), UInt64(propEnd)))
                    p = subPayload + step
                }
            } else if chunkID == "DSD " {
                guard (1...2).contains(channels), sampleRate >= 1_411_200 else { return nil }
                let totalBits = Int64((size / UInt64(max(channels, 1))) * 8)
                return DSDFileInfo(
                    format: .dff,
                    channels: channels,
                    dsdSampleRate: sampleRate,
                    totalBitSamplesPerChannel: totalBits,
                    dataOffset: UInt64(payload),
                    dataByteCount: size,
                    blockSizePerChannel: 1,
                    lsbFirst: false
                )
            }
            let step = Int(min(size + (size & 1), UInt64(data.count)))
            if step <= 0 { break }
            offset = payload + step
        }
        return nil
    }

    /// Precomputed byte-to-double average table (-1.0 ... +1.0) for fast 1-bit DSD decimation.
    static let byteAverageTable: [Double] = (0..<256).map { byte in
        var sum = 0.0
        for bit in 0..<8 {
            sum += ((byte >> bit) & 1) != 0 ? 1.0 : -1.0
        }
        return sum / 8.0
    }

    /// Streams decoded 64-bit-filtered Float32 PCM chunks from a DSF/DFF file starting at `startPCMFrame`.
    /// Calls `emit(ptrL, ptrR, frameCount)` until EOF or `shouldContinue()` returns false.
    static func decodeStream(
        url: URL,
        info: DSDFileInfo,
        startPCMFrame: Int64,
        gainLinear: Double,
        lpfCutoffHz: Double,
        shouldContinue: () -> Bool,
        emit: (UnsafePointer<Float>, UnsafePointer<Float>, Int) -> Void
    ) {
        let outSR = info.outputPCMSampleRate
        let decimationRatio = max(1, Int(round(Double(info.dsdSampleRate) / outSR)))
        let bytesPerPCMFrame = max(1, decimationRatio / 8)
        let bytesPerBlock = info.blockSizePerChannel * info.channels

        // 2-stage cascaded 2nd-order Butterworth LPF (24 dB/oct) to strip ultrasonic DSD noise-shaping cleanly.
        let cutoff = min(max(lpfCutoffHz, 18_000), min(20_000, outSR * 0.45))
        let lpfBand = PEQBand(
            enabled: true,
            type: .lowPass,
            frequency: cutoff,
            gain: 0,
            q: 0.7071
        )
        let lpfC = BiquadCoefficients.compute(band: lpfBand, sampleRate: outSR)
        var s1L = 0.0, s1Z1L = 0.0, s1Z2L = 0.0
        var s2L = 0.0, s2Z1L = 0.0, s2Z2L = 0.0
        var s1R = 0.0, s1Z1R = 0.0, s1Z2R = 0.0
        var s2R = 0.0, s2Z1R = 0.0, s2Z2R = 0.0

        guard let handle = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? handle.close() }

        let totalDataBytes = info.dataByteCount
        guard totalDataBytes > 0, bytesPerBlock > 0, info.blockSizePerChannel > 0 else { return }
        let (startBytePerCh, mulOverflow1) = UInt64(max(0, startPCMFrame)).multipliedReportingOverflow(by: UInt64(bytesPerPCMFrame))
        guard !mulOverflow1 else { return }
        let alignedBlockIdx = (info.format == .dsf)
            ? (startBytePerCh / UInt64(info.blockSizePerChannel))
            : startBytePerCh
        let (byteOffset, mulOverflow2) = alignedBlockIdx.multipliedReportingOverflow(by: UInt64(bytesPerBlock))
        guard !mulOverflow2, byteOffset < totalDataBytes else { return }
        let (startOffset, addOverflow) = info.dataOffset.addingReportingOverflow(byteOffset)
        guard !addOverflow else { return }
        try? handle.seek(toOffset: startOffset)

        let chunkPCM = 2048
        var outL = [Float](repeating: 0, count: chunkPCM)
        var outR = [Float](repeating: 0, count: chunkPCM)
        var outIdx = 0

        let readSize = (info.format == .dsf) ? bytesPerBlock : max(4096, bytesPerBlock * 2048)
        var accL = 0.0
        var accR = 0.0
        var accCount = 0
        var bytesConsumed: UInt64 = startOffset - info.dataOffset

        let tbl = byteAverageTable
        let invBytes = 1.0 / Double(bytesPerPCMFrame)

        @inline(__always)
        func pushSample(rawL: Double, rawR: Double) {
            // Stage 1 LPF
            s1L = lpfC.b0 * rawL + s1Z1L
            s1Z1L = lpfC.b1 * rawL - lpfC.a1 * s1L + s1Z2L
            s1Z2L = lpfC.b2 * rawL - lpfC.a2 * s1L
            // Stage 2 LPF
            s2L = lpfC.b0 * s1L + s2Z1L
            s2Z1L = lpfC.b1 * s1L - lpfC.a1 * s2L + s2Z2L
            s2Z2L = lpfC.b2 * s1L - lpfC.a2 * s2L

            s1R = lpfC.b0 * rawR + s1Z1R
            s1Z1R = lpfC.b1 * rawR - lpfC.a1 * s1R + s1Z2R
            s1Z2R = lpfC.b2 * rawR - lpfC.a2 * s1R
            s2R = lpfC.b0 * s1R + s2Z1R
            s2Z1R = lpfC.b1 * s1R - lpfC.a1 * s2R + s2Z2R
            s2Z2R = lpfC.b2 * s1R - lpfC.a2 * s2R

            outL[outIdx] = Float(max(-1.0, min(1.0, s2L * gainLinear)))
            outR[outIdx] = Float(max(-1.0, min(1.0, s2R * gainLinear)))
            outIdx += 1
            if outIdx == chunkPCM {
                outL.withUnsafeBufferPointer { pL in
                    outR.withUnsafeBufferPointer { pR in
                        emit(pL.baseAddress!, pR.baseAddress!, outIdx)
                    }
                }
                outIdx = 0
            }
        }

        while shouldContinue() && bytesConsumed < totalDataBytes {
            let remaining = Int(min(UInt64(readSize), totalDataBytes - bytesConsumed))
            guard let block = try? handle.read(upToCount: remaining), !block.isEmpty else { break }
            bytesConsumed += UInt64(block.count)

            block.withUnsafeBytes { rawBuf in
                guard let ptr = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return }
                let count = rawBuf.count
                if info.format == .dsf {
                    let bsz = info.blockSizePerChannel
                    guard count >= bsz else { return }
                    let hasRight = (info.channels > 1 && count >= bsz * 2)
                    for i in 0..<bsz {
                        accL += tbl[Int(ptr[i])]
                        accR += tbl[Int(hasRight ? ptr[bsz + i] : ptr[i])]
                        accCount += 1
                        if accCount == bytesPerPCMFrame {
                            pushSample(rawL: accL * invBytes, rawR: accR * invBytes)
                            accL = 0; accR = 0; accCount = 0
                        }
                    }
                } else {
                    let ch = max(1, info.channels)
                    var i = 0
                    while i + ch <= count {
                        accL += tbl[Int(ptr[i])]
                        accR += tbl[Int(ch > 1 ? ptr[i + 1] : ptr[i])]
                        accCount += 1
                        if accCount == bytesPerPCMFrame {
                            pushSample(rawL: accL * invBytes, rawR: accR * invBytes)
                            accL = 0; accR = 0; accCount = 0
                        }
                        i += ch
                    }
                }
            }
        }

        if outIdx > 0 && shouldContinue() {
            outL.withUnsafeBufferPointer { pL in
                outR.withUnsafeBufferPointer { pR in
                    emit(pL.baseAddress!, pR.baseAddress!, outIdx)
                }
            }
        }
    }
}
