import Foundation
@testable import NuiCore
import XCTest

@MainActor
final class ServerRecordingTests: XCTestCase {
    func testDetectorEndsOnSilenceAfterSpeech() {
        var detector = ServerRecordingDetector(
            policy: ServerRecordingPolicy(silenceHoldMilliseconds: 1_200)
        )
        detector.reset(at: 0)
        XCTAssertEqual(detector.ingest(levelDBFS: -20, at: 0), .continueRecording)
        XCTAssertEqual(detector.ingest(levelDBFS: -70, at: 500), .continueRecording)
        XCTAssertEqual(detector.ingest(levelDBFS: -70, at: 1_199), .continueRecording)
        XCTAssertEqual(detector.ingest(levelDBFS: -70, at: 1_200), .endSilence)
    }

    func testDetectorDoesNotEndOnSilenceBeforeAnySpeech() {
        var detector = ServerRecordingDetector(policy: ServerRecordingPolicy())
        detector.reset(at: 0)
        XCTAssertEqual(detector.ingest(levelDBFS: -80, at: 5_000), .continueRecording)
        XCTAssertEqual(detector.ingest(levelDBFS: -80, at: 59_999), .continueRecording)
        XCTAssertEqual(detector.ingest(levelDBFS: -80, at: 60_000), .endMaxDuration)
    }

    func testDetectorCapAndThresholdBoundary() {
        var detector = ServerRecordingDetector(
            policy: ServerRecordingPolicy(thresholdDBFS: -45)
        )
        detector.reset(at: 1_000)
        XCTAssertEqual(detector.ingest(levelDBFS: -45, at: 1_100), .continueRecording)
        XCTAssertNotNil(detector.lastVoiceAt)
        XCTAssertEqual(detector.ingest(levelDBFS: -46, at: 2_200), .continueRecording)
        XCTAssertEqual(detector.ingest(levelDBFS: -46, at: 2_300), .endSilence)
        XCTAssertEqual(detector.ingest(levelDBFS: -46, at: 2_400), .endSilence)
    }

    func testControllerRecordsSilenceAndTranscribes() async throws {
        let clock = ClockBox()
        let capture = FakeCapture()
        let recorder = ControllerBox()
        let controller = ServerRecordingController(
            capture: capture,
            transcribe: { audio, language in
                recorder.audio = audio
                recorder.language = language
                return "  hello world  "
            },
            policy: ServerRecordingPolicy(silenceHoldMilliseconds: 1_000),
            language: "en-US",
            clock: { clock.now }
        )
        controller.onFinish = { recorder.results.append($0) }
        try controller.start()
        XCTAssertTrue(controller.isRecording)
        XCTAssertTrue(capture.started)

        capture.emit(-20)
        try await Task.sleep(for: .milliseconds(20))
        clock.now = 1_000
        capture.emit(-70)
        try await waitUntil { !recorder.results.isEmpty }

        XCTAssertEqual(recorder.results, [.transcribed("  hello world  ")])
        XCTAssertEqual(recorder.audio, FakeCapture.audio)
        XCTAssertEqual(recorder.language, "en-US")
        XCTAssertEqual(controller.endReason, .endSilence)
        XCTAssertFalse(controller.isRecording)
        XCTAssertTrue(capture.stopped)
    }

    func testControllerStopsAtSixtySecondCap() async throws {
        let clock = ClockBox()
        let capture = FakeCapture()
        let recorder = ControllerBox()
        let controller = ServerRecordingController(
            capture: capture,
            transcribe: { _, _ in "capped" },
            clock: { clock.now }
        )
        controller.onFinish = { recorder.results.append($0) }
        try controller.start()
        clock.now = 60_000
        capture.emit(-70)
        try await waitUntil { !recorder.results.isEmpty }

        XCTAssertEqual(recorder.results, [.transcribed("capped")])
        XCTAssertEqual(controller.endReason, .endMaxDuration)
        XCTAssertTrue(capture.stopped)
    }

    func testControllerWaitsThroughThresholdSilenceUntilCap() async throws {
        let clock = ClockBox()
        let capture = FakeCapture()
        let recorder = ControllerBox()
        let controller = ServerRecordingController(
            capture: capture,
            transcribe: { _, _ in "quiet" },
            clock: { clock.now }
        )
        controller.onFinish = { recorder.results.append($0) }
        try controller.start()
        clock.now = 30_000
        capture.emit(-80)
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertTrue(recorder.results.isEmpty)
        XCTAssertTrue(controller.isRecording)

        clock.now = 60_000
        capture.emit(-80)
        try await waitUntil { !recorder.results.isEmpty }
        XCTAssertEqual(recorder.results, [.transcribed("quiet")])
    }

    func testCancelSkipsTranscription() async throws {
        let capture = FakeCapture()
        let recorder = ControllerBox()
        let controller = ServerRecordingController(
            capture: capture,
            transcribe: { _, _ in
                recorder.transcribeCount += 1
                return "never"
            }
        )
        controller.onFinish = { recorder.results.append($0) }
        try controller.start()
        controller.cancel()

        XCTAssertEqual(recorder.results, [.cancelled])
        XCTAssertTrue(capture.cancelled)
        XCTAssertFalse(controller.isRecording)
        XCTAssertEqual(recorder.transcribeCount, 0)
    }

    func testManualFinishTranscribesAndEmptyAudioFails() async throws {
        let capture = FakeCapture()
        let recorder = ControllerBox()
        let controller = ServerRecordingController(
            capture: capture,
            transcribe: { _, _ in "manual" }
        )
        controller.onFinish = { recorder.results.append($0) }
        try controller.start()
        controller.finish()
        try await waitUntil { !recorder.results.isEmpty }
        XCTAssertEqual(recorder.results, [.transcribed("manual")])

        let empty = FakeCapture()
        empty.audio = nil
        let emptyRecorder = ControllerBox()
        let emptyController = ServerRecordingController(
            capture: empty,
            transcribe: { _, _ in "unused" }
        )
        emptyController.onFinish = { emptyRecorder.results.append($0) }
        try emptyController.start()
        emptyController.finish()
        XCTAssertEqual(emptyRecorder.results, [.failed("No audio was recorded.")])
    }

    func testTranscriptionFailureIsReported() async throws {
        let capture = FakeCapture()
        let recorder = ControllerBox()
        let controller = ServerRecordingController(
            capture: capture,
            transcribe: { _, _ in throw NuiError.network("offline") }
        )
        controller.onFinish = { recorder.results.append($0) }
        try controller.start()
        controller.finish()
        try await waitUntil { !recorder.results.isEmpty }
        XCTAssertEqual(recorder.results, [.failed("offline")])
    }

    func testCaptureStartFailurePropagates() {
        let capture = FakeCapture()
        capture.startError = NuiError.permissionDenied("Microphone is unavailable.")
        let controller = ServerRecordingController(
            capture: capture,
            transcribe: { _, _ in "unused" }
        )
        XCTAssertThrowsError(try controller.start())
        XCTAssertFalse(controller.isRecording)
    }

    func testLevelsAreReported() async throws {
        let capture = FakeCapture()
        let levels = LevelBox()
        let controller = ServerRecordingController(
            capture: capture,
            transcribe: { _, _ in "unused" }
        )
        controller.onLevel = { levels.values.append($0) }
        try controller.start()
        capture.emit(-30)
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(controller.levelDBFS, -30)
        XCTAssertEqual(levels.values, [-30])
    }

    private func waitUntil(
        timeout: TimeInterval = 2,
        _ condition: @MainActor () -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("Condition was not met within \(timeout)s")
    }
}

private final class ClockBox: @unchecked Sendable {
    var now: Int64 = 0
}

private final class ControllerBox: @unchecked Sendable {
    var results: [ServerRecordingController.Result] = []
    var audio: Data?
    var language: String?
    var transcribeCount = 0
}

private final class LevelBox: @unchecked Sendable {
    var values: [Double] = []
}

@MainActor
private final class FakeCapture: ServerAudioCapturePort {
    static let audio = Data([1, 2, 3, 4])
    var audio: Data? = FakeCapture.audio
    var startError: Error?
    var started = false
    var stopped = false
    var cancelled = false
    private var onLevel: (@Sendable (Double) -> Void)?

    func start(onLevel: @escaping @Sendable (Double) -> Void) throws {
        if let startError { throw startError }
        started = true
        self.onLevel = onLevel
    }

    func stop() -> Data? {
        stopped = true
        onLevel = nil
        return audio
    }

    func cancel() {
        cancelled = true
        onLevel = nil
    }

    func emit(_ level: Double) {
        onLevel?(level)
    }
}
