import Foundation
import AVFoundation
import Combine

struct NoiseMeasurement: Equatable, Sendable {
    let averageDBFS: Double
    /// Uncalibrated relative estimate for quick human context (never treated as lab SPL).
    let approxRelativeDB: Int
    let label: String
    let suggestedCondition: RoomCondition
    let suggestedNightMode: Bool
    let suggestedISO226Phon: Double
    let explanation: String
}

enum NoiseMeterState: Equatable {
    case idle
    case requestingPermission
    case measuring(progress: Double, liveDBFS: Double)
    case result(NoiseMeasurement)
    case denied
    case error(String)
}

/// Thread-safe accumulator used strictly from the temporary in-memory AVAudioInputNode tap.
private final class NoiseSampleAccumulator: @unchecked Sendable {
    private let lock = NSLock()
    private var sumSquares: Double = 0
    private var sampleCount: Int = 0

    func reset() {
        lock.lock()
        sumSquares = 0
        sampleCount = 0
        lock.unlock()
    }

    func append(samples: UnsafePointer<Float>, count: Int) {
        var localSum: Double = 0
        var validCount = 0
        for i in 0..<count {
            let s = Double(samples[i])
            guard s.isFinite else { continue }
            localSum += s * s
            validCount += 1
        }
        guard validCount > 0 else { return }
        lock.lock()
        sumSquares += localSum
        sampleCount += validCount
        lock.unlock()
    }

    func snapshot(clear: Bool = false) -> (sum: Double, count: Int) {
        lock.lock()
        let out = (sumSquares, sampleCount)
        if clear {
            sumSquares = 0
            sampleCount = 0
        }
        lock.unlock()
        return out
    }
}

/// Opt-in 2.5-second ambient noise floor estimator.
/// Never touches the microphone until the user explicitly clicks "Measure Room Noise".
/// Audio buffers are reduced to RMS dBFS in memory and discarded immediately — zero recording, zero upload.
@MainActor
final class AmbientNoiseMeterService: ObservableObject {
    @Published private(set) var state: NoiseMeterState = .idle

    private var engine: AVAudioEngine?
    private var stopWorkItem: DispatchWorkItem?
    private var startTime: Date?
    private let accumulator = NoiseSampleAccumulator()
    private let measurementDuration: TimeInterval = 2.5
    private var progressTimer: Timer?
    private var captureGeneration: Int = 0

    private static func rmsToDBFS(sum: Double, count: Int) -> Double {
        guard count > 0, sum.isFinite, sum >= 0 else { return -90.0 }
        let rms = sqrt(sum / Double(count))
        return rms > 1e-6 ? max(-90.0, 20.0 * log10(rms)) : -90.0
    }

    nonisolated static func classify(averageDBFS: Double) -> NoiseMeasurement {
        let clamped = averageDBFS.isFinite ? min(max(averageDBFS, -90.0), 0.0) : -60.0
        let approxDB = Int(round(min(max(clamped + 92.0, 22.0), 90.0)))

        if clamped <= -56.0 {
            return NoiseMeasurement(
                averageDBFS: clamped,
                approxRelativeDB: approxDB,
                label: "Quiet",
                suggestedCondition: .quietNight,
                suggestedNightMode: true,
                suggestedISO226Phon: 58.0,
                explanation: "Quiet room — ideal for low-volume listening with ISO-226 & Night Mode."
            )
        } else if clamped <= -42.0 {
            return NoiseMeasurement(
                averageDBFS: clamped,
                approxRelativeDB: approxDB,
                label: "Moderate",
                suggestedCondition: .neutral,
                suggestedNightMode: false,
                suggestedISO226Phon: 70.0,
                explanation: "Balanced room noise — Neutral EQ with gentle loudness contour."
            )
        } else if clamped <= -30.0 {
            return NoiseMeasurement(
                averageDBFS: clamped,
                approxRelativeDB: approxDB,
                label: "Noisy",
                suggestedCondition: .noisyDay,
                suggestedNightMode: false,
                suggestedISO226Phon: 78.0,
                explanation: "Elevated ambient noise — gentle sub-bass & vocal presence lift helps keep detail clear."
            )
        } else {
            return NoiseMeasurement(
                averageDBFS: clamped,
                approxRelativeDB: approxDB,
                label: "Very Noisy",
                suggestedCondition: .noisyDay,
                suggestedNightMode: false,
                suggestedISO226Phon: 83.0,
                explanation: "High noise floor — consider ANC/isolation instead of raising volume above safe levels."
            )
        }
    }

    func startMeasurement() {
        cancel()
        let gen = captureGeneration
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        switch status {
        case .authorized:
            beginCapture(generation: gen)
        case .notDetermined:
            state = .requestingPermission
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                Task { @MainActor in
                    guard let self, self.captureGeneration == gen else { return }
                    if granted {
                        self.beginCapture(generation: gen)
                    } else {
                        self.state = .denied
                    }
                }
            }
        case .denied, .restricted:
            state = .denied
        @unknown default:
            state = .error("Microphone permission state is unavailable.")
        }
    }

    func cancel() {
        captureGeneration &+= 1
        teardownCapture(clearSamples: true)
        if case .result = state { return }
        if case .denied = state { return }
        state = .idle
    }

    func reset() {
        captureGeneration &+= 1
        teardownCapture(clearSamples: true)
        state = .idle
    }

    private func teardownCapture(clearSamples: Bool) {
        stopWorkItem?.cancel()
        stopWorkItem = nil
        progressTimer?.invalidate()
        progressTimer = nil
        if let eng = engine {
            eng.inputNode.removeTap(onBus: 0)
            eng.stop()
        }
        engine = nil
        startTime = nil
        if clearSamples { accumulator.reset() }
    }

    func applySuggestion(_ measurement: NoiseMeasurement, to settings: AppSettings) {
        settings.roomCondition = measurement.suggestedCondition
        settings.nightModeEnabled = measurement.suggestedNightMode
        settings.iso226Enabled = measurement.suggestedISO226Phon < ISO226LoudnessContour.referencePhon - 1.0
        settings.iso226VolumeLinked = false
        settings.iso226LevelPhon = measurement.suggestedISO226Phon
    }

    private func beginCapture(generation: Int) {
        guard captureGeneration == generation else { return }
        let eng = AVAudioEngine()
        let inputNode = eng.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else {
            state = .error("No active microphone input found.")
            return
        }

        accumulator.reset()

        let acc = accumulator
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            guard let channelData = buffer.floatChannelData else { return }
            let frames = Int(buffer.frameLength)
            guard frames > 0 else { return }
            acc.append(samples: channelData[0], count: frames)
        }

        do {
            try eng.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            state = .error("Could not start microphone: \(error.localizedDescription)")
            return
        }

        engine = eng
        startTime = Date()
        state = .measuring(progress: 0, liveDBFS: -60)

        let timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.updateProgress()
            }
        }
        progressTimer = timer

        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self, self.captureGeneration == generation else { return }
                self.finishMeasurement()
            }
        }
        stopWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + measurementDuration, execute: work)
    }

    private func updateProgress() {
        guard let startTime else { return }
        let elapsed = Date().timeIntervalSince(startTime)
        let progress = min(max(elapsed / measurementDuration, 0.0), 1.0)
        let snap = accumulator.snapshot(clear: false)
        state = .measuring(progress: progress, liveDBFS: Self.rmsToDBFS(sum: snap.sum, count: snap.count))
    }

    private func finishMeasurement() {
        teardownCapture(clearSamples: false)
        let snap = accumulator.snapshot(clear: true)
        guard snap.count > 0 else {
            state = .error("No microphone samples received.")
            return
        }
        state = .result(Self.classify(averageDBFS: Self.rmsToDBFS(sum: snap.sum, count: snap.count)))
    }
}
