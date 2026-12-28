import Foundation

public enum StandardVoiceAdapter: String, Sendable, CaseIterable {
    case device
    case server
    case auto
}

public enum StandardVoicePhase: String, Sendable, Equatable {
    case idle
    case starting
    case listening
    case transcribing
    case thinking
    case speaking
    case paused
    case ending
    case ended
    case failed
}

/// User-visible Standard voice preferences with contract clamps.
public struct StandardVoicePreferences: Sendable, Equatable {
    public static let defaultSilenceMilliseconds = 1_200
    public static let defaultThresholdDBFS = -45.0
    public static let defaultSpeed = 1.0

    public var adapter: StandardVoiceAdapter
    public var silenceHoldMilliseconds: Int
    public var thresholdDBFS: Double
    public var serverVoiceID: String?
    public var speed: Double
    public var language: String?
    public var serverTTSEnabled: Bool
    /// Dictation-only streaming reply speech. Off by default; toggled in
    /// Settings → Voice and the composer + menu, or enabled by the ↖ swipe.
    public var autoSpeakDictationReplies: Bool

    public init(
        adapter: StandardVoiceAdapter = .auto,
        silenceHoldMilliseconds: Int = Self.defaultSilenceMilliseconds,
        thresholdDBFS: Double = Self.defaultThresholdDBFS,
        serverVoiceID: String? = nil,
        speed: Double = Self.defaultSpeed,
        language: String? = nil,
        serverTTSEnabled: Bool = false,
        autoSpeakDictationReplies: Bool = false
    ) {
        self.adapter = adapter
        self.silenceHoldMilliseconds = silenceHoldMilliseconds
        self.thresholdDBFS = thresholdDBFS
        self.serverVoiceID = serverVoiceID
        self.speed = speed
        self.language = language
        self.serverTTSEnabled = serverTTSEnabled
        self.autoSpeakDictationReplies = autoSpeakDictationReplies
    }

    public func normalized() -> StandardVoicePreferences {
        var copy = self
        copy.silenceHoldMilliseconds = min(max(silenceHoldMilliseconds, 600), 3_000)
        copy.thresholdDBFS = min(max(thresholdDBFS, -60), -25)
        copy.speed = min(max(speed, 0.5), 2.0)
        if let voice = copy.serverVoiceID, voice.trimmingCharacters(in: .whitespaces).isEmpty {
            copy.serverVoiceID = nil
        }
        if let language = copy.language,
           language.trimmingCharacters(in: .whitespaces).isEmpty {
            copy.language = nil
        }
        return copy
    }

    /// Preference order is device → server, with `auto` falling back.
    public func resolvedAdapter(
        deviceAvailable: Bool,
        serverAvailable: Bool
    ) -> StandardVoiceAdapter? {
        switch adapter {
        case .device:
            return deviceAvailable ? .device : (serverAvailable ? .server : nil)
        case .server:
            return serverAvailable ? .server : (deviceAvailable ? .device : nil)
        case .auto:
            if deviceAvailable { return .device }
            return serverAvailable ? .server : nil
        }
    }
}

public struct StandardVoicePolicy: Sendable, Equatable {
    public var emptyRetryDelays: [Int]
    public var maxEmptyResults: Int
    public var utteranceCapMilliseconds: Int
    public var speechWatchdogMilliseconds: Int
    public var drainGraceMilliseconds: Int

    public init(
        emptyRetryDelays: [Int] = [250, 500, 1_000, 2_000],
        maxEmptyResults: Int = 4,
        utteranceCapMilliseconds: Int = 60_000,
        speechWatchdogMilliseconds: Int = 120_000,
        drainGraceMilliseconds: Int = 250
    ) {
        self.emptyRetryDelays = emptyRetryDelays
        self.maxEmptyResults = maxEmptyResults
        self.utteranceCapMilliseconds = utteranceCapMilliseconds
        self.speechWatchdogMilliseconds = speechWatchdogMilliseconds
        self.drainGraceMilliseconds = drainGraceMilliseconds
    }

    public static let `default` = StandardVoicePolicy()
}

public enum StandardVoiceAction: Equatable, Sendable {
    case startInput
    case stopInput(finalize: Bool)
    case dispatch(String)
    case scheduleEmptyRetry(milliseconds: Int)
    case pauseAfterSilence
    case beginListening
    case switchToServer
    case stopSpeech
    case fail(String)
}

/// Pure Standard voice state machine. Phase changes outside the legal table are
/// ignored; every callback is guarded by the session token.
public struct StandardVoiceStateMachine: Sendable {
    public private(set) var phase: StandardVoicePhase = .idle
    public private(set) var sessionToken: Int = 0
    public private(set) var transcript: String = ""
    public private(set) var emptyCount: Int = 0
    public private(set) var windowOpen: Bool = false
    public private(set) var muted: Bool = false
    public private(set) var sawStreaming: Bool = false
    public private(set) var turnFinished: Bool = false
    public private(set) var captured: Bool = false
    public private(set) var pendingFinal: String?

    public let policy: StandardVoicePolicy
    private var switchedToServer = false

    public init(policy: StandardVoicePolicy = .default) {
        self.policy = policy
    }

    public var isActive: Bool {
        switch phase {
        case .idle, .ended, .failed: false
        default: true
        }
    }

    public mutating func start() -> [StandardVoiceAction] {
        guard phase == .idle || phase == .ended || phase == .failed else { return [] }
        sessionToken += 1
        phase = .starting
        transcript = ""
        pendingFinal = nil
        emptyCount = 0
        windowOpen = false
        muted = false
        sawStreaming = false
        turnFinished = false
        captured = false
        switchedToServer = false
        return [.startInput]
    }

    public mutating func inputStarted(token: Int) -> [StandardVoiceAction] {
        guard token == sessionToken,
              phase == .starting || phase == .listening || phase == .paused
        else { return [] }
        phase = .listening
        windowOpen = true
        captured = true
        return []
    }

    public mutating func partial(_ text: String, token: Int) {
        guard token == sessionToken, windowOpen, phase == .listening else { return }
        transcript = text
    }

    public mutating func transcribing(token: Int) {
        guard token == sessionToken, windowOpen else { return }
        guard transition(to: .transcribing) else { return }
        captured = false
    }

    public mutating func final(_ text: String, token: Int) {
        guard token == sessionToken, windowOpen else { return }
        pendingFinal = text
        transcript = text
    }

    public mutating func inputEnded(token: Int) -> [StandardVoiceAction] {
        guard token == sessionToken, windowOpen else { return [] }
        windowOpen = false
        captured = false
        let text = pendingFinal ?? (muted ? transcript : "")
        pendingFinal = nil
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            emptyCount = 0
            guard transition(to: .thinking) else { return [] }
            transcript = ""
            return [.dispatch(text), .stopInput(finalize: false)]
        }
        emptyCount += 1
        if emptyCount > policy.maxEmptyResults {
            guard transition(to: .paused) else { return [] }
            transcript = ""
            return [.pauseAfterSilence]
        }
        _ = transition(to: .listening)
        let index = min(max(emptyCount - 1, 0), max(policy.emptyRetryDelays.count - 1, 0))
        let delay = policy.emptyRetryDelays.isEmpty ? 250 : policy.emptyRetryDelays[index]
        return [.scheduleEmptyRetry(milliseconds: delay)]
    }

    /// Fails the active loop (chat/speech transport failure).
    public mutating func fail(_ message: String) -> [StandardVoiceAction] {
        guard isActive else { return [] }
        phase = .failed
        windowOpen = false
        captured = false
        return [.fail(message)]
    }

    public mutating func inputFailed(token: Int, mayFallbackToServer: Bool) -> [StandardVoiceAction] {
        guard token == sessionToken, windowOpen else { return [] }
        if pendingFinal != nil {
            return inputEnded(token: token)
        }
        windowOpen = false
        captured = false
        if mayFallbackToServer && !switchedToServer {
            switchedToServer = true
            phase = .starting
            return [.switchToServer]
        }
        phase = .failed
        return [.fail("Speech recognition failed.")]
    }

    public mutating func chatStreaming(token: Int) {
        guard token == sessionToken, isActive else { return }
        sawStreaming = true
        if phase == .thinking || phase == .speaking {
            // Streaming mirrors into TTS; phase changes remain TTS-driven.
        }
    }

    public mutating func chatIdle(
        token: Int,
        hadAssistant: Bool,
        hadError: Bool
    ) -> [StandardVoiceAction] {
        guard token == sessionToken, isActive else { return [] }
        guard sawStreaming, !turnFinished else { return [] }
        turnFinished = true
        if hadError {
            phase = .failed
            return [.fail("The reply could not be completed.")]
        }
        if !hadAssistant {
            phase = .failed
            return [.fail("The reply was empty.")]
        }
        return []
    }

    public mutating func speechStarted(token: Int) {
        guard token == sessionToken, isActive, phase == .thinking || phase == .listening else {
            return
        }
        _ = transition(to: .speaking)
    }

    public mutating func speechStopped(token: Int) -> [StandardVoiceAction] {
        guard token == sessionToken, isActive else { return [] }
        guard turnFinished else { return [] }
        guard phase == .speaking || phase == .thinking else { return [] }
        phase = .listening
        windowOpen = true
        captured = true
        return [.beginListening]
    }

    public mutating func toggleMute() -> [StandardVoiceAction] {
        guard isActive else { return [] }
        muted.toggle()
        if muted {
            if phase == .listening {
                if let pendingFinal, !pendingFinal.isEmpty {
                    return inputEnded(token: sessionToken)
                }
                return [.stopInput(finalize: true)]
            }
            return []
        }
        if phase == .listening {
            windowOpen = true
            return [.startInput]
        }
        return []
    }

    public mutating func resume() -> [StandardVoiceAction] {
        guard phase == .paused else { return [] }
        muted = false
        emptyCount = 0
        phase = .listening
        windowOpen = true
        captured = true
        return [.beginListening]
    }

    /// Interrupt the assistant's turn and re-arm the microphone without ending
    /// the session. The host cancels its streaming task separately.
    public mutating func interrupt() -> [StandardVoiceAction] {
        guard phase == .thinking || phase == .speaking else { return [] }
        phase = .listening
        windowOpen = true
        captured = true
        sawStreaming = false
        turnFinished = false
        emptyCount = 0
        return [.stopSpeech, .stopInput(finalize: false), .beginListening]
    }

    public mutating func stop() -> [StandardVoiceAction] {
        guard isActive || phase == .paused else { return [] }
        sessionToken += 1
        phase = .ended
        transcript = ""
        pendingFinal = nil
        emptyCount = 0
        windowOpen = false
        captured = false
        muted = false
        sawStreaming = false
        turnFinished = false
        return [.stopInput(finalize: false), .stopSpeech]
    }

    private mutating func transition(to next: StandardVoicePhase) -> Bool {
        guard Self.isLegal(from: phase, to: next) else { return false }
        phase = next
        return true
    }

    /// Phase transition table from the Standard voice contract.
    public static func isLegal(
        from: StandardVoicePhase,
        to: StandardVoicePhase
    ) -> Bool {
        let allowed: [StandardVoicePhase: Set<StandardVoicePhase>] = [
            .idle: [.starting],
            .starting: [.listening, .paused, .ending, .failed],
            .listening: [.transcribing, .thinking, .paused, .ending, .failed],
            .transcribing: [.thinking, .listening, .paused, .ending, .failed],
            .thinking: [.speaking, .listening, .paused, .ending, .failed],
            .speaking: [.listening, .thinking, .paused, .ending, .failed],
            .paused: [.listening, .thinking, .speaking, .ending, .failed],
            .ending: [.ended, .failed],
            .ended: [.starting],
            .failed: [.starting, .ending],
        ]
        return allowed[from]?.contains(to) == true
    }
}

public extension StandardVoicePreferences {
    enum StorageKey {
        public static let adapter = "nui.voice.adapter"
        public static let silence = "nui.voice.silenceMilliseconds"
        public static let threshold = "nui.voice.thresholdDBFS"
        public static let serverVoice = "nui.voice.serverVoiceID"
        public static let speed = "nui.voice.speed"
        public static let language = "nui.voice.language"
        public static let serverTTS = "nui.voice.serverTTSEnabled"
        public static let autoSpeakDictation = "nui.voice.autoSpeakDictation"
    }

    static func load(defaults: UserDefaults = .standard) -> StandardVoicePreferences {
        let adapter = defaults.string(forKey: StorageKey.adapter)
            .flatMap(StandardVoiceAdapter.init(rawValue:)) ?? .auto
        let silence = defaults.object(forKey: StorageKey.silence) as? Int
            ?? defaultSilenceMilliseconds
        let threshold = defaults.object(forKey: StorageKey.threshold) as? Double
            ?? defaultThresholdDBFS
        let speed = defaults.object(forKey: StorageKey.speed) as? Double
            ?? defaultSpeed
        return StandardVoicePreferences(
            adapter: adapter,
            silenceHoldMilliseconds: silence,
            thresholdDBFS: threshold,
            serverVoiceID: defaults.string(forKey: StorageKey.serverVoice),
            speed: speed,
            language: defaults.string(forKey: StorageKey.language),
            serverTTSEnabled: defaults.bool(forKey: StorageKey.serverTTS),
            autoSpeakDictationReplies: defaults.bool(forKey: StorageKey.autoSpeakDictation)
        ).normalized()
    }

    func save(defaults: UserDefaults = .standard) {
        let value = normalized()
        defaults.set(value.adapter.rawValue, forKey: StorageKey.adapter)
        defaults.set(value.silenceHoldMilliseconds, forKey: StorageKey.silence)
        defaults.set(value.thresholdDBFS, forKey: StorageKey.threshold)
        defaults.set(value.serverVoiceID, forKey: StorageKey.serverVoice)
        defaults.set(value.speed, forKey: StorageKey.speed)
        defaults.set(value.language, forKey: StorageKey.language)
        defaults.set(value.serverTTSEnabled, forKey: StorageKey.serverTTS)
        defaults.set(value.autoSpeakDictationReplies, forKey: StorageKey.autoSpeakDictation)
    }
}
