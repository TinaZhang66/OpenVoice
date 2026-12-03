import Foundation

/// Polls AudioRecorder's input level to detect when the user has paused
/// after speaking, so hands-free mode can end a segment automatically
/// instead of needing the hotkey held down for its whole duration.
///
/// A single fixed dB threshold doesn't work across different mics/rooms:
/// background noise alone can sit above a hardcoded cutoff, which makes a
/// segment never register silence at all. So instead each segment spends
/// its first moment sampling the room's actual ambient level and judges
/// "speaking" relative to that — self-calibrating per segment, which also
/// means it keeps up if the background noise level changes over a long
/// hands-free session (each new segment recalibrates fresh).
final class VoiceActivityMonitor {
    private let recorder: AudioRecorder
    /// A spoken segment ended (speech, then a pause) — transcribe it and
    /// keep listening for the next one.
    private let onSegmentEnd: () -> Void
    /// Nothing was ever said after starting to listen — give up on this
    /// attempt entirely rather than looping forever.
    private let onNoSpeechTimeout: () -> Void

    private var timer: Timer?
    private var hasDetectedSpeech = false
    private var silenceDuration: TimeInterval = 0
    private var elapsed: TimeInterval = 0
    private var calibrationSamples: [Float] = []
    private var noiseFloorDB: Float?

    private let tickInterval: TimeInterval = 0.15
    /// How long at the start of the segment to sample ambient noise before
    /// judging anything as speech.
    private let calibrationDuration: TimeInterval = 0.45
    /// AVAudioRecorder's metering can report a sentinel-looking -120dB in
    /// the very first tick or two before it's actually warmed up — not a
    /// real ambient reading, so it's excluded from the calibration average
    /// rather than being allowed to drag the floor down to "everything
    /// counts as speech".
    private let calibrationOutlierFloorDB: Float = -100
    /// dB above the calibrated floor needed to count as "speaking".
    private let speechMarginDB: Float = 12
    /// How long a pause has to last before a segment is considered over.
    private let silenceDurationToEnd: TimeInterval = 1.0
    /// Give up on this listening attempt if nothing was said at all within
    /// this long.
    private let noSpeechTimeoutDuration: TimeInterval = 8
    /// Safety cap so a segment can't run forever if speech genuinely never
    /// pauses long enough to register.
    private let maxSegmentDuration: TimeInterval = 30

    init(recorder: AudioRecorder, onSegmentEnd: @escaping () -> Void, onNoSpeechTimeout: @escaping () -> Void) {
        self.recorder = recorder
        self.onSegmentEnd = onSegmentEnd
        self.onNoSpeechTimeout = onNoSpeechTimeout
    }

    func start() {
        hasDetectedSpeech = false
        silenceDuration = 0
        elapsed = 0
        calibrationSamples = []
        noiseFloorDB = nil
        timer = Timer.scheduledTimer(withTimeInterval: tickInterval, repeats: true) { [weak self] _ in
            self?.tick()
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        elapsed += tickInterval
        guard let db = recorder.currentAveragePowerDB() else { return }

        guard let floor = noiseFloorDB else {
            if db > calibrationOutlierFloorDB {
                calibrationSamples.append(db)
            }
            if elapsed >= calibrationDuration {
                noiseFloorDB = calibrationSamples.isEmpty
                    ? -60
                    : calibrationSamples.reduce(0, +) / Float(calibrationSamples.count)
            }
            return
        }

        let threshold = floor + speechMarginDB
        if db > threshold {
            hasDetectedSpeech = true
            silenceDuration = 0
        } else if hasDetectedSpeech {
            silenceDuration += tickInterval
        }
        // Temporary: dump every reading so the margin/durations above can
        // be tuned against real-world numbers instead of a guess. Fine to
        // remove once confirmed to work well.
        print("[OpenVoice] VAD tick: db=\(String(format: "%.1f", db)) floor=\(String(format: "%.1f", floor)) threshold=\(String(format: "%.1f", threshold)) hasSpeech=\(hasDetectedSpeech) silence=\(String(format: "%.2f", silenceDuration))")

        if hasDetectedSpeech {
            if silenceDuration >= silenceDurationToEnd || elapsed >= maxSegmentDuration {
                stop()
                onSegmentEnd()
            }
        } else if elapsed >= noSpeechTimeoutDuration {
            stop()
            onNoSpeechTimeout()
        }
    }
}
