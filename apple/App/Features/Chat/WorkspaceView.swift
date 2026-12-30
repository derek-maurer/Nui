import NuiCore
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

#if os(iOS)
/// Gives large editors the full page on iPad instead of a form-sized sheet.
private struct PageSheetSizing: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.presentationSizing(.page)
        } else {
            content
        }
    }
}

/// Reads the Duo's vertical system-bar edge without requiring iOS 27.1 for the
/// rest of the workspace. Nil means the bar is horizontal (slab iPhone).
@available(iOS 27.1, *)
private struct ToolbarVerticalEdgeReader<Content: View>: View {
    @Environment(\.toolbarVerticalEdge) private var edge
    @ViewBuilder let content: (HorizontalEdge?) -> Content

    var body: some View {
        content(edge)
    }
}

/// Observes the Duo hinge so the closed outer display can always use the
/// phone shell, regardless of what window size the cover reports while rotated.
@available(iOS 27.1, *)
private struct DeviceHingeReader<Content: View>: View {
    @Binding var isClosed: Bool
    @Binding var isDuo: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .onHingeChange { _, context in
                let hasHinge = context.hinge != nil
                if isDuo != hasHinge {
                    isDuo = hasHinge
                }
                let closed = context.hinge?.status == .closed
                if isClosed != closed {
                    isClosed = closed
                }
            }
    }
}
#endif

#if os(macOS)
enum MacWorkspaceDestination: Equatable {
    case chat
    case notes
    case automations
}
#endif

struct WorkspaceView: View {
    @Environment(AppModel.self) private var model
    @State private var columnVisibility = NavigationSplitViewVisibility.all
    @State private var settingsPresented = false
    @State private var notesPresented = false
    @State private var foldersPresented = false
    #if os(macOS)
    @State private var folderToOpen: Folder?
    #endif
    @State private var automationsPresented = false
    @State private var gatewayDecisionsPresented = false
    #if os(macOS)
    @State private var macDestination = MacWorkspaceDestination.chat
    #endif
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var isHingeClosed = false
    @State private var isDuoHardware = false
    @State private var drawerOpen = false
    @State private var searchPresented = false
    /// A blank conversation already is a new chat, so the toolbar's New Chat
    /// action would be redundant.
    private var isBlankConversation: Bool {
        (model.chat?.messages.isEmpty ?? true)
    }
    #endif

    private func openSettings() {
        #if os(macOS)
        MacSettingsWindowController.shared.show()
        #else
        settingsPresented = true
        #endif
    }

    var body: some View {
        GeometryReader { geometry in
            #if os(iOS)
            if #available(iOS 27.1, *) {
                DeviceHingeReader(isClosed: $isHingeClosed, isDuo: $isDuoHardware) {
                    ToolbarVerticalEdgeReader { edge in
                        workspaceLayout(size: geometry.size, verticalToolbarEdge: edge)
                    }
                }
            } else {
                workspaceLayout(size: geometry.size, verticalToolbarEdge: nil)
            }
            #else
            splitWorkspace()
            #endif
        }
        #if os(iOS)
        .sheet(isPresented: $notesPresented) {
            NotesView()
                .modifier(PageSheetSizing())
        }
        .sheet(isPresented: $searchPresented) {
            ConversationSearchView { conversation in
                closeDrawer()
                Task { await model.openConversation(conversation) }
            }
            .modifier(PageSheetSizing())
        }
        #endif
        .sheet(isPresented: $foldersPresented) {
            FoldersView(onOpenConversation: { conversation in
                foldersPresented = false
                Task { await model.openConversation(conversation) }
            })
            #if os(iOS)
            .modifier(PageSheetSizing())
            #endif
        }
        #if os(iOS)
        .sheet(isPresented: $automationsPresented) {
            AutomationsView(onOpenChat: { conversationID in
                automationsPresented = false
                Task { await model.openConversation(id: conversationID) }
            })
            .modifier(PageSheetSizing())
        }
        #endif
        #if os(macOS)
        .sheet(item: $folderToOpen) { folder in
            FoldersView(initialFolderID: folder.id) { conversation in
                folderToOpen = nil
                Task { await model.openConversation(conversation) }
            }
        }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: .nuiOpenFolderDemo)) { _ in
            if let folder = model.folders.first {
                folderToOpen = folder
            }
        }
        #endif
        #endif
        .sheet(
            item: Binding(
                get: { model.conversationInfoTarget },
                set: { model.conversationInfoTarget = $0 }
            )
        ) { conversation in
            ConversationInfoView(conversation: conversation)
        }
        .sheet(
            isPresented: Binding(
                get: { model.archivedPresented },
                set: { model.archivedPresented = $0 }
            )
        ) {
            ArchivedConversationsView { conversation in
                model.archivedPresented = false
                Task { await model.openConversation(conversation) }
            }
        }
        .task {
            if model.capabilities.folders && model.folders.isEmpty {
                await model.loadFolders()
            }
        }
        #if os(macOS)
        .onReceive(NotificationCenter.default.publisher(for: .nuiShowNotes)) { _ in
            macDestination = .notes
        }
        .onReceive(NotificationCenter.default.publisher(for: .nuiShowAutomations)) { _ in
            macDestination = .automations
        }
        .onChange(of: model.activeConversationID) { _, conversationID in
            if conversationID == nil {
                macDestination = .chat
            }
        }
        .onChange(of: model.account?.id) { _, _ in
            macDestination = .chat
        }
        .frame(minWidth: 900, minHeight: 600)
        #endif
        #if os(iOS)
        .onReceive(NotificationCenter.default.publisher(for: .nuiShareImported)) { _ in
            closeDrawer()
        }
        #endif
    }

    #if os(iOS)
    @ViewBuilder
    private func workspaceLayout(
        size: CGSize,
        verticalToolbarEdge: HorizontalEdge?
    ) -> some View {
        let isDuo = isDuoHardware
            || verticalToolbarEdge != nil
            || isDuoInnerDisplay(size: size)
        // Only the Duo's vertical toolbar tray gets native playback items.
        // Inner portrait keeps horizontal bars, so it uses the floating
        // controls like a slab phone.
        let usesReadAloudToolbar = isDuo && verticalToolbarEdge != nil
        if usesPhoneLayout(size: size) {
            phoneWorkspace(
                verticalToolbarEdge: verticalToolbarEdge,
                usesReadAloudToolbar: usesReadAloudToolbar
            )
        } else {
            splitWorkspace(showsReadAloudToolbar: usesReadAloudToolbar)
        }
    }

    /// A split view in a compact size class collapses to a single full-width
    /// column, so the chat would sit behind the conversation list. Use the
    /// phone shell (chat root plus drawer) for compact windows even when they
    /// are wide enough for two columns in a regular size class.
    ///
    /// The Duo's small outer display also always uses the phone shell while
    /// the hinge is closed. The folded state is authoritative (the cover can
    /// report landscape window sizes that look wide enough for a split view);
    /// the screen-size check keeps the same result if the hinge update hasn't
    /// arrived yet. The unfolded inner display's short side is ~669 pt, so it
    /// stays on the split layout in landscape.
    ///
    /// Do not check the GeometryReader's height here: opening the software
    /// keyboard shrinks it by the keyboard inset, which would flip the inner
    /// Duo into the phone shell, tear down the focused composer as the
    /// keyboard dismisses, and bounce back into split view in a loop.
    private func usesPhoneLayout(size: CGSize) -> Bool {
        isHingeClosed
            || screenIsCompactDisplay
            || horizontalSizeClass == .compact
            || size.width < 700
    }

    /// The active scene's real display size. The cover display is the only
    /// small screen on a phone; relying on it as well as the layout geometry
    /// keeps the closed cover on the phone shell even if the window size is
    /// momentarily reported in the unfolded display's coordinates.
    private var screenIsCompactDisplay: Bool {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive })
            ?? scenes.first
        else { return false }
        let screenSize = scene.screen.bounds.size
        return min(screenSize.width, screenSize.height) < 600
    }

    /// The Duo's inner display keeps the phone idiom but reports a regular
    /// width class in both poses. Portrait uses horizontal system bars, so
    /// `toolbarVerticalEdge` is nil there even though it is still a Duo. That
    /// pose wants a native top toolbar too, not the slab iPhone's floating
    /// header below the status area. The closed cover display keeps the
    /// vertical Duo toolbar instead.
    private func isDuoInnerDisplay(size: CGSize) -> Bool {
        !isHingeClosed
            && !screenIsCompactDisplay
            && UIDevice.current.userInterfaceIdiom == .phone
            && horizontalSizeClass == .regular
            && size.width >= 600
    }

    /// Phone layout: the chat is the root screen, and the conversation list is a
    /// ChatGPT-style drawer opened from the hamburger (or a right swipe).
    private func phoneWorkspace(
        verticalToolbarEdge: HorizontalEdge?,
        usesReadAloudToolbar: Bool
    ) -> some View {
        GeometryReader { geometry in
            let drawerWidth = min(max(geometry.size.width * 0.84, 280), 380)
            // The Duo's vertical system bar moves to the leading edge in cover
            // landscape, so the safe-area content origin shifts right. A closed
            // drawer offset relative to the content origin otherwise leaves its
            // trailing strip peeking over the system bar area on the left.
            let leadingInset = max(0, geometry.frame(in: .global).minX)
            let usesVerticalToolbar = verticalToolbarEdge != nil
            let usesNativeToolbar = usesVerticalToolbar
                || isDuoInnerDisplay(size: geometry.size)

            ZStack(alignment: .leading) {
                NavigationStack {
                    detailContent(
                        customHeader: !usesNativeToolbar,
                        showsFloatingReadAloud: !usesReadAloudToolbar
                    )
                    .toolbar(
                        usesNativeToolbar ? .visible : .hidden,
                        for: .navigationBar
                    )
                    .toolbar {
                        if usesNativeToolbar {
                            if usesVerticalToolbar {
                                ToolbarItem(placement: .topBarTrailing) {
                                    drawerToolbarButton
                                }
                                ToolbarItem(placement: .topBarTrailing) {
                                    newChatToolbarButton
                                }
                            } else {
                                ToolbarItem(placement: .topBarLeading) {
                                    drawerToolbarButton
                                }
                                ToolbarItem(placement: .topBarTrailing) {
                                    newChatToolbarButton
                                }
                            }
                            if usesReadAloudToolbar {
                                readAloudToolbarContent
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(NuiColors.background.ignoresSafeArea())
                .gesture(drawerDrag)

                if drawerOpen {
                    Color.black.opacity(0.22)
                        .ignoresSafeArea()
                        .onTapGesture { closeDrawer() }
                        .gesture(drawerDrag)
                        .transition(.opacity)
                }

                ConversationDrawer(
                    onNewChat: {
                        closeDrawer()
                        model.startNewChat()
                    },
                    onOpenConversation: { conversation in
                        closeDrawer()
                        Task { await model.openConversation(conversation) }
                    },
                    onCollapse: {
                        closeDrawer()
                    },
                    onNotes: {
                        notesPresented = true
                        closeDrawer()
                    },
                    onFolders: {
                        foldersPresented = true
                        closeDrawer()
                    },
                    onAutomations: {
                        automationsPresented = true
                        closeDrawer()
                    },
                    onSettings: {
                        openSettings()
                        closeDrawer()
                    },
                    onSearch: {
                        searchPresented = true
                    }
                )
                .frame(width: drawerWidth)
                .frame(maxHeight: .infinity)
                .offset(x: drawerOpen ? 0 : -drawerWidth - 24 - leadingInset)
                .shadow(color: .black.opacity(drawerOpen ? 0.22 : 0), radius: 22, x: 10)
                .accessibilityHidden(!drawerOpen)
            }
            .background(NuiColors.drawerBackground)
            .animation(.spring(response: 0.34, dampingFraction: 0.88), value: drawerOpen)
            .sheet(isPresented: $settingsPresented) {
                SettingsView()
            }
            .sheet(isPresented: $gatewayDecisionsPresented) {
                GatewayDecisionsView()
            }
            .onReceive(NotificationCenter.default.publisher(for: .nuiFocusSearch)) { _ in
                searchPresented = true
            }
            .onReceive(NotificationCenter.default.publisher(for: .nuiOpenSettings)) { _ in
                openSettings()
            }
            .onReceive(NotificationCenter.default.publisher(for: .nuiToggleSidebar)) { _ in
                if drawerOpen {
                    closeDrawer()
                } else {
                    openDrawer()
                }
            }
            .task(id: drawerOpen) {
                guard drawerOpen else { return }
                await pollConversationsWhileVisible()
            }
        }
    }

    private var drawerToolbarButton: some View {
        Button {
            openDrawer()
        } label: {
            Image(systemName: "line.3.horizontal")
        }
        .accessibilityLabel("Open conversations")
        .accessibilityIdentifier("chat.openDrawer")
    }

    private var newChatToolbarButton: some View {
        Button {
            model.startNewChat()
        } label: {
            Image(systemName: "plus")
        }
        .accessibilityLabel("New chat")
        .accessibilityIdentifier("chat.newChat")
    }

    private func openDrawer() {
        dismissKeyboard()
        withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) {
            drawerOpen = true
        }
    }

    /// The keyboard would otherwise sit over the drawer and cover its footer.
    private func dismissKeyboard() {
        #if os(iOS)
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder),
            to: nil,
            from: nil,
            for: nil
        )
        #endif
    }

    private func closeDrawer() {
        withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) {
            drawerOpen = false
        }
    }

    private var drawerDrag: some Gesture {
        DragGesture(minimumDistance: 24)
            .onEnded { value in
                let horizontal = value.translation.width
                let vertical = value.translation.height
                guard abs(horizontal) > abs(vertical) * 1.4 else { return }
                if drawerOpen {
                    if horizontal < -60 { closeDrawer() }
                } else if horizontal > 70 {
                    openDrawer()
                }
            }
    }
    #endif

    private func splitWorkspace(showsReadAloudToolbar: Bool = false) -> some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            #if os(macOS)
            MacConversationSidebar(
                onNewChat: {
                    macDestination = .chat
                    model.startNewChat()
                },
                onOpenConversation: { conversation in
                    macDestination = .chat
                    Task { await model.openConversation(conversation) }
                },
                onNotes: { macDestination = .notes },
                onOpenFolder: { folder in
                    macDestination = .chat
                    folderToOpen = folder
                },
                onAutomations: { macDestination = .automations },
                onSettings: { openSettings() },
                onToggleSidebar: {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        columnVisibility = columnVisibility == .detailOnly ? .all : .detailOnly
                    }
                },
                activeDestination: macDestination
            )
            .navigationSplitViewColumnWidth(min: 220, ideal: 236, max: 340)
            .toolbar(removing: .sidebarToggle)
            #else
            ConversationDrawer(
                onNewChat: {
                    model.startNewChat()
                },
                onOpenConversation: { conversation in
                    Task { await model.openConversation(conversation) }
                },
                onCollapse: {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        columnVisibility = .detailOnly
                    }
                },
                onNotes: { notesPresented = true },
                onFolders: { foldersPresented = true },
                onAutomations: { automationsPresented = true },
                onSettings: { openSettings() },
                onSearch: { searchPresented = true }
            )
            .navigationSplitViewColumnWidth(min: 220, ideal: 280, max: 400)
            #endif
        } detail: {
            #if os(macOS)
            macWorkspaceDetail
                .overlay(alignment: .topLeading) {
                    if columnVisibility == .detailOnly {
                        macSidebarToggle
                    }
                }
                .toolbar(removing: .sidebarToggle)
            #else
            detailContent(showsFloatingReadAloud: !showsReadAloudToolbar)
                .toolbar {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        if !isBlankConversation {
                            Button {
                                model.startNewChat()
                            } label: {
                                Label("New Chat", systemImage: "plus")
                            }
                        }
                        if model.capabilities.serverConversations {
                            Button {
                                Task { await model.loadConversations() }
                            } label: {
                                Label("Refresh", systemImage: "arrow.clockwise")
                            }
                            .disabled(model.isLoadingConversations)
                        }
                        if columnVisibility == .detailOnly {
                            Button {
                                openSettings()
                            } label: {
                                Label("Settings", systemImage: "gearshape")
                            }
                        }
                    }
                    if showsReadAloudToolbar {
                        readAloudToolbarContent
                    }
                }
            #endif
        }
        .navigationSplitViewStyle(.balanced)
        #if os(macOS)
        .toolbar(removing: .sidebarToggle)
        #endif
        .sheet(isPresented: $settingsPresented) {
            SettingsView()
        }
        .onReceive(NotificationCenter.default.publisher(for: .nuiOpenSettings)) { _ in
            openSettings()
        }
        .onReceive(NotificationCenter.default.publisher(for: .nuiToggleSidebar)) { _ in
            columnVisibility = columnVisibility == .detailOnly ? .all : .detailOnly
        }
        .onReceive(NotificationCenter.default.publisher(for: .nuiFocusSearch)) { _ in
            #if os(iOS)
            searchPresented = true
            #else
            columnVisibility = .all
            #endif
        }
        .task(id: columnVisibility) {
            guard columnVisibility != .detailOnly else { return }
            await pollConversationsWhileVisible()
        }
    }

    /// Pick up conversations created, renamed or deleted on another device
    /// while the sidebar/drawer is on screen. Foreground activation covers the
    /// closed-list case; the model throttles both to one request.
    private func pollConversationsWhileVisible() async {
        await model.refreshConversationsIfNeeded()
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled else { return }
            await model.refreshConversationsIfNeeded()
        }
    }

    #if os(macOS)
    private var macSidebarToggle: some View {
        let sidebarVisible = columnVisibility != .detailOnly
        return Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                columnVisibility = sidebarVisible ? .detailOnly : .all
            }
        } label: {
            Image(systemName: "sidebar.left")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(NuiColors.macSidebarText)
                .frame(width: 38, height: 38)
                .background(NuiColors.macSidebarFill, in: Circle())
                .overlay {
                    Circle()
                        .stroke(NuiColors.borderStrong, lineWidth: 0.5)
                }
        }
        .buttonStyle(.plain)
        .help(sidebarVisible ? "Hide sidebar" : "Show sidebar")
        .accessibilityLabel(sidebarVisible ? "Hide sidebar" : "Show sidebar")
        .accessibilityIdentifier("chat.toggleSidebar")
        // Clear of the traffic lights on the leading edge, matching the
        // Gemini Mac window's floating toggle.
        .padding(.leading, 100)
        .padding(.top, 2)
        .offset(y: -20)
    }

    private var macWorkspaceDetail: some View {
        Group {
            switch macDestination {
            case .chat:
                detailContent()
            case .notes:
                MacNotesWorkspace(
                    topLeadingInset: columnVisibility == .detailOnly ? 44 : 0
                )
            case .automations:
                MacAutomationsWorkspace(
                    topLeadingInset: columnVisibility == .detailOnly ? 44 : 0
                ) { conversationID in
                    macDestination = .chat
                    Task { await model.openConversation(id: conversationID) }
                }
            }
        }
    }
    #endif

    private func detailContent(
        customHeader: Bool = false,
        showsFloatingReadAloud: Bool = true
    ) -> some View {
        #if os(iOS)
        ChatDetailView(
            showsCustomChatHeader: customHeader,
            showsFloatingReadAloud: showsFloatingReadAloud,
            onOpenDrawer: customHeader ? { openDrawer() } : nil,
            onShowGatewayDecisions: customHeader ? { gatewayDecisionsPresented = true } : nil
        )
        #else
        ChatDetailView()
        #endif
    }

    #if os(iOS)
    /// On iPhone Duo the system moves toolbar items into its vertical tray.
    /// `.bottomBar` lands in the lower section of that tray, so playback
    /// controls sit beside the system actions instead of over the chat.
    @ToolbarContentBuilder
    private var readAloudToolbarContent: some ToolbarContent {
        if model.readAloud.isActive {
            ToolbarItem(placement: .bottomBar) {
                Button {
                    if model.readAloud.isPaused {
                        model.readAloud.resume()
                    } else {
                        model.readAloud.pause()
                    }
                } label: {
                    Label(
                        model.readAloud.isPaused ? "Resume reading" : "Pause reading",
                        systemImage: model.readAloud.isPaused ? "play.fill" : "pause.fill"
                    )
                }
                .accessibilityIdentifier("readAloud.pause")
            }
            ToolbarItem(placement: .bottomBar) {
                Button {
                    model.readAloud.stop()
                } label: {
                    Label("Stop reading", systemImage: "xmark")
                }
                .accessibilityIdentifier("readAloud.stop")
            }
        }
    }
    #endif
}

private struct ChatDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var bottomInset: CGFloat = 96
    /// While the bottom overlay swaps between composer and voice dock, the
    /// transcript's bottom inset follows on the same spring so text never
    /// jumps underneath the morphing dock.
    @State private var bottomInsetTransitionDeadline: Date?
    /// Measured keyboard overlap including the predictive suggestion bar. The
    /// bar appears and disappears independently of the keys, and SwiftUI does
    /// not always re-run its keyboard avoidance when that height changes.
    /// Always zero on macOS.
    @State private var keyboardOverlap: CGFloat = 0
    @State private var sendFlightOverlay: SendFlightOverlay?
    @State private var sendFlightDeadline: Task<Void, Never>?
    /// OpenCode's Jump to latest: shown once the reader scrolls away from the
    /// transcript's bottom.
    @State private var showsJumpToLatest = false
    /// Incremented by Jump to latest; the transcript answers with one glide
    /// to the end.
    @State private var jumpToLatestRequest = 0
    #if DEBUG && os(iOS)
    /// The Split View keyboard regression harness posts once per appearance.
    @State private var postedKeyboardSplitDemo = false
    #endif
    @State private var transcriptFrame: CGRect = .zero
    var showsCustomChatHeader: Bool = false
    var showsFloatingReadAloud: Bool = true
    var onOpenDrawer: (() -> Void)?
    var onShowGatewayDecisions: (() -> Void)?

    private static let customHeaderHeight: CGFloat = 52
    /// Desktop reading width. Kept generous so the transcript uses the detail
    /// pane instead of floating as a narrow island on wide displays.
    private static let desktopContentMaxWidth: CGFloat = 1200

    private var contentMaxWidth: CGFloat {
        #if os(macOS)
        Self.desktopContentMaxWidth
        #else
        760
        #endif
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                if let error = model.errorMessage {
                    ChatErrorCard(message: error) {
                        model.dismissError()
                    }
                    .padding(.horizontal, NuiSpacing.md)
                    .padding(
                        .top,
                        showsCustomChatHeader
                            ? Self.customHeaderHeight + 8
                            : NuiSpacing.md
                    )
                    .padding(.bottom, NuiSpacing.xs)
                    .frame(maxWidth: contentMaxWidth)
                    .frame(maxWidth: .infinity)
                }

                if model.isLoadingChat {
                    VStack(spacing: NuiSpacing.sm) {
                        ProgressView()
                        Text("Loading conversation…")
                            .font(NuiTypography.callout)
                            .foregroundStyle(NuiColors.textMuted)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let chat = model.chat {
                    ChatTranscript(
                        chat: chat,
                        bottomInset: bottomInset + keyboardOverlap,
                        customHeaderHeight: showsCustomChatHeader ? Self.customHeaderHeight : 0,
                        maxContentWidth: contentMaxWidth,
                        isStreaming: model.isStreaming,
                        sendFlight: model.sendFlight,
                        chatScrollRequest: model.chatScrollRequest,
                        flightMessageID: sendFlightOverlay?.messageID,
                        showsJumpToLatest: $showsJumpToLatest,
                        jumpToLatestRequest: jumpToLatestRequest
                    )
                    .onPreferenceChange(ChatFlightBubbleFrameKey.self) { value in
                        landSendFlight(for: value.messageID, at: value.frame)
                    }
                    .background {
                        GeometryReader { geometry in
                            Color.clear.preference(
                                key: ChatTranscriptFrameKey.self,
                                value: geometry.frame(in: .global)
                            )
                        }
                    }
                    .onPreferenceChange(ChatTranscriptFrameKey.self) { frame in
                        transcriptFrame = frame
                    }
                } else {
                    ChatEmptyState(bottomInset: bottomInset + keyboardOverlap)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            bottomOverlay
                #if os(iOS)
                .padding(.bottom, keyboardOverlap)
                #endif
                .frame(maxWidth: contentMaxWidth)
                .frame(maxWidth: .infinity)
        }
        .coordinateSpace(name: DictationCoordinateSpace.name)
        #if os(iOS)
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .onReceive(
            NotificationCenter.default.publisher(
                for: UIResponder.keyboardWillChangeFrameNotification
            )
        ) { notification in
            updateKeyboardOverlap(from: notification)
        }
        #endif
        .overlay(alignment: .top) {
            VStack(spacing: 0) {
                if showsCustomChatHeader {
                    customChatHeader
                }
                RealtimeMinimizedPill()
                    .padding(.horizontal, 16)
                    .padding(.top, showsCustomChatHeader ? 8 : 4)
            }
        }
        .overlay {
            if let overlay = sendFlightOverlay {
                SendFlightOverlayView(overlay: overlay)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .onChange(of: model.sendFlight) { _, flight in
            if let flight {
                beginSendFlight(flight)
            } else {
                sendFlightDeadline?.cancel()
                sendFlightDeadline = nil
                sendFlightOverlay = nil
            }
        }
        .onAppear {
            if let flight = model.sendFlight {
                beginSendFlight(flight)
            }
        }
        .onDisappear {
            sendFlightDeadline?.cancel()
            sendFlightDeadline = nil
            if let sequence = sendFlightOverlay?.sequence {
                model.finishSendFlight(sequence)
            }
            sendFlightOverlay = nil
        }
        #if DEBUG && os(iOS)
        .task {
            guard !postedKeyboardSplitDemo,
                  ProcessInfo.processInfo.arguments.contains("--keyboard-split-demo")
            else { return }
            postedKeyboardSplitDemo = true
            await postKeyboardSplitDemoFrames()
        }
        #endif
        .background(NuiColors.windowBackground)
        #if os(iOS)
        // The transcript is the only conversation chrome: no title, and a
        // transparent bar so scrolled text stays visible underneath it.
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        #endif
    }

    /// Starts the composer-to-transcript flight for a fresh user message.
    /// Reduce Motion and image-only sends skip the bubble animation; the
    /// transcript still scrolls to the sent message. Sends with both text and
    /// attachments fly the text bubble while the transcript scrolls the text to
    /// the top, leaving the image/file stack above the viewport.
    ///
    /// The flight itself is the OpenCode signature: the landed bubble, already
    /// at its final size, travels from the composer's words to its resting
    /// place on a critically damped spring. The transcript scrolls on the same
    /// clock, so the list and the bubble are one motion.
    private func beginSendFlight(_ flight: ChatSendFlight) {
        sendFlightDeadline?.cancel()
        sendFlightDeadline = nil
        let slowmo = sendFlightSlowmo
        guard Date().timeIntervalSince(flight.sentAt) < 3,
              flight.hasSource,
              !reduceMotionEnabled,
              let message = model.chat?.messages.first(where: { $0.id == flight.messageID }),
              !message.content.isEmpty
        else {
            // Still hold the flight signal long enough for the transcript to
            // scroll the new turn into place; only the bubble animation is
            // skipped.
            sendFlightOverlay = nil
            sendFlightDeadline = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(60 * slowmo))
                guard !Task.isCancelled else { return }
                finishSendFlight(flight.sequence)
            }
            return
        }
        sendFlightOverlay = SendFlightOverlay(
            sequence: flight.sequence,
            messageID: flight.messageID,
            content: message.content,
            sourceFrame: flight.sourceFrame,
            destinationFrame: .zero,
            startedAt: nil,
            slowmo: slowmo
        )
        // Safety net: a row that never reports its frame still resolves.
        sendFlightDeadline = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1200 * slowmo))
            guard !Task.isCancelled else { return }
            finishSendFlight(flight.sequence)
        }
    }

    /// The transcript reports the sent bubble's global frame once the new row
    /// is on screen. Its width, height and trailing position are stable while
    /// the list scrolls, so only the frame's vertical origin is replaced with
    /// the turn's final top-parked spot. Starting the spring only after the
    /// first frame arrives keeps the composer's words in place until the row
    /// exists, then the flight and the scroll leave together.
    private func landSendFlight(for messageID: String, at frame: CGRect) {
        guard var overlay = sendFlightOverlay,
              overlay.messageID == messageID,
              frame.width > 0,
              frame.height > 0
        else { return }
        var destination = frame
        guard transcriptFrame.width > 0, transcriptFrame.height > 0 else {
            return
        }
        destination.origin.y = transcriptFrame.minY
            + (showsCustomChatHeader ? Self.customHeaderHeight : 0)
            + chatUserBubbleSpacing
        let isFirstLanding = overlay.startedAt == nil
        guard isFirstLanding
            || !overlay.destinationFrame.approximatelyEquals(destination)
        else { return }
        overlay.destinationFrame = destination
        if isFirstLanding {
            overlay.startedAt = Date()
        }
        sendFlightOverlay = overlay
        guard isFirstLanding else { return }
        let sequence = overlay.sequence
        let slowmo = overlay.slowmo
        sendFlightDeadline?.cancel()
        sendFlightDeadline = Task { @MainActor in
            // The critical spring is visually at rest by 0.55 s; the scroll
            // shares the same clock.
            try? await Task.sleep(for: .milliseconds(560 * slowmo))
            guard !Task.isCancelled else { return }
            finishSendFlight(sequence)
        }
    }

    /// `NUI_SEND_FLIGHT_SLOWMO=4` (DEBUG) lets a simulator recording inspect
    /// the flight frame by frame. Release builds always run at 1×.
    private var sendFlightSlowmo: Double {
        #if DEBUG
        max(
            1,
            Double(
                ProcessInfo.processInfo.environment["NUI_SEND_FLIGHT_SLOWMO"]
                    ?? ""
            ) ?? 1
        )
        #else
        1
        #endif
    }

    private func finishSendFlight(_ sequence: Int) {
        sendFlightDeadline?.cancel()
        sendFlightDeadline = nil
        if sendFlightOverlay?.sequence == sequence {
            sendFlightOverlay = nil
        }
        model.finishSendFlight(sequence)
    }

    #if os(iOS)
    /// Tracks the keyboard directly instead of relying on SwiftUI's safe-area
    /// inset. The predictive suggestion bar changes the keyboard height after
    /// a paste, and the composer must follow that second change too.
    ///
    /// Keyboard frames are in screen space and, in Split View, arrive for the
    /// other app's keyboard too. Only a keyboard belonging to this app, docked
    /// to this scene's window, moves the composer. Teardown, floating, and
    /// other-display frames leave it at the bottom, so interacting with another
    /// app cannot push the composer to the top of the screen.
    private func updateKeyboardOverlap(from notification: Notification) {
        guard let endFrame = notification.userInfo?[
            UIResponder.keyboardFrameEndUserInfoKey
        ] as? CGRect else { return }
        guard let window = keyboardWindow(for: notification) else { return }
        let isLocal = notification.userInfo?[
            UIResponder.keyboardIsLocalUserInfoKey
        ] as? Bool ?? true
        let frameInWindow = window.convert(endFrame, from: nil)
        guard let overlap = KeyboardOverlap.composerInset(
            keyboardFrame: frameInWindow,
            windowBounds: window.bounds,
            safeAreaBottom: window.safeAreaInsets.bottom,
            isLocal: isLocal
        ) else { return }
        withAnimation(NuiMotion.keyboard(from: notification)) {
            keyboardOverlap = overlap
        }
    }

    #if DEBUG
    /// Posts the frames a Split View keyboard can send to this scene: another
    /// app's full-screen frame, another app's docked frame, a stale top-anchored
    /// frame, and an empty teardown. The UI regression harness proves none of
    /// them move the composer. Only runs when the test passes
    /// `--keyboard-split-demo`.
    private func postKeyboardSplitDemoFrames() async {
        try? await Task.sleep(for: .seconds(2))
        guard let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .flatMap(\.windows)
            .first,
            let screen = window.windowScene?.screen
        else { return }
        let fullScreen = window.convert(
            CGRect(origin: .zero, size: window.bounds.size),
            to: nil
        )
        let docked = window.convert(
            CGRect(
                x: 0,
                y: window.bounds.height - 340,
                width: window.bounds.width,
                height: 340
            ),
            to: nil
        )
        let frames: [(frame: CGRect, isLocal: Bool)] = [
            (fullScreen, false),
            (docked, false),
            (fullScreen, true),
            (.zero, true),
        ]
        for entry in frames {
            NotificationCenter.default.post(
                name: UIResponder.keyboardWillChangeFrameNotification,
                object: screen,
                userInfo: [
                    UIResponder.keyboardFrameEndUserInfoKey: entry.frame,
                    UIResponder.keyboardIsLocalUserInfoKey: entry.isLocal,
                    UIResponder.keyboardAnimationDurationUserInfoKey: 0.05,
                ]
            )
            try? await Task.sleep(for: .milliseconds(250))
        }
    }
    #endif

    /// The window showing the scene that received the keyboard event. The
    /// notification names the screen it belongs to, and the Duo has two; a
    /// frame from the other display must not be converted into this window's
    /// space.
    private func keyboardWindow(for notification: Notification) -> UIWindow? {
        let scenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
        let notifiedScreen = notification.object as? UIScreen
        let matching = scenes.filter { scene in
            notifiedScreen == nil || scene.screen === notifiedScreen
        }
        guard !matching.isEmpty else { return nil }
        let scene = matching.first { $0.activationState == .foregroundActive }
            ?? matching.first { $0.activationState == .foregroundInactive }
            ?? matching[0]
        return scene.windows.first(where: \.isKeyWindow) ?? scene.windows.first
    }
    #endif

    private var reduceMotionEnabled: Bool {
        #if os(iOS)
        UIAccessibility.isReduceMotionEnabled
        #else
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        #endif
    }

    private var customChatHeader: some View {
        HStack(spacing: 12) {
            HStack(spacing: 12) {
                headerButton(
                    symbol: "line.3.horizontal",
                    label: "Open conversations",
                    identifier: "chat.openDrawer"
                ) {
                    onOpenDrawer?()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 12) {
                if !model.gatewayDecisions.isEmpty {
                    headerButton(
                        symbol: "checkmark.shield",
                        label: "Gateway decisions"
                    ) {
                        onShowGatewayDecisions?()
                    }
                }
                if !(model.chat?.messages.isEmpty ?? true) {
                    headerButton(
                        symbol: "plus",
                        label: "New chat",
                        identifier: "chat.newChat"
                    ) {
                        model.startNewChat()
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .frame(height: Self.customHeaderHeight)
    }

    private func headerButton(
        symbol: String,
        label: String,
        identifier: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(NuiColors.text)
                .frame(width: 36, height: 36)
                // Native toolbar buttons get Liquid Glass on iOS 26+; the
                // floating header's buttons use the same material so the slab
                // iPhone and the Duo's native toolbar read as one app.
                .modifier(NuiGlassCircleModifier())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier ?? "")
    }

    /// The composer and its cards float over the transcript, which scrolls
    /// underneath them. A soft gradient keeps text legible where they meet.
    private var bottomOverlay: some View {
        VStack(spacing: 6) {
            if let approval = model.pendingApproval {
                ToolApprovalView(approval: approval)
            }
            if let ask = model.pendingAskUser,
               let question = model.currentAskQuestion {
                AskUserView(ask: ask, question: question)
            }
            if let consent = model.pendingMCPConsent {
                MCPConsentView(consent: consent)
            }
            if let queued = model.queuedMessage {
                QueuedChatMessageView(queued: queued)
            }
            // The composer and the voice dock share one bottom-anchored slot
            // so the outgoing view lifts/fades while the dot field blooms in
            // from the bottom center, without either one pushing the other.
            ZStack(alignment: .bottom) {
                if model.isHandsFreeVoiceActive {
                    VoiceDockView()
                        .transition(voiceDockTransition)
                } else if model.isRealtimeDockVisible {
                    RealtimeVoiceDockView()
                        .transition(voiceDockTransition)
                } else {
                    ChatComposer()
                        .transition(composerModeTransition)
                }
            }
            .frame(maxWidth: .infinity)
            .animation(
                NuiMotion.composerMorph(reduceMotion: reduceMotion),
                value: model.voiceDockModeKey
            )
        }
        .background {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: ChatComposerHeightKey.self,
                    value: proxy.size.height
                )
            }
        }
        .onPreferenceChange(ChatComposerHeightKey.self) { height in
            let next = height + NuiSpacing.sm
            if let deadline = bottomInsetTransitionDeadline, Date() < deadline {
                withAnimation(NuiMotion.composerMorph(reduceMotion: reduceMotion)) {
                    bottomInset = next
                }
            } else {
                bottomInset = next
            }
        }
        .onChange(of: model.voiceDockModeKey) { _, _ in
            bottomInsetTransitionDeadline = Date().addingTimeInterval(0.6)
        }
        // OpenCode's Jump to latest floats at the composer's trailing corner
        // without changing the transcript's insets: its 44 pt target stands
        // 6 pt above the composer, with the 34 pt glass circle centered in it.
        // A client tool card holds the composer's place, as in OpenCode, so
        // the jump steps aside rather than floating over it.
        .overlay(alignment: .topTrailing) {
            ChatJumpToLatestButton(isShown: showsJumpToLatestControl) {
                showsJumpToLatest = false
                jumpToLatestRequest += 1
            }
            .padding(.trailing, 5)
            .offset(y: -(44 + 6))
        }
        .overlay(alignment: .topLeading) {
            if showsFloatingReadAloud, model.readAloud.isActive {
                ReadAloudFloatingControls(speaker: model.readAloud)
                    .padding(.leading, 5)
                    .offset(y: -(44 + 6))
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .scale(scale: 0.72, anchor: .bottomLeading)
                                .combined(with: .opacity)
                    )
            }
        }
        .animation(
            reduceMotion
                ? .easeOut(duration: 0.12)
                : .spring(response: 0.26, dampingFraction: 0.82),
            value: model.readAloud.isActive
        )
    }

    private var showsJumpToLatestControl: Bool {
        showsJumpToLatest
            && !(model.chat?.messages.isEmpty ?? true)
            && model.pendingApproval == nil
            && model.pendingAskUser == nil
            && model.pendingMCPConsent == nil
    }

    /// Option A "Morphing Glass": the composer lifts toward the dock and
    /// fades out as voice mode opens, and settles back in when it closes.
    private var composerModeTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .modifier(
            active: VoiceModeSlotModifier(opacity: 0, scale: 0.94, offsetY: 14),
            identity: VoiceModeSlotModifier(opacity: 1, scale: 1, offsetY: 0)
        )
    }

    /// The voice dock fades up from the bottom edge while its dot field
    /// blooms horizontally from the center (handled inside `NuiVoiceDock`).
    private var voiceDockTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .modifier(
            active: VoiceModeSlotModifier(opacity: 0, scale: 1, offsetY: 8),
            identity: VoiceModeSlotModifier(opacity: 1, scale: 1, offsetY: 0)
        )
    }
}

private struct VoiceModeSlotModifier: ViewModifier {
    let opacity: Double
    let scale: CGFloat
    let offsetY: CGFloat

    func body(content: Content) -> some View {
        content
            .opacity(opacity)
            .scaleEffect(scale, anchor: .bottom)
            .offset(y: offsetY)
    }
}

private extension AppModel {
    /// Changes whenever the bottom overlay swaps between composer, standard
    /// voice and Realtime voice.
    var voiceDockModeKey: String {
        if isHandsFreeVoiceActive { return "standard" }
        if isRealtimeDockVisible { return "realtime" }
        return "composer"
    }
}

private struct ChatComposerHeightKey: PreferenceKey {
    static var defaultValue: CGFloat { 0 }
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct ToolApprovalView: View {
    @Environment(AppModel.self) private var model
    let approval: SocketToolApproval

    var body: some View {
        VStack(alignment: .leading, spacing: NuiSpacing.sm) {
            Label("Tool approval required", systemImage: "hand.raised")
                .font(NuiTypography.heading)
            Text(approval.name)
                .font(NuiTypography.caption.weight(.semibold))
                .foregroundStyle(NuiColors.accentText)
            Text(approval.arguments)
                .font(NuiTypography.mono)
                .textSelection(.enabled)
                .lineLimit(6)
            HStack {
                Button("Allow") { model.resolveToolApproval(approve: true) }
                    .buttonStyle(NuiPrimaryButtonStyle())
                Button("Deny") { model.resolveToolApproval(approve: false) }
                    .buttonStyle(NuiSecondaryButtonStyle())
            }
        }
        .nuiCard()
        .padding(.horizontal, NuiSpacing.md)
    }
}

private struct AskUserView: View {
    @Environment(AppModel.self) private var model
    let ask: SocketAskUser
    let question: SocketAskUserQuestion
    @State private var otherText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: NuiSpacing.sm) {
            HStack {
                if !question.header.isEmpty {
                    Text(question.header)
                        .font(NuiTypography.caption.weight(.semibold))
                        .foregroundStyle(NuiColors.accentText)
                }
                Spacer()
                Text("\(model.askQuestionIndex + 1) of \(ask.questions.count)")
                    .font(NuiTypography.caption)
                    .foregroundStyle(NuiColors.textFaint)
            }
            Text(question.question)
                .font(NuiTypography.heading)
            ForEach(Array(question.options.enumerated()), id: \.offset) { _, option in
                let selected = model.askAnswers[question.id] == option
                Button {
                    model.selectAskOption(option)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(option.label)
                                .font(NuiTypography.body.weight(.semibold))
                            if !option.description.isEmpty {
                                Text(option.description)
                                    .font(NuiTypography.caption)
                                    .foregroundStyle(NuiColors.textMuted)
                            }
                        }
                        Spacer()
                        if selected {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(NuiColors.accentText)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(NuiSpacing.sm)
                    .background(
                        selected ? NuiColors.accentSoft : NuiColors.surfaceMuted,
                        in: RoundedRectangle(cornerRadius: NuiRadius.md)
                    )
                }
                .buttonStyle(.plain)
            }
            if ask.allowOther {
                TextField("Other answer", text: $otherText)
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: otherText) {
                        model.setAskOther(otherText)
                    }
            }
            HStack {
                if model.askQuestionIndex > 0 {
                    Button("Previous") { model.previousAskQuestion() }
                        .buttonStyle(NuiSecondaryButtonStyle())
                }
                Spacer()
                Button("Cancel") { model.submitAskUser(cancelled: true) }
                    .foregroundStyle(NuiColors.textMuted)
                if model.askQuestionIndex + 1 < ask.questions.count {
                    Button("Next") { model.nextAskQuestion() }
                        .buttonStyle(NuiPrimaryButtonStyle())
                } else {
                    Button("Submit") { model.submitAskUser() }
                        .buttonStyle(NuiPrimaryButtonStyle())
                }
            }
        }
        .nuiCard()
        .padding(.horizontal, NuiSpacing.md)
        .onChange(of: model.askQuestionIndex) {
            otherText = model.currentAskQuestion.flatMap {
                model.askOtherAnswers[$0.id]
            } ?? ""
        }
    }
}

private struct QueuedChatMessageView: View {
    @Environment(AppModel.self) private var model
    let queued: QueuedChatMessage

    var body: some View {
        HStack(spacing: NuiSpacing.sm) {
            Image(systemName: "clock")
                .foregroundStyle(NuiColors.accentText)
            VStack(alignment: .leading, spacing: 2) {
                Text("Queued")
                    .font(NuiTypography.caption.weight(.semibold))
                    .foregroundStyle(NuiColors.textMuted)
                Text(queued.content.isEmpty ? "Attachment" : queued.content)
                    .font(NuiTypography.callout)
                    .lineLimit(2)
            }
            Spacer()
            Button("Send now") { model.sendQueuedMessageNow() }
                .font(NuiTypography.caption.weight(.semibold))
                .accessibilityIdentifier("chat.queueSendNow")
            Button("Edit") { model.editQueuedMessage() }
                .font(NuiTypography.caption)
            Button {
                model.discardQueuedMessage()
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Delete queued message")
        }
        .padding(.horizontal, NuiSpacing.md)
        .padding(.vertical, NuiSpacing.xs)
        .background(NuiColors.surface)
    }
}

private struct MCPConsentView: View {
    @Environment(AppModel.self) private var model
    let consent: DirectMCPConsentRequest

    var body: some View {
        VStack(alignment: .leading, spacing: NuiSpacing.sm) {
            Label("MCP tool permission", systemImage: "wrench.and.screwdriver")
                .font(NuiTypography.heading)
            Text(consent.serverName)
                .font(NuiTypography.caption.weight(.semibold))
                .foregroundStyle(NuiColors.accentText)
            Text(consent.remoteName)
                .font(NuiTypography.body.weight(.semibold))
                .accessibilityIdentifier("mcp.consent.tool")
            Text(argumentText)
                .font(NuiTypography.mono)
                .textSelection(.enabled)
                .lineLimit(6)
            HStack {
                Button("Allow") { model.resolveMCPConsent(approve: true) }
                    .buttonStyle(NuiPrimaryButtonStyle())
                    .accessibilityIdentifier("mcp.consent.allow")
                Button("Deny") { model.resolveMCPConsent(approve: false) }
                    .buttonStyle(NuiSecondaryButtonStyle())
                    .accessibilityIdentifier("mcp.consent.deny")
            }
        }
        .nuiCard()
        .padding(.horizontal, NuiSpacing.md)
    }

    private var argumentText: String {
        guard let data = try? JSONEncoder.nui.encode(consent.call.arguments) else {
            return "{}"
        }
        return String(decoding: data, as: UTF8.self)
    }
}

private struct ChatTranscript: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let chat: ChatSnapshot
    var bottomInset: CGFloat = 0
    var customHeaderHeight: CGFloat = 0
    var maxContentWidth: CGFloat = 760
    var isStreaming: Bool = false
    var sendFlight: ChatSendFlight?
    var chatScrollRequest: ChatScrollRequest?
    var flightMessageID: String?
    @Binding var showsJumpToLatest: Bool
    var jumpToLatestRequest: Int = 0

    private static let bottomAnchor = "chat-bottom-anchor"
    private static let scrollSpace = "chat-transcript-scroll"
    private static let contentSpace = "chat-transcript-content"
    /// Coming to rest within this of the end is the bottom; the button hides.
    private static let jumpAtBottomDistance: CGFloat = 1

    @State private var contentHeight: CGFloat = 0
    @State private var viewportHeight: CGFloat = 0
    @State private var lastAssistantHeight: CGFloat = 0
    @State private var followsOpening = false
    @State private var openingDeadline: Task<Void, Never>?
    @State private var flightReady = false
    @State private var didPositionStreaming = false
    @State private var anchoredUserMessageID: String?
    @State private var userAttachmentHeights: [String: CGFloat] = [:]
    @State private var userTextHeights: [String: CGFloat] = [:]
    @State private var userMetrics: [String: ChatUserMessageMetrics] = [:]
    /// Per-frame scroll bookkeeping for Jump to latest. A plain reference
    /// type, so following a drag doesn't invalidate the transcript each frame.
    @State private var jumpTracking = ChatJumpTracking()
    @State private var lastJumpRequest = 0

    private var topChromeHeight: CGFloat {
        customHeaderHeight
    }

    private var lastAssistantID: String? {
        chat.messages.last(where: { $0.role == "assistant" })?.id
    }

    private var lastUserID: String? {
        chat.messages.last(where: { $0.role == "user" })?.id
    }

    /// When a turn is live (or finished but still the transcript's active
    /// turn), reserve enough room after the assistant row that the user's
    /// message can always sit at the top. The spacer shrinks as the answer
    /// grows, so a long reply leaves no dead space and a short one still
    /// allows the top-park.
    private var turnBottomSpacer: CGFloat {
        guard let anchoredUserMessageID, anchoredUserMessageID == lastUserID else {
            return 0
        }
        return max(
            0,
            viewportHeight - bottomInset - lastAssistantHeight - NuiSpacing.lg
        )
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: NuiSpacing.lg) {
                    if topChromeHeight > 0 {
                        Color.clear
                            .frame(height: topChromeHeight)
                    }
                    ForEach(chat.messages) { message in
                        MessageView(
                            message: message,
                            isLastAssistant: message.id == lastAssistantID,
                            hidesForSendFlight: message.id == flightMessageID,
                            reportsSendFlightFrame: flightReady && message.id == flightMessageID,
                            textScrollAnchorOffset: textScrollAnchorOffset(for: message)
                        )
                        .padding(.top, rowTopPadding(for: message))
                        .id(message.id)
                        .background {
                            if message.id == lastAssistantID {
                                GeometryReader { geometry in
                                    Color.clear.preference(
                                        key: ChatAssistantTurnHeightKey.self,
                                        value: geometry.size.height
                                    )
                                }
                            }
                        }
                    }
                    if turnBottomSpacer > 0 {
                        Color.clear
                            .frame(height: turnBottomSpacer)
                    }
                    if bottomInset > 0 {
                        Color.clear
                            .frame(height: bottomInset)
                            .id(Self.bottomAnchor)
                            .background {
                                GeometryReader { geometry in
                                    let scrollFrame = geometry
                                        .frame(in: .named(Self.scrollSpace))
                                    let contentFrame = geometry
                                        .frame(in: .named(Self.contentSpace))
                                    Color.clear.preference(
                                        key: ChatBottomAnchorFramesKey.self,
                                        value: ChatBottomAnchorFrames(
                                            scrollY: scrollFrame.maxY,
                                            contentY: contentFrame.maxY
                                        )
                                    )
                                }
                            }
                    }
                }
                .frame(maxWidth: maxContentWidth, alignment: .leading)
                .padding(NuiSpacing.lg)
                .frame(maxWidth: .infinity)
                .coordinateSpace(name: Self.contentSpace)
                .background {
                    GeometryReader { geometry in
                        Color.clear.preference(
                            key: ChatContentHeightKey.self,
                            value: geometry.size.height
                        )
                    }
                }
            }
            .background {
                GeometryReader { geometry in
                    Color.clear.preference(
                        key: ChatViewportHeightKey.self,
                        value: geometry.size.height
                    )
                }
            }
            .coordinateSpace(name: Self.scrollSpace)
            .scrollDismissesKeyboard(.immediately)
            .modifier(ChatScrollGeometryObserver { snapshot in
                noteScrollGeometry(snapshot)
            })
            .onPreferenceChange(ChatContentHeightKey.self) { contentHeight = $0 }
            .onPreferenceChange(ChatViewportHeightKey.self) { viewportHeight = $0 }
            .onPreferenceChange(ChatBottomAnchorFramesKey.self) { noteBottomAnchor($0) }
            .onPreferenceChange(ChatAssistantTurnHeightKey.self) { lastAssistantHeight = $0 }
            .onPreferenceChange(ChatUserAttachmentsHeightKey.self) { values in
                userAttachmentHeights = values
                updateUserMetrics()
            }
            .onPreferenceChange(ChatUserTextHeightKey.self) { values in
                userTextHeights = values
                updateUserMetrics()
            }
            .onAppear {
                resetJumpToLatest()
                beginOpening()
                if isStreaming {
                    positionStreamingTurn(proxy)
                } else {
                    scrollToBottom(proxy)
                }
            }
            .onDisappear {
                openingDeadline?.cancel()
                resetJumpToLatest()
            }
            .onChange(of: contentHeight) {
                guard followsOpening else { return }
                scrollToBottom(proxy)
            }
            .onChange(of: viewportHeight) {
                if isStreaming, !didPositionStreaming {
                    positionStreamingTurn(proxy)
                } else if followsOpening {
                    scrollToBottom(proxy)
                }
                // The keyboard, rotation or a window resize moves the list
                // without the reader's hand.
                jumpTracking.suppress(until: Date().addingTimeInterval(0.35))
                refreshJumpToLatest()
            }
            .onChange(of: lastAssistantHeight) {
                if isStreaming, !didPositionStreaming {
                    positionStreamingTurn(proxy)
                }
            }
            .onChange(of: isStreaming) { _, streaming in
                guard streaming else { return }
                followsOpening = false
                openingDeadline?.cancel()
                openingDeadline = nil
            }
            .onChange(of: chat.conversationID) {
                // A local chat adopts its server id mid-turn; don't re-anchor
                // the transcript while the send or voice turn is in flight.
                guard sendFlight == nil, !isStreaming else { return }
                if let request = chatScrollRequest,
                   Date().timeIntervalSince(request.sentAt) < 4,
                   chat.messages.contains(where: {
                       $0.id == request.messageID && $0.role == "user"
                   }) {
                    return
                }
                contentHeight = 0
                didPositionStreaming = false
                anchoredUserMessageID = nil
                resetJumpToLatest()
                beginOpening()
                scrollToBottom(proxy)
            }
            .onChange(of: jumpToLatestRequest) { _, request in
                guard request != lastJumpRequest else { return }
                lastJumpRequest = request
                jumpToLatest(proxy)
            }
            .onChange(of: sendFlight?.sequence) { _, sequence in
                guard sequence != nil else { return }
                // The send owns the transcript's position.
                showsJumpToLatest = false
                jumpTracking.upwardTravel = 0
                jumpTracking.suppress(until: Date().addingTimeInterval(0.85))
            }
            .task(id: chatScrollRequest?.sequence) {
                guard let request = chatScrollRequest,
                      Date().timeIntervalSince(request.sentAt) < 4,
                      let message = chat.messages.first(where: {
                          $0.id == request.messageID && $0.role == "user"
                      })
                else { return }
                showsJumpToLatest = false
                followsOpening = false
                openingDeadline?.cancel()
                openingDeadline = nil
                didPositionStreaming = true
                jumpTracking.upwardTravel = 0
                jumpTracking.suppress(until: Date().addingTimeInterval(0.85))
                anchoredUserMessageID = request.messageID
                lastAssistantHeight = 0
                await Task.yield()
                try? await Task.sleep(for: .milliseconds(30))
                guard !Task.isCancelled else { return }
                if reduceMotion {
                    scrollToUserMessage(message, proxy: proxy)
                } else {
                    withAnimation(.spring(duration: 0.5, bounce: 0)) {
                        scrollToUserMessage(message, proxy: proxy)
                    }
                }
            }
            .task(id: sendFlight?.sequence) {
                guard let sendFlight else {
                    flightReady = false
                    return
                }
                guard Date().timeIntervalSince(sendFlight.sentAt) < 3,
                      let message = chat.messages.first(where: { $0.id == sendFlight.messageID })
                else { return }
                // A user send owns the position now; opening may not fight it.
                followsOpening = false
                openingDeadline?.cancel()
                openingDeadline = nil
                flightReady = false
                anchoredUserMessageID = sendFlight.messageID
                await Task.yield()
                if hasAttachments(message), !message.content.isEmpty {
                    // The attachment thumbnail can finish its first layout a
                    // frame or two after the row is inserted. Wait for the
                    // metrics so the text, not the image, becomes the anchor.
                    for _ in 0..<8 {
                        if userMetrics[message.id] != nil {
                            break
                        }
                        try? await Task.sleep(for: .milliseconds(16))
                    }
                }
                guard !Task.isCancelled else { return }
                // The send owns the position now, not the mid-stream opener.
                didPositionStreaming = true
                // The new assistant row is empty, so the turn spacer can be
                // its full height from the first frame; the old turn's height
                // must not make the top-park unreachable.
                lastAssistantHeight = 0
                // Expose the bubble's frame now: the flight aims at the
                // turn's final top-parked spot, and the transcript glides to
                // that spot on the same spring. The row stays hidden, so the
                // only bubble on screen is the flying copy.
                flightReady = true
                if reduceMotion {
                    scrollToUserMessage(message, proxy: proxy)
                } else {
                    withAnimation(
                        .spring(
                            duration: 0.5 * sendFlightSlowmo,
                            bounce: 0
                        )
                    ) {
                        scrollToUserMessage(message, proxy: proxy)
                    }
                }
            }
        }
    }

    /// A conversation opened mid-turn starts at the user message, not the
    /// bottom or the top of the answer.
    private func positionStreamingTurn(_ proxy: ScrollViewProxy) {
        guard viewportHeight > 0,
              lastAssistantHeight > 0,
              let lastUser = chat.messages.last(where: { $0.role == "user" })
        else { return }
        anchoredUserMessageID = lastUser.id
        didPositionStreaming = true
        Task { @MainActor in
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(30))
            guard !Task.isCancelled else { return }
            scrollToUserMessage(lastUser, proxy: proxy)
        }
    }

    private func updateUserMetrics() {
        guard let id = anchoredUserMessageID ?? sendFlight?.messageID else { return }
        let attachmentHeight = userAttachmentHeights[id] ?? 0
        let textHeight = userTextHeights[id] ?? 0
        guard textHeight > 0 else { return }
        let spacing = attachmentHeight > 0 ? chatUserBubbleSpacing : 0
        let metrics = ChatUserMessageMetrics(
            textOffset: attachmentHeight + spacing
        )
        guard userMetrics[id] != metrics else { return }
        userMetrics[id] = metrics
    }

    /// Sends with attachments scroll the text bubble to the top and let the
    /// image/file stack sit above the viewport. Text-only messages keep the
    /// original row-top anchor.
    private func scrollToUserMessage(_ message: ChatMessage, proxy: ScrollViewProxy) {
        let inset = topChromeHeight + chatUserBubbleSpacing
        if hasAttachments(message),
           !message.content.isEmpty,
           let metrics = userMetrics[message.id],
           metrics.textOffset > inset {
            let anchor = ChatUserTextScrollAnchor.id(for: message.id)
            proxy.scrollTo(anchor, anchor: .top)
        } else {
            proxy.scrollTo(message.id, anchor: .top)
        }
    }

    private func textScrollAnchorOffset(for message: ChatMessage) -> CGFloat? {
        guard message.id == anchoredUserMessageID,
              message.role == "user",
              !message.content.isEmpty,
              hasAttachments(message),
              let metrics = userMetrics[message.id]
        else { return nil }
        let inset = topChromeHeight + chatUserBubbleSpacing
        return metrics.textOffset > inset ? metrics.textOffset - inset : nil
    }

    private func rowTopPadding(for message: ChatMessage) -> CGFloat {
        guard message.id == anchoredUserMessageID else { return 0 }
        guard message.role == "user",
              !message.content.isEmpty,
              hasAttachments(message)
        else {
            return topChromeHeight + chatUserBubbleSpacing
        }
        guard let metrics = userMetrics[message.id] else { return 0 }
        let inset = topChromeHeight + chatUserBubbleSpacing
        return metrics.textOffset < inset ? inset - metrics.textOffset : 0
    }

    private func hasAttachments(_ message: ChatMessage) -> Bool {
        message.role == "user" && !model.attachments(for: message).isEmpty
    }

    /// Matches `ChatDetailView.sendFlightSlowmo` so the scroll and the bubble
    /// share one clock while a DEBUG recording slows the flight.
    private var sendFlightSlowmo: Double {
        #if DEBUG
        max(
            1,
            Double(
                ProcessInfo.processInfo.environment["NUI_SEND_FLIGHT_SLOWMO"]
                    ?? ""
            ) ?? 1
        )
        #else
        1
        #endif
    }

    /// Opening a saved conversation lands at the bottom. Markdown rows can
    /// finish laying out after the first height report, so follow the bottom
    /// for a short settle window, then stop following. Token streams never
    /// move the transcript afterwards.
    private func beginOpening() {
        openingDeadline?.cancel()
        followsOpening = !isStreaming
        guard followsOpening else { return }
        openingDeadline = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            followsOpening = false
        }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        // Scrolling a transcript that already fits in the viewport asks
        // ScrollViewReader to align the bottom anchor with the viewport
        // bottom. While the keyboard's safe-area inset animates away, that
        // produces a negative offset that snaps back once streaming ends —
        // the whole conversation visibly jumps down. There is nothing to
        // scroll when the content is shorter than the viewport.
        guard contentHeight > viewportHeight else { return }
        if bottomInset > 0 {
            proxy.scrollTo(Self.bottomAnchor, anchor: .bottom)
            return
        }
        guard let last = chat.messages.last else { return }
        proxy.scrollTo(last.id, anchor: .bottom)
    }

    /// One glide to the end, however far, in OpenCode's half second. The
    /// button leaves at once; Reduce Motion lands without travel.
    private func jumpToLatest(_ proxy: ScrollViewProxy) {
        showsJumpToLatest = false
        jumpTracking.upwardTravel = 0
        jumpTracking.suppress(until: Date().addingTimeInterval(0.7))
        if reduceMotion {
            scrollToBottom(proxy)
            return
        }
        withAnimation(.spring(duration: 0.5, bounce: 0)) {
            scrollToBottom(proxy)
        }
    }

    /// On iOS 18+/macOS 15+ the scroll geometry reports the offset and how far
    /// the end sits below the viewport directly. That keeps Jump to latest
    /// accurate even when the LazyVStack has not built the bottom anchor (short
    /// viewports, long transcripts) and across a rotation that moves the end
    /// below the viewport.
    private func noteScrollGeometry(_ snapshot: ChatScrollGeometrySnapshot) {
        let tracker = jumpTracking
        let previousOffset = tracker.geometryOffsetY
        let previousSize = tracker.geometryViewportSize
        let wasTracking = tracker.hasGeometrySnapshot
        tracker.geometryOffsetY = snapshot.offsetY
        tracker.geometryDistance = snapshot.distanceFromEnd
        tracker.geometryViewportSize = CGSize(
            width: snapshot.width,
            height: snapshot.height
        )
        tracker.hasGeometrySnapshot = true

        if snapshot.distanceFromEnd <= Self.jumpAtBottomDistance {
            tracker.upwardTravel = 0
            if showsJumpToLatest { showsJumpToLatest = false }
            return
        }

        let viewportChanged = previousSize.map {
            abs($0.width - snapshot.width) > 1 || abs($0.height - snapshot.height) > 1
        } ?? false
        let widthChanged = previousSize.map {
            abs($0.width - snapshot.width) > 1
        } ?? false
        if viewportChanged {
            tracker.suppress(until: Date().addingTimeInterval(0.35))
        }
        if wasTracking, let previousOffset {
            // Moving toward the start of the transcript decreases contentOffset.
            let delta = previousOffset - snapshot.offsetY
            if delta > 0.5, !isJumpTrackingSuppressed {
                tracker.upwardTravel += delta
            }
        }
        if widthChanged,
           snapshot.distanceFromEnd > ChatJumpTracking.leaveDistance,
           !isStreaming,
           sendFlight == nil,
           !followsOpening {
            // Rotating to a shorter viewport can leave the end below the
            // screen without the reader's hand moving; the transcript is
            // genuinely away from the end now, so offer the jump again.
            tracker.upwardTravel = max(tracker.upwardTravel, snapshot.distanceFromEnd)
            showJumpToLatest()
            return
        }
        guard snapshot.distanceFromEnd > ChatJumpTracking.leaveDistance,
              tracker.upwardTravel > ChatJumpTracking.leaveDistance,
              !isJumpTrackingSuppressed
        else { return }
        showJumpToLatest()
    }

    /// The end's frame in both the viewport and the content gives the list's
    /// own offset: content growing above cancels between them, so only the
    /// reader's hand shows as travel toward the top. Used before the scroll
    /// geometry API is available.
    private func noteBottomAnchor(_ frames: ChatBottomAnchorFrames?) {
        guard !jumpTracking.hasGeometrySnapshot else { return }
        let appeared = jumpTracking.bottomAnchorMaxY == nil && frames != nil
        jumpTracking.bottomAnchorMaxY = frames?.scrollY
        if let frames {
            let offset = frames.contentY - frames.scrollY
            if appeared {
                // A fresh measurement seeds the baseline; only travel seen
                // while the end stays built counts.
                jumpTracking.lastScrollOffset = offset
            } else {
                let delta = offset - jumpTracking.lastScrollOffset
                jumpTracking.lastScrollOffset = offset
                if delta < -0.5, !isJumpTrackingSuppressed {
                    jumpTracking.upwardTravel += -delta
                }
            }
        }
        guard frames != nil else {
            // Lazy rows at the end aren't built: the end is more than a
            // screen below, so past the show distance.
            if jumpTracking.leftTheBottom, !isJumpTrackingSuppressed {
                showJumpToLatest()
            }
            return
        }
        refreshJumpToLatest()
    }

    private func refreshJumpToLatest() {
        if jumpTracking.hasGeometrySnapshot, let distance = jumpTracking.geometryDistance {
            if distance <= Self.jumpAtBottomDistance {
                jumpTracking.upwardTravel = 0
                if showsJumpToLatest { showsJumpToLatest = false }
            }
            return
        }
        guard viewportHeight > 0,
              let maxY = jumpTracking.bottomAnchorMaxY
        else { return }
        let distance = maxY - viewportHeight
        if distance <= Self.jumpAtBottomDistance {
            jumpTracking.upwardTravel = 0
            if showsJumpToLatest { showsJumpToLatest = false }
            return
        }
        guard distance > ChatJumpTracking.leaveDistance,
              jumpTracking.leftTheBottom,
              !isJumpTrackingSuppressed
        else { return }
        showJumpToLatest()
    }

    private func showJumpToLatest() {
        if !showsJumpToLatest { showsJumpToLatest = true }
    }

    /// A programmatic move (opening, a send, the jump itself) isn't the
    /// reader leaving the bottom.
    private var isJumpTrackingSuppressed: Bool {
        followsOpening || sendFlight != nil || Date() < jumpTracking.suppressUntil
    }

    private func resetJumpToLatest() {
        jumpTracking.reset()
        if showsJumpToLatest { showsJumpToLatest = false }
    }
}

private struct ChatScrollGeometrySnapshot: Equatable {
    var offsetY: CGFloat
    var distanceFromEnd: CGFloat
    var width: CGFloat
    var height: CGFloat
}

private struct ChatScrollGeometryObserver: ViewModifier {
    let onChange: (ChatScrollGeometrySnapshot) -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 18.0, macOS 15.0, *) {
            content.onScrollGeometryChange(
                for: ChatScrollGeometrySnapshot.self
            ) { geometry in
                ChatScrollGeometrySnapshot(
                    offsetY: geometry.contentOffset.y,
                    distanceFromEnd: max(0, geometry.contentSize.height - geometry.visibleRect.maxY),
                    width: geometry.containerSize.width,
                    height: geometry.containerSize.height
                )
            } action: { _, snapshot in
                onChange(snapshot)
            }
        } else {
            content
        }
    }
}

/// Jump to latest's per-frame scroll bookkeeping. A plain reference type, so
/// following a drag doesn't invalidate the whole transcript on every frame.
private final class ChatJumpTracking {
    /// OpenCode's browsing threshold: a drag this far from the bottom (or
    /// from where it began) is the reader leaving it.
    static let leaveDistance: CGFloat = 120
    var lastScrollOffset: CGFloat = 0
    var bottomAnchorMaxY: CGFloat?
    /// The reader's own travel up since the list last rested at the end:
    /// OpenCode's browsing mode begins past `leaveDistance`.
    var upwardTravel: CGFloat = 0
    var suppressUntil = Date.distantPast
    /// ScrollGeometry-derived state (iOS 18+ / macOS 15+).
    var hasGeometrySnapshot = false
    var geometryOffsetY: CGFloat?
    var geometryDistance: CGFloat?
    var geometryViewportSize: CGSize?

    var leftTheBottom: Bool { upwardTravel > Self.leaveDistance }

    func suppress(until date: Date) {
        suppressUntil = date
    }

    func reset() {
        lastScrollOffset = 0
        bottomAnchorMaxY = nil
        upwardTravel = 0
        suppressUntil = .distantPast
        hasGeometrySnapshot = false
        geometryOffsetY = nil
        geometryDistance = nil
        geometryViewportSize = nil
    }
}

/// OpenCode's Jump to latest: a 34 pt glass circle in a 44 pt target that
/// scales and fades in on the enter spring and out on the exit spring,
/// leaving the view tree only once the outro settles. Reduce Motion
/// cross-fades without scaling.
private struct ChatJumpToLatestButton: View {
    let isShown: Bool
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Each starts where it's asked to be, so arriving mid-flight carries on
    /// from where it is rather than restarting.
    @State private var wantsShown: Bool
    @State private var presented: Bool
    @State private var mounted: Bool
    /// Only the latest motion's completion may unmount: an earlier one it
    /// retargeted still completes on its own clock.
    @State private var motion = 0

    init(isShown: Bool, action: @escaping () -> Void) {
        self.isShown = isShown
        self.action = action
        _wantsShown = State(initialValue: isShown)
        _presented = State(initialValue: isShown)
        _mounted = State(initialValue: isShown)
    }

    var body: some View {
        ZStack {
            if mounted {
                Button(action: action) {
                    Image(systemName: "arrow.down")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(NuiColors.text)
                        .frame(width: 34, height: 34)
                        .modifier(NuiGlassCircleModifier())
                        .padding(5)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Scroll to latest")
                #if os(iOS)
                .accessibilityShowsLargeContentViewer {
                    Label("Scroll to latest", systemImage: "arrow.down")
                }
                #endif
                .accessibilityIdentifier("chat.scrollToLatest")
                .scaleEffect(presented || reduceMotion ? 1 : 0.5)
                .opacity(presented ? 1 : 0)
                .allowsHitTesting(isShown)
                .transition(.identity)
                // Mounted at rest, the entrance runs from here.
                .onAppear { animate(to: wantsShown) }
            }
        }
        .frame(width: 44, height: 44, alignment: .trailing)
        .onChange(of: isShown) { _, shown in present(shown) }
    }

    private func present(_ shown: Bool) {
        wantsShown = shown
        if shown, !mounted {
            mounted = true
        } else {
            animate(to: shown)
        }
    }

    private func animate(to shown: Bool) {
        guard presented != shown else {
            // Hidden again before its entrance began.
            if !shown { mounted = false }
            return
        }
        motion += 1
        let current = motion
        withAnimation(
            reduceMotion
                ? .easeInOut(duration: 0.2)
                : .spring(
                    duration: shown ? 0.26 : 0.18,
                    bounce: shown ? 0.15 : 0
                )
        ) {
            presented = shown
        } completion: {
            if current == motion, !wantsShown {
                mounted = false
            }
        }
    }
}

private struct ChatBottomAnchorFrames: Equatable {
    /// The end's bottom in the viewport's space; equal to the viewport's
    /// height when the end rests on it.
    var scrollY: CGFloat
    /// The same point in the content's space: the list's own offset is the
    /// difference.
    var contentY: CGFloat
}

private struct ChatBottomAnchorFramesKey: PreferenceKey {
    static var defaultValue: ChatBottomAnchorFrames? { nil }
    static func reduce(
        value: inout ChatBottomAnchorFrames?,
        nextValue: () -> ChatBottomAnchorFrames?
    ) {
        if let next = nextValue() { value = next }
    }
}

private let chatUserBubbleSpacing: CGFloat = 6

private enum ChatUserTextScrollAnchor {
    static func id(for messageID: String) -> String {
        "chat-user-text-\(messageID)"
    }
}

private struct ChatUserMessageMetrics: Equatable {
    let textOffset: CGFloat
}

private struct ChatUserTextHeightKey: PreferenceKey {
    static var defaultValue: [String: CGFloat] { [:] }

    static func reduce(
        value: inout [String: CGFloat],
        nextValue: () -> [String: CGFloat]
    ) {
        value.merge(nextValue()) { _, new in new }
    }
}

private struct ChatUserAttachmentsHeightKey: PreferenceKey {
    static var defaultValue: [String: CGFloat] { [:] }

    static func reduce(
        value: inout [String: CGFloat],
        nextValue: () -> [String: CGFloat]
    ) {
        value.merge(nextValue()) { _, new in new }
    }
}

private struct ChatFlightBubbleFrame: Equatable {
    let messageID: String
    let frame: CGRect
}

private struct ChatFlightBubbleFrameKey: PreferenceKey {
    static var defaultValue: ChatFlightBubbleFrame {
        ChatFlightBubbleFrame(messageID: "", frame: .zero)
    }
    static func reduce(value: inout ChatFlightBubbleFrame, nextValue: () -> ChatFlightBubbleFrame) {
        let next = nextValue()
        if next.frame.width > 0, next.frame.height > 0 {
            value = next
        }
    }
}

private struct ChatTranscriptFrameKey: PreferenceKey {
    static var defaultValue: CGRect { .zero }
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next.width > 0, next.height > 0 {
            value = next
        }
    }
}

/// A send that is still in the air. The landed bubble, already at its final
/// size, travels from the composer's words to its resting place on one
/// critically damped spring while the transcript scrolls on the same clock.
/// `startedAt` is nil until the sent row reports its frame, so the bubble stays
/// hidden until its final size and landing spot are known.
private struct SendFlightOverlay: Equatable, Sendable {
    let sequence: Int
    let messageID: String
    let content: String
    let sourceFrame: CGRect
    var destinationFrame: CGRect
    var startedAt: Date?
    var slowmo: Double = 1

    /// OpenCode's send flight: `1 - (1 + ωt)e^(-ωt)`, a critically damped
    /// spring that covers most of the distance in the first 120 ms and settles
    /// without a bounce.
    func progress(at date: Date) -> CGFloat {
        guard let startedAt else { return 0 }
        let elapsed = max(0, date.timeIntervalSince(startedAt)) / max(slowmo, 1)
        let omega = 15.0
        let decay = omega * elapsed
        return min(1, CGFloat(1 - (1 + decay) * exp(-decay)))
    }
}

private struct SendFlightOverlayView: View {
    let overlay: SendFlightOverlay

    var body: some View {
        TimelineView(.animation) { timeline in
            GeometryReader { geometry in
                if overlay.startedAt != nil {
                    let progress = overlay.progress(at: timeline.date)
                    let origin = geometry.frame(in: .global).origin
                    let source = overlay.sourceFrame
                    let destination = overlay.destinationFrame
                    // The bubble has its final size from the first frame. Only
                    // its position moves: its first text line starts where the
                    // composer's text was and travels to the landed bubble's
                    // corner, so the words never reflow or rescale in flight.
                    let startX = source.minX + 2 - NuiSpacing.md
                    let startY = source.minY - NuiSpacing.sm
                    let x = startX + (destination.minX - startX) * progress
                    let y = startY + (destination.minY - startY) * progress
                    let center = CGPoint(
                        x: x + destination.width / 2 - origin.x,
                        y: y + destination.height / 2 - origin.y
                    )

                    ZStack {
                        // The bubble exists for the whole flight; only its
                        // surface fades in. There is exactly one copy of the
                        // words, laid out at the final bubble width, so line
                        // breaks can never swap mid-animation.
                        RoundedRectangle(
                            cornerRadius: NuiRadius.lg,
                            style: .continuous
                        )
                        .fill(NuiColors.surfaceMuted)
                        .frame(
                            width: max(destination.width, 1),
                            height: max(destination.height, 1)
                        )
                        .position(center)
                        .opacity(smoothstep(0.08, 0.7, progress))

                        landingText
                            .position(center)
                    }
                }
            }
        }
        // The flight is driven entirely by the timeline, so no ambient
        // animation (such as the transcript's scroll spring) may interpolate
        // the overlay's layout and make its width lag behind the final size.
        .transaction { $0.animation = nil }
    }

    private func smoothstep(
        _ edge0: CGFloat,
        _ edge1: CGFloat,
        _ value: CGFloat
    ) -> CGFloat {
        let fraction = min(max((value - edge0) / (edge1 - edge0), 0), 1)
        return fraction * fraction * (3 - 2 * fraction)
    }

    /// The real bubble's text, laid out at its final width from the first
    /// frame. The whole block travels with the bubble, so words never reflow
    /// or trade places during the flight.
    private var landingText: some View {
        UserMessageBubbleFace(text: overlay.content)
            .frame(
                width: max(
                    overlay.destinationFrame.width - NuiSpacing.md * 2,
                    1
                ),
                alignment: .topLeading
            )
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, NuiSpacing.md)
            .padding(.vertical, NuiSpacing.sm)
            .frame(
                width: max(overlay.destinationFrame.width, 1),
                height: max(overlay.destinationFrame.height, 1),
                alignment: .topLeading
            )
    }
}

/// The shared face of a sent message, used by the real row and by the flight's
/// copy so the handoff is pixel-identical.
private struct UserMessageBubbleFace: View {
    @Environment(\.nuiChatTextScale) private var chatTextScale
    let text: String

    var body: some View {
        Text(text)
            .font(NuiChatTypography.body(chatTextScale))
            .foregroundStyle(NuiColors.text)
    }
}

private extension CGRect {
    func approximatelyEquals(_ other: CGRect, tolerance: CGFloat = 0.5) -> Bool {
        abs(minX - other.minX) < tolerance
            && abs(minY - other.minY) < tolerance
            && abs(width - other.width) < tolerance
            && abs(height - other.height) < tolerance
    }
}

private struct ChatContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat { 0 }
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct ChatAssistantTurnHeightKey: PreferenceKey {
    static var defaultValue: CGFloat { 0 }
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct ChatViewportHeightKey: PreferenceKey {
    static var defaultValue: CGFloat { 0 }
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// A transcript attachment. Images render as the image itself (ChatGPT-style);
/// documents keep the existing compact link treatment.
private struct UserAttachmentRow: View {
    @Environment(AppModel.self) private var model
    let attachment: ChatAttachment
    let onOpen: () -> Void
    @State private var image: AttachmentImageSupport.PlatformImage?
    @State private var isLoading = true

    var body: some View {
        if attachment.isImage {
            Button(action: onOpen) {
                imageContent
                    .clipShape(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                    )
                    .contentShape(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open image \(attachment.name)")
            .task(id: attachment.id) { await load() }
        } else {
            Button(action: onOpen) {
                HStack(spacing: 8) {
                    Image(systemName: "doc.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(NuiColors.accentText)
                    Text(attachment.name)
                        .font(NuiTypography.caption)
                        .foregroundStyle(NuiColors.text)
                        .lineLimit(1)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    NuiColors.surfaceMuted,
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open attachment \(attachment.name)")
        }
    }

    @ViewBuilder
    private var imageContent: some View {
        if let image {
            PlatformAttachmentImage(image: image)
                .scaledToFit()
                .frame(maxWidth: 240, maxHeight: 340)
        } else if isLoading {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(NuiColors.surface)
                .frame(width: 170, height: 116)
                .overlay {
                    ProgressView()
                        .controlSize(.small)
                }
        } else {
            Label(attachment.name, systemImage: "photo")
                .font(NuiTypography.caption)
                .foregroundStyle(NuiColors.accentText)
                .lineLimit(1)
        }
    }

    private func load() async {
        if let data = AttachmentImageSupport.decodeDataURL(attachment.dataURL),
           let decoded = AttachmentImageSupport.decode(data) {
            image = decoded
            isLoading = false
            return
        }
        if let decoded = AttachmentImageSupport.decode(attachment.data) {
            image = decoded
            isLoading = false
            return
        }
        if let data = await model.attachmentImageData(for: attachment),
           let decoded = AttachmentImageSupport.decode(data) {
            image = decoded
        }
        isLoading = false
    }
}

private struct AssistantStatus: Identifiable {
    let id: Int
    let text: String
    let action: String?
    let done: Bool
    let error: Bool
    let hidden: Bool
}

private extension ChatMessage {
    var assistantStatuses: [AssistantStatus] {
        let rows = raw[NuiMessageStatusKey.history]?.arrayValue
            ?? raw["statusHistory"]?.arrayValue
            ?? raw["status_history"]?.arrayValue
            ?? []
        return rows.enumerated().compactMap { index, row in
            guard let object = row.objectValue,
                  let text = object["text"]?.stringValue
                    ?? object["description"]?.stringValue,
                  !text.isEmpty
            else { return nil }
            return AssistantStatus(
                id: index,
                text: NuiToolStatusText.friendly(text),
                action: object["action"]?.stringValue,
                done: object["done"]?.boolValue ?? true,
                error: object["error"]?.boolValue ?? false,
                hidden: object["hidden"]?.boolValue ?? false
            )
        }
    }
}

/// Inline live progress for a web search or tool call, above the answer text.
/// Active statuses shimmer like the reasoning label; completed statuses settle
/// to a muted line with a check.
private struct AssistantStatusRow: View {
    let status: AssistantStatus
    let chatTextScale: CGFloat

    private var icon: String {
        if status.error { return "exclamationmark.triangle.fill" }
        if status.done { return "checkmark.circle.fill" }
        if status.action?.contains("search") == true { return "globe" }
        if status.action == "tool" { return "wrench.and.screwdriver" }
        return "sparkles"
    }

    private var tint: Color {
        if status.error { return NuiColors.danger }
        return status.done ? NuiColors.accentText : NuiColors.textMuted
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 14)

            if status.error {
                Text(status.text)
                    .font(NuiChatTypography.callout(chatTextScale))
                    .foregroundStyle(NuiColors.danger)
                    .lineLimit(1)
            } else {
                NuiShimmerText(
                    text: status.text,
                    font: NuiChatTypography.callout(chatTextScale),
                    isActive: !status.done
                )
                .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
        .padding(.vertical, 1)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(status.text)
        #if os(macOS)
        .help(status.text)
        #endif
    }
}

/// The reasoning disclosure label. While the turn is still thinking (no answer
/// text yet) a soft highlight sweeps left to right across the word; once the
/// answer starts or the turn finishes, it settles into muted static text.
/// Completed turns keep the disclosure so the chain stays available, under the
/// past-tense label.
private struct ThinkingShimmerLabel: View {
    let font: Font
    let isActive: Bool
    let isComplete: Bool

    var body: some View {
        NuiShimmerText(
            text: isComplete ? "Thought process" : "Thinking",
            font: font,
            isActive: isActive
        )
    }
}

private struct MessageView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.nuiChatTextScale) private var chatTextScale
    #if os(iOS)
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorScheme) private var colorScheme
    #endif
    let message: ChatMessage
    let isLastAssistant: Bool
    var hidesForSendFlight: Bool = false
    var reportsSendFlightFrame: Bool = false
    var textScrollAnchorOffset: CGFloat?
    @State private var viewingAttachment: ChatAttachment?
    @State private var infoPresented = false
    @State private var reasoningExpanded = false
    @State private var isSelectingUserText = false
    @State private var mediaPreviews: [ChatMediaPreview] = []

    private var userAttachments: [ChatAttachment] {
        model.attachments(for: message)
    }

    private var messageCitations: [Citation] {
        CitationParser.flatten(message.raw["sources"])
    }

    private var isReadingThisMessage: Bool {
        model.readAloud.isSpeaking && model.readAloud.activeID == message.id
    }

    private var readAloudTitle: String {
        let line = message.content
            .split(whereSeparator: \.isNewline)
            .first(where: {
                !$0.trimmingCharacters(in: .whitespaces).isEmpty
            })
            .map(String.init) ?? "Reading aloud"
        let cleaned = line
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "#", with: "")
            .trimmingCharacters(in: .whitespaces)
        return String((cleaned.isEmpty ? "Reading aloud" : cleaned).prefix(90))
    }

    var body: some View {
        content
            #if os(iOS)
            .fullScreenCover(item: $viewingAttachment) { attachment in
                AttachmentViewerView(
                    attachment: attachment,
                    remoteURL: model.attachmentURL(for: attachment)
                )
            }
            #else
            .sheet(item: $viewingAttachment) { attachment in
                AttachmentViewerView(
                    attachment: attachment,
                    remoteURL: model.attachmentURL(for: attachment)
                )
            }
            #endif
            .sheet(isPresented: $infoPresented) {
                MessageInfoView(message: message)
            }
            .onAppear { updateMediaPreviews() }
            .onChange(of: message.content) { _, _ in updateMediaPreviews() }
            .onChange(of: message.done) { _, _ in updateMediaPreviews() }
    }

    /// Media cards appear once a reply settles: extracting on every streamed
    /// chunk would re-scan the whole answer at token pace.
    private func updateMediaPreviews() {
        guard message.role == "assistant", message.done else {
            if !mediaPreviews.isEmpty {
                mediaPreviews = []
            }
            return
        }
        let previews = ChatMediaExtractor.previews(in: message.content)
        if previews != mediaPreviews {
            mediaPreviews = previews
        }
    }

    @ViewBuilder
    private var content: some View {
        if message.role == "user" {
            HStack {
                Spacer(minLength: 60)
                VStack(alignment: .trailing, spacing: chatUserBubbleSpacing) {
                    if !userAttachments.isEmpty {
                        VStack(alignment: .trailing, spacing: chatUserBubbleSpacing) {
                            ForEach(userAttachments) { attachment in
                                UserAttachmentRow(attachment: attachment) {
                                    viewingAttachment = attachment
                                }
                            }
                        }
                        .background {
                            GeometryReader { geometry in
                                Color.clear.preference(
                                    key: ChatUserAttachmentsHeightKey.self,
                                    value: [message.id: geometry.size.height]
                                )
                            }
                        }
                    }
                    if !message.content.isEmpty {
                        userTextBubble
                            .background {
                                GeometryReader { geometry in
                                    Color.clear.preference(
                                        key: ChatUserTextHeightKey.self,
                                        value: [message.id: geometry.size.height]
                                    )
                                }
                            }
                            .background {
                                GeometryReader { geometry in
                                    Color.clear.preference(
                                        key: ChatFlightBubbleFrameKey.self,
                                        value: reportsSendFlightFrame
                                            ? ChatFlightBubbleFrame(
                                                messageID: message.id,
                                                frame: geometry.frame(in: .global)
                                            )
                                            : ChatFlightBubbleFrame(
                                                messageID: "",
                                                frame: .zero
                                            )
                                    )
                                }
                            }
                    }
                }
                .opacity(hidesForSendFlight ? 0 : 1)
                .overlay(alignment: .top) {
                    if let textScrollAnchorOffset {
                        VStack(spacing: 0) {
                            Color.clear
                                .frame(height: textScrollAnchorOffset)
                            Color.clear
                                .frame(height: 0)
                                .id(ChatUserTextScrollAnchor.id(for: message.id))
                        }
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                }
            }
        } else if message.role == "assistant" {
            let visibleStatus = message.assistantStatuses.last.flatMap {
                $0.hidden ? nil : $0
            }
            VStack(alignment: .leading, spacing: 2) {
                if let reasoning = message.reasoning, !reasoning.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                reasoningExpanded.toggle()
                            }
                        } label: {
                            ZStack(alignment: .leading) {
                                // The transcript's selectable text swallows taps
                                // on plain text, so the hidden image gives the
                                // whole row a solid hit target.
                                Image(systemName: "square.fill")
                                    .resizable()
                                    .opacity(0.001)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 16)
                                    .contentShape(Rectangle())
                                    .accessibilityHidden(true)
                                HStack(spacing: NuiSpacing.xs) {
                                    if !message.done {
                                        NuiThinkingDots(
                                            dotSize: 5,
                                            spacing: 3,
                                            lift: 4
                                        )
                                        .accessibilityHidden(true)
                                    }
                                    ThinkingShimmerLabel(
                                        font: NuiChatTypography
                                            .caption(chatTextScale)
                                            .weight(.semibold),
                                        isActive: !message.done
                                            && message.content.isEmpty,
                                        isComplete: message.done
                                    )
                                    Spacer(minLength: 0)
                                    Image(systemName: "chevron.down")
                                        .font(.system(size: 12, weight: .semibold))
                                        .rotationEffect(.degrees(reasoningExpanded ? 0 : -90))
                                }
                                .foregroundStyle(NuiColors.textMuted)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .accessibilityLabel(
                            message.done ? "Thought process" : "Thinking"
                        )
                        .accessibilityValue(reasoningExpanded ? "Expanded" : "Collapsed")
                        .accessibilityIdentifier("chat.reasoning")

                        if reasoningExpanded {
                            Text(reasoning)
                                .font(NuiChatTypography.callout(chatTextScale))
                                .foregroundStyle(NuiColors.textMuted)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, NuiSpacing.xs)
                                .transition(.opacity.combined(with: .move(edge: .top)))
                        }
                    }
                }
                if let visibleStatus {
                    AssistantStatusRow(
                        status: visibleStatus,
                        chatTextScale: chatTextScale
                    )
                }
                if message.content.isEmpty {
                    if !message.done,
                       visibleStatus?.done != false,
                       message.reasoning?.isEmpty ?? true {
                        NuiThinkingIndicator()
                    }
                } else {
                    NuiMarkdownView(
                        message.content,
                        citations: messageCitations,
                        rendersCitations: true
                    )
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !mediaPreviews.isEmpty {
                        ChatMediaPreviews(previews: mediaPreviews)
                    }
                }
                MessageSourcesView(sources: message.raw["sources"])
                if let error = message.errorMessage {
                    ChatErrorCard(message: error)
                        .padding(.top, 4)
                }
                if message.done,
                   (!message.content.isEmpty || message.errorMessage != nil) {
                    HStack(spacing: 8) {
                        if isLastAssistant {
                            ZStack {
                                Color.clear
                                    .modifier(NuiMessageActionCircleModifier())
                                Menu {
                                    Button("Retry with \(model.selectedModel?.name ?? "current model")") {
                                        model.retryLastTurn(using: nil)
                                    }
                                    if model.models.count > 1 {
                                        Divider()
                                        ForEach(model.models) { chatModel in
                                            Button("Retry with \(chatModel.name)") {
                                                model.retryLastTurn(using: chatModel.id)
                                            }
                                        }
                                    }
                                } label: {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundStyle(NuiColors.textMuted)
                                        .frame(width: 32, height: 32)
                                        .contentShape(Circle())
                                }
                                .menuStyle(.borderlessButton)
                                .menuIndicator(.hidden)
                                .fixedSize()
                                .accessibilityLabel("Retry response")
                            }
                        }
                        if !message.content.isEmpty {
                            NuiMessageActionButton(
                                label: isReadingThisMessage
                                    ? "Stop reading response"
                                    : "Read response aloud",
                                active: isReadingThisMessage,
                                action: {
                                    model.toggleReadAloud(
                                        message.content,
                                        title: readAloudTitle,
                                        id: message.id
                                    )
                                }
                            ) {
                                ZStack {
                                    Image(systemName: "play.fill")
                                        .opacity(isReadingThisMessage ? 0 : 1)
                                    Image(systemName: "stop.fill")
                                        .opacity(isReadingThisMessage ? 1 : 0)
                                }
                                .animation(nil, value: isReadingThisMessage)
                            }
                            NuiMessageActionCopyButton(
                                text: message.content,
                                accessibilityLabel: "Copy message",
                                identifier: "chat.copyMessage"
                            )
                        }
                        NuiMessageActionButton(
                            label: "Message info",
                            action: { infoPresented = true }
                        ) {
                            Image(systemName: "info.circle")
                        }
                        Spacer(minLength: 0)
                    }
                    .transaction { $0.animation = nil }
                    .padding(.top, 10)
                }
            }
        } else if !message.content.isEmpty {
            Text(message.content)
                .font(NuiTypography.caption)
                .foregroundStyle(NuiColors.textFaint)
                .textSelection(.enabled)
        }
    }

    // MARK: - User message bubble

    /// The sent bubble. Long press lifts it into a context menu (Copy, Select
    /// Text, Share, Message Info); Select swaps in native range selection
    /// without changing the bubble's size, because the hidden Text keeps
    /// owning the layout.
    private var userTextBubble: some View {
        userTextContent
            .padding(.horizontal, NuiSpacing.md)
            .padding(.vertical, NuiSpacing.sm)
            .background(
                NuiColors.surfaceMuted,
                in: RoundedRectangle(
                    cornerRadius: NuiRadius.lg,
                    style: .continuous
                )
            )
            .modifier(
                UserMessageMenuModifier(
                    isEnabled: !isSelectingUserText,
                    text: message.content,
                    copy: copyUserMessage,
                    select: {
                        isSelectingUserText = true
                    },
                    info: showMessageInfo
                )
            )
            .onChange(of: message.id) {
                isSelectingUserText = false
            }
            .onDisappear {
                isSelectingUserText = false
            }
    }

    private var userTextContent: some View {
        UserMessageBubbleFace(text: message.content)
            .accessibilityIdentifier("chat.userMessageBubble")
            .opacity(isSelectingUserText ? 0 : 1)
            .accessibilityHidden(isSelectingUserText)
            .overlay {
                #if os(iOS)
                if isSelectingUserText {
                    SelectableUserMessageText(
                        text: message.content,
                        font: userSelectionFont,
                        textColor: userSelectionColor,
                        onEndSelection: {
                            isSelectingUserText = false
                        }
                    )
                }
                #endif
            }
            #if os(macOS)
            .textSelection(.enabled)
            #endif
    }

    #if os(iOS)
    private var userSelectionFont: UIFont {
        let traits = UITraitCollection(
            preferredContentSizeCategory: UIContentSizeCategory(dynamicTypeSize)
        )
        return UIFont.preferredFont(
            forTextStyle: .body,
            compatibleWith: traits
        )
    }

    private var userSelectionColor: UIColor {
        UIColor(NuiColors.text).resolvedColor(
            with: UITraitCollection(
                userInterfaceStyle: colorScheme == .dark ? .dark : .light
            )
        )
    }
    #endif

    private func copyUserMessage() {
        NuiPasteboard.copy(message.content)
        NuiToastCenter.shared.show(NuiToastCenter.copiedMessage)
    }

    /// A menu item's sheet must wait for the menu to finish collapsing.
    private func showMessageInfo() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(180))
            infoPresented = true
        }
    }
}

private struct UserMessageMenuModifier: ViewModifier {
    let isEnabled: Bool
    let text: String
    let copy: () -> Void
    let select: () -> Void
    let info: () -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if isEnabled {
            #if os(iOS)
            content
                .contentShape(
                    .contextMenuPreview,
                    RoundedRectangle(
                        cornerRadius: NuiRadius.lg,
                        style: .continuous
                    )
                )
                .contextMenu { menu }
            #else
            content.contextMenu { menu }
            #endif
        } else {
            content
        }
    }

    @ViewBuilder
    private var menu: some View {
        Button("Copy", systemImage: "square.on.square", action: copy)
        #if os(iOS)
        Button(
            "Select Text",
            systemImage: "selection.pin.in.out",
            action: select
        )
        #endif
        ShareLink(item: text) {
            Label("Share…", systemImage: "square.and.arrow.up")
        }
        Divider()
        Button("Message Info", systemImage: "info.circle", action: info)
    }
}
