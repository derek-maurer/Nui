import AppIntents
import Foundation
import SwiftUI
import WidgetKit

private struct NuiEntry: TimelineEntry {
    let date: Date
}

private struct NuiProvider: TimelineProvider {
    func placeholder(in context: Context) -> NuiEntry {
        NuiEntry(date: Date())
    }

    func getSnapshot(in context: Context, completion: @escaping (NuiEntry) -> Void) {
        completion(NuiEntry(date: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NuiEntry>) -> Void) {
        completion(Timeline(entries: [NuiEntry(date: Date())], policy: .never))
    }
}

private struct NuiWidgetView: View {
    @Environment(\.widgetFamily) private var family

    private var newChatURL: URL? {
        URL(string: "opennativeui://new-chat")
    }

    private var voiceURL: URL? {
        URL(string: "opennativeui://voice")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(red: 0.26, green: 0.80, blue: 0.74))
                    .frame(width: 26, height: 26)
                    .overlay {
                        Text("N")
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                    }
                Text("Nui")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                Spacer()
            }
            Spacer(minLength: 0)
            if let newChatURL {
                Link(destination: newChatURL) {
                    Label("New Chat", systemImage: "square.and.pencil")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityIdentifier("widget.newChat")
            }
            if family == .systemSmall, let voiceURL {
                Link(destination: voiceURL) {
                    Label("Voice", systemImage: "phone.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .accessibilityIdentifier("widget.voice")
            }
            if family != .systemSmall, let newChatURL {
                Link(destination: newChatURL) {
                    Label("Continue in Nui", systemImage: "bubble.left")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
            if family != .systemSmall, let voiceURL {
                Link(destination: voiceURL) {
                    Label("Voice Mode", systemImage: "phone.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .accessibilityIdentifier("widget.voice")
            }
        }
        .padding(14)
        .containerBackground(for: .widget) {
            Color(red: 0.96, green: 0.96, blue: 0.94)
        }
    }
}

@main
struct NuiWidgetBundle: WidgetBundle {
    var body: some Widget {
        NuiWidget()
        NuiLockScreenWidget()
        if #available(iOS 16.1, *) {
            NuiVoiceLiveActivityWidget()
        }
        if #available(iOS 18.0, *) {
            NewChatControl()
            VoiceControl()
        }
    }
}

struct NuiWidget: Widget {
    let kind = "NuiWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: NuiProvider()) { _ in
            NuiWidgetView()
        }
        .configurationDisplayName("Nui")
        .description("Start a new Nui chat.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct NuiLockScreenWidgetView: View {
    @Environment(\.widgetFamily) private var family

    private var newChatURL: URL? {
        URL(string: "opennativeui://new-chat")
    }

    private var voiceURL: URL? {
        URL(string: "opennativeui://voice")
    }

    var body: some View {
        Group {
            switch family {
            case .accessoryInline:
                Label("Talk to Nui", systemImage: "waveform")
            case .accessoryCircular:
                if let voiceURL {
                    Link(destination: voiceURL) {
                        ZStack {
                            AccessoryWidgetBackground()
                            Image(systemName: "waveform")
                                .font(.system(size: 19, weight: .semibold))
                        }
                    }
                    .accessibilityIdentifier("lockScreen.voice")
                } else {
                    Image(systemName: "waveform")
                }
            default:
                VStack(alignment: .leading, spacing: 3) {
                    Text("Nui")
                        .font(.system(size: 13, weight: .semibold))
                    if let voiceURL {
                        Link(destination: voiceURL) {
                            Label("Voice mode", systemImage: "waveform")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .accessibilityIdentifier("lockScreen.voice")
                    }
                    if let newChatURL {
                        Link(destination: newChatURL) {
                            Label("New chat", systemImage: "square.and.pencil")
                                .font(.system(size: 11))
                        }
                        .accessibilityIdentifier("lockScreen.newChat")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .containerBackground(for: .widget) {
            Color.clear
        }
    }
}

struct NuiLockScreenWidget: Widget {
    let kind = "NuiLockScreenWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: NuiProvider()) { _ in
            NuiLockScreenWidgetView()
        }
        .configurationDisplayName("Nui Quick Launch")
        .description("Start voice mode or a new chat from the Lock Screen.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

@available(iOS 18.0, *)
struct NewChatControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "NuiNewChatControl") {
            ControlWidgetButton(action: NewChatControlIntent()) {
                Label("New Chat", systemImage: "square.and.pencil")
            }
        }
        .displayName("New Nui Chat")
        .description("Open Nui with a new chat.")
    }
}

/// Control Center and Lock Screen action. Keep it out of Shortcuts, Spotlight,
/// and Siri: the app target already exposes `NewChatIntent` through
/// `NuiAppShortcuts`, and a discoverable control intent with the same title
/// shows up as a second, duplicate shortcut.
struct NewChatControlIntent: AppIntent {
    static let title: LocalizedStringResource = "New Nui Chat"
    static let isDiscoverable = false
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        UserDefaults(suiteName: "group.com.morphdev.OpenNativeUI")?
            .set(true, forKey: "nui.pendingNewChatLaunch")
        return .result()
    }
}

@available(iOS 18.0, *)
struct VoiceControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "NuiVoiceControl") {
            ControlWidgetButton(action: VoiceControlIntent()) {
                Label("Voice Mode", systemImage: "phone.fill")
            }
        }
        .displayName("Nui Voice Mode")
        .description("Open Nui in hands-free voice mode.")
    }
}

/// Control Center and Lock Screen action. Keep it out of Shortcuts, Spotlight,
/// and Siri: the app target already exposes `VoiceIntent` through
/// `NuiAppShortcuts`, and a discoverable control intent with the same title
/// shows up as a second, duplicate shortcut.
struct VoiceControlIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Nui Voice Mode"
    static let isDiscoverable = false
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        UserDefaults(suiteName: "group.com.morphdev.OpenNativeUI")?
            .set(true, forKey: "nui.pendingVoiceLaunch")
        return .result()
    }
}

