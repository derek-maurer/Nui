import SwiftUI

#if os(macOS)
import AppKit
#endif

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("nui.appearance", store: NuiPreferences.defaults) private var appearance = "system"
    @AppStorage(NuiChatTextScale.storageKey, store: NuiPreferences.defaults) private var chatTextScale = NuiChatTextScale.defaultValue
    @State private var browserRequest: NuiBrowserRequest?

    var body: some View {
        Group {
            switch model.phase {
            case .launching:
                // Render the app shell immediately; the session, models and
                // conversations arrive in the background.
                WorkspaceView()
            case .onboarding:
                OnboardingView()
            case .connectionReady, .signIn:
                SignInView()
            case .workspace:
                WorkspaceView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(NuiColors.windowBackground)
        .preferredColorScheme(preferredColorScheme)
        .dynamicTypeSize(textSize)
        .environment(\.nuiChatTextScale, CGFloat(chatTextScale))
        .environment(\.openBrowser, OpenBrowserAction { url in
            #if os(macOS)
            NSWorkspace.shared.open(url)
            #else
            browserRequest = NuiBrowserRequest(url: url)
            #endif
        })
        #if os(iOS)
        .sheet(item: $browserRequest) { request in
            NuiBrowserView(request: request) {
                browserRequest = nil
            }
        }
        #endif
        .task {
            await model.launch()
            model.consumePendingVoiceLaunch()
        }
        .onOpenURL { url in
            model.handleURL(url)
        }
        .onAppear {
            let normalized = NuiChatTextScale.normalized(chatTextScale)
            if normalized != chatTextScale {
                chatTextScale = normalized
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                model.consumePendingVoiceLaunch()
                model.syncWatchInForeground()
                Task { await model.refreshConversationsIfNeeded() }
            }
        }
        #if os(macOS)
        // scenePhase does not change when another app merely takes focus, so
        // a Mac window left open all day also hears the app becoming active.
        .onReceive(
            NotificationCenter.default.publisher(
                for: NSApplication.didBecomeActiveNotification
            )
        ) { _ in
            Task { await model.refreshConversationsIfNeeded() }
        }
        #endif
        .onChange(of: model.phase) { _, _ in
            model.consumePendingVoiceLaunch()
        }
        .overlay {
            NuiToastHost()
        }
    }

    private var preferredColorScheme: ColorScheme? {
        switch appearance {
        case "light": .light
        case "dark": .dark
        default: nil
        }
    }

    private var textSize: DynamicTypeSize {
        switch chatTextScale {
        case ..<0.95: .small
        case 0.95..<1.08: .large
        case 1.08..<1.22: .xLarge
        case 1.22..<1.37: .xxLarge
        default: .xxxLarge
        }
    }
}
