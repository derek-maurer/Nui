import Foundation
@testable import NuiCore
import XCTest

final class StandardVoiceTests: XCTestCase {
    func testPreferencesClampAndResolveAdapter() {
        var preferences = StandardVoicePreferences(
            adapter: .auto,
            silenceHoldMilliseconds: 100,
            thresholdDBFS: -100,
            speed: 9
        ).normalized()
        XCTAssertEqual(preferences.silenceHoldMilliseconds, 600)
        XCTAssertEqual(preferences.thresholdDBFS, -60)
        XCTAssertEqual(preferences.speed, 2.0)
        preferences = StandardVoicePreferences(
            silenceHoldMilliseconds: 9_000,
            thresholdDBFS: 0,
            serverVoiceID: "  ",
            speed: 0.1
        ).normalized()
        XCTAssertEqual(preferences.silenceHoldMilliseconds, 3_000)
        XCTAssertEqual(preferences.thresholdDBFS, -25)
        XCTAssertEqual(preferences.speed, 0.5)
        XCTAssertNil(preferences.serverVoiceID)

        XCTAssertEqual(
            StandardVoicePreferences(adapter: .auto)
                .resolvedAdapter(deviceAvailable: false, serverAvailable: true),
            .server
        )
        XCTAssertEqual(
            StandardVoicePreferences(adapter: .server)
                .resolvedAdapter(deviceAvailable: true, serverAvailable: false),
            .device
        )
        XCTAssertNil(
            StandardVoicePreferences(adapter: .device)
                .resolvedAdapter(deviceAvailable: false, serverAvailable: false)
        )
        XCTAssertEqual(
            StandardVoicePreferences(adapter: .server)
                .resolvedAdapter(deviceAvailable: true, serverAvailable: true),
            .server
        )
        XCTAssertEqual(
            StandardVoicePreferences(adapter: .auto)
                .resolvedAdapter(deviceAvailable: true, serverAvailable: true),
            .device
        )
    }

    func testLegalityTableMatchesContract() {
        XCTAssertTrue(StandardVoiceStateMachine.isLegal(from: .idle, to: .starting))
        XCTAssertFalse(StandardVoiceStateMachine.isLegal(from: .idle, to: .listening))
        XCTAssertTrue(StandardVoiceStateMachine.isLegal(from: .speaking, to: .listening))
        XCTAssertFalse(StandardVoiceStateMachine.isLegal(from: .ended, to: .listening))
        XCTAssertTrue(StandardVoiceStateMachine.isLegal(from: .failed, to: .starting))
        XCTAssertTrue(StandardVoiceStateMachine.isLegal(from: .paused, to: .speaking))
    }

    func testListenTranscribeDispatchFlow() {
        var machine = StandardVoiceStateMachine()
        XCTAssertEqual(machine.start(), [.startInput])
        XCTAssertEqual(machine.phase, .starting)
        let token = machine.sessionToken
        XCTAssertEqual(machine.inputStarted(token: token), [])
        XCTAssertEqual(machine.phase, .listening)
        XCTAssertTrue(machine.windowOpen)

        machine.partial("Hel", token: token)
        XCTAssertEqual(machine.transcript, "Hel")
        machine.transcribing(token: token)
        XCTAssertEqual(machine.phase, .transcribing)
        XCTAssertFalse(machine.captured)
        machine.final("Hello", token: token)
        XCTAssertEqual(machine.transcript, "Hello")
        XCTAssertEqual(machine.inputEnded(token: token), [.dispatch("Hello"), .stopInput(finalize: false)])
        XCTAssertEqual(machine.phase, .thinking)
        XCTAssertEqual(machine.emptyCount, 0)
        XCTAssertNil(machine.pendingFinal)
    }

    func testEmptyResultsUseBackoffThenPause() {
        var machine = StandardVoiceStateMachine()
        _ = machine.start()
        let token = machine.sessionToken
        _ = machine.inputStarted(token: token)

        XCTAssertEqual(machine.inputEnded(token: token), [.scheduleEmptyRetry(milliseconds: 250)])
        _ = machine.inputStarted(token: token)
        XCTAssertEqual(machine.inputEnded(token: token), [.scheduleEmptyRetry(milliseconds: 500)])
        _ = machine.inputStarted(token: token)
        XCTAssertEqual(machine.inputEnded(token: token), [.scheduleEmptyRetry(milliseconds: 1_000)])
        _ = machine.inputStarted(token: token)
        XCTAssertEqual(machine.inputEnded(token: token), [.scheduleEmptyRetry(milliseconds: 2_000)])
        _ = machine.inputStarted(token: token)
        XCTAssertEqual(machine.inputEnded(token: token), [.pauseAfterSilence])
        XCTAssertEqual(machine.phase, .paused)
        XCTAssertEqual(machine.emptyCount, 5)

        XCTAssertEqual(machine.resume(), [.beginListening])
        XCTAssertEqual(machine.phase, .listening)
        XCTAssertEqual(machine.emptyCount, 0)
    }

    func testMuteFinalizesAndDispatchesSynchronousFinal() {
        var machine = StandardVoiceStateMachine()
        _ = machine.start()
        let token = machine.sessionToken
        _ = machine.inputStarted(token: token)
        machine.final("Muted text", token: token)

        XCTAssertEqual(machine.toggleMute(), [.dispatch("Muted text"), .stopInput(finalize: false)])
        XCTAssertTrue(machine.muted)
        XCTAssertEqual(machine.phase, .thinking)

        var quiet = StandardVoiceStateMachine()
        _ = quiet.start()
        let quietToken = quiet.sessionToken
        _ = quiet.inputStarted(token: quietToken)
        XCTAssertEqual(quiet.toggleMute(), [.stopInput(finalize: true)])
        XCTAssertTrue(quiet.muted)
        XCTAssertEqual(quiet.phase, .listening)
        XCTAssertEqual(quiet.toggleMute(), [.startInput])
        XCTAssertFalse(quiet.muted)
    }

    func testSpeechDrainRearmsListening() {
        var machine = StandardVoiceStateMachine()
        _ = machine.start()
        let token = machine.sessionToken
        _ = machine.inputStarted(token: token)
        machine.final("Hi", token: token)
        _ = machine.inputEnded(token: token)
        XCTAssertEqual(machine.phase, .thinking)

        machine.chatStreaming(token: token)
        machine.speechStarted(token: token)
        XCTAssertEqual(machine.phase, .speaking)
        machine.chatStreaming(token: token)
        XCTAssertEqual(
            machine.chatIdle(token: token, hadAssistant: true, hadError: false),
            []
        )
        XCTAssertTrue(machine.turnFinished)
        XCTAssertEqual(machine.speechStopped(token: token), [.beginListening])
        XCTAssertEqual(machine.phase, .listening)
        XCTAssertTrue(machine.windowOpen)
    }

    func testChatErrorFailsFromStreaming() {
        var machine = StandardVoiceStateMachine()
        _ = machine.start()
        let token = machine.sessionToken
        _ = machine.inputStarted(token: token)
        machine.chatStreaming(token: token)
        XCTAssertEqual(
            machine.chatIdle(token: token, hadAssistant: false, hadError: true),
            [.fail("The reply could not be completed.")]
        )
        XCTAssertEqual(machine.phase, .failed)

        var empty = StandardVoiceStateMachine()
        _ = empty.start()
        let emptyToken = empty.sessionToken
        _ = empty.inputStarted(token: emptyToken)
        empty.chatStreaming(token: emptyToken)
        XCTAssertEqual(
            empty.chatIdle(token: emptyToken, hadAssistant: false, hadError: false),
            [.fail("The reply was empty.")]
        )
        XCTAssertEqual(empty.phase, .failed)
    }

    func testStaleTokenIsIgnored() {
        var machine = StandardVoiceStateMachine()
        _ = machine.start()
        let stale = machine.sessionToken
        _ = machine.stop()
        XCTAssertEqual(machine.phase, .ended)
        XCTAssertEqual(machine.inputStarted(token: stale), [])
        machine.partial("late", token: stale)
        XCTAssertEqual(machine.transcript, "")
        XCTAssertEqual(machine.phase, .ended)
        XCTAssertEqual(machine.speechStopped(token: stale), [])
    }

    func testInputFailureFallsBackOnceThenFails() {
        var machine = StandardVoiceStateMachine()
        _ = machine.start()
        let token = machine.sessionToken
        _ = machine.inputStarted(token: token)
        XCTAssertEqual(machine.inputFailed(token: token, mayFallbackToServer: true), [.switchToServer])
        XCTAssertEqual(machine.phase, .starting)
        _ = machine.inputStarted(token: token)
        XCTAssertEqual(machine.inputFailed(token: token, mayFallbackToServer: true), [.fail("Speech recognition failed.")])
        XCTAssertEqual(machine.phase, .failed)

        var pending = StandardVoiceStateMachine()
        _ = pending.start()
        let pendingToken = pending.sessionToken
        _ = pending.inputStarted(token: pendingToken)
        pending.final("Partial final", token: pendingToken)
        XCTAssertEqual(
            pending.inputFailed(token: pendingToken, mayFallbackToServer: false),
            [.dispatch("Partial final"), .stopInput(finalize: false)]
        )
    }

    func testStopClearsAndInvalidates() {
        var machine = StandardVoiceStateMachine()
        _ = machine.start()
        XCTAssertEqual(machine.stop(), [.stopInput(finalize: false), .stopSpeech])
        XCTAssertEqual(machine.phase, .ended)
        XCTAssertFalse(machine.windowOpen)
        XCTAssertFalse(machine.muted)
        XCTAssertEqual(machine.transcript, "")
        XCTAssertEqual(machine.start(), [.startInput])
        XCTAssertEqual(machine.phase, .starting)
    }

    func testInterruptRearmsListeningFromAssistantTurn() {
        var machine = StandardVoiceStateMachine()
        _ = machine.start()
        let token = machine.sessionToken
        _ = machine.inputStarted(token: token)
        machine.final("Do something", token: token)
        _ = machine.inputEnded(token: token)
        XCTAssertEqual(machine.phase, .thinking)

        let actions = machine.interrupt()
        XCTAssertEqual(machine.phase, .listening)
        XCTAssertTrue(machine.windowOpen)
        XCTAssertTrue(actions.contains(.stopSpeech))
        XCTAssertTrue(actions.contains(.stopInput(finalize: false)))
        XCTAssertTrue(actions.contains(.beginListening))
    }
}
