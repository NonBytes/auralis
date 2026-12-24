import Foundation

struct FRPoint: Equatable, Sendable {
    let freq: Double
    let db: Double
}

enum AutoEQTargetPreset: String, CaseIterable, Identifiable, Sendable {
    case harmanOE = "Harman Over-Ear 2018"
    case flat = "Flat (0 dB Reference)"
    case warmTilt = "Warm Tilt (-0.8 dB/oct)"

    var id: String { rawValue }

    func db(at freq: Double) -> Double {
        switch self {
        case .harmanOE:
            return HarmanTargetCurve.db(at: freq)
        case .flat:
            return 0.0
        case .warmTilt:
            let octFrom1k = log2(max(freq, 20) / 1000.0)
            return min(max(-0.8 * octFrom1k, -5.0), 5.0)
        }
    }
}

struct AutoEQMatchResult: Sendable {
    let profile: PEQProfile
    let rmsErrorBeforeDB: Double
    let rmsErrorAfterDB: Double
    let targetCurve: [Double]
    let errorBeforeCurve: [Double]
    let residualAfterCurve: [Double]
}

/// Greedy iterative peaking-filter optimizer that fits a Parametric EQ profile
/// to match a measured headphone/room FR curve against a selected target curve.
enum AutoEQMatcher {
    /// Parses loose two-column `frequency, dB` or whitespace-separated FR measurements (REW, squig.link, AutoEQ CSV/TXT).
    static func parseFRMeasurement(_ text: String) -> [FRPoint] {
        var pts: [FRPoint] = []
        let separators = CharacterSet(charactersIn: ",;\t ")

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix("*") || line.hasPrefix(";") { continue }
            let lower = line.lowercased()
            if lower.hasPrefix("freq") || lower.hasPrefix("\"freq") { continue }

            let parts = line.components(separatedBy: separators).filter { !$0.isEmpty }
            guard parts.count >= 2,
                  let f = Double(parts[0].replacingOccurrences(of: "\"", with: "")),
                  let d = Double(parts[1].replacingOccurrences(of: "\"", with: "")),
                  f >= 15, f <= 24_000, d.isFinite else {
                continue
            }
            pts.append(FRPoint(freq: f, db: d))
        }

        pts.sort { $0.freq < $1.freq }
        return pts
    }

    static func interpolate(points: [FRPoint], at freq: Double) -> Double {
        guard !points.isEmpty else { return 0.0 }
        let f = min(max(freq, points.first!.freq), points.last!.freq)
        guard let nextIdx = points.firstIndex(where: { $0.freq >= f }) else { return points.last!.db }
        if nextIdx == 0 { return points[0].db }
        let p0 = points[nextIdx - 1]
        let p1 = points[nextIdx]
        let span = log10(p1.freq) - log10(p0.freq)
        guard span > 1e-6 else { return p0.db }
        let t = (log10(f) - log10(p0.freq)) / span
        return p0.db + (p1.db - p0.db) * t
    }

    /// Generates `bandCount` peaking filters to drive `measuredPoints` toward `target`.
    /// Runs fast (typically 15–45 ms) off the main thread.
    static func matchCurve(
        measuredPoints: [FRPoint],
        target: AutoEQTargetPreset,
        bandCount: Int = 8,
        maxBoostDB: Double = 9.0,
        maxCutDB: Double = 12.0,
        sampleRate: Double = 48_000,
        profileName: String = "Auto-Matched PEQ"
    ) -> AutoEQMatchResult? {
        guard measuredPoints.count >= 5 else { return nil }

        let sr = max(sampleRate, 8_000)
        let table = BiquadFrequencyTable.table140(forSampleRate: sr)
        let n = table.count

        // Level-align measured curve to target around 500 Hz – 2 kHz so EQ focuses on tonal shape, not raw SPL offset
        var offsetSum = 0.0
        var offsetWeight = 0.0
        var rawMeas = [Double](repeating: 0, count: n)
        var targetVals = [Double](repeating: 0, count: n)

        for i in 0..<n {
            let f = table[i].freq
            let m = interpolate(points: measuredPoints, at: f)
            let t = target.db(at: f)
            rawMeas[i] = m
            targetVals[i] = t
            if f >= 500 && f <= 2_000 {
                offsetSum += (m - t)
                offsetWeight += 1.0
            }
        }
        let alignOffset = offsetWeight > 0 ? (offsetSum / offsetWeight) : 0.0

        // Desired correction error curve: positive = need boost, negative = need cut
        var residual = [Double](repeating: 0, count: n)
        let focusMask = [Double]((0..<n).map { i in
            let f = table[i].freq
            if f < 25 || f > 16_000 { return 0.35 }
            if f > 10_000 { return 0.65 }
            return 1.0
        })
        for i in 0..<n {
            residual[i] = (targetVals[i] - (rawMeas[i] - alignOffset))
        }

        let initialError = residual
        let rmsBefore = weightedRMS(values: initialError, weights: focusMask)

        let targetBands = max(3, min(15, bandCount))
        var bands: [PEQBand] = []
        let candidateQs: [Double] = [0.7, 1.1, 1.7, 2.6, 4.0, 6.0]

        for _ in 0..<targetBands {
            // Find largest weighted absolute residual error
            var bestIdx = 0
            var bestScore = -1.0
            for i in 0..<n where table[i].freq >= 25 && table[i].freq <= 15_500 {
                let s = abs(residual[i]) * focusMask[i]
                if s > bestScore {
                    bestScore = s
                    bestIdx = i
                }
            }
            if bestScore < 0.35 { break }

            let fc = table[bestIdx].freq
            let rawGain = residual[bestIdx]
            let gain = min(max(rawGain, -maxCutDB), maxBoostDB)

            // Pick the Q that reduces total weighted MSE the most
            var bestQ = 1.4
            var bestMSE = Double.greatestFiniteMagnitude
            for q in candidateQs {
                let band = PEQBand(type: .peaking, frequency: fc, gain: gain, q: q)
                let c = band.coefficients(sampleRate: sr)
                var mse = 0.0
                for i in 0..<n {
                    let diff = residual[i] - c.magnitudeDB(cos1: table[i].cos1, sin1: table[i].sin1, cos2: table[i].cos2, sin2: table[i].sin2)
                    mse += diff * diff * focusMask[i]
                }
                if mse < bestMSE {
                    bestMSE = mse
                    bestQ = q
                }
            }

            let chosen = PEQBand(
                type: .peaking,
                frequency: round(fc),
                gain: round(gain * 10.0) / 10.0,
                q: round(bestQ * 100.0) / 100.0
            )
            bands.append(chosen)
            let chosenC = chosen.coefficients(sampleRate: sr)
            for i in 0..<n {
                residual[i] -= chosenC.magnitudeDB(cos1: table[i].cos1, sin1: table[i].sin1, cos2: table[i].cos2, sin2: table[i].sin2)
            }
        }

        // One light coordinate-descent refinement pass over gain & Q for tighter fit
        for idx in bands.indices {
            // Re-add this band's contribution to residual temporarily
            let oldC = bands[idx].coefficients(sampleRate: sr)
            for i in 0..<n {
                residual[i] += oldC.magnitudeDB(cos1: table[i].cos1, sin1: table[i].sin1, cos2: table[i].cos2, sin2: table[i].sin2)
            }

            var bestGain = bands[idx].gain
            var bestQ = bands[idx].q
            var bestMSE = Double.greatestFiniteMagnitude

            for dg in [-1.5, -0.7, 0.0, 0.7, 1.5] {
                let g = min(max(round((bands[idx].gain + dg) * 10.0) / 10.0, -maxCutDB), maxBoostDB)
                for qScale in [0.75, 1.0, 1.35] {
                    let q = min(max(round(bands[idx].q * qScale * 100.0) / 100.0, 0.4), 10.0)
                    let cand = PEQBand(type: .peaking, frequency: bands[idx].frequency, gain: g, q: q)
                    let c = cand.coefficients(sampleRate: sr)
                    var mse = 0.0
                    for i in 0..<n {
                        let diff = residual[i] - c.magnitudeDB(cos1: table[i].cos1, sin1: table[i].sin1, cos2: table[i].cos2, sin2: table[i].sin2)
                        mse += diff * diff * focusMask[i]
                    }
                    if mse < bestMSE {
                        bestMSE = mse
                        bestGain = g
                        bestQ = q
                    }
                }
            }

            bands[idx].gain = bestGain
            bands[idx].q = bestQ
            let newC = bands[idx].coefficients(sampleRate: sr)
            for i in 0..<n {
                residual[i] -= newC.magnitudeDB(cos1: table[i].cos1, sin1: table[i].sin1, cos2: table[i].cos2, sin2: table[i].sin2)
            }
        }

        bands.sort { $0.frequency < $1.frequency }
        var profile = PEQProfile(name: profileName, preamp: 0.0, bands: bands, isBuiltIn: false)
        profile.preamp = profile.recommendedPreamp(sampleRate: sr)

        let rmsAfter = weightedRMS(values: residual, weights: focusMask)
        return AutoEQMatchResult(
            profile: profile,
            rmsErrorBeforeDB: rmsBefore,
            rmsErrorAfterDB: rmsAfter,
            targetCurve: targetVals,
            errorBeforeCurve: initialError,
            residualAfterCurve: residual
        )
    }

    private static func weightedRMS(values: [Double], weights: [Double]) -> Double {
        var sumSq = 0.0
        var sumW = 0.0
        for i in values.indices {
            sumSq += values[i] * values[i] * weights[i]
            sumW += weights[i]
        }
        return sumW > 0 ? sqrt(sumSq / sumW) : 0.0
    }
}
