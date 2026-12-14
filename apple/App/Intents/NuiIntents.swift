import AppIntents
import Foundation
import NuiCore

#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

@MainActor
enum NuiIntentRouter {
    static func open(_ url: URL) {
        #if os(iOS)
        UIApplication.shared.open(url)
        #elseif os(macOS)
        NSWorkspace.shared.open(url)
        #endif
    }
}

struct NewChatIntent: AppIntent {
    static let title: LocalizedStringResource = "New Nui Chat"
    static let openAppWhenRun = true

    @Parameter(title: "Prompt")
    var prompt: String?

    init() {}

    func perform() async throws -> some IntentResult {
        if let url = NuiDeepLink.newChatURL(prompt: prompt) {
            await MainActor.run { NuiIntentRouter.open(url) }
        }
        return .result()
    }
}

struct OpenChatIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Nui Chat"
    static let openAppWhenRun = true

    @Parameter(title: "Chat ID")
    var chatID: String

    init() {}
    init(chatID: String) { self.chatID = chatID }

    func perform() async throws -> some IntentResult {
        if let url = NuiDeepLink.chatURL(id: chatID) {
            await MainActor.run { NuiIntentRouter.open(url) }
        }
        return .result()
    }
}

struct VoiceIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Nui Voice Mode"
    static let openAppWhenRun = true

    init() {}

    func perform() async throws -> some IntentResult {
        if let url = NuiDeepLink.voiceURL() {
            await MainActor.run { NuiIntentRouter.open(url) }
        }
        return .result()
    }
}

#if os(iOS)
/// Starts a voice call without bringing the app to the front. The Live Activity
/// is requested first because an `AudioRecordingIntent` must have one before
/// the microphone opens. A cold launch, a refused activity, or a call that
/// doesn't start in time falls back to the regular foreground voice intent.
@available(iOS 26.0, *)
struct StartBackgroundVoiceCallIntent: AudioRecordingIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Start Nui Voice in Background"
    static let description = IntentDescription(
        "Starts a voice session with Nui without opening the app. The session shows in the Dynamic Island and on the Lock Screen."
    )
    static let supportedModes: IntentModes = [.background]

    private static let callTimeout: Duration = .seconds(8)

    init() {}

    func perform() async throws -> some IntentResult {
        let listening = await MainActor.run { NuiVoiceLaunchInbox.shared.isListening }
        guard listening else {
            await openVoiceInApp()
            return .result()
        }

        let attributes = NuiVoiceActivityAttributes(title: "Nui voice")
        guard await NuiVoiceLiveActivity.shared.prestart(attributes) else {
            await openVoiceInApp()
            return .result()
        }

        let posted = await MainActor.run { NuiVoiceLaunchInbox.shared.post() }
        guard posted else {
            await NuiVoiceLiveActivity.shared.endAll()
            await openVoiceInApp()
            return .result()
        }

        guard await NuiVoiceLiveActivity.shared.awaitCall(timeout: Self.callTimeout) else {
            await openVoiceInApp()
            return .result()
        }
        return .result()
    }

    private func openVoiceInApp() async {
        guard let url = NuiDeepLink.voiceURL() else { return }
        await MainActor.run { NuiIntentRouter.open(url) }
    }
}
#endif

struct NuiAppShortcuts: AppShortcutsProvider {
    @AppShortcutsBuilder
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: NewChatIntent(),
            phrases: [
                "New chat in \(.applicationName)",
                "Start a \(.applicationName) chat",
            ],
            shortTitle: "New Chat",
            systemImageName: "square.and.pencil"
        )
        AppShortcut(
            intent: OpenChatIntent(),
            phrases: ["Open a chat in \(.applicationName)"],
            shortTitle: "Open Chat",
            systemImageName: "bubble.left"
        )
        AppShortcut(
            intent: VoiceIntent(),
            phrases: [
                "Start voice mode in \(.applicationName)",
                "Talk to \(.applicationName)",
            ],
            shortTitle: "Voice Mode",
            systemImageName: "phone.fill"
        )
    }
}
