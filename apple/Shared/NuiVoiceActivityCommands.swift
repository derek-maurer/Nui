import ActivityKit
import AppIntents
import Foundation

/// A button tap from the voice Live Activity.
enum NuiVoiceActivityCommand: Equatable, Sendable {
    case end
    case toggleMute
}

/// Carries Live Activity button taps from the intents (which run in the app's
/// process) to whichever part of the app is listening. The bus is shared by the
/// app and the widget extension because both compile this file.
final class NuiVoiceActivityCommands: @unchecked Sendable {
    static let shared = NuiVoiceActivityCommands()

    private let lock = NSLock()
    private var continuations: [UUID: AsyncStream<NuiVoiceActivityCommand>.Continuation] = [:]

    private init() {}

    /// False when nothing is listening.
    @discardableResult
    func send(_ command: NuiVoiceActivityCommand) -> Bool {
        lock.lock()
        let listeners = Array(continuations.values)
        lock.unlock()
        for listener in listeners {
            listener.yield(command)
        }
        return !listeners.isEmpty
    }

    /// A button tap: it reaches the listener, or, with nothing to reach (the app
    /// was relaunched or left the voice session), the activities it came from
    /// are ended.
    func perform(_ command: NuiVoiceActivityCommand) async {
        guard !send(command) else { return }
        await Self.endAllActivities()
    }

    /// Each caller gets its own stream; every live stream receives every command.
    func stream() -> AsyncStream<NuiVoiceActivityCommand> {
        let (stream, continuation) = AsyncStream.makeStream(
            of: NuiVoiceActivityCommand.self,
            bufferingPolicy: .bufferingNewest(8)
        )
        let id = UUID()
        lock.lock()
        continuations[id] = continuation
        lock.unlock()
        continuation.onTermination = { [weak self] _ in
            guard let self else { return }
            self.lock.lock()
            self.continuations.removeValue(forKey: id)
            self.lock.unlock()
        }
        return stream
    }

    static func endAllActivities() async {
        for activity in Activity<NuiVoiceActivityAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }
}

struct NuiVoiceEndIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "End Voice Session"
    static let isDiscoverable = false

    init() {}

    func perform() async throws -> some IntentResult {
        await NuiVoiceActivityCommands.shared.perform(.end)
        return .result()
    }
}

struct NuiVoiceToggleMuteIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Mute or Unmute Voice Session"
    static let isDiscoverable = false

    init() {}

    func perform() async throws -> some IntentResult {
        await NuiVoiceActivityCommands.shared.perform(.toggleMute)
        return .result()
    }
}
