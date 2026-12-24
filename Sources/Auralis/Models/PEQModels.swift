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
}

/// Precomputed 20 Hz → 20 kHz log-spaced trig lookup tables (shared by PEQ graph & Auto-Preamp).
struct LogFrequencySample: Sendable {
    let t: Double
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
                cos1: cos(-w),
                sin1: sin(-w),
                cos2: cos(-2.0 * w),
                sin2: sin(-2.0 * w)
            ))
        }
        return table
    }
}

enum PEQFilterType: String, Codable, CaseIterable, Identifiable {
    case peaking = "PK"
    case lowShelf = "LSQ"
    case highShelf = "HSQ"
    case lowPass = "LPF"
    case highPass = "HPF"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .peaking: return "Peak (PK)"
        case .lowShelf: return "Low Shelf"
        case .highShelf: return "High Shelf"
        case .lowPass: return "Low Pass"
        case .highPass: return "High Pass"
        }
    }

    var usesGain: Bool {
        switch self {
        case .peaking, .lowShelf, .highShelf: return true
        case .lowPass, .highPass: return false
        }
    }
}

struct PEQBand: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var enabled: Bool = true
    var type: PEQFilterType = .peaking
    var frequency: Double // Hz (20...20000)
    var gain: Double      // dB (-15...15)
    var q: Double         // Q (0.1...18.0)

    init(
        id: UUID = UUID(),
        enabled: Bool = true,
        type: PEQFilterType = .peaking,
        frequency: Double,
        gain: Double,
        q: Double = 1.0
    ) {
        self.id = id
        self.enabled = enabled
        self.type = type
        self.frequency = min(max(frequency, 20), 20_000)
        self.gain = min(max(gain, -15), 15)
        self.q = min(max(q, 0.1), 18.0)
    }

    func coefficients(sampleRate: Double = 48_000) -> BiquadCoefficients {
        BiquadCoefficients.compute(band: self, sampleRate: sampleRate)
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

    func recommendedPreamp(sampleRate: Double = 48_000) -> Double {
        let coeffs = precomputedCoefficients(sampleRate: sampleRate)
        guard !coeffs.isEmpty else { return 0.0 }

        let table = abs(sampleRate - 48_000) < 1.0
            ? BiquadFrequencyTable.standard180
            : BiquadFrequencyTable.build(steps: 160, sampleRate: sampleRate)

        var maxPeak = 0.0
        for sample in table {
            var db = 0.0
            for c in coeffs {
                db += c.magnitudeDB(cos1: sample.cos1, sin1: sample.sin1, cos2: sample.cos2, sin2: sample.sin2)
            }
            if db > maxPeak { maxPeak = db }
        }
        if maxPeak <= 0.1 { return 0.0 }
        return -ceil((maxPeak + 0.2) * 10.0) / 10.0
    }

    /// Exports profile in standard EqualizerAPO / AutoEQ text format.
    func exportEqualizerAPO() -> String {
        var lines: [String] = [String(format: "Preamp: %.1f dB", preamp)]
        lines.reserveCapacity(bands.count + 1)
        for (index, band) in bands.enumerated() {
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
    private static let fcRegex = try! NSRegularExpression(pattern: #"(?i)Fc\s+([-+]?\d+(?:\.\d+)?)"#)
    private static let gainRegex = try! NSRegularExpression(pattern: #"(?i)Gain\s+([-+]?\d+(?:\.\d+)?)"#)
    private static let qRegex = try! NSRegularExpression(pattern: #"(?i)\bQ\s+([-+]?\d+(?:\.\d+)?)"#)

    /// Parses standard AutoEQ / Oratory1990 / squig.link EqualizerAPO text.
    static func parseEqualizerAPO(_ text: String, name: String = "Imported AutoEQ") -> PEQProfile? {
        var preamp: Double = 0.0
        var bands: [PEQBand] = []

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") { continue }

            let lower = line.lowercased()
            if lower.hasPrefix("preamp:") {
                if let val = firstMatch(in: line, regex: numRegex) {
                    preamp = min(max(val, -15), 15)
                }
                continue
            }

            if lower.hasPrefix("filter") {
                let isEnabled = !lower.contains(" off ")
                let filterType: PEQFilterType
                if lower.contains(" lsc") || lower.contains(" lsq") || lower.contains(" ls ") {
                    filterType = .lowShelf
                } else if lower.contains(" hsc") || lower.contains(" hsq") || lower.contains(" hs ") {
                    filterType = .highShelf
                } else if lower.contains(" lpf") || lower.contains(" lpq") || lower.contains(" lp ") {
                    filterType = .lowPass
                } else if lower.contains(" hpf") || lower.contains(" hpq") || lower.contains(" hp ") {
                    filterType = .highPass
                } else {
                    filterType = .peaking
                }

                guard let fc = firstMatch(in: line, regex: fcRegex) else { continue }
                let gain = firstMatch(in: line, regex: gainRegex) ?? 0.0
                let q = firstMatch(in: line, regex: qRegex) ?? 0.71

                bands.append(PEQBand(enabled: isEnabled, type: filterType, frequency: fc, gain: gain, q: q))
            }
        }

        guard !bands.isEmpty else { return nil }
        return PEQProfile(name: name, preamp: preamp, bands: bands, isBuiltIn: false)
    }

    private static func firstMatch(in text: String, regex: NSRegularExpression) -> Double? {
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges >= 2,
              let r = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return Double(text[r])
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
}
