import AVFoundation

/// Records straight to a 16kHz mono 16-bit WAV file — exactly the format
/// gateway/app/backend_client.py sends on to the ASR backend, so no
/// resampling or re-encoding has to happen anywhere in this app.
///
/// Needs microphone permission (`NSMicrophoneUsageDescription` in
/// Info.plist); macOS shows the system prompt automatically the first time
/// `record()` is called.
final class AudioRecorder {
    private var recorder: AVAudioRecorder?
    private var currentURL: URL?

    /// Starts recording to a fresh temp file. Throws if the recorder
    /// couldn't be created (e.g. mic permission denied).
    func start() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("wav")

        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsFloatKey: false,
        ]

        let newRecorder = try AVAudioRecorder(url: url, settings: settings)
        newRecorder.isMeteringEnabled = true
        newRecorder.prepareToRecord()
        guard newRecorder.record() else {
            throw NSError(
                domain: "OpenVoice.AudioRecorder",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "AVAudioRecorder refused to start recording"]
            )
        }

        recorder = newRecorder
        currentURL = url
    }

    /// Stops recording and returns the file it wrote to, or `nil` if
    /// nothing was recording. Caller is responsible for deleting the file
    /// once it's done with it.
    func stop() -> URL? {
        recorder?.stop()
        let url = currentURL
        recorder = nil
        currentURL = nil
        return url
    }

    /// Current input level in dBFS (roughly -160 silence to 0 very loud),
    /// used by VoiceActivityMonitor to detect when the user has stopped
    /// talking. `nil` if nothing is currently recording.
    func currentAveragePowerDB() -> Float? {
        guard let recorder else { return nil }
        recorder.updateMeters()
        return recorder.averagePower(forChannel: 0)
    }
}
