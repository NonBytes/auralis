import Foundation

/// Normalized Direct Form II Transposed RBJ biquad filter coefficients (shared between UI graph & 64-bit CoreAudio DSP).
struct BiquadCoefficients: Equatable, Sendable {
    var b0: Double = 1.0
    var b1: Double = 0.0
    var b2: Double = 0.0
    var a1: Double = 0.0
    var a2: Double = 0.0

    static let identity = BiquadCoefficients()

    static func compute(band: PEQBand, sampleRate: Double = 48_000) -> BiquadCoefficients {
        guard band.enabled else { return .identity }
        let sr = max(sampleRate, 8_000)
        let f0 = min(max(band.frequency, 20), sr * 0.49)
        let w0 = 2.0 * Double.pi * f0 / sr
        let cosW0 = cos(w0)
        let sinW0 = sin(w0)
        let qSafe = max(band.q, 0.1)
        let alpha = sinW0 / (2.0 * qSafe)
        let A = pow(10.0, band.gain / 40.0)

        let rawB0, rawB1, rawB2, rawA0, rawA1, rawA2: Double
        switch band.type {
        case .peaking:
            rawB0 = 1.0 + alpha * A
            rawB1 = -2.0 * cosW0
            rawB2 = 1.0 - alpha * A
            rawA0 = 1.0 + alpha / A
            rawA1 = -2.0 * cosW0
            rawA2 = 1.0 - alpha / A
        case .lowShelf:
            let twoSqrtAAlpha = 2.0 * sqrt(A) * alpha
            rawB0 = A * ((A + 1.0) - (A - 1.0) * cosW0 + twoSqrtAAlpha)
            rawB1 = 2.0 * A * ((A - 1.0) - (A + 1.0) * cosW0)
            rawB2 = A * ((A + 1.0) - (A - 1.0) * cosW0 - twoSqrtAAlpha)
            rawA0 = (A + 1.0) + (A - 1.0) * cosW0 + twoSqrtAAlpha
            rawA1 = -2.0 * ((A - 1.0) + (A + 1.0) * cosW0)
            rawA2 = (A + 1.0) + (A - 1.0) * cosW0 - twoSqrtAAlpha
        case .highShelf:
            let twoSqrtAAlpha = 2.0 * sqrt(A) * alpha
            rawB0 = A * ((A + 1.0) + (A - 1.0) * cosW0 + twoSqrtAAlpha)
            rawB1 = -2.0 * A * ((A - 1.0) + (A + 1.0) * cosW0)
            rawB2 = A * ((A + 1.0) + (A - 1.0) * cosW0 - twoSqrtAAlpha)
            rawA0 = (A + 1.0) - (A - 1.0) * cosW0 + twoSqrtAAlpha
            rawA1 = 2.0 * ((A - 1.0) - (A + 1.0) * cosW0)
            rawA2 = (A + 1.0) - (A - 1.0) * cosW0 - twoSqrtAAlpha
        case .lowPass:
            rawB0 = (1.0 - cosW0) / 2.0
            rawB1 = 1.0 - cosW0
            rawB2 = (1.0 - cosW0) / 2.0
            rawA0 = 1.0 + alpha
            rawA1 = -2.0 * cosW0
            rawA2 = 1.0 - alpha
        case .highPass:
            rawB0 = (1.0 + cosW0) / 2.0
            rawB1 = -(1.0 + cosW0)
            rawB2 = (1.0 + cosW0) / 2.0
            rawA0 = 1.0 + alpha
            rawA1 = -2.0 * cosW0
            rawA2 = 1.0 - alpha
        case .bandPass:
            rawB0 = alpha
            rawB1 = 0.0
            rawB2 = -alpha
            rawA0 = 1.0 + alpha
            rawA1 = -2.0 * cosW0
            rawA2 = 1.0 - alpha
        case .notch:
            rawB0 = 1.0
            rawB1 = -2.0 * cosW0
            rawB2 = 1.0
            rawA0 = 1.0 + alpha
            rawA1 = -2.0 * cosW0
            rawA2 = 1.0 - alpha
        case .allPass:
            rawB0 = 1.0 - alpha
            rawB1 = -2.0 * cosW0
            rawB2 = 1.0 + alpha
            rawA0 = 1.0 + alpha
            rawA1 = -2.0 * cosW0
            rawA2 = 1.0 - alpha
        }

        let invA0 = 1.0 / max(abs(rawA0), 1e-12)
        return BiquadCoefficients(
            b0: rawB0 * invA0,
            b1: rawB1 * invA0,
            b2: rawB2 * invA0,
            a1: rawA1 * invA0,
            a2: rawA2 * invA0
        )
    }

    /// Fast magnitude response in dB using precomputed normalized coefficients and trig values.
    @inline(__always)
    func magnitudeDB(cos1: Double, sin1: Double, cos2: Double, sin2: Double) -> Double {
        let numRe = b0 + b1 * cos1 + b2 * cos2
        let numIm = b1 * sin1 + b2 * sin2
        let denRe = 1.0 + a1 * cos1 + a2 * cos2
        let denIm = a1 * sin1 + a2 * sin2
        let numMagSq = numRe * numRe + numIm * numIm
        let denMagSq = max(denRe * denRe + denIm * denIm, 1e-18)
        return 10.0 * log10(max(numMagSq / denMagSq, 1e-12))
    }

    /// Phase response in degrees (-180...+180 per stage) using precomputed trig values.
    @inline(__always)
    func phaseDegrees(cos1: Double, sin1: Double, cos2: Double, sin2: Double) -> Double {
        let numRe = b0 + b1 * cos1 + b2 * cos2
        let numIm = b1 * sin1 + b2 * sin2
        let denRe = 1.0 + a1 * cos1 + a2 * cos2
        let denIm = a1 * sin1 + a2 * sin2
        let phaseRad = atan2(numIm, numRe) - atan2(denIm, denRe)
        return phaseRad * (180.0 / Double.pi)
    }

    static func computeBandPass(frequency: Double, q: Double, sampleRate: Double) -> BiquadCoefficients {
        let sr = max(sampleRate, 8_000)
        let f0 = min(max(frequency, 20), sr * 0.49)
        let w0 = 2.0 * Double.pi * f0 / sr
        let cosW0 = cos(w0)
        let sinW0 = sin(w0)
        let qSafe = max(q, 0.25)
        let alpha = sinW0 / (2.0 * qSafe)
        let rawB0 = alpha
        let rawB1 = 0.0
        let rawB2 = -alpha
        let rawA0 = 1.0 + alpha
        let rawA1 = -2.0 * cosW0
        let rawA2 = 1.0 - alpha
        let invA0 = 1.0 / max(abs(rawA0), 1e-12)
        return BiquadCoefficients(
            b0: rawB0 * invA0,
            b1: rawB1 * invA0,
            b2: rawB2 * invA0,
            a1: rawA1 * invA0,
            a2: rawA2 * invA0
        )
    }
}

/// Precomputed 20 Hz → 20 kHz log-spaced trig lookup tables (shared by PEQ graph & Auto-Preamp).
struct LogFrequencySample: Sendable {
    let t: Double
    let freq: Double
    let cos1: Double
    let sin1: Double
    let cos2: Double
    let sin2: Double
}

enum BiquadFrequencyTable {
    static let minFreq = 20.0
    static let maxFreq = 20_000.0
    static let minLog = log10(20.0)
    static let maxLog = log10(20_000.0)
    static let logSpan = log10(20_000.0) - log10(20.0)

    static let standard180: [LogFrequencySample] = build(steps: 180, sampleRate: 48_000)
    static let standard140: [LogFrequencySample] = build(steps: 140, sampleRate: 48_000)
    private static let sr44100_180: [LogFrequencySample] = build(steps: 180, sampleRate: 44_100)
    private static let sr96000_180: [LogFrequencySample] = build(steps: 180, sampleRate: 96_000)
    private static let sr44100_140: [LogFrequencySample] = build(steps: 140, sampleRate: 44_100)
    private static let sr96000_140: [LogFrequencySample] = build(steps: 140, sampleRate: 96_000)

    /// Returns a cached trig table matching the live DAC sample rate when possible.
    static func table180(forSampleRate sampleRate: Double) -> [LogFrequencySample] {
        if abs(sampleRate - 48_000) < 10 { return standard180 }
        if abs(sampleRate - 44_100) < 10 { return sr44100_180 }
        if abs(sampleRate - 96_000) < 10 { return sr96000_180 }
        return build(steps: 180, sampleRate: sampleRate)
    }

    static func table140(forSampleRate sampleRate: Double) -> [LogFrequencySample] {
        if abs(sampleRate - 48_000) < 10 { return standard140 }
        if abs(sampleRate - 44_100) < 10 { return sr44100_140 }
        if abs(sampleRate - 96_000) < 10 { return sr96000_140 }
        return build(steps: 140, sampleRate: sampleRate)
    }

    static func build(steps: Int, sampleRate: Double) -> [LogFrequencySample] {
        let twoPiOverSR = 2.0 * Double.pi / max(sampleRate, 8_000)
        var table: [LogFrequencySample] = []
        table.reserveCapacity(steps + 1)
        for i in 0...steps {
            let t = Double(i) / Double(steps)
            let f = pow(10.0, minLog + t * logSpan)
            let w = f * twoPiOverSR
            table.append(LogFrequencySample(
                t: t,
                freq: f,
                cos1: cos(-w),
                sin1: sin(-w),
                cos2: cos(-2.0 * w),
                sin2: sin(-2.0 * w)
            ))
        }
        return table
    }
}

/// Approximate Harman Over-Ear 2018 target deviation relative to 1 kHz (visual reference overlay).
enum HarmanTargetCurve {
    static let points: [(freq: Double, db: Double)] = [
        (20, 6.0), (35, 6.2), (60, 5.5), (105, 3.8), (180, 1.4),
        (300, 0.2), (500, -0.2), (1000, 0.0), (2000, 2.2), (3000, 3.5),
        (4000, 2.6), (6000, 0.5), (8000, -1.0), (10000, -1.2), (14000, -2.5), (20000, -4.5)
    ]

    static func db(at freq: Double) -> Double {
        let f = min(max(freq, 20), 20_000)
        guard let nextIdx = points.firstIndex(where: { $0.freq >= f }) else { return points.last!.db }
        if nextIdx == 0 { return points[0].db }
        let p0 = points[nextIdx - 1]
        let p1 = points[nextIdx]
        let t = (log10(f) - log10(p0.freq)) / max(log10(p1.freq) - log10(p0.freq), 1e-6)
        return p0.db + (p1.db - p0.db) * t
    }
}

enum PEQChannel: String, Codable, CaseIterable, Identifiable {
    case stereo = "stereo"
    case left = "left"
    case right = "right"
    case mid = "mid"
    case side = "side"

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .stereo: return "L+R"
        case .left: return "L"
        case .right: return "R"
        case .mid: return "M"
        case .side: return "S"
        }
    }

    var displayName: String {
        switch self {
        case .stereo: return "Stereo (L+R)"
        case .left: return "Left Only (L)"
        case .right: return "Right Only (R)"
        case .mid: return "Mid (Center)"
        case .side: return "Side (Width)"
        }
    }

    /// Compact routing mode ID for real-time DSP kernel: 0=stereo, 1=left, 2=right, 3=mid, 4=side.
    var dspMode: UInt8 {
        switch self {
        case .stereo: return 0
        case .left: return 1
        case .right: return 2
        case .mid: return 3
        case .side: return 4
        }
    }

    /// Legacy bitmask compatibility helper (bit 0 = L, bit 1 = R).
    var mask: UInt8 {
        switch self {
        case .left: return 0b01
        case .right: return 0b10
        case .stereo, .mid, .side: return 0b11
        }
    }

    var next: PEQChannel {
        switch self {
        case .stereo: return .left
        case .left: return .right
        case .right: return .mid
        case .mid: return .side
        case .side: return .stereo
        }
    }
}

enum PEQFilterType: String, Codable, CaseIterable, Identifiable {
    case peaking = "PK"
    case lowShelf = "LSQ"
    case highShelf = "HSQ"
    case lowPass = "LPF"
    case highPass = "HPF"
    case bandPass = "BP"
    case notch = "NO"
    case allPass = "AP"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .peaking: return "Peak (PK)"
        case .lowShelf: return "Low Shelf"
        case .highShelf: return "High Shelf"
        case .lowPass: return "Low Pass"
        case .highPass: return "High Pass"
        case .bandPass: return "Band Pass"
        case .notch: return "Notch"
        case .allPass: return "All Pass"
        }
    }

    var shortCode: String { rawValue }

    var usesGain: Bool {
        switch self {
        case .peaking, .lowShelf, .highShelf: return true
        case .lowPass, .highPass, .bandPass, .notch, .allPass: return false
        }
    }

    var supportsSlope: Bool {
        switch self {
        case .lowPass, .highPass: return true
        default: return false
        }
    }
}

struct PEQBand: Codable, Identifiable, Equatable {
    static let validSlopes: [Int] = [12, 24, 48]

    var id: UUID = UUID()
    var enabled: Bool = true
    var type: PEQFilterType = .peaking
    var frequency: Double // Hz (20...20000)
    var gain: Double      // dB (-15...15)
    var q: Double         // Q (0.1...18.0)
    var slope: Int = 12   // dB/oct for LPF/HPF (12, 24, 48)
    var channel: PEQChannel = .stereo
    /// Dynamic EQ range in dB (-12...12). 0 = static filter, <0 = compress when above threshold, >0 = expand/boost.
    var dynamicRangeDB: Double = 0.0
    /// Sidechain threshold in dBFS (-48...0) for Dynamic EQ triggering.
    var dynamicThresholdDB: Double = -18.0

    private enum CodingKeys: String, CodingKey {
        case id, enabled, type, frequency, gain, q, slope, channel, dynamicRangeDB, dynamicThresholdDB
    }

    init(
        id: UUID = UUID(),
        enabled: Bool = true,
        type: PEQFilterType = .peaking,
        frequency: Double,
        gain: Double,
        q: Double = 1.0,
        slope: Int = 12,
        channel: PEQChannel = .stereo,
        dynamicRangeDB: Double = 0.0,
        dynamicThresholdDB: Double = -18.0
    ) {
        self.id = id
        self.enabled = enabled
        self.type = type
        self.frequency = min(max(frequency, 20), 20_000)
        self.gain = min(max(gain, -15), 15)
        self.q = min(max(q, 0.1), 18.0)
        self.slope = Self.validSlopes.contains(slope) ? slope : 12
        self.channel = channel
        self.dynamicRangeDB = min(max(dynamicRangeDB, -12), 12)
        self.dynamicThresholdDB = min(max(dynamicThresholdDB, -48), 0)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        let enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        let type = try c.decodeIfPresent(PEQFilterType.self, forKey: .type) ?? .peaking
        let freq = try c.decode(Double.self, forKey: .frequency)
        let gain = try c.decode(Double.self, forKey: .gain)
        let q = try c.decodeIfPresent(Double.self, forKey: .q) ?? 1.0
        let slope = try c.decodeIfPresent(Int.self, forKey: .slope) ?? 12
        let channel = try c.decodeIfPresent(PEQChannel.self, forKey: .channel) ?? .stereo
        let dynRange = try c.decodeIfPresent(Double.self, forKey: .dynamicRangeDB) ?? 0.0
        let dynThresh = try c.decodeIfPresent(Double.self, forKey: .dynamicThresholdDB) ?? -18.0
        self.init(
            id: id,
            enabled: enabled,
            type: type,
            frequency: freq,
            gain: gain,
            q: q,
            slope: slope,
            channel: channel,
            dynamicRangeDB: dynRange,
            dynamicThresholdDB: dynThresh
        )
    }

    var isDynamic: Bool {
        type.usesGain && abs(dynamicRangeDB) >= 0.1
    }

    var stageCount: Int {
        guard type.supportsSlope else { return 1 }
        return max(1, min(4, slope / 12))
    }

    func coefficients(sampleRate: Double = 48_000) -> BiquadCoefficients {
        BiquadCoefficients.compute(band: self, sampleRate: sampleRate)
    }

    /// Computes total magnitude response in dB across all cascaded stages of this band.
    @inline(__always)
    func magnitudeDB(coeffs: BiquadCoefficients, sample: LogFrequencySample) -> Double {
        let single = coeffs.magnitudeDB(cos1: sample.cos1, sin1: sample.sin1, cos2: sample.cos2, sin2: sample.sin2)
        return single * Double(stageCount)
    }

    @inline(__always)
    func phaseDegrees(coeffs: BiquadCoefficients, sample: LogFrequencySample) -> Double {
        let single = coeffs.phaseDegrees(cos1: sample.cos1, sin1: sample.sin1, cos2: sample.cos2, sin2: sample.sin2)
        return single * Double(stageCount)
    }
}

struct PEQProfile: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var name: String
    var preamp: Double
    var bands: [PEQBand]
    var isBuiltIn: Bool = false

    func precomputedCoefficients(sampleRate: Double = 48_000) -> [BiquadCoefficients] {
        bands.filter(\.enabled).map { $0.coefficients(sampleRate: sampleRate) }
    }

    func precomputedEnabledBands(sampleRate: Double = 48_000) -> [(band: PEQBand, coeffs: BiquadCoefficients)] {
        bands.filter(\.enabled).map { ($0, $0.coefficients(sampleRate: sampleRate)) }
    }

    /// Maximum positive EQ boost (dB) across 20 Hz - 20 kHz, computed per channel at the real DAC sample rate.
    func maxPeakDB(sampleRate: Double = 48_000) -> Double {
        let items = precomputedEnabledBands(sampleRate: sampleRate)
        guard !items.isEmpty else { return 0.0 }
        let table = BiquadFrequencyTable.table180(forSampleRate: sampleRate)

        var maxPeak = 0.0
        for sample in table {
            var dbL = 0.0
            var dbR = 0.0
            var dbM = 0.0
            var dbS = 0.0
            for (band, c) in items {
                let m = band.magnitudeDB(coeffs: c, sample: sample)
                switch band.channel {
                case .stereo: dbL += m; dbR += m
                case .left: dbL += m
                case .right: dbR += m
                case .mid: dbM += m
                case .side: dbS += m
                }
            }
            let peak = max(dbL, dbR) + max(0.0, dbM) + max(0.0, dbS)
            if peak > maxPeak { maxPeak = peak }
        }
        return maxPeak
    }

    func recommendedPreamp(sampleRate: Double = 48_000) -> Double {
        let maxPeak = maxPeakDB(sampleRate: sampleRate)
        if maxPeak <= 0.1 { return 0.0 }
        return -ceil((maxPeak + 0.2) * 10.0) / 10.0
    }

    /// Returns headroom overshoot in dB (> 0 means preamp is too hot for this EQ curve).
    func headroomOvershootDB(sampleRate: Double = 48_000) -> Double {
        let rawMax = max(0.0, maxPeakDB(sampleRate: sampleRate) + preamp)
        return rawMax
    }

    /// Approximate perceptual loudness delta (dB) over the vocal/presence band (200 Hz - 6 kHz), including preamp.
    func estimatedLoudnessDB(sampleRate: Double = 48_000) -> Double {
        let items = precomputedEnabledBands(sampleRate: sampleRate)
        guard !items.isEmpty else { return preamp }
        let table = BiquadFrequencyTable.table180(forSampleRate: sampleRate)

        var powerSum = 0.0
        var count = 0.0
        for sample in table where sample.freq >= 200.0 && sample.freq <= 6_000.0 {
            var dbL = 0.0
            var dbR = 0.0
            for (band, c) in items {
                let m = band.magnitudeDB(coeffs: c, sample: sample)
                if band.channel != .right { dbL += m }
                if band.channel != .left { dbR += m }
            }
            let avgDB = 0.5 * (dbL + dbR)
            // Weight midrange slightly stronger around 1 kHz for realistic perceived loudness
            let weight = (sample.freq >= 500.0 && sample.freq <= 3_500.0) ? 1.5 : 1.0
            powerSum += pow(10.0, avgDB / 10.0) * weight
            count += weight
        }
        guard count > 0 else { return preamp }
        return preamp + 10.0 * log10(max(powerSum / count, 1e-6))
    }

    /// Exports profile in standard EqualizerAPO / AutoEQ text format.
    func exportEqualizerAPO() -> String {
        var lines: [String] = [String(format: "Preamp: %.1f dB", preamp)]
        lines.reserveCapacity(bands.count + 4)
        var lastChannel: PEQChannel = .stereo
        for (index, band) in bands.enumerated() {
            if band.channel != lastChannel {
                lines.append("Channel: \(band.channel == .stereo ? "all" : band.channel.shortLabel)")
                lastChannel = band.channel
            }
            if band.type.supportsSlope && band.slope != 12 {
                lines.append("# Auralis-Slope: \(band.slope)")
            }
            let state = band.enabled ? "ON" : "OFF"
            if band.type.usesGain {
                lines.append(String(
                    format: "Filter %d: %@ %@ Fc %.0f Hz Gain %.1f dB Q %.2f",
                    index + 1, state, band.type.rawValue, band.frequency, band.gain, band.q
                ))
            } else {
                lines.append(String(
                    format: "Filter %d: %@ %@ Fc %.0f Hz Q %.2f",
                    index + 1, state, band.type.rawValue, band.frequency, band.q
                ))
            }
        }
        return lines.joined(separator: "\n")
    }

    private static let numRegex = try! NSRegularExpression(pattern: #"([-+]?\d+(?:\.\d+)?)"#)
    private static let fcRegex = try! NSRegularExpression(pattern: #"(?i)\bFc\s+([-+]?\d+(?:\.\d+)?)\s*(kHz|Hz)?"#)
    private static let gainRegex = try! NSRegularExpression(pattern: #"(?i)\bGain\s+([-+]?\d+(?:\.\d+)?)"#)
    private static let qRegex = try! NSRegularExpression(pattern: #"(?i)\bQ\s+([-+]?\d+(?:\.\d+)?)"#)
    private static let bwOctRegex = try! NSRegularExpression(pattern: #"(?i)\bBW\s+Oct\s+([-+]?\d+(?:\.\d+)?)"#)
    private static let slopeSRegex = try! NSRegularExpression(pattern: #"(?i)\bS\s+([-+]?\d+(?:\.\d+)?)"#)
    private static let stateTokenRegex = try! NSRegularExpression(pattern: #"(?i):\s*(ON|OFF)\b"#)
    private static let filterTypeRegex = try! NSRegularExpression(pattern: #"(?i)\b(PK|PEQ|LSC|LSQ|LS|HSC|HSQ|HS|LPF|LPQ|LP|HPF|HPQ|HP|BPF|BPQ|BP|NOTCH|NO|APF|AP)\b"#)
    private static let slopeCommentRegex = try! NSRegularExpression(pattern: #"(?i)#\s*Auralis-Slope:\s*(12|24|48)\b"#)

    /// Parses standard AutoEQ / Oratory1990 / squig.link / REW EqualizerAPO text
    /// (supports PK/LSQ/HSQ/LPF/HPF/BP/NO/AP, kHz, BW Oct, shelf S slope, and Channel directives).
    static func parseEqualizerAPO(_ text: String, name: String = "Imported AutoEQ") -> PEQProfile? {
        var preamp: Double = 0.0
        var bands: [PEQBand] = []
        var activeChannel: PEQChannel = .stereo
        var pendingSlope: Int = 12

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }

            if line.hasPrefix("#") {
                if let sVal = firstMatch(in: line, regex: slopeCommentRegex) {
                    let sInt = Int(sVal)
                    if PEQBand.validSlopes.contains(sInt) { pendingSlope = sInt }
                }
                continue
            }

            let lower = line.lowercased()
            if lower.hasPrefix("preamp:") {
                if let val = firstMatch(in: line, regex: numRegex) {
                    preamp = min(max(val, -15), 15)
                }
                continue
            }

            if lower.hasPrefix("channel:") {
                let rhs = lower.replacingOccurrences(of: "channel:", with: "").trimmingCharacters(in: .whitespaces)
                if rhs == "l" || rhs == "left" {
                    activeChannel = .left
                } else if rhs == "r" || rhs == "right" {
                    activeChannel = .right
                } else if rhs == "m" || rhs == "mid" {
                    activeChannel = .mid
                } else if rhs == "s" || rhs == "side" {
                    activeChannel = .side
                } else {
                    activeChannel = .stereo
                }
                continue
            }

            if lower.hasPrefix("filter") {
                let stateStr = firstStringMatch(in: line, regex: stateTokenRegex)?.uppercased()
                let isEnabled = (stateStr != "OFF")

                let typeToken = firstStringMatch(in: line, regex: filterTypeRegex)?.uppercased() ?? "PK"
                let filterType: PEQFilterType
                switch typeToken {
                case "LSC", "LSQ", "LS": filterType = .lowShelf
                case "HSC", "HSQ", "HS": filterType = .highShelf
                case "LPF", "LPQ", "LP": filterType = .lowPass
                case "HPF", "HPQ", "HP": filterType = .highPass
                case "BPF", "BPQ", "BP": filterType = .bandPass
                case "NOTCH", "NO": filterType = .notch
                case "APF", "AP": filterType = .allPass
                default: filterType = .peaking
                }

                guard let fcPair = firstMatchWithUnit(in: line, regex: fcRegex) else {
                    pendingSlope = 12
                    continue
                }
                let fc = fcPair.unit.lowercased() == "khz" ? fcPair.value * 1000.0 : fcPair.value
                let gain = firstMatch(in: line, regex: gainRegex) ?? 0.0

                let q: Double
                if let directQ = firstMatch(in: line, regex: qRegex) {
                    q = directQ
                } else if let bwOct = firstMatch(in: line, regex: bwOctRegex), bwOct > 0.01 {
                    // Convert octave bandwidth to Q: Q = 1 / (2 * sinh(ln(2)/2 * BW))
                    q = 1.0 / max(2.0 * sinh(0.34657359027997264 * bwOct), 0.05)
                } else if let sSlope = firstMatch(in: line, regex: slopeSRegex), sSlope > 0.05,
                          (filterType == .lowShelf || filterType == .highShelf) {
                    // RBJ shelf slope S -> Q conversion
                    let a = pow(10.0, gain / 40.0)
                    let term = (a + 1.0 / a) * (1.0 / sSlope - 1.0) + 2.0
                    q = term > 0.0001 ? 1.0 / sqrt(term) : 0.71
                } else {
                    q = (filterType == .lowShelf || filterType == .highShelf || filterType == .lowPass || filterType == .highPass) ? 0.71 : 1.0
                }

                bands.append(PEQBand(
                    enabled: isEnabled,
                    type: filterType,
                    frequency: fc,
                    gain: gain,
                    q: q,
                    slope: filterType.supportsSlope ? pendingSlope : 12,
                    channel: activeChannel
                ))
                pendingSlope = 12
            }
        }

        guard !bands.isEmpty else { return nil }
        return PEQProfile(name: name, preamp: preamp, bands: bands, isBuiltIn: false)
    }

    private static func firstMatch(in text: String, regex: NSRegularExpression) -> Double? {
        guard let str = firstStringMatch(in: text, regex: regex) else { return nil }
        return Double(str)
    }

    private static func firstStringMatch(in text: String, regex: NSRegularExpression) -> String? {
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges >= 2,
              let r = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return String(text[r])
    }

    private static func firstMatchWithUnit(in text: String, regex: NSRegularExpression) -> (value: Double, unit: String)? {
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges >= 2,
              let rVal = Range(match.range(at: 1), in: text),
              let val = Double(text[rVal]) else {
            return nil
        }
        var unit = "Hz"
        if match.numberOfRanges >= 3, let rUnit = Range(match.range(at: 2), in: text) {
            unit = String(text[rUnit])
        }
        return (val, unit)
    }

    // MARK: - Built-in Presets

    static let builtInProfiles: [PEQProfile] = [
        PEQProfile(
            id: UUID(uuidString: "10000000-0000-0000-0000-000000000001")!,
            name: "Flat (Reference)",
            preamp: 0.0,
            bands: [
                PEQBand(type: .lowShelf, frequency: 80, gain: 0, q: 0.71),
                PEQBand(type: .peaking, frequency: 250, gain: 0, q: 1.0),
                PEQBand(type: .peaking, frequency: 1000, gain: 0, q: 1.0),
                PEQBand(type: .peaking, frequency: 3500, gain: 0, q: 1.0),
                PEQBand(type: .highShelf, frequency: 10000, gain: 0, q: 0.71)
            ],
            isBuiltIn: true
        ),
        PEQProfile(
            id: UUID(uuidString: "10000000-0000-0000-0000-000000000002")!,
            name: "Harman Bass Boost",
            preamp: -5.2,
            bands: [
                PEQBand(type: .lowShelf, frequency: 105, gain: 5.0, q: 0.71),
                PEQBand(type: .peaking, frequency: 240, gain: -1.5, q: 1.2),
                PEQBand(type: .peaking, frequency: 1500, gain: 0.5, q: 1.0),
                PEQBand(type: .peaking, frequency: 3200, gain: 1.5, q: 1.4),
                PEQBand(type: .highShelf, frequency: 10000, gain: 1.2, q: 0.71)
            ],
            isBuiltIn: true
        ),
        PEQProfile(
            id: UUID(uuidString: "10000000-0000-0000-0000-000000000003")!,
            name: "Vocal Clarity",
            preamp: -3.5,
            bands: [
                PEQBand(type: .lowShelf, frequency: 90, gain: -1.5, q: 0.71),
                PEQBand(type: .peaking, frequency: 300, gain: -2.0, q: 1.2),
                PEQBand(type: .peaking, frequency: 2200, gain: 2.8, q: 1.1),
                PEQBand(type: .peaking, frequency: 4500, gain: 2.0, q: 1.5),
                PEQBand(type: .highShelf, frequency: 10000, gain: 1.5, q: 0.71)
            ],
            isBuiltIn: true
        ),
        PEQProfile(
            id: UUID(uuidString: "10000000-0000-0000-0000-000000000004")!,
            name: "Warm & Smooth",
            preamp: -3.6,
            bands: [
                PEQBand(type: .lowShelf, frequency: 110, gain: 3.2, q: 0.71),
                PEQBand(type: .peaking, frequency: 350, gain: 1.2, q: 0.9),
                PEQBand(type: .peaking, frequency: 3000, gain: -1.8, q: 1.2),
                PEQBand(type: .peaking, frequency: 6500, gain: -2.5, q: 1.8),
                PEQBand(type: .highShelf, frequency: 12000, gain: -1.5, q: 0.71)
            ],
            isBuiltIn: true
        ),
        PEQProfile(
            id: UUID(uuidString: "10000000-0000-0000-0000-000000000005")!,
            name: "Late Night",
            preamp: -3.2,
            bands: [
                PEQBand(type: .lowShelf, frequency: 85, gain: 2.8, q: 0.71),
                PEQBand(type: .peaking, frequency: 1000, gain: -1.2, q: 0.8),
                PEQBand(type: .peaking, frequency: 3500, gain: -1.0, q: 1.4),
                PEQBand(type: .highShelf, frequency: 9000, gain: 2.0, q: 0.71)
            ],
            isBuiltIn: true
        )
    ]

    // MARK: - Classic 10-Band Simple Graphic EQ

    static let simpleEQFrequencies: [Double] = [31, 63, 125, 250, 500, 1_000, 2_000, 4_000, 8_000, 16_000]
    static let simpleEQLabels: [String] = ["31", "63", "125", "250", "500", "1k", "2k", "4k", "8k", "16k"]
    static let simpleEQRoles: [String] = ["Sub", "Bass", "Punch", "Warm", "Lo-Mid", "Mid", "Vocal", "Detail", "Crisp", "Air"]
    static let simpleEQQ: Double = 1.41

    /// Returns true when this profile is a classic 10-band ISO octave graphic EQ.
    var isSimple10BandGraphic: Bool {
        guard bands.count == Self.simpleEQFrequencies.count else { return false }
        for (band, targetFreq) in zip(bands, Self.simpleEQFrequencies) {
            guard band.type == .peaking, band.channel == .stereo, band.enabled,
                  abs(band.frequency - targetFreq) / targetFreq < 0.05 else {
                return false
            }
        }
        return true
    }

    static func makeSimpleGraphic(
        id: UUID = UUID(),
        name: String,
        gains: [Double],
        isBuiltIn: Bool = false,
        sampleRate: Double = 48_000
    ) -> PEQProfile {
        let bands = zip(simpleEQFrequencies, gains).map { freq, gain in
            PEQBand(
                type: .peaking,
                frequency: freq,
                gain: min(max(gain, -12.0), 12.0),
                q: simpleEQQ,
                channel: .stereo
            )
        }
        var profile = PEQProfile(id: id, name: name, preamp: 0.0, bands: bands, isBuiltIn: isBuiltIn)
        profile.preamp = profile.recommendedPreamp(sampleRate: sampleRate)
        return profile
    }
}

struct SimpleEQPreset: Identifiable, Equatable {
    let id: UUID
    let name: String
    let icon: String
    let subtitle: String
    let gains: [Double]

    func makeProfile(sampleRate: Double = 48_000) -> PEQProfile {
        PEQProfile.makeSimpleGraphic(
            id: id,
            name: name,
            gains: gains,
            isBuiltIn: true,
            sampleRate: sampleRate
        )
    }

    func matches(_ profile: PEQProfile) -> Bool {
        guard profile.isSimple10BandGraphic else { return false }
        return zip(profile.bands, gains).allSatisfy { abs($0.gain - $1) < 0.15 }
    }

    static let all: [SimpleEQPreset] = [
        SimpleEQPreset(
            id: UUID(uuidString: "20000000-0000-0000-0000-000000000001")!,
            name: "Flat",
            icon: "minus",
            subtitle: "Balanced",
            gains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        ),
        SimpleEQPreset(
            id: UUID(uuidString: "20000000-0000-0000-0000-000000000002")!,
            name: "Bass Boost",
            icon: "speaker.wave.3.fill",
            subtitle: "Deep punch",
            gains: [5.5, 4.5, 3.0, 1.0, 0, 0, 0.5, 1.0, 1.0, 0.5]
        ),
        SimpleEQPreset(
            id: UUID(uuidString: "20000000-0000-0000-0000-000000000003")!,
            name: "Vocal",
            icon: "mic.fill",
            subtitle: "Clear voice",
            gains: [-1.0, -1.0, -0.5, 0, 1.0, 2.5, 3.5, 2.5, 1.0, 0]
        ),
        SimpleEQPreset(
            id: UUID(uuidString: "20000000-0000-0000-0000-000000000004")!,
            name: "Treble",
            icon: "sparkles",
            subtitle: "Crisp highs",
            gains: [0, 0, 0, 0, 0, 0.5, 1.5, 3.0, 4.0, 4.5]
        ),
        SimpleEQPreset(
            id: UUID(uuidString: "20000000-0000-0000-0000-000000000005")!,
            name: "Warm",
            icon: "sun.haze.fill",
            subtitle: "Smooth tone",
            gains: [2.5, 3.0, 2.0, 1.0, 0.5, -0.5, -1.0, -1.5, -2.0, -2.5]
        ),
        SimpleEQPreset(
            id: UUID(uuidString: "20000000-0000-0000-0000-000000000006")!,
            name: "Pop",
            icon: "music.note",
            subtitle: "Bright & fun",
            gains: [-1.0, 1.5, 3.0, 2.5, 0.5, -0.5, 1.0, 2.5, 3.0, 2.0]
        ),
        SimpleEQPreset(
            id: UUID(uuidString: "20000000-0000-0000-0000-000000000007")!,
            name: "Rock",
            icon: "guitars.fill",
            subtitle: "Punchy V",
            gains: [4.0, 3.0, 1.5, -0.5, -1.5, -0.5, 1.5, 3.0, 3.5, 3.0]
        ),
        SimpleEQPreset(
            id: UUID(uuidString: "20000000-0000-0000-0000-000000000008")!,
            name: "Electronic",
            icon: "bolt.fill",
            subtitle: "Club energy",
            gains: [5.0, 4.0, 1.5, 0, -1.5, -0.5, 1.0, 3.0, 4.0, 4.5]
        ),
        SimpleEQPreset(
            id: UUID(uuidString: "20000000-0000-0000-0000-000000000009")!,
            name: "Classical",
            icon: "music.quarternote.3",
            subtitle: "Natural air",
            gains: [1.5, 1.0, 0.5, 0, 0, 0, -0.5, 1.0, 2.0, 2.5]
        ),
        SimpleEQPreset(
            id: UUID(uuidString: "20000000-0000-0000-0000-000000000010")!,
            name: "Acoustic",
            icon: "tuningfork",
            subtitle: "Live warmth",
            gains: [2.5, 2.0, 1.0, 0.5, 1.5, 1.5, 2.0, 2.5, 2.0, 1.0]
        ),
        SimpleEQPreset(
            id: UUID(uuidString: "20000000-0000-0000-0000-000000000011")!,
            name: "Late Night",
            icon: "moon.stars.fill",
            subtitle: "Soft volume",
            gains: [3.0, 2.0, 1.0, 0, -1.0, -1.5, -0.5, 1.0, 2.0, 2.5]
        ),
        SimpleEQPreset(
            id: UUID(uuidString: "20000000-0000-0000-0000-000000000012")!,
            name: "Cinema",
            icon: "film.fill",
            subtitle: "Wide impact",
            gains: [4.5, 4.0, 2.0, 0.5, 0, 1.5, 2.5, 2.0, 1.5, 1.5]
        )
    ]
}
