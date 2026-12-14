import Foundation

public struct ServerRecordingPolicy: Sendable, Equatable {
    public var maxDurationMilliseconds: Int
    public var silenceHoldMilliseconds: Int
    public var thresholdDBFS: Double

    public init(
        maxDurationMilliseconds: Int = 60_000,
        silenceHoldMilliseconds: Int = 1_200,
        thresholdDBFS: Double = -45
    ) {
        self.maxDurationMilliseconds = max(maxDurationMilliseconds, 1)
        self.silenceHoldMilliseconds = max(silenceHoldMilliseconds, 0)
        self.thresholdDBFS = thresholdDBFS
    }
}

public enum ServerRecordingDecision: Equatable, Sendable {
    case continueRecording
    case endSilence
    case endMaxDuration
}

/// Decides when a server-recorded utterance ends: 60 s cap or silence after speech.
public struct ServerRecordingDetector: Sendable {
    public let policy: ServerRecordingPolicy
    public private(set) var startedAt: Int64 = 0
    public private(set) var lastVoiceAt: Int64?

    public init(policy: ServerRecordingPolicy) {
        self.policy = policy
    }

    public mutating func reset(at milliseconds: Int64) {
        startedAt = milliseconds
        lastVoiceAt = nil
    }

    public mutating func ingest(
        levelDBFS: Double,
        at milliseconds: Int64
    ) -> ServerRecordingDecision {
        guard milliseconds - startedAt < Int64(policy.maxDurationMilliseconds) else {
            return .endMaxDuration
        }
        if levelDBFS >= policy.thresholdDBFS {
            lastVoiceAt = milliseconds
        }
        if let lastVoiceAt,
           milliseconds - lastVoiceAt >= Int64(policy.silenceHoldMilliseconds),
           milliseconds - startedAt >= Int64(policy.silenceHoldMilliseconds) {
            return .endSilence
        }
        return .continueRecording
    }
}

@MainActor
public protocol ServerAudioCapturePort: AnyObject {
    func start(onLevel: @escaping @Sendable (Double) -> Void) throws
    /// Stops capture and returns the recorded audio bytes (WAV).
    func stop() -> Data?
    func cancel()
}

/// Records a server-STT utterance: meter levels, stop on silence/cap/cancel, then
/// transcribe the captured audio once.
@MainActor
public final class ServerRecordingController {
    public enum Result: Sendable, Equatable {
        case transcribed(String)
        case cancelled
        case failed(String)
    }

    public private(set) var isRecording = false
    public private(set) var levelDBFS: Double = -160
    public private(set) var endReason: ServerRecordingDecision?

    public var onFinish: ((Result) -> Void)?
    public var onLevel: ((Double) -> Void)?

    private let capture: any ServerAudioCapturePort
    private let transcribe: @Sendable (Data, String?) async throws -> String
    private let language: String?
    private let clock: @Sendable () -> Int64
    private var detector: ServerRecordingDetector
    private var finished = false

    public init(
        capture: any ServerAudioCapturePort,
        transcribe: @escaping @Sendable (Data, String?) async throws -> String,
        policy: ServerRecordingPolicy = ServerRecordingPolicy(),
        language: String? = nil,
        clock: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1_000) }
    ) {
        self.capture = capture
        self.transcribe = transcribe
        self.policy = policy
        self.language = language
        self.clock = clock
        self.detector = ServerRecordingDetector(policy: policy)
    }

    public let policy: ServerRecordingPolicy

    public func start() throws {
        guard !isRecording, !finished else { return }
        finished = false
        endReason = nil
        levelDBFS = -160
        detector.reset(at: clock())
        isRecording = true
        do {
            try capture.start { [weak self] level in
                Task { @MainActor in
                    self?.handle(level: level)
                }
            }
        } catch {
            isRecording = false
            finished = true
            throw error
        }
    }

    /// Manual end (mute finalization): stop and transcribe what was captured.
    public func finish() {
        guard isRecording, !finished else { return }
        endReason = nil
        stopAndTranscribe()
    }

    public func cancel() {
        guard isRecording, !finished else { return }
        finished = true
        isRecording = false
        capture.cancel()
        onFinish?(.cancelled)
    }

    private func handle(level: Double) {
        guard isRecording, !finished else { return }
        levelDBFS = level
        onLevel?(level)
        let decision = detector.ingest(levelDBFS: level, at: clock())
        switch decision {
        case .continueRecording:
            break
        case .endSilence, .endMaxDuration:
            endReason = decision
            stopAndTranscribe()
        }
    }

    private func stopAndTranscribe() {
        finished = true
        isRecording = false
        let audio = capture.stop()
        guard let audio, !audio.isEmpty else {
            onFinish?(.failed("No audio was recorded."))
            return
        }
        let transcribe = self.transcribe
        let language = self.language
        Task { @MainActor [weak self] in
            do {
                let text = try await transcribe(audio, language)
                self?.onFinish?(.transcribed(text))
            } catch {
                let message = (error as? NuiError)?.userMessage
                    ?? "The recording could not be transcribed."
                self?.onFinish?(.failed(message))
            }
        }
    }
}
