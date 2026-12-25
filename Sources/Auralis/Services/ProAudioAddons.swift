import Foundation
import AppKit
import AVFoundation
import CoreImage
import Compression
import Combine
import ImageIO

// MARK: - Loudness Normalization Target (LUFS)

enum LoudnessTargetLUFS: Int, Codable, CaseIterable, Identifiable {
    case db14 = -14 // Spotify / YouTube Music / TIDAL standard
    case db16 = -16 // Apple Music / Podcasts
    case db18 = -18 // Audiophile mastering headroom
    case db23 = -23 // EBU R128 broadcast standard

    var id: Int { rawValue }

    var lufs: Double { Double(rawValue) }

    var label: String { "\(rawValue)" }

    var fullLabel: String { "\(rawValue) LUFS" }

    /// Offset relative to -14 LUFS baseline for soft-knee normalization makeup gain.
    var makeupOffsetLinear: Double {
        pow(10.0, (lufs - (-14.0)) / 20.0)
    }

    var description: String {
        switch self {
        case .db14: return "-14 LUFS (Spotify / YouTube Music / TIDAL)"
        case .db16: return "-16 LUFS (Apple Music / Podcasts)"
        case .db18: return "-18 LUFS (Audiophile headroom)"
        case .db23: return "-23 LUFS (EBU R128 broadcast)"
        }
    }
}

// MARK: - Spectral Tilt EQ (-6 ... +6 dB around 1 kHz pivot)

enum TiltEQCompiler {
    /// Compiles a single-knob Tilt EQ into matched low-shelf (220 Hz) + high-shelf (4.2 kHz)
    /// 64-bit biquad stages. Positive = brighter/airier, Negative = warmer/darker.
    static func compile(tiltDB: Double, sampleRate: Double) -> (stages: [BiquadCoefficients], preampLinear: Double) {
        let clamped = min(max(tiltDB.isFinite ? tiltDB : 0.0, -6.0), 6.0)
        guard abs(clamped) > 0.05 else { return ([], 1.0) }
        let sr = max(sampleRate, 8_000)
        let lowGain = -clamped * 0.75
        let highGain = clamped * 0.75
        let ls = BiquadCoefficients.compute(
            band: PEQBand(enabled: true, type: .lowShelf, frequency: min(220.0, sr * 0.45), gain: lowGain, q: 0.55),
            sampleRate: sr
        )
        let hs = BiquadCoefficients.compute(
            band: PEQBand(enabled: true, type: .highShelf, frequency: min(4_200.0, sr * 0.46), gain: highGain, q: 0.55),
            sampleRate: sr
        )
        let maxBoost = max(abs(lowGain), abs(highGain))
        let preampDB = -min(maxBoost * 0.65, 4.5)
        return ([ls, hs], pow(10.0, preampDB / 20.0))
    }
}

// MARK: - Shareable PEQ Profile Link (`auralis://eq?data=...`) + QR Code Generator

enum PEQShareLinkCodec {
    static let maxEncodedBytes = 16 * 1024

    struct Payload: Codable, Equatable {
        var name: String
        var preamp: Double
        var bands: [BandPayload]

        struct BandPayload: Codable, Equatable {
            var e: Bool      // enabled
            var t: String    // filter type rawValue
            var f: Double    // frequency Hz
            var g: Double    // gain dB
            var q: Double    // Q factor
            var s: Int?      // slope
            var c: String?   // channel
        }
    }

    static func encode(profile: PEQProfile) -> String? {
        let payload = Payload(
            name: String(profile.name.prefix(64)),
            preamp: round(min(max(profile.preamp, -18), 18) * 10) / 10,
            bands: profile.bands.prefix(20).map {
                Payload.BandPayload(
                    e: $0.enabled,
                    t: $0.type.rawValue,
                    f: round($0.frequency * 10) / 10,
                    g: round($0.gain * 10) / 10,
                    q: round($0.q * 100) / 100,
                    s: $0.slope == 12 ? nil : $0.slope,
                    c: $0.channel == .stereo ? nil : $0.channel.rawValue
                )
            }
        )
        guard let jsonData = try? JSONEncoder().encode(payload),
              jsonData.count <= maxEncodedBytes else { return nil }

        // Compress with native zlib so links and QR codes are ~50-65% shorter & much easier to scan.
        let packed: Data
        let prefix: String
        if let compressed = try? (jsonData as NSData).compressed(using: .zlib) as Data,
           compressed.count < jsonData.count {
            packed = compressed
            prefix = "z."
        } else {
            packed = jsonData
            prefix = ""
        }
        let b64url = packed.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "auralis://eq?data=\(prefix)\(b64url)"
    }

    static func decode(from rawInput: String) -> PEQProfile? {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= maxEncodedBytes else { return nil }

        let encoded: String
        if let url = URL(string: trimmed),
           url.scheme?.lowercased() == "auralis",
           let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let dataParam = comps.queryItems?.first(where: { $0.name.lowercased() == "data" })?.value {
            encoded = dataParam
        } else {
            encoded = trimmed
        }

        return decodeBase64URLPayload(encoded)
    }

    static func decodeBase64URLPayload(_ rawParam: String) -> PEQProfile? {
        var clean = rawParam.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.utf8.count <= maxEncodedBytes else { return nil }

        let isCompressed = clean.hasPrefix("z.")
        if isCompressed {
            clean = String(clean.dropFirst(2))
        }

        var b64 = clean
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let rem = b64.count % 4
        if rem > 0 { b64 += String(repeating: "=", count: 4 - rem) }
        guard let rawData = Data(base64Encoded: b64),
              rawData.count <= maxEncodedBytes else { return nil }

        let jsonData: Data
        if isCompressed {
            // Bounded streaming zlib inflate prevents decompression-bomb memory allocation (hard cap: maxEncodedBytes).
            let cap = maxEncodedBytes + 1
            var outBuf = Data(count: cap)
            let decodedCount: Int = outBuf.withUnsafeMutableBytes { dstRaw in
                rawData.withUnsafeBytes { srcRaw in
                    guard let dstPtr = dstRaw.bindMemory(to: UInt8.self).baseAddress,
                          let srcPtr = srcRaw.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                    return compression_decode_buffer(dstPtr, cap, srcPtr, rawData.count, nil, COMPRESSION_ZLIB)
                }
            }
            guard decodedCount > 0, decodedCount <= maxEncodedBytes else { return nil }
            jsonData = outBuf.prefix(decodedCount)
        } else {
            jsonData = rawData
        }

        guard let payload = try? JSONDecoder().decode(Payload.self, from: jsonData) else { return nil }

        let safeName = payload.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let bands: [PEQBand] = payload.bands.prefix(20).compactMap { b in
            guard b.f.isFinite, b.g.isFinite, b.q.isFinite else { return nil }
            let type = PEQFilterType(rawValue: b.t) ?? .peaking
            let ch = b.c.flatMap { PEQChannel(rawValue: $0) } ?? .stereo
            let allowedSlopes = [12, 24, 48]
            let slope = (b.s.flatMap { allowedSlopes.contains($0) ? $0 : nil }) ?? 12
            return PEQBand(
                enabled: b.e,
                type: type,
                frequency: min(max(b.f, 20), 20_000),
                gain: min(max(b.g, -18), 18),
                q: min(max(b.q, 0.1), 18),
                slope: slope,
                channel: ch
            )
        }
        return PEQProfile(
            name: safeName.isEmpty ? "Shared EQ" : String(safeName.prefix(64)),
            preamp: min(max(payload.preamp.isFinite ? payload.preamp : 0, -18), 18),
            bands: bands
        )
    }

    static func generateQRCode(for string: String, size: CGFloat = 220) -> NSImage? {
        guard let data = string.data(using: .utf8),
              let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("L", forKey: "inputCorrectionLevel") // Lower ECC keeps dense links cleaner & easier to scan
        guard let ciImage = filter.outputImage else { return nil }
        let scale = max(1, size / max(1, ciImage.extent.width))
        let transformed = ciImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let rep = NSCIImageRep(ciImage: transformed)
        let nsImage = NSImage(size: rep.size)
        nsImage.addRepresentation(rep)
        return nsImage
    }

    /// Exports a crisp white-bordered PNG of the QR code for sharing in Discord, Reddit, or docs.
    static func renderQRPNGData(for string: String, pixelSize: Int = 640) -> Data? {
        guard let qr = generateQRCode(for: string, size: CGFloat(pixelSize - 80)) else { return nil }
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelSize,
            pixelsHigh: pixelSize,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSGraphicsContext.current?.imageInterpolation = .none
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: pixelSize, height: pixelSize).fill()
        let pad: CGFloat = 40
        qr.draw(in: NSRect(x: pad, y: pad, width: CGFloat(pixelSize) - pad * 2, height: CGFloat(pixelSize) - pad * 2))
        NSGraphicsContext.restoreGraphicsState()
        return bitmap.representation(using: .png, properties: [:])
    }

    /// Decodes a QR code from a local image file (PNG/JPG/WEBP, <= 15 MB, downsampled <= 2048 px) using native CoreImage.
    static func decodeFromQRImage(at url: URL) -> PEQProfile? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              (attrs[.type] as? FileAttributeType) == .typeRegular,
              let size = (attrs[.size] as? NSNumber)?.int64Value,
              size > 0 && size <= 15 * 1024 * 1024,
              let cgImage = LocalArtworkFallback.loadBoundedCGImage(at: url, maxPixelDimension: 2048),
              let detector = CIDetector(
                  ofType: CIDetectorTypeQRCode,
                  context: nil,
                  options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]
              ) else {
            return nil
        }
        let ciImage = CIImage(cgImage: cgImage)
        let features = detector.features(in: ciImage)
        for f in features {
            if let qr = f as? CIQRCodeFeature,
               let msg = qr.messageString,
               let profile = decode(from: msg) {
                return profile
            }
        }
        return nil
    }
}

// MARK: - Built-in EBU R128 / ITU-R BS.1770-4 Loudness Scanner

enum EBU128Scanner {
    struct ScanResult: Sendable {
        var integratedLUFS: Double
        var truePeakLinear: Double
        var tags: ReplayGainTags
        var blockLoudnesses: [Double]
    }

    /// Computes ITU-R BS.1770-4 two-stage gated integrated LUFS from 400 ms block mean-square energies.
    static func gatedIntegratedLUFS(from blocks: [Double]) -> Double? {
        guard !blocks.isEmpty else { return nil }
        let absGatePower = pow(10.0, (-70.0 + 0.691) / 10.0)
        let absPassed = blocks.filter { $0 >= absGatePower }
        guard !absPassed.isEmpty else { return nil }
        let avgAbs = absPassed.reduce(0, +) / Double(absPassed.count)
        let relGatePower = avgAbs * pow(10.0, -10.0 / 10.0)
        let finalBlocks = absPassed.filter { $0 >= relGatePower }
        let chosen = finalBlocks.isEmpty ? absPassed : finalBlocks
        let finalMean = chosen.reduce(0, +) / Double(max(1, chosen.count))
        return -0.691 + 10.0 * log10(max(finalMean, 1e-12))
    }

    /// Computes album-wide ReplayGain / Peak across all scanned tracks belonging to one album.
    static func computeAlbumReplayGain(results: [ScanResult], targetLUFS: Double = -18.0) -> (albumGainDB: Double, albumPeak: Double)? {
        guard !results.isEmpty else { return nil }
        var combined: [Double] = []
        let totalCount = results.reduce(0) { $0 + $1.blockLoudnesses.count }
        combined.reserveCapacity(min(totalCount, 360_000))
        var maxPeak = 0.0
        for r in results {
            if r.truePeakLinear > maxPeak { maxPeak = r.truePeakLinear }
            let room = 360_000 - combined.count
            if room <= 0 { break }
            if r.blockLoudnesses.count <= room {
                combined.append(contentsOf: r.blockLoudnesses)
            } else {
                combined.append(contentsOf: r.blockLoudnesses.prefix(room))
            }
        }
        guard let albumLUFS = gatedIntegratedLUFS(from: combined) else { return nil }
        let gainDB = min(max(targetLUFS - albumLUFS, -24.0), 12.0)
        return (round(gainDB * 100) / 100, round(maxPeak * 10_000) / 10_000)
    }

    /// Scans a local audio file off the main thread and computes real K-weighted integrated LUFS +
    /// 4× oversampled true peak, returning ReplayGain tags referenced against `targetLUFS` (default -18 LUFS).
    static func scan(url: URL, targetLUFS: Double = -18.0) -> ScanResult? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let fmt = file.processingFormat
        let sr = fmt.sampleRate
        guard sr >= 8_000, file.length > 0 else { return nil }
        let k = AudiophileMeterMath.kWeightingCoeffs(sampleRate: sr)
        let s1 = k.stage1, s2 = k.stage2

        let chunkSize: AVAudioFrameCount = 8192
        guard let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: chunkSize) else { return nil }

        var k1z1L = 0.0, k1z2L = 0.0, k2z1L = 0.0, k2z2L = 0.0
        var k1z1R = 0.0, k1z2R = 0.0, k2z1R = 0.0, k2z2R = 0.0
        var pL0 = 0.0, pL1 = 0.0, pL2 = 0.0
        var pR0 = 0.0, pR1 = 0.0, pR2 = 0.0

        var maxTruePeak = 0.0
        var blockEnergy = 0.0
        var blockFrames = 0
        let framesPerBlock = max(1, Int(round(0.4 * sr))) // 400 ms gating blocks
        let maxBlocks = 180_000 // Cap memory (~20 hours of 400 ms blocks)
        var blockLoudnesses: [Double] = []
        let estimatedBlocks = Int(min(Int64(maxBlocks), max(0, file.length / Int64(framesPerBlock))))
        blockLoudnesses.reserveCapacity(estimatedBlocks + 2)

        while true {
            do {
                try file.read(into: buf, frameCount: chunkSize)
            } catch {
                break
            }
            let n = Int(buf.frameLength)
            if n == 0 { break }
            guard let ch = buf.floatChannelData else { break }
            let ptrL = ch[0]
            let ptrR = fmt.channelCount > 1 ? ch[1] : ptrL

            for i in 0..<n {
                let xL = Double(ptrL[i])
                let xR = Double(ptrR[i])

                let tpL = AudiophileMeterMath.truePeak4x(ym1: pL0, y0: pL1, y1: pL2, y2: xL)
                let tpR = AudiophileMeterMath.truePeak4x(ym1: pR0, y0: pR1, y1: pR2, y2: xR)
                pL0 = pL1; pL1 = pL2; pL2 = xL
                pR0 = pR1; pR1 = pR2; pR2 = xR
                let tp = max(tpL, tpR)
                if tp > maxTruePeak { maxTruePeak = tp }

                let y1L = s1.b0 * xL + k1z1L
                k1z1L = s1.b1 * xL - s1.a1 * y1L + k1z2L
                k1z2L = s1.b2 * xL - s1.a2 * y1L
                let y2L = s2.b0 * y1L + k2z1L
                k2z1L = s2.b1 * y1L - s2.a1 * y2L + k2z2L
                k2z2L = s2.b2 * y1L - s2.a2 * y2L

                let y1R = s1.b0 * xR + k1z1R
                k1z1R = s1.b1 * xR - s1.a1 * y1R + k1z2R
                k1z2R = s1.b2 * xR - s1.a2 * y1R
                let y2R = s2.b0 * y1R + k2z1R
                k2z1R = s2.b1 * y1R - s2.a1 * y2R + k2z2R
                k2z2R = s2.b2 * y1R - s2.a2 * y2R

                blockEnergy += y2L * y2L + y2R * y2R
                blockFrames += 1
                if blockFrames >= framesPerBlock {
                    let meanSq = blockEnergy / Double(blockFrames)
                    if meanSq > 1e-10 && blockLoudnesses.count < maxBlocks {
                        blockLoudnesses.append(meanSq)
                    }
                    blockEnergy = 0
                    blockFrames = 0
                }
            }
        }
        if blockFrames > framesPerBlock / 4 && blockLoudnesses.count < maxBlocks {
            let meanSq = blockEnergy / Double(blockFrames)
            if meanSq > 1e-10 { blockLoudnesses.append(meanSq) }
        }

        guard let integratedLUFS = gatedIntegratedLUFS(from: blockLoudnesses) else { return nil }
        let gainDB = min(max(targetLUFS - integratedLUFS, -24.0), 12.0)
        let tags = ReplayGainTags(
            trackGainDB: round(gainDB * 100) / 100,
            albumGainDB: nil,
            trackPeak: maxTruePeak > 0 ? round(maxTruePeak * 10_000) / 10_000 : nil,
            albumPeak: nil
        )
        return ScanResult(integratedLUFS: integratedLUFS, truePeakLinear: maxTruePeak, tags: tags, blockLoudnesses: blockLoudnesses)
    }
}

// MARK: - Folder Artwork Fallback (`cover.jpg` / `folder.png` / `front.jpg`)

enum LocalArtworkFallback {
    private static let candidateNames: [String] = [
        "cover.jpg", "cover.jpeg", "cover.png", "cover.webp",
        "folder.jpg", "folder.jpeg", "folder.png", "folder.webp",
        "front.jpg", "front.jpeg", "front.png",
        "artwork.jpg", "artwork.png", "album.jpg", "album.png"
    ]
    private static let maxBytes: Int64 = 15 * 1024 * 1024
    private static let maxDecodedPixels: Int = 8192 * 8192
    private static let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 128
        c.totalCostLimit = 64 * 1024 * 1024
        return c
    }()
    private static var missingDirs = Set<String>()
    private static var cacheLock = os_unfair_lock()

    /// Decodes an image safely via ImageIO with pixel-dimension guarding and thumbnail downsampling.
    static func loadBoundedCGImage(at url: URL, maxPixelDimension: Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        if let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
           let w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
           let h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
           w > 0, h > 0 {
            let pixels = w.multipliedReportingOverflow(by: h)
            guard !pixels.overflow, pixels.partialValue <= maxDecodedPixels else { return nil }
        }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(64, maxPixelDimension)
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }

    /// Memory-only cache lookup for custom per-track cover images.
    static func cachedCustomArtwork(path: String) -> NSImage? {
        cache.object(forKey: ("custom:" + path) as NSString)
    }

    /// Cached, downsampled loader for custom per-track cover images.
    static func loadCustomArtwork(path: String, maxPixelDimension: Int = 512) -> NSImage? {
        let key = ("custom:" + path) as NSString
        if let hit = cache.object(forKey: key) {
            return hit
        }
        guard let cg = loadBoundedCGImage(at: URL(fileURLWithPath: path), maxPixelDimension: maxPixelDimension) else {
            return nil
        }
        let img = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        cache.setObject(img, forKey: key, cost: max(1, cg.bytesPerRow * cg.height))
        return img
    }

    /// Memory-only cache lookup (safe to call from SwiftUI `body` with zero disk I/O).
    static func cachedFolderArtwork(for audioURL: URL) -> NSImage? {
        let dirKey = audioURL.deletingLastPathComponent().standardizedFileURL.path
        return cache.object(forKey: dirKey as NSString)
    }

    static func findFolderArtworkURL(for audioURL: URL) -> URL? {
        let dir = audioURL.deletingLastPathComponent()
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey], options: [.skipsHiddenFiles]) else {
            return nil
        }
        var lowerMap: [String: URL] = [:]
        for u in entries {
            lowerMap[u.lastPathComponent.lowercased()] = u
        }
        for name in candidateNames {
            if let match = lowerMap[name],
               let vals = try? match.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
               vals.isRegularFile == true,
               Int64(vals.fileSize ?? 0) > 0,
               Int64(vals.fileSize ?? 0) <= maxBytes {
                return match
            }
        }
        return nil
    }

    /// Cached, downsampled folder artwork lookup (call off the main thread on cache misses).
    static func loadFolderArtwork(for audioURL: URL) -> NSImage? {
        let dirKey = audioURL.deletingLastPathComponent().standardizedFileURL.path
        let nsKey = dirKey as NSString
        if let cached = cache.object(forKey: nsKey) {
            return cached
        }
        os_unfair_lock_lock(&cacheLock)
        let knownMissing = missingDirs.contains(dirKey)
        os_unfair_lock_unlock(&cacheLock)
        if knownMissing { return nil }

        guard let url = findFolderArtworkURL(for: audioURL),
              let cg = loadBoundedCGImage(at: url, maxPixelDimension: 1024) else {
            os_unfair_lock_lock(&cacheLock)
            if missingDirs.count < 512 { missingDirs.insert(dirKey) }
            os_unfair_lock_unlock(&cacheLock)
            return nil
        }
        let img = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        let byteCost = max(1, cg.bytesPerRow * cg.height)
        cache.setObject(img, forKey: nsKey, cost: byteCost)
        return img
    }
}
