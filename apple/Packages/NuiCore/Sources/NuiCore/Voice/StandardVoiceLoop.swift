import Foundation

@MainActor
public protocol StandardVoiceInputPort: AnyObject {
    /// Starts microphone capture. Returns `false` when permission/engine startup fails.
    /// `onLevel` reports a normalized 0…1 input level for the dock meter.
    func start(onLevel: @escaping (Double) -> Void) async -> Bool
    /// Stops capture. `finalize` asks the recognizer to emit its final transcript
    /// (mute) instead of aborting it.
    func stop(finalize: Bool)
    /// Releases the audio session at the end of the whole hands-free session.
    /// Implementations that keep a session alive between turns use this; the
    /// default is a no-op.
    func endSession()
}

public extension StandardVoiceInputPort {
    func endSession() {}
}

public struct StandardVoiceReply: Sendable, Equatable {
    public var content: String
    public var hadError: Bool
    public var hasPendingDecision: Bool

    public init(content: String, hadError: Bool = false, hasPendingDecision: Bool = false) {
        self.content = content
        self.hadError = hadError
        self.hasPendingDecision = hasPendingDecision
    }
}

@MainActor
public protocol StandardVoiceChatPort: AnyObject {
    func send(_ text: String) async throws -> StandardVoiceReply
    /// Aborts the in-flight assistant turn for an interrupt.
    func cancel()
}

public extension StandardVoiceChatPort {
    func cancel() {}
}

@MainActor
public protocol StandardVoiceSpeechPort: AnyObject {
    /// Speaks the text and returns when playback drains.
    func speak(_ text: String) async
    func stop()
}

/// Drives the hands-free loop: listen → transcribe → dispatch → reply → speak → rearm.
@MainActor
public final class StandardVoiceLoop {
    public enum Status: Equatable, Sendable {
        case off
        case starting
        case listening
        case thinking
        case speaking
        case paused
        case waitingForDecision
        case failed(String)
    }

    public private(set) var status: Status = .off
    public private(set) var machine: StandardVoiceStateMachine
    public private(set) var dispatches = 0

    public var onChange: (() -> Void)?
    /// Normalized 0…1 microphone level, forwarded from the active input port.
    public var onLevel: ((Double) -> Void)?

    private let input: any StandardVoiceInputPort
    private let chat: any StandardVoiceChatPort
    private let speech: any StandardVoiceSpeechPort
    private var retryTask: Task<Void, Never>?
    private var turnTask: Task<Void, Never>?

    public init(
        input: any StandardVoiceInputPort,
        chat: any StandardVoiceChatPort,
        speech: any StandardVoiceSpeechPort,
        preferences: StandardVoicePreferences = StandardVoicePreferences(),
        policy: StandardVoicePolicy = .default
    ) {
        self.input = input
        self.chat = chat
        self.speech = speech
        self.machine = StandardVoiceStateMachine(policy: policy)
        _ = preferences
    }

    public var isActive: Bool { machine.isActive }

    public func start() {
        guard !machine.isActive else { return }
        status = .starting
        handle(machine.start())
    }

    public func stop() {
        retryTask?.cancel()
        retryTask = nil
        turnTask?.cancel()
        turnTask = nil
        handle(machine.stop())
        input.endSession()
        status = .off
        onChange?()
    }

    public func toggleMute() {
        guard machine.isActive else { return }
        handle(machine.toggleMute())
    }

    public func resume() {
        guard machine.phase == .paused else { return }
        handle(machine.resume())
    }

    /// Stop the assistant mid-reply and hand the turn back to the microphone.
    /// The host cancels its own streaming task through `StandardVoiceChatPort.cancel()`.
    public func interrupt() {
        guard machine.phase == .thinking || machine.phase == .speaking else { return }
        turnTask?.cancel()
        turnTask = nil
        chat.cancel()
        handle(machine.interrupt())
    }

    /// Pending ask/approval: stop voice and return control to the typed UI.
    public func notifyPendingDecision() {
        retryTask?.cancel()
        retryTask = nil
        turnTask?.cancel()
        turnTask = nil
        input.stop(finalize: false)
        speech.stop()
        _ = machine.stop()
        input.endSession()
        status = .waitingForDecision
        onChange?()
    }

    public func handleInputFinal(_ text: String) {
        guard machine.isActive else { return }
        let token = machine.sessionToken
        machine.final(text, token: token)
        machine.transcribing(token: token)
        handle(machine.inputEnded(token: token))
    }

    public func handleInputFailure() {
        guard machine.isActive else { return }
        handle(
            machine.inputFailed(
                token: machine.sessionToken,
                mayFallbackToServer: false
            )
        )
    }

    private func handle(_ actions: [StandardVoiceAction]) {
        for action in actions {
            switch action {
            case .startInput, .beginListening:
                beginListening()
            case .stopInput(let finalize):
                input.stop(finalize: finalize)
            case .dispatch(let text):
                runTurn(text)
            case .scheduleEmptyRetry(let milliseconds):
                guard !machine.muted else { continue }
                retryTask?.cancel()
                retryTask = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(max(milliseconds, 1)))
                    guard !Task.isCancelled, let self, self.machine.isActive else { return }
                    _ = self.machine.inputStarted(token: self.machine.sessionToken)
                    self.beginListening()
                }
            case .pauseAfterSilence:
                status = .paused
                input.stop(finalize: false)
                input.endSession()
            case .switchToServer:
                status = .failed("Server speech recognition is unavailable.")
                input.stop(finalize: false)
                input.endSession()
            case .stopSpeech:
                speech.stop()
            case .fail(let message):
                status = .failed(message)
                input.stop(finalize: false)
                speech.stop()
                input.endSession()
            }
        }
        syncStatus()
    }

    private func beginListening() {
        guard machine.isActive, !machine.muted else { return }
        let token = machine.sessionToken
        status = .listening
        onChange?()
        Task { [weak self] in
            guard let self else { return }
            let started = await self.input.start { [weak self] level in
                self?.onLevel?(level)
            }
            guard self.machine.sessionToken == token, self.machine.isActive else {
                self.input.stop(finalize: false)
                return
            }
            guard started else {
                self.status = .failed("Microphone permission or speech recognition is unavailable.")
                _ = self.machine.stop()
                self.onChange?()
                return
            }
            _ = self.machine.inputStarted(token: token)
            self.syncStatus()
        }
    }

    private func runTurn(_ text: String) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        dispatches += 1
        status = .thinking
        let token = machine.sessionToken
        turnTask?.cancel()
        turnTask = Task { [weak self] in
            guard let self else { return }
            do {
                let reply = try await self.chat.send(text)
                guard token == self.machine.sessionToken, self.machine.isActive else { return }
                if reply.hasPendingDecision {
                    // RN parity: hand the pending AskUser/tool approval to the
                    // typed UI and end the voice session instead of leaving a
                    // "waiting for decision" dock on screen.
                    self.stop()
                    return
                }
                self.machine.chatStreaming(token: token)
                _ = self.machine.chatIdle(
                    token: token,
                    hadAssistant: !reply.content.isEmpty,
                    hadError: reply.hadError
                )
                if case .failed = self.machine.phase {
                    self.syncStatus()
                    return
                }
                let spoken = VoiceTextSanitizer.sanitize(reply.content)
                if !spoken.isEmpty {
                    self.machine.speechStarted(token: token)
                    self.status = .speaking
                    self.onChange?()
                    await self.speech.speak(spoken)
                    guard token == self.machine.sessionToken, self.machine.isActive else {
                        return
                    }
                    try? await Task.sleep(
                        for: .milliseconds(self.machine.policy.drainGraceMilliseconds)
                    )
                }
                self.handle(self.machine.speechStopped(token: token))
            } catch is CancellationError {
                // Stopped or superseded.
            } catch {
                guard token == self.machine.sessionToken else { return }
                self.handle(self.machine.fail(error.localizedDescription))
            }
        }
    }

    private func syncStatus() {
        switch machine.phase {
        case .idle, .ended, .ending:
            if !machine.isActive { status = .off }
        case .starting:
            status = .starting
        case .listening, .transcribing:
            if case .failed = status {
                // Keep a visible failure message rather than masking it.
            } else {
                status = .listening
            }
        case .thinking:
            status = .thinking
        case .speaking:
            status = .speaking
        case .paused:
            status = .paused
        case .failed:
            if case .failed = status {
                // Keep the specific failure text.
            } else {
                status = .failed("Voice stopped.")
            }
        }
        onChange?()
    }
}
