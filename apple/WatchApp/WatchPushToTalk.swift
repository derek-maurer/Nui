import AVFoundation
import Foundation

enum WatchPushToTalkError: LocalizedError {
    case permissionDenied
    case unavailable
    case empty

    var errorDescription: String? {
        switch self {
        case .permissionDenied: "Microphone access is off. Enable it in Settings."
        case .unavailable: "Microphone recording could not start."
        case .empty: "No speech was heard."
        }
    }
}

/// AVAudioRecorder capture for one push-to-talk utterance. Produces a 16 kHz
/// mono WAV, the format the Open WebUI transcription endpoint expects, and
/// reports speech-band levels for the watch scope.
@MainActor
final class WatchPushToTalkRecorder {
    private var recorder: AVAudioRecorder?
    private var fileURL: URL?
    private var meterTimer: Timer?
    private var onLevel: ((Double) -> Void)?
    private(set) var startedAt: Date?

    func start(onLevel: @escaping (Double) -> Void) throws {
        cancel()
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("nui-watch-ptt-\(UUID().uuidString).wav")
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: 16_000.0,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        let recorder = try AVAudioRecorder(url: url, settings: settings)
        recorder.isMeteringEnabled = true
        guard recorder.record() else {
            try? FileManager.default.removeItem(at: url)
            throw WatchPushToTalkError.unavailable
        }
        self.recorder = recorder
        self.fileURL = url
        self.startedAt = Date()
        self.onLevel = onLevel
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.sample()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        meterTimer = timer
    }

    /// Stops capture and returns the WAV bytes plus how long the user held.
    func stop() -> (data: Data?, duration: TimeInterval) {
        stopTimer()
        let started = startedAt
        recorder?.stop()
        recorder = nil
        startedAt = nil
        onLevel = nil
        guard let url = fileURL else { return (nil, 0) }
        fileURL = nil
        defer { try? FileManager.default.removeItem(at: url) }
        let data = try? Data(contentsOf: url)
        let duration = started.map { Date().timeIntervalSince($0) } ?? 0
        return (data, duration)
    }

    func cancel() {
        stopTimer()
        recorder?.stop()
        recorder = nil
        startedAt = nil
        onLevel = nil
        if let url = fileURL {
            try? FileManager.default.removeItem(at: url)
        }
        fileURL = nil
    }

    private func stopTimer() {
        meterTimer?.invalidate()
        meterTimer = nil
    }

    private func sample() {
        guard let recorder else { return }
        recorder.updateMeters()
        let power = Double(recorder.averagePower(forChannel: 0))
        let level = max(0, min(1, (power + 48) / 36))
        onLevel?(level)
    }
}
