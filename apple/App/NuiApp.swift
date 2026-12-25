import SwiftUI

extension Notification.Name {
    static let nuiOpenSettings = Notification.Name("Nui.openSettings")
    static let nuiFocusSearch = Notification.Name("Nui.focusSearch")
    static let nuiFocusComposer = Notification.Name("Nui.focusComposer")
    static let nuiShareImported = Notification.Name("Nui.shareImported")
    static let nuiShowModelPicker = Notification.Name("Nui.showModelPicker")
    static let nuiAttachFile = Notification.Name("Nui.attachFile")
    static let nuiToggleSidebar = Notification.Name("Nui.toggleSidebar")
    static let nuiShowNotes = Notification.Name("Nui.showNotes")
    static let nuiShowAutomations = Notification.Name("Nui.showAutomations")
    static let nuiNewAutomation = Notification.Name("Nui.newAutomation")
    static let nuiQuickChatHotkeyChanged = Notification.Name("Nui.quickChatHotkeyChanged")
    static let nuiQuickChatFocus = Notification.Name("Nui.quickChatFocus")
    #if DEBUG
    static let nuiOpenFolderDemo = Notification.Name("Nui.openFolderDemo")
    #endif
}

@main
struct NuiApp: App {
    @State private var model = AppModel.shared
    #if os(macOS)
    @NSApplicationDelegateAdaptor(NuiAppDelegate.self) private var appDelegate
    init() {
        DispatchQueue.main.async {
            MacSnapshot.runIfRequested(model: AppModel.shared)
        }
    }
    #endif

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
        }
        .commands {
            NuiCommands(model: model)
        }
        #if os(macOS)
        .defaultSize(width: 1_180, height: 780)
        .windowResizability(.contentMinSize)
        .windowStyle(.hiddenTitleBar)
        #endif
    }
}

struct NuiCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") {
                NotificationCenter.default.post(name: .nuiOpenSettings, object: nil)
            }
            .keyboardShortcut(",", modifiers: .command)
            .disabled(!model.isAuthenticated)
        }

        CommandGroup(replacing: .newItem) {
            Button("New Chat") {
                model.startNewChat()
            }
            .keyboardShortcut("n", modifiers: .command)
            .disabled(!model.isAuthenticated)
        }

        CommandMenu("Chat") {
            #if os(macOS)
            Button("Quick Chat") {
                NotificationCenter.default.post(
                    name: GlobalHotkey.toggleQuickChat,
                    object: nil
                )
            }
            Divider()
            #endif

            Button("New Chat") {
                model.startNewChat()
            }
            .keyboardShortcut("o", modifiers: [.command, .shift])
            .disabled(!model.isAuthenticated)

            Button("Search") {
                NotificationCenter.default.post(name: .nuiFocusSearch, object: nil)
            }
            .keyboardShortcut("k", modifiers: .command)
            .disabled(!model.isAuthenticated)

            Button("Focus Composer") {
                NotificationCenter.default.post(name: .nuiFocusComposer, object: nil)
            }
            .keyboardShortcut("l", modifiers: .command)
            .disabled(!model.isAuthenticated)

            #if os(macOS)
            Divider()

            Button("Notes") {
                NotificationCenter.default.post(name: .nuiShowNotes, object: nil)
            }
            .keyboardShortcut("1", modifiers: [.command, .shift])
            .disabled(!model.isAuthenticated || !model.capabilities.notes)

            Button("Automations") {
                NotificationCenter.default.post(name: .nuiShowAutomations, object: nil)
            }
            .keyboardShortcut("2", modifiers: [.command, .shift])
            .disabled(!model.isAuthenticated || !model.capabilities.automations)
            #endif

            Button("Choose Model…") {
                NotificationCenter.default.post(name: .nuiShowModelPicker, object: nil)
            }
            .keyboardShortcut("m", modifiers: [.command, .shift])
            .disabled(!model.isAuthenticated)

            Button("Attach File…") {
                NotificationCenter.default.post(name: .nuiAttachFile, object: nil)
            }
            .keyboardShortcut("o", modifiers: .command)
            .disabled(!model.isAuthenticated)

            Button("Toggle Thinking") {
                NuiPreferences.defaults.set(
                    !model.thinkingEnabled,
                    forKey: "nui.thinkingEnabled"
                )
            }
            .keyboardShortcut("t", modifiers: .command)
            .disabled(!model.isAuthenticated)

            Divider()

            Button("Send Message") {
                model.sendMessage()
            }
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(!model.canSend)

            Button("Stop Response") {
                model.stopStreaming()
            }
            .keyboardShortcut(.escape, modifiers: [])
            .disabled(!model.isStreaming)

            Button("Toggle Voice") {
                model.toggleVoiceSession()
            }
            .keyboardShortcut("v", modifiers: [.command, .shift])

            Divider()

            Button("Retry Response") {
                model.retryLastTurn()
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .disabled(
                !model.isAuthenticated
                    || model.isStreaming
                    || (model.chat?.messages.isEmpty ?? true)
            )

            Button("Pin/Unpin Conversation") {
                guard let conversation = model.activeConversationSummary else {
                    return
                }
                Task { await model.togglePinned(conversation) }
            }
            .keyboardShortcut("p", modifiers: [.command, .shift])
            .disabled(!model.isAuthenticated || model.activeConversationSummary == nil)

            Button("Archive/Unarchive Conversation") {
                guard let conversation = model.activeConversationSummary else {
                    return
                }
                Task { await model.toggleArchived(conversation) }
            }
            .keyboardShortcut("a", modifiers: [.command, .shift])
            .disabled(!model.isAuthenticated || model.activeConversationSummary == nil)

            Divider()

            Button("Toggle Sidebar") {
                NotificationCenter.default.post(name: .nuiToggleSidebar, object: nil)
            }
            .keyboardShortcut(".", modifiers: .command)

            Button("Refresh Conversations") {
                Task { await model.loadConversations() }
            }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(!model.isAuthenticated)
        }
    }
}
