import Foundation
import CoreAudio
import os.lock

// MARK: - Mastering & Audiophile DSP Enums

enum PolarityInvertMode: String, Codable, CaseIterable, Identifiable {
    case off = "off"
    case both = "both"
    case left = "left"
    case right = "right"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .off: return "Off"
        case .both: return "Ø L+R"
        case .left: return "Ø L"
        case .right: return "Ø R"
        }
    }

    var shortLabel: String {
        switch self {
        case .off: return "Ø"
        case .both: return "Ø L+R"
        case .left: return "Ø L"
        case .right: return "Ø R"
        }
    }

    var next: PolarityInvertMode {
        let all = Self.allCases
        guard let idx = all.firstIndex(of: self) else { return .off }
        return all[(idx + 1) % all.count]
    }
}

enum TPDFDitherMode: String, Codable, CaseIterable, Identifiable {
    case off = "off"
    case bit24 = "24bit"
    case bit16 = "16bit"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .off: return "Off"
        case .bit24: return "24-bit"
        case .bit16: return "16-bit"
        }
    }

    /// 1 LSB amplitude for Triangular PDF dither (sum of two uniform [-0.5, +0.5] LSB draws).
    var lsbAmplitude: Double {
        switch self {
        case .off: return 0.0
        case .bit24: return 1.0 / 8_388_608.0   // 2^-23
        case .bit16: return 1.0 / 32_768.0      // 2^-15
        }
    }
}

enum ReplayGainMode: String, Codable, CaseIterable, Identifiable {
    case off = "off"
    case track = "track"
    case album = "album"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .off: return "Off"
        case .track: return "Track"
        case .album: return "Album"
        }
    }
}

// MARK: - ReplayGain 2.0 Tags & Zero-Dependency Binary Tag Reader

struct ReplayGainTags: Codable, Equatable, Sendable {
    var trackGainDB: Double?
    var albumGainDB: Double?
    var trackPeak: Double?
    var albumPeak: Double?

    var isEmpty: Bool {
        trackGainDB == nil && albumGainDB == nil && trackPeak == nil && albumPeak == nil
    }

    /// Computes safe linear gain for the selected ReplayGain mode with peak-limiting headroom protection.
    func linearGain(mode: ReplayGainMode, preampDB: Double = 0.0) -> Float {
        let gainDB: Double?
        let peak: Double?
        switch mode {
        case .off:
            return 1.0
        case .track:
            gainDB = trackGainDB ?? albumGainDB
            peak = trackPeak ?? albumPeak
        case .album:
            gainDB = albumGainDB ?? trackGainDB
            peak = albumPeak ?? trackPeak
        }
        guard let g = gainDB, g.isFinite else { return 1.0 }
        let clampedDB = min(max(g + preampDB, -24.0), 12.0)
        var linear = pow(10.0, clampedDB / 20.0)
        // Prevent inter-sample / sample clipping when ReplayGain boosts a quiet track.
        if let p = peak, p.isFinite, p > 0.001, linear * p > 0.99 {
            linear = 0.99 / p
        }
        return Float(min(max(linear, 0.0), 4.0))
    }

    /// Parses ReplayGain dB string like `"-7.42 dB"`, `"+2.10 dB"`, or `"-5.3"`.
    static func parseDB(_ raw: String) -> Double? {
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "db", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let v = Double(cleaned), v.isFinite else { return nil }
        return min(max(v, -36.0), 24.0)
    }

    static func parsePeak(_ raw: String) -> Double? {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let v = Double(cleaned), v.isFinite, v > 0 else { return nil }
        return min(v, 16.0)
    }

    /// Applies key/value pair from Vorbis comment, ID3v2 TXXX, or MP4 freeform atom.
    mutating func merge(key rawKey: String, value rawVal: String) {
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        switch key {
        case "REPLAYGAIN_TRACK_GAIN":
            if let v = Self.parseDB(rawVal) { trackGainDB = v }
        case "REPLAYGAIN_ALBUM_GAIN":
            if let v = Self.parseDB(rawVal) { albumGainDB = v }
        case "REPLAYGAIN_TRACK_PEAK":
            if let v = Self.parsePeak(rawVal) { trackPeak = v }
        case "REPLAYGAIN_ALBUM_PEAK":
            if let v = Self.parsePeak(rawVal) { albumPeak = v }
        default:
            break
        }
    }

    /// Reads ReplayGain 2.0 tags from FLAC (Vorbis comments), MP3 (ID3v2 TXXX), or M4A/ALAC (`----` atoms).
    /// Reads only the metadata header prefix (max 512 KB) for speed & safety.
    static func read(from url: URL) -> ReplayGainTags? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 512 * 1024), data.count >= 12 else { return nil }

        let ext = url.pathExtension.lowercased()
        let tags: ReplayGainTags
        if ext == "flac" || data.starts(with: [0x66, 0x4C, 0x61, 0x43]) { // "fLaC"
            tags = parseFLACVorbisComments(data)
        } else if ext == "mp3" || data.starts(with: [0x49, 0x44, 0x33]) { // "ID3"
            tags = parseID3v2ReplayGain(data)
        } else {
            // Works cleanly for M4A / ALAC / AAC / MP4 containers with inline key=value atoms
            tags = parseTextScanReplayGain(data)
        }
        return tags.isEmpty ? nil : tags
    }

    /// Parses FLAC metadata block type 4 (Vorbis Comment).
    static func parseFLACVorbisComments(_ data: Data) -> ReplayGainTags {
        var tags = ReplayGainTags()
        guard data.count >= 8, data[0] == 0x66, data[1] == 0x4C, data[2] == 0x61, data[3] == 0x43 else {
            return tags
        }
        var offset = 4
        while offset + 4 <= data.count {
            let header = data[offset]
            let isLast = (header & 0x80) != 0
            let blockType = header & 0x7F
            let blockLen = (Int(data[offset + 1]) << 16) | (Int(data[offset + 2]) << 8) | Int(data[offset + 3])
            offset += 4
            guard blockLen >= 0, offset + blockLen <= data.count else { break }

            if blockType == 4 && blockLen >= 8 {
                var p = offset
                func readU32LE() -> Int? {
                    guard p + 4 <= offset + blockLen else { return nil }
                    let v = Int(data[p]) | (Int(data[p + 1]) << 8) | (Int(data[p + 2]) << 16) | (Int(data[p + 3]) << 24)
                    p += 4
                    return v >= 0 ? v : nil
                }
                if let vendorLen = readU32LE(), p + vendorLen <= offset + blockLen {
                    p += vendorLen
                    if let commentCount = readU32LE() {
                        for _ in 0..<min(commentCount, 512) {
                            guard let len = readU32LE(), p + len <= offset + blockLen else { break }
                            let slice = data[p..<(p + len)]
                            p += len
                            if let line = String(data: slice, encoding: .utf8),
                               let eq = line.firstIndex(of: "=") {
                                let k = String(line[..<eq])
                                let v = String(line[line.index(after: eq)...])
                                tags.merge(key: k, value: v)
                            }
                        }
                    }
                }
                break
            }
            offset += blockLen
            if isLast { break }
        }
        return tags
    }

    /// Parses ID3v2.3 / ID3v2.4 `TXXX` frames containing ReplayGain keys.
    static func parseID3v2ReplayGain(_ data: Data) -> ReplayGainTags {
        var tags = ReplayGainTags()
        guard data.count >= 10, data[0] == 0x49, data[1] == 0x44, data[2] == 0x33 else { return tags }
        let version = data[3]
        let tagSize = (Int(data[6] & 0x7F) << 21)
            | (Int(data[7] & 0x7F) << 14)
            | (Int(data[8] & 0x7F) << 7)
            | Int(data[9] & 0x7F)
        let end = min(data.count, 10 + max(0, tagSize))
        var offset = 10

        while offset + 10 <= end {
            if data[offset] == 0 { break }
            guard let frameID = String(bytes: data[offset..<(offset + 4)], encoding: .ascii) else { break }
            let size: Int
            if version == 4 {
                size = (Int(data[offset + 4] & 0x7F) << 21)
                    | (Int(data[offset + 5] & 0x7F) << 14)
                    | (Int(data[offset + 6] & 0x7F) << 7)
                    | Int(data[offset + 7] & 0x7F)
            } else {
                size = (Int(data[offset + 4]) << 24)
                    | (Int(data[offset + 5]) << 16)
                    | (Int(data[offset + 6]) << 8)
                    | Int(data[offset + 7])
            }
            offset += 10
            guard size > 0, offset + size <= end else { break }
            if frameID == "TXXX" && size >= 2 {
                let payload = data[(offset + 1)..<(offset + size)]
                let encoding: String.Encoding = (data[offset] == 1 || data[offset] == 2) ? .utf16 : .isoLatin1
                let sep: [UInt8] = (encoding == .utf16) ? [0, 0] : [0]
                if let range = payload.firstRange(of: Data(sep)) {
                    let keyData = payload[payload.startIndex..<range.lowerBound]
                    let valData = payload[range.upperBound..<payload.endIndex]
                    if let key = String(data: keyData, encoding: encoding),
                       let val = String(data: valData, encoding: encoding) {
                        tags.merge(key: key, value: val.replacingOccurrences(of: "\0", with: ""))
                    }
                }
            }
            offset += size
        }
        return tags
    }

    /// Lightweight safe key lookup for MP4/M4A/ALAC freeform `REPLAYGAIN_*` metadata boxes.
    static func parseTextScanReplayGain(_ data: Data) -> ReplayGainTags {
        var tags = ReplayGainTags()
        let keys = [
            "REPLAYGAIN_TRACK_GAIN",
            "REPLAYGAIN_ALBUM_GAIN",
            "REPLAYGAIN_TRACK_PEAK",
            "REPLAYGAIN_ALBUM_PEAK"
        ]
        for key in keys {
            guard let keyBytes = key.data(using: .ascii),
                  let range = data.firstRange(of: keyBytes) else { continue }
            // Look ahead up to 64 bytes for the `data` atom value string
            let lookStart = range.upperBound
            let lookEnd = min(data.count, lookStart + 64)
            let window = data[lookStart..<lookEnd]
            if let dataAtom = window.firstRange(of: Data("data".utf8)) {
                let valStart = min(lookEnd, dataAtom.upperBound + 8)
                if valStart < lookEnd {
                    let rawSlice = data[valStart..<lookEnd]
                    let asciiBytes = rawSlice.prefix { $0 >= 0x20 && $0 <= 0x7E }
                    if let val = String(bytes: asciiBytes, encoding: .ascii), !val.isEmpty {
                        tags.merge(key: key, value: val)
                    }
                }
            }
        }
        return tags
    }
}

// MARK: - M3U8 Playlist Import / Export

enum LocalPlaylistIO {
    /// Parses `.m3u` / `.m3u8` files, resolving relative paths against `baseDirectory` and ignoring comments.
    static func parseM3U8(_ content: String, baseDirectory: URL?) -> [URL] {
        var urls: [URL] = []
        var seen = Set<String>()
        for rawLine in content.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            let url: URL
            if line.lowercased().hasPrefix("file://"), let parsed = URL(string: line), parsed.isFileURL {
                url = parsed.standardizedFileURL
            } else if line.hasPrefix("/") {
                url = URL(fileURLWithPath: line).standardizedFileURL
            } else if let base = baseDirectory {
                url = base.appendingPathComponent(line).standardizedFileURL
            } else {
                continue
            }
            if seen.insert(url.path).inserted {
                urls.append(url)
            }
        }
        return urls
    }

    static func exportM3U8(tracks: [LocalAudioTrack]) -> String {
        var lines = ["#EXTM3U"]
        for track in tracks {
            let dur = track.duration.isFinite ? Int(round(max(-1, track.duration))) : -1
            let artist = track.artist.replacingOccurrences(of: "\n", with: " ")
            let title = track.title.replacingOccurrences(of: "\n", with: " ")
            lines.append("#EXTINF:\(dur),\(artist) - \(title)")
            lines.append(track.filePath)
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

// MARK: - 4× Oversampled True Peak & ITU-R BS.1770-4 K-Weighting Meter Helpers

enum AudiophileMeterMath {
    /// Fast real-time-safe 4× cubic Hermite inter-sample True Peak estimator between consecutive samples.
    /// Zero allocations; catches inter-sample peaks exceeding 0 dBFS on hot-mastered tracks.
    @inline(__always)
    static func truePeak4x(ym1: Double, y0: Double, y1: Double, y2: Double) -> Double {
        var peak = max(abs(y0), abs(y1))
        let c0 = y0
        let c1 = 0.5 * (y1 - ym1)
        let c2 = ym1 - 2.5 * y0 + 2.0 * y1 - 0.5 * y2
        let c3 = 0.5 * (y2 - ym1) + 1.5 * (y0 - y1)
        // Evaluate at t = 0.25, 0.50, 0.75
        let p25 = abs(((c3 * 0.25 + c2) * 0.25 + c1) * 0.25 + c0)
        let p50 = abs(((c3 * 0.50 + c2) * 0.50 + c1) * 0.50 + c0)
        let p75 = abs(((c3 * 0.75 + c2) * 0.75 + c1) * 0.75 + c0)
        if p25 > peak { peak = p25 }
        if p50 > peak { peak = p50 }
        if p75 > peak { peak = p75 }
        return peak
    }

    /// Computes ITU-R BS.1770-4 K-weighting stage 1 (high shelf +4 dB @ 1681.97 Hz) & stage 2 (HPF @ 38.13 Hz)
    /// coefficients for any sample rate (`44.1 / 48 / 88.2 / 96 / 176.4 / 192 kHz`).
    static func kWeightingCoeffs(sampleRate: Double) -> (stage1: KFilterCoeffs, stage2: KFilterCoeffs) {
        let sr = max(8_000, sampleRate)
        // Stage 1: pre-filter high shelf (BS.1770-4 reference values adapted cleanly for arbitrary fs)
        let f0Shelf = 1681.974450955533
        let gDB = 3.999843853973347
        let qShelf = 0.7071752369554196
        let k1 = tan(.pi * f0Shelf / sr)
        let vh = pow(10.0, gDB / 20.0)
        let vb = pow(vh, 0.4996667741545416)
        let a0s = 1.0 + k1 / qShelf + k1 * k1
        let s1 = KFilterCoeffs(
            b0: (vh + vb * k1 / qShelf + k1 * k1) / a0s,
            b1: 2.0 * (k1 * k1 - vh) / a0s,
            b2: (vh - vb * k1 / qShelf + k1 * k1) / a0s,
            a1: 2.0 * (k1 * k1 - 1.0) / a0s,
            a2: (1.0 - k1 / qShelf + k1 * k1) / a0s
        )
        // Stage 2: RLB weighting high-pass
        let f0HP = 38.13547087602444
        let qHP = 0.5003270373238773
        let k2 = tan(.pi * f0HP / sr)
        let a0h = 1.0 + k2 / qHP + k2 * k2
        let s2 = KFilterCoeffs(
            b0: 1.0 / a0h,
            b1: -2.0 / a0h,
            b2: 1.0 / a0h,
            a1: 2.0 * (k2 * k2 - 1.0) / a0h,
            a2: (1.0 - k2 / qHP + k2 * k2) / a0h
        )
        return (s1, s2)
    }

    struct KFilterCoeffs {
        var b0: Double = 1.0
        var b1: Double = 0.0
        var b2: Double = 0.0
        var a1: Double = 0.0
        var a2: Double = 0.0
    }
}

/// Fast lock-free Xorshift64 PRNG for real-time TPDF dither (zero heap allocations).
struct FastTPDFPRNG {
    private var state: UInt64 = 0x9E37_79B9_7F4A_7C15

    mutating func nextUniformMinusHalfToHalf() -> Double {
        var x = state
        x ^= x << 13
        x ^= x >> 7
        x ^= x << 17
        state = x
        // Scale top 53 bits to [-0.5, +0.5]
        return Double(x >> 11) * (1.0 / 9_007_199_254_740_992.0) - 0.5
    }

    mutating func nextTriangular() -> Double {
        nextUniformMinusHalfToHalf() + nextUniformMinusHalfToHalf()
    }
}

// MARK: - CoreAudio Exclusive Output (`Hog Mode`) Controller for Local Lossless

final class AudioDeviceHogController: @unchecked Sendable {
    private var lock = os_unfair_lock()
    private var hoggedDeviceID: AudioObjectID = AudioObjectID(kAudioObjectUnknown)

    deinit {
        releaseHogMode()
    }

    var isActive: Bool {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        return hoggedDeviceID != AudioObjectID(kAudioObjectUnknown)
    }

    @discardableResult
    func acquireHogMode(deviceID: AudioDeviceID) -> Bool {
        guard deviceID != AudioObjectID(kAudioObjectUnknown) else { return false }
        os_unfair_lock_lock(&lock)
        if hoggedDeviceID == deviceID {
            os_unfair_lock_unlock(&lock)
            return true
        }
        let previous = hoggedDeviceID
        os_unfair_lock_unlock(&lock)

        if previous != AudioObjectID(kAudioObjectUnknown) {
            Self.setHogPID(-1, on: previous)
        }

        let pid = pid_t(getpid())
        let ok = Self.setHogPID(pid, on: deviceID)
        os_unfair_lock_lock(&lock)
        hoggedDeviceID = ok ? deviceID : AudioObjectID(kAudioObjectUnknown)
        os_unfair_lock_unlock(&lock)
        return ok
    }

    func releaseHogMode() {
        os_unfair_lock_lock(&lock)
        let dev = hoggedDeviceID
        hoggedDeviceID = AudioObjectID(kAudioObjectUnknown)
        os_unfair_lock_unlock(&lock)
        if dev != AudioObjectID(kAudioObjectUnknown) {
            Self.setHogPID(-1, on: dev)
        }
    }

    @discardableResult
    private static func setHogPID(_ pid: pid_t, on deviceID: AudioDeviceID) -> Bool {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyHogMode,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var mutablePID = pid
        let status = AudioObjectSetPropertyData(
            deviceID,
            &addr,
            0,
            nil,
            UInt32(MemoryLayout<pid_t>.size),
            &mutablePID
        )
        return status == noErr
    }
}

// MARK: - Low-Pass Antialiasing / Reconstruction Filter

enum AntialiasingFilterMode: String, Codable, CaseIterable, Identifiable {
    case off = "off"
    case steep = "steep"
    case minPhase = "minPhase"
    case slowRollOff = "slow"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .off: return "Off"
        case .steep: return "Steep"
        case .minPhase: return "Soft"
        case .slowRollOff: return "NOS"
        }
    }

    var description: String {
        switch self {
        case .off: return "Bypass reconstruction filter"
        case .steep: return "48 dB/oct brick-wall style LPF at 20.5 kHz (kills ultrasonic alias)"
        case .minPhase: return "24 dB/oct smooth minimum-phase roll-off at 19.5 kHz"
        case .slowRollOff: return "Gentle 12 dB/oct NOS-style slow roll-off starting at 17.5 kHz"
        }
    }

    /// Compiles into up to 4 cascaded 64-bit RBJ low-pass biquad stages for real-time audio rendering.
    func biquadStages(sampleRate: Double) -> [BiquadCoefficients] {
        let sr = max(sampleRate, 8_000)
        // Clamp below Nyquist (0.48 * sr) for guaranteed stability at 44.1 kHz
        func lpf(_ freq: Double, q: Double) -> BiquadCoefficients {
            let f = min(freq, sr * 0.48)
            return BiquadCoefficients.compute(
                band: PEQBand(enabled: true, type: .lowPass, frequency: f, gain: 0, q: q),
                sampleRate: sr
            )
        }
        switch self {
        case .off:
            return []
        case .steep:
            // 8th-order Butterworth cascade (~48 dB/oct) for steep ultrasonic suppression
            return [lpf(20_500, q: 0.5098), lpf(20_500, q: 0.6013), lpf(20_500, q: 0.8999), lpf(20_500, q: 2.5629)]
        case .minPhase:
            // 4th-order Butterworth (~24 dB/oct), natural minimum-phase transient response
            return [lpf(19_500, q: 0.5412), lpf(19_500, q: 1.3065)]
        case .slowRollOff:
            // Gentle 2nd-order NOS-style slow roll-off (~12 dB/oct)
            return [lpf(17_500, q: 0.577)]
        }
    }
}

// MARK: - DSD Gain Compensation (SACD Standard)

enum DSDGainMode: String, Codable, CaseIterable, Identifiable {
    case db0 = "0"
    case db3 = "3"
    case db6 = "6"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .db0: return "0 dB"
        case .db3: return "+3 dB"
        case .db6: return "+6 dB"
        }
    }

    var gainDB: Double {
        switch self {
        case .db0: return 0.0
        case .db3: return 3.0
        case .db6: return 6.0
        }
    }

    var linearGain: Double {
        pow(10.0, gainDB / 20.0)
    }
}

// MARK: - HiBy-Style MSEB (MageSound Eight-Ball) Perceptual Character Tuner

struct MSEBSettings: Codable, Equatable, Sendable {
    var temperature: Double = 0       // -100 (Cool) ... +100 (Warm)
    var bassExtension: Double = 0     // -100 (Light) ... +100 (Deep)
    var bassTexture: Double = 0       // -100 (Soft) ... +100 (Fast / Punchy)
    var noteThickness: Double = 0     // -100 (Thin) ... +100 (Thick / Lush)
    var vocals: Double = 0            // -100 (Recessed) ... +100 (Forward)
    var femaleOvertones: Double = 0   // -100 (Soft) ... +100 (Sparkly / Poisonous)
    var sibilanceLF: Double = 0       // -100 (Soft) ... +100 (Crisp) ~5.5 kHz
    var sibilanceHF: Double = 0       // -100 (Soft) ... +100 (Crisp) ~8.5 kHz
    var impulseResponse: Double = 0   // -100 (Soft/Slow) ... +100 (Fast/Transient)
    var air: Double = 0               // -100 (Closed) ... +100 (Airy) ~15 kHz

    static let neutral = MSEBSettings()

    var isNeutral: Bool {
        self == .neutral
    }

    mutating func reset() {
        self = .neutral
    }

    static let presets: [(name: String, settings: MSEBSettings)] = [
        ("Neutral", .neutral),
        ("Analog Warm", MSEBSettings(temperature: 38, bassExtension: 20, noteThickness: 28, vocals: 12, sibilanceLF: -18, sibilanceHF: -15, air: 8)),
        ("Vocal Intimate", MSEBSettings(temperature: 14, noteThickness: 18, vocals: 42, femaleOvertones: 28, sibilanceLF: -12, air: 15)),
        ("Airy Stage", MSEBSettings(temperature: -18, bassTexture: 22, vocals: 10, femaleOvertones: 20, impulseResponse: 25, air: 48)),
        ("Punchy Bass", MSEBSettings(bassExtension: 48, bassTexture: 40, noteThickness: 16, impulseResponse: 30, air: 10)),
        ("Late Night Soft", MSEBSettings(temperature: 25, bassExtension: 18, bassTexture: -20, noteThickness: 22, sibilanceLF: -35, sibilanceHF: -38, air: -15))
    ]

    /// Compiles the 10 perceptual MSEB sliders into clean cascaded 64-bit biquad stages
    /// plus an automatic anti-clip preamp trim (in linear gain).
    func compile(sampleRate: Double) -> (stages: [BiquadCoefficients], preampLinear: Double) {
        let sr = max(sampleRate, 8_000)
        func norm(_ v: Double) -> Double { min(max(v, -100.0), 100.0) / 100.0 }

        var stages: [BiquadCoefficients] = []
        var maxPositiveDB: Double = 0

        func add(_ type: PEQFilterType, _ freq: Double, _ maxDB: Double, _ val: Double, q: Double) {
            let n = norm(val)
            guard abs(n) > 0.01 else { return }
            let gainDB = n * maxDB
            if gainDB > maxPositiveDB { maxPositiveDB = gainDB }
            let band = PEQBand(enabled: true, type: type, frequency: min(freq, sr * 0.48), gain: gainDB, q: q)
            stages.append(BiquadCoefficients.compute(band: band, sampleRate: sr))
        }

        // 1. Overall Temperature (Cool ↔ Warm): gentle broad tilt around ~420 Hz / 3.8 kHz
        let tempN = norm(temperature)
        if abs(tempN) > 0.01 {
            add(.lowShelf, 260, 4.0, temperature, q: 0.707)
            add(.highShelf, 4_200, -3.5, temperature, q: 0.707)
        }
        // 2. Bass Extension (Light ↔ Deep sub-bass)
        add(.lowShelf, 58, 6.0, bassExtension, q: 0.75)
        // 3. Bass Texture (Soft ↔ Fast/Punchy mid-bass)
        add(.peaking, 115, 4.5, bassTexture, q: 1.2)
        // 4. Note Thickness (Thin ↔ Thick lower mids)
        add(.peaking, 280, 4.2, noteThickness, q: 0.95)
        // 5. Vocals (Recessed ↔ Forward presence)
        add(.peaking, 1_900, 4.8, vocals, q: 1.0)
        // 6. Female Overtones (Soft ↔ Sparkly upper-mids)
        add(.peaking, 3_600, 4.5, femaleOvertones, q: 1.35)
        // 7. Sibilance LF (~5.6 kHz)
        add(.peaking, 5_600, 5.0, sibilanceLF, q: 2.2)
        // 8. Sibilance HF (~8.5 kHz)
        add(.peaking, 8_500, 5.0, sibilanceHF, q: 2.2)
        // 9. Impulse Response (Slow/relaxed ↔ Fast/snappy transient articulation)
        add(.peaking, 2_800, 3.0, impulseResponse, q: 1.8)
        // 10. Air (Closed ↔ Open top-end shimmer)
        add(.highShelf, 14_000, 5.5, air, q: 0.707)

        // Conservative auto-headroom so stacking positive MSEB sliders never clips
        let preampDB = maxPositiveDB > 0.5 ? -min(maxPositiveDB * 0.75, 9.0) : 0.0
        return (stages, pow(10.0, preampDB / 20.0))
    }
}

// MARK: - MQA Tag Detection (Bit-Perfect Passthrough Badge Only)

extension ReplayGainTags {
    /// Detects MQA metadata markers in FLAC Vorbis comments (`MQAENCODER` / `ORIGINALSAMPLERATE`)
    /// so Auralis can display an honest `MQA · Passthrough` badge for external MQA DACs.
    static func detectMQAMarker(from url: URL) -> Bool {
        guard url.pathExtension.lowercased() == "flac",
              let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 256 * 1024), data.count >= 12 else { return false }
        return detectMQAMarker(inFLACData: data)
    }

    static func detectMQAMarker(inFLACData data: Data) -> Bool {
        guard data.starts(with: [0x66, 0x4C, 0x61, 0x43]) else { return false }
        return data.range(of: Data("MQAENCODER".utf8)) != nil
            || data.range(of: Data("MQA_ORIGINALSAMPLERATE".utf8)) != nil
            || data.range(of: Data("MQA_ENCODER".utf8)) != nil
    }
}

// MARK: - Adjustable True-Peak Limiter Ceiling

enum LimiterCeilingMode: String, Codable, CaseIterable, Identifiable {
    case db01 = "-0.1"
    case db05 = "-0.5"
    case db10 = "-1.0"
    case db20 = "-2.0"

    var id: String { rawValue }

    var label: String { "\(rawValue)" }

    var fullLabel: String { "\(rawValue) dBTP" }

    var ceilingDB: Double {
        switch self {
        case .db01: return -0.1
        case .db05: return -0.5
        case .db10: return -1.0
        case .db20: return -2.0
        }
    }

    var linearCeiling: Double {
        pow(10.0, ceilingDB / 20.0)
    }

    var description: String {
        switch self {
        case .db01: return "Maximum loudness (-0.1 dBTP) for well-mastered lossless tracks"
        case .db05: return "Balanced default safety ceiling (-0.5 dBTP)"
        case .db10: return "Recommended for Bluetooth AAC / AirPods Max & hot masters (-1.0 dBTP)"
        case .db20: return "Extra inter-sample headroom for lossy transcodes (-2.0 dBTP)"
        }
    }
}

// MARK: - ISO 226 (Fletcher-Munson) Equal-Loudness Contour Compensation

enum ISO226LoudnessContour {
    static let referencePhon: Double = 83.0
    static let minPhon: Double = 45.0
    static let maxPhon: Double = 83.0

    /// Maps playback volume percentage (0...100%) to an effective ISO 226 listening level in phon.
    /// 100% maps to the flat 83 phon reference; lower volumes smoothly compensate bass and treble.
    static func phonForVolume(_ volumePercent: Double) -> Double {
        guard volumePercent.isFinite else { return referencePhon }
        let clamped = min(max(volumePercent, 0.0), 100.0)
        return minPhon + (clamped / 100.0) * (referencePhon - minPhon)
    }

    /// Compiles ISO 226:2003-inspired low-volume equal-loudness compensation into 64-bit biquad stages
    /// plus conservative anti-clip preamp trim. At 83 phon (reference level) it returns flat/bypass.
    static func compile(levelPhon: Double, sampleRate: Double) -> (stages: [BiquadCoefficients], preampLinear: Double) {
        let clamped = min(max(levelPhon.isFinite ? levelPhon : referencePhon, minPhon), maxPhon)
        let attenuation = referencePhon - clamped // 0 dB at 83 phon ... 38 dB quieter at 45 phon
        guard attenuation > 0.5 else { return ([], 1.0) }

        let sr = max(sampleRate, 8_000)
        // Perceptual curves scaled cleanly across 0...1 (0 = 83 phon reference, 1 = 45 phon late-night whisper)
        let t = attenuation / (referencePhon - minPhon)
        // ISO 226 shows sub-bass sensitivity drops sharply at low SPL (~+10.5 dB low shelf @ 85 Hz)
        // and high-frequency sensitivity drops modestly (~+4.2 dB high shelf @ 10.5 kHz) with a gentle
        // 3.5 kHz ear-canal dip avoidance so vocals never turn harsh.
        let subBassGainDB = min(11.0, t * 10.5)
        let midBassGainDB = min(4.0, t * 3.2)
        let airGainDB = min(4.5, t * 4.0)

        var stages: [BiquadCoefficients] = []
        let subBand = PEQBand(enabled: true, type: .lowShelf, frequency: min(82.0, sr * 0.45), gain: subBassGainDB, q: 0.68)
        stages.append(BiquadCoefficients.compute(band: subBand, sampleRate: sr))

        if midBassGainDB > 0.15 {
            let mbBand = PEQBand(enabled: true, type: .peaking, frequency: min(175.0, sr * 0.45), gain: midBassGainDB, q: 0.72)
            stages.append(BiquadCoefficients.compute(band: mbBand, sampleRate: sr))
        }
        if airGainDB > 0.15 {
            let hfBand = PEQBand(enabled: true, type: .highShelf, frequency: min(10_500.0, sr * 0.46), gain: airGainDB, q: 0.65)
            stages.append(BiquadCoefficients.compute(band: hfBand, sampleRate: sr))
        }

        // Conservative headroom trim keeps boosted quiet playback clean without tripping the limiter
        let preampDB = -min((subBassGainDB + midBassGainDB * 0.45) * 0.65, 9.0)
        return (stages, pow(10.0, preampDB / 20.0))
    }
}

// MARK: - Listening Room & Ergonomics Condition (Manual, Zero-Telemetry)

enum RoomCondition: String, Codable, CaseIterable, Identifiable, Sendable {
    case neutral
    case quietNight
    case noisyDay
    case acDry
    case warmRelax

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .neutral: return "Neutral"
        case .quietNight: return "Quiet Night"
        case .noisyDay: return "Noisy Day"
        case .acDry: return "AC / Cool"
        case .warmRelax: return "Warm / Relax"
        }
    }

    var shortLabel: String {
        switch self {
        case .neutral: return "Neutral"
        case .quietNight: return "Night"
        case .noisyDay: return "Noisy"
        case .acDry: return "AC"
        case .warmRelax: return "Relax"
        }
    }

    var icon: String {
        switch self {
        case .neutral: return "circle.dashed"
        case .quietNight: return "moon.stars.fill"
        case .noisyDay: return "bus.fill"
        case .acDry: return "snowflake"
        case .warmRelax: return "cup.and.saucer.fill"
        }
    }

    var summary: String {
        switch self {
        case .neutral: return "Flat / bypass"
        case .quietNight: return "+3.2 dB @ 100 Hz • -2.8 dB @ 4k • -2.2 dB highs"
        case .noisyDay: return "+3.0 dB @ 95 Hz • +1.5 dB @ 3.2k • +1.2 dB highs"
        case .acDry: return "+2.4 dB body @ 180 Hz • -2.6 dB @ 5.2 kHz"
        case .warmRelax: return "+2.8 dB @ 140 Hz • -3.6 dB @ 3.8k • -3.2 dB highs"
        }
    }

    /// Compiles up to 3 musical, clearly audible 64-bit biquad stages with anti-clip preamp trim.
    func compile(sampleRate: Double) -> (stages: [BiquadCoefficients], preampLinear: Double) {
        let sr = max(sampleRate, 8_000)
        var stages: [BiquadCoefficients] = []
        let preampDB: Double

        switch self {
        case .neutral:
            return ([], 1.0)
        case .quietNight:
            stages.append(BiquadCoefficients.compute(band: PEQBand(enabled: true, type: .lowShelf, frequency: min(100.0, sr * 0.45), gain: 3.2, q: 0.68), sampleRate: sr))
            stages.append(BiquadCoefficients.compute(band: PEQBand(enabled: true, type: .peaking, frequency: min(4_000.0, sr * 0.45), gain: -2.8, q: 0.80), sampleRate: sr))
            stages.append(BiquadCoefficients.compute(band: PEQBand(enabled: true, type: .highShelf, frequency: min(9_500.0, sr * 0.46), gain: -2.2, q: 0.68), sampleRate: sr))
            preampDB = -2.0
        case .noisyDay:
            stages.append(BiquadCoefficients.compute(band: PEQBand(enabled: true, type: .lowShelf, frequency: min(95.0, sr * 0.45), gain: 3.0, q: 0.70), sampleRate: sr))
            stages.append(BiquadCoefficients.compute(band: PEQBand(enabled: true, type: .peaking, frequency: min(3_200.0, sr * 0.45), gain: 1.5, q: 0.65), sampleRate: sr))
            stages.append(BiquadCoefficients.compute(band: PEQBand(enabled: true, type: .highShelf, frequency: min(9_500.0, sr * 0.46), gain: 1.2, q: 0.70), sampleRate: sr))
            preampDB = -2.0
        case .acDry:
            stages.append(BiquadCoefficients.compute(band: PEQBand(enabled: true, type: .peaking, frequency: min(180.0, sr * 0.45), gain: 2.4, q: 0.72), sampleRate: sr))
            stages.append(BiquadCoefficients.compute(band: PEQBand(enabled: true, type: .peaking, frequency: min(5_200.0, sr * 0.45), gain: -2.6, q: 0.90), sampleRate: sr))
            preampDB = -1.6
        case .warmRelax:
            stages.append(BiquadCoefficients.compute(band: PEQBand(enabled: true, type: .lowShelf, frequency: min(140.0, sr * 0.45), gain: 2.8, q: 0.68), sampleRate: sr))
            stages.append(BiquadCoefficients.compute(band: PEQBand(enabled: true, type: .peaking, frequency: min(3_800.0, sr * 0.45), gain: -3.6, q: 0.75), sampleRate: sr))
            stages.append(BiquadCoefficients.compute(band: PEQBand(enabled: true, type: .highShelf, frequency: min(8_500.0, sr * 0.46), gain: -3.2, q: 0.65), sampleRate: sr))
            preampDB = -1.8
        }

        return (stages, pow(10.0, preampDB / 20.0))
    }
}

// MARK: - `.cue` Sheet Parser for Single-File Lossless Albums (FLAC / WAV / AIFF)

struct CueSheetTrack: Equatable, Sendable {
    var trackNumber: Int
    var title: String
    var performer: String
    var album: String
    var audioFileURL: URL
    var startSeconds: Double
    var endSeconds: Double? // nil means play until end of underlying audio file
}

enum CueSheetParser {
    static let maxMinutes = 59_999 // ~1,000 hours; prevents Int overflow in mm * 60 + ss & CD-frame math

    /// Converts `MM:SS:FF` (CD frames = 75 fps) into exact seconds with strict overflow bounds.
    static func parseTimestamp(_ raw: String) -> Double? {
        let parts = raw.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":")
        guard parts.count == 3,
              let mm = Int(parts[0]), mm >= 0, mm <= maxMinutes,
              let ss = Int(parts[1]), ss >= 0, ss < 60,
              let ff = Int(parts[2]), ff >= 0, ff < 75 else {
            return nil
        }
        let whole = mm.multipliedReportingOverflow(by: 60)
        guard !whole.overflow else { return nil }
        let totalSec = whole.partialValue.addingReportingOverflow(ss)
        guard !totalSec.overflow else { return nil }
        return Double(totalSec.partialValue) + Double(ff) / 75.0
    }

    /// Resolves a `.cue` FILE reference strictly within `baseDirectory`, resolving symlinks on every branch.
    private static func resolveSafeAudioURL(_ rawFileName: String, baseDirectory: URL) -> URL? {
        let cleanName = rawFileName.replacingOccurrences(of: "\\", with: "/")
        guard !cleanName.isEmpty, !cleanName.contains("\0") else { return nil }
        let baseStd = baseDirectory.standardizedFileURL.resolvingSymlinksInPath()
        let basePrefix = baseStd.path.hasSuffix("/") ? baseStd.path : (baseStd.path + "/")

        let candidate: URL
        if cleanName.hasPrefix("/") {
            let leaf = URL(fileURLWithPath: cleanName).lastPathComponent
            guard !leaf.isEmpty, leaf != ".", leaf != ".." else { return nil }
            candidate = baseStd.appendingPathComponent(leaf).standardizedFileURL.resolvingSymlinksInPath()
        } else {
            candidate = baseStd.appendingPathComponent(cleanName).standardizedFileURL.resolvingSymlinksInPath()
        }
        guard candidate.path.hasPrefix(basePrefix) else { return nil }
        return candidate
    }

    /// Reads a `.cue` file safely (<= 2 MB regular file, UTF-8 with ISO-Latin-1 fallback).
    static func readAndParse(from cueURL: URL) -> [CueSheetTrack] {
        let fm = FileManager.default
        guard let attrs = try? fm.attributesOfItem(atPath: cueURL.path),
              (attrs[.type] as? FileAttributeType) == .typeRegular,
              let size = (attrs[.size] as? NSNumber)?.int64Value,
              size > 0 && size <= 2 * 1024 * 1024,
              let data = try? Data(contentsOf: cueURL) else {
            return []
        }
        let text = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1)
            ?? ""
        return parse(text, baseDirectory: cueURL.deletingLastPathComponent())
    }

    /// Parses standard `.cue` sheet syntax including multi-FILE discs, quoted names, and INDEX 01 timestamps.
    static func parse(_ content: String, baseDirectory: URL) -> [CueSheetTrack] {
        var albumTitle = ""
        var albumPerformer = ""
        var currentFileURL: URL?

        struct DraftTrack {
            var number: Int
            var title: String = ""
            var performer: String = ""
            var fileURL: URL
            var startSeconds: Double?
        }

        var drafts: [DraftTrack] = []
        var activeDraft: DraftTrack?

        func flushDraft() {
            guard let d = activeDraft else { return }
            drafts.append(d)
            activeDraft = nil
        }

        func unquote(_ s: String) -> String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.count >= 2, t.hasPrefix("\""), t.hasSuffix("\"") {
                return String(t.dropFirst().dropLast())
            }
            return t
        }

        for rawLine in content.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            let upper = line.uppercased()

            if upper.hasPrefix("FILE ") {
                flushDraft()
                // Format: FILE "Album Image.flac" WAVE  (or unquoted filename)
                let rest = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                let fileName: String
                if rest.hasPrefix("\""), let endQ = rest.dropFirst().firstIndex(of: "\"") {
                    fileName = String(rest[rest.index(after: rest.startIndex)..<endQ])
                } else {
                    fileName = String(rest.split(separator: " ").first ?? "")
                }
                if !fileName.isEmpty {
                    currentFileURL = resolveSafeAudioURL(fileName, baseDirectory: baseDirectory)
                }
            } else if upper.hasPrefix("TRACK ") {
                flushDraft()
                let parts = line.split(whereSeparator: \.isWhitespace)
                guard parts.count >= 3,
                      parts[2].uppercased() == "AUDIO",
                      let num = Int(parts[1]),
                      let fileURL = currentFileURL else { continue }
                activeDraft = DraftTrack(number: num, fileURL: fileURL)
            } else if upper.hasPrefix("TITLE ") {
                let value = unquote(String(line.dropFirst(6)))
                if activeDraft != nil {
                    activeDraft?.title = value
                } else {
                    albumTitle = value
                }
            } else if upper.hasPrefix("PERFORMER ") {
                let value = unquote(String(line.dropFirst(10)))
                if activeDraft != nil {
                    activeDraft?.performer = value
                } else {
                    albumPerformer = value
                }
            } else if upper.hasPrefix("INDEX ") {
                let parts = line.split(whereSeparator: \.isWhitespace)
                guard parts.count >= 3, let ts = parseTimestamp(String(parts[2])) else { continue }
                if parts[1] == "01" {
                    activeDraft?.startSeconds = ts
                } else if parts[1] == "00", activeDraft?.startSeconds == nil {
                    activeDraft?.startSeconds = ts
                }
            }
        }
        flushDraft()

        var results: [CueSheetTrack] = []
        results.reserveCapacity(drafts.count)
        for i in drafts.indices {
            let d = drafts[i]
            let rawStart = d.startSeconds ?? 0.0
            guard rawStart.isFinite, rawStart >= 0.0 else { continue }
            var end: Double? = nil
            if i + 1 < drafts.count,
               drafts[i + 1].fileURL == d.fileURL,
               let nextStart = drafts[i + 1].startSeconds,
               nextStart.isFinite,
               nextStart > rawStart {
                end = nextStart
            }
            let trackTitle = d.title.isEmpty ? "Track \(String(format: "%02d", d.number))" : d.title
            let trackArtist = !d.performer.isEmpty ? d.performer : (!albumPerformer.isEmpty ? albumPerformer : "Unknown Artist")
            results.append(
                CueSheetTrack(
                    trackNumber: d.number,
                    title: trackTitle,
                    performer: trackArtist,
                    album: albumTitle,
                    audioFileURL: d.fileURL,
                    startSeconds: rawStart,
                    endSeconds: end
                )
            )
        }
        return results
    }
}
