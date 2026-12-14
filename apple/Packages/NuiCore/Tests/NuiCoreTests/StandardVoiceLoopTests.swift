import Foundation
@testable import NuiCore
import XCTest

@MainActor
final class StandardVoiceLoopTests: XCTestCase {
    func testListenDispatchSpeakAndRearm() async throws {
        let input = FakeInput()
        let chat = FakeChat(replies: [
            StandardVoiceReply(content: "**Hello** there [link](https://example.test).")
        ])
        let speech = FakeSpeech()
        let loop = makeLoop(input: input, chat: chat, speech: speech)

        loop.start()
        try await waitUntil { input.startCount == 1 }
        XCTAssertEqual(loop.status, .listening)

        loop.handleInputFinal("What is this?")
        try await waitUntil { chat.sent == ["What is this?"] }
        try await waitUntil { !speech.spoken.isEmpty }
        XCTAssertEqual(loop.dispatches, 1)
        XCTAssertEqual(speech.spoken.first, "Hello there link.")

        try await waitUntil { input.startCount == 2 && loop.machine.phase == .listening }
        XCTAssertEqual(loop.status, .listening)
        XCTAssertFalse(speech.stopped)
    }

    func testPendingDecisionStopsAndNeverSpeaks() async throws {
        let input = FakeInput()
        let chat = FakeChat(replies: [
            StandardVoiceReply(content: "", hasPendingDecision: true)
        ])
        let speech = FakeSpeech()
        let loop = makeLoop(input: input, chat: chat, speech: speech)
        loop.start()
        try await waitUntil { input.startCount == 1 }

        loop.handleInputFinal("Do something risky")
        try await waitUntil { loop.status == .off }
        XCTAssertTrue(speech.spoken.isEmpty)
        XCTAssertTrue(input.stops.contains(true) || input.stops.contains(false))
        XCTAssertGreaterThanOrEqual(input.endSessions, 1)
        XCTAssertFalse(loop.machine.isActive)
    }

    func testEmptyResultsRetryThenPause() async throws {
        let input = FakeInput()
        let loop = makeLoop(
            input: input,
            chat: FakeChat(replies: []),
            speech: FakeSpeech(),
            policy: StandardVoicePolicy(
                emptyRetryDelays: [1],
                maxEmptyResults: 1,
                drainGraceMilliseconds: 1
            )
        )
        loop.start()
        try await waitUntil { input.startCount == 1 }

        loop.handleInputFinal("")
        try await waitUntil { input.startCount == 2 && loop.machine.windowOpen }
        loop.handleInputFinal("")
        try await waitUntil { loop.status == .paused }
        XCTAssertEqual(loop.machine.phase, .paused)
        XCTAssertGreaterThanOrEqual(input.endSessions, 1)

        loop.resume()
        try await waitUntil { input.startCount == 3 }
        XCTAssertEqual(loop.status, .listening)
    }

    func testMuteStopsInputAndUnmuteRestarts() async throws {
        let input = FakeInput()
        let loop = makeLoop(input: input, chat: FakeChat(replies: []), speech: FakeSpeech())
        loop.start()
        try await waitUntil { input.startCount == 1 }

        loop.toggleMute()
        try await waitUntil { input.stops.contains(true) }
        XCTAssertTrue(loop.machine.muted)

        loop.toggleMute()
        try await waitUntil { !loop.machine.muted && input.startCount == 2 }
    }

    func testChatFailureFailsTheLoop() async throws {
        let input = FakeInput()
        let chat = FakeChat(replies: [])
        chat.error = NuiError.network("offline")
        let speech = FakeSpeech()
        let loop = makeLoop(input: input, chat: chat, speech: speech)
        loop.start()
        try await waitUntil { input.startCount == 1 }

        loop.handleInputFinal("Hello")
        try await waitUntil {
            if case .failed = loop.status { return true }
            return false
        }
        XCTAssertEqual(loop.machine.phase, .failed)
        XCTAssertTrue(speech.spoken.isEmpty)
        XCTAssertTrue(input.stops.contains(false))
        XCTAssertGreaterThanOrEqual(input.endSessions, 1)
    }

    func testStopResetsAndStopsAudio() async throws {
        let input = FakeInput()
        let speech = FakeSpeech()
        let loop = makeLoop(input: input, chat: FakeChat(replies: []), speech: speech)
        loop.start()
        try await waitUntil { input.startCount == 1 }

        loop.stop()
        XCTAssertEqual(loop.status, .off)
        XCTAssertEqual(loop.machine.phase, .ended)
        XCTAssertTrue(input.stops.contains(false))
        XCTAssertTrue(speech.stopped)
        XCTAssertEqual(input.endSessions, 1)
    }

    func testInputStartFailureSurfacesError() async throws {
        let input = FakeInput()
        input.startResult = false
        let loop = makeLoop(input: input, chat: FakeChat(replies: []), speech: FakeSpeech())
        loop.start()
        try await waitUntil {
            if case .failed = loop.status { return true }
            return false
        }
        XCTAssertEqual(loop.machine.phase, .ended)
    }

    func testInputFinalDuringStopIsIgnored() async throws {
        let input = FakeInput()
        let chat = FakeChat(replies: [StandardVoiceReply(content: "Hi")])
        let loop = makeLoop(input: input, chat: chat, speech: FakeSpeech())
        loop.start()
        try await waitUntil { input.startCount == 1 }
        loop.stop()
        loop.handleInputFinal("late")
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertTrue(chat.sent.isEmpty)
    }

    private func makeLoop(
        input: FakeInput,
        chat: FakeChat,
        speech: FakeSpeech,
        policy: StandardVoicePolicy = StandardVoicePolicy(
            emptyRetryDelays: [1],
            maxEmptyResults: 1,
            drainGraceMilliseconds: 1
        )
    ) -> StandardVoiceLoop {
        StandardVoiceLoop(
            input: input,
            chat: chat,
            speech: speech,
            policy: policy
        )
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

@MainActor
private final class FakeInput: StandardVoiceInputPort {
    var startResult = true
    var startCount = 0
    var stops: [Bool] = []
    var endSessions = 0

    func start(onLevel: @escaping (Double) -> Void) async -> Bool {
        startCount += 1
        return startResult
    }

    func stop(finalize: Bool) {
        stops.append(finalize)
    }

    func endSession() {
        endSessions += 1
    }
}

@MainActor
private final class FakeChat: StandardVoiceChatPort {
    var replies: [StandardVoiceReply]
    var sent: [String] = []
    var error: Error?

    init(replies: [StandardVoiceReply]) {
        self.replies = replies
    }

    func send(_ text: String) async throws -> StandardVoiceReply {
        sent.append(text)
        if let error { throw error }
        return replies.isEmpty
            ? StandardVoiceReply(content: "")
            : replies.removeFirst()
    }
}

@MainActor
private final class FakeSpeech: StandardVoiceSpeechPort {
    var spoken: [String] = []
    var stopped = false

    func speak(_ text: String) async {
        spoken.append(text)
    }

    func stop() {
        stopped = true
    }
}
