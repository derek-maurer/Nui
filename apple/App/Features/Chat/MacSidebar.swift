#if os(macOS)
import Combine
import NuiCore
import SwiftUI

/// macOS sidebar styled after the Gemini desktop app: a quiet neutral column
/// with a product wordmark, a filled New chat button, flat nav rows, a folder
/// section, one flat "All" chat list with a filter menu, and a pinned account
/// row. Chrome actions (search and hide sidebar) sit in the traffic-light row.
struct MacConversationSidebar: View {
    @Environment(AppModel.self) private var model

    let onNewChat: () -> Void
    let onOpenConversation: (ConversationSummary) -> Void
    let onNotes: () -> Void
    let onOpenFolder: (Folder) -> Void
    let onAutomations: () -> Void
    let onSettings: () -> Void
    let onToggleSidebar: () -> Void
    let activeDestination: MacWorkspaceDestination

    @State private var searchVisible = false
    @State private var hoveredConversationID: String?
    @State private var renameTarget: ConversationSummary?
    @State private var renameText = ""
    @State private var deleteTarget: ConversationSummary?
    @State private var connectionPopover = false
    @State private var accountsPresented = false
    @State private var newFolderPresented = false
    @State private var newFolderName = ""
    @State private var filter: MacChatFilter = .all
    @State private var sortByTitle = false
    @State private var footerHovered = false
    @FocusState private var searchFocused: Bool

    private enum MacChatFilter {
        case all
        case pinned
    }

    private let folderLimit = 6

    private static func compactCount(_ count: Int) -> String {
        if count >= 1_000 {
            let value = Double(count) / 1_000
            return String(format: "%.1fk", value)
        }
        return "\(count)"
    }

    var body: some View {
        @Bindable var model = model

        VStack(spacing: 0) {
            titleBar

            brandRow
            newChatButton

            if searchVisible {
                searchField(text: $model.searchText)
                    .padding(.horizontal, 10)
                    .padding(.top, 8)
            }

            navRows
            foldersSection
            allHeader

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    conversations
                    loadMoreConversationsFooter
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 6)
            }

            footer
        }
        .frame(minWidth: 220, idealWidth: 236, maxWidth: 340)
        .background {
            NuiColors.macSidebarBackground.ignoresSafeArea()
        }
        .ignoresSafeArea(.container, edges: .top)
        .alert(
            "Rename Conversation",
            isPresented: Binding(
                get: { renameTarget != nil },
                set: { if !$0 { renameTarget = nil } }
            )
        ) {
            TextField("Title", text: $renameText)
            Button("Cancel", role: .cancel) { renameTarget = nil }
            Button("Save") {
                if let target = renameTarget {
                    Task { await model.renameConversation(target, to: renameText) }
                }
                renameTarget = nil
            }
        }
        .alert(
            "Delete Conversation?",
            isPresented: Binding(
                get: { deleteTarget != nil },
                set: { if !$0 { deleteTarget = nil } }
            ),
            presenting: deleteTarget
        ) { target in
            Button("Delete", role: .destructive) {
                Task { await model.deleteConversation(target) }
                deleteTarget = nil
            }
            Button("Cancel", role: .cancel) { deleteTarget = nil }
        } message: { target in
            Text("“\(target.title)” will be permanently deleted.")
        }
        .alert("New Folder", isPresented: $newFolderPresented) {
            TextField("Folder name", text: $newFolderName)
            Button("Cancel", role: .cancel) { newFolderName = "" }
            Button("Create") {
                let name = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
                newFolderName = ""
                guard !name.isEmpty else { return }
                Task { _ = await model.createFolder(name: name) }
            }
        } message: {
            Text("Group related conversations into a folder.")
        }
        .sheet(isPresented: $accountsPresented) {
            AccountSwitcherView()
        }
    }

    // MARK: - Title bar

    /// Search and hide-sidebar actions share the traffic-light row, like the
    /// Gemini Mac app, instead of taking a content row of their own.
    private var titleBar: some View {
        HStack(spacing: 2) {
            Spacer(minLength: 80)

            iconButton("magnifyingglass", label: "Search chats") {
                withAnimation(.easeOut(duration: 0.12)) {
                    searchVisible.toggle()
                }
                if searchVisible {
                    DispatchQueue.main.async { searchFocused = true }
                } else {
                    model.searchText = ""
                }
            }
            iconButton("sidebar.left", label: "Hide sidebar") {
                onToggleSidebar()
            }
        }
        .padding(.trailing, 16)
        .frame(height: 30)
        .onReceive(NotificationCenter.default.publisher(for: .nuiFocusSearch)) { _ in
            searchVisible = true
            DispatchQueue.main.async { searchFocused = true }
        }
    }

    private var brandRow: some View {
        HStack(spacing: 10) {
            Image("NuiGlyph")
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: 25, height: 25)
                .accessibilityHidden(true)

            Text("Nui")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(NuiColors.macSidebarText)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 15)
        .padding(.top, 10)
        .padding(.bottom, 14)
    }

    private var newChatButton: some View {
        Button(action: onNewChat) {
            HStack(spacing: 10) {
                Image(systemName: "plus")
                    .font(.system(size: 14, weight: .medium))
                Text("New chat")
                    .font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 0)
            }
            .foregroundStyle(NuiColors.macSidebarText)
            .padding(.horizontal, 11)
            .frame(height: 34)
            .contentShape(Rectangle())
        }
        .buttonStyle(MacSidebarFilledRowStyle(cornerRadius: 10))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .accessibilityLabel("New chat")
        .accessibilityIdentifier("sidebar.newChat")
    }

    private func searchField(text: Binding<String>) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(NuiColors.macSidebarTextFaint)

            TextField("Search chats", text: text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($searchFocused)

            if !text.wrappedValue.isEmpty {
                Button {
                    text.wrappedValue = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(NuiColors.macSidebarTextFaint)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .foregroundStyle(NuiColors.macSidebarText)
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(
            NuiColors.macSidebarField,
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .accessibilityIdentifier("sidebar.search")
    }

    private func iconButton(
        _ systemImage: String,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(NuiColors.macSidebarTextMuted)
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(MacSidebarRowStyle(cornerRadius: 6))
        .accessibilityLabel(label)
        .accessibilityIdentifier(label)
    }

    // MARK: - Navigation

    @ViewBuilder
    private var navRows: some View {
        if model.capabilities.notes
            || model.capabilities.automations
            || model.capabilities.serverConversations {
            VStack(spacing: 1) {
                if model.capabilities.notes {
                    navRow(
                        "Notes",
                        systemImage: "note.text",
                        identifier: "sidebar.notes",
                        isActive: activeDestination == .notes,
                        action: onNotes
                    )
                }
                if model.capabilities.automations {
                    navRow(
                        "Automations",
                        systemImage: "bolt",
                        identifier: "sidebar.automations",
                        isActive: activeDestination == .automations,
                        action: onAutomations
                    )
                }
                navRow(
                    "Archived chats",
                    systemImage: "archivebox",
                    identifier: "sidebar.archived"
                ) {
                    model.archivedPresented = true
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.top, 16)
        }
    }

    @ViewBuilder
    private var foldersSection: some View {
        if model.capabilities.folders {
            sectionHeader("Folders")

            VStack(spacing: 1) {
                navRow(
                    "New folder",
                    systemImage: "plus",
                    identifier: "sidebar.newFolder"
                ) {
                    newFolderName = ""
                    newFolderPresented = true
                }

                ForEach(visibleFolders) { folder in
                    navRow(
                        folder.name,
                        systemImage: "folder",
                        identifier: "sidebar.folder.\(folder.id)",
                        unreadCount: folder.unreadCount
                    ) {
                        onOpenFolder(folder)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
        }
    }

    private func navRow(
        _ title: String,
        systemImage: String,
        identifier: String,
        isActive: Bool = false,
        unreadCount: Int = 0,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .font(.system(size: 14, weight: .regular))
                    .frame(width: 18, alignment: .center)
                Text(title)
                    .font(.system(size: 13))
                    .lineLimit(1)
                    .layoutPriority(1)
                Spacer(minLength: 0)
                if unreadCount > 0 {
                    Text(Self.compactCount(unreadCount))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(NuiColors.accentText)
                        .padding(.horizontal, 5)
                        .frame(minWidth: 16, minHeight: 16)
                        .background(
                            NuiColors.accentSoft,
                            in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                        )
                        .accessibilityLabel("\(unreadCount) unread")
                }
            }
            .foregroundStyle(isActive ? NuiColors.macSidebarText : NuiColors.macSidebarTextMuted)
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(
                isActive ? NuiColors.macSidebarSelection : Color.clear,
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(MacSidebarRowStyle(cornerRadius: 6))
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier(identifier)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(NuiColors.macSidebarTextMuted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18)
            .padding(.top, 22)
            .padding(.bottom, 5)
    }

    private var visibleFolders: [Folder] {
        let ranked = model.folders.sorted { lhs, rhs in
            let left = latestActivity(in: lhs)
            let right = latestActivity(in: rhs)
            if left == right { return lhs.name < rhs.name }
            return left > right
        }
        return Array(ranked.prefix(folderLimit))
    }

    private func latestActivity(in folder: Folder) -> Int64 {
        max(
            folder.updatedAt,
            model.conversations
                .filter { $0.folderID == folder.id }
                .map(\.updatedAt)
                .max() ?? 0
        )
    }

    // MARK: - All chats

    private var allHeader: some View {
        HStack(spacing: 4) {
            Text(filter == .pinned ? "Pinned" : "All")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(NuiColors.macSidebarTextMuted)

            Spacer(minLength: 4)

            Menu {
                Button {
                    filter = .all
                } label: {
                    filterLabel("All chats", checked: filter == .all)
                }
                Button {
                    filter = .pinned
                } label: {
                    filterLabel("Pinned only", checked: filter == .pinned)
                }

                Divider()

                Button {
                    sortByTitle.toggle()
                } label: {
                    filterLabel("Sort by title", checked: sortByTitle)
                }
            } label: {
                MacFunnelShape()
                    .stroke(
                        NuiColors.macSidebarTextMuted,
                        style: StrokeStyle(lineWidth: 1.2, lineJoin: .round)
                    )
                    .frame(width: 12, height: 11)
                    .frame(width: 22, height: 20)
                    .contentShape(Rectangle())
            }
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .help("Filter chats")
            .accessibilityLabel("Filter chats")
        }
        .padding(.horizontal, 18)
        .padding(.top, 24)
        .padding(.bottom, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func filterLabel(_ title: String, checked: Bool) -> some View {
        if checked {
            Label(title, systemImage: "checkmark")
        } else {
            Text(title)
        }
    }

    private var visibleConversations: [ConversationSummary] {
        let pinned = model.pinnedConversations.sorted { $0.updatedAt > $1.updatedAt }
        let recent = model.recentConversations.sorted { $0.updatedAt > $1.updatedAt }
        let base = filter == .pinned ? pinned : pinned + recent

        guard sortByTitle else { return base }
        return base.sorted {
            $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
    }

    @ViewBuilder
    private var conversations: some View {
        if model.isLoadingConversations && model.conversations.isEmpty {
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.mini)
                Text("Loading conversations…")
                    .font(.system(size: 12))
                    .foregroundStyle(NuiColors.macSidebarTextMuted)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 12)
        } else if visibleConversations.isEmpty && !model.isLoadingConversations {
            Text(emptyListMessage)
                .font(.system(size: 12))
                .foregroundStyle(NuiColors.macSidebarTextFaint)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 12)
        } else {
            ForEach(visibleConversations) { conversation in
                conversationRow(conversation)
            }
        }
    }

    private var emptyListMessage: String {
        if !model.searchText.isEmpty {
            return "No results."
        }
        return filter == .pinned ? "No pinned chats." : "No conversations yet."
    }

    private func conversationRow(_ conversation: ConversationSummary) -> some View {
        let isActive = activeDestination == .chat
            && model.activeConversationID == conversation.id
        let isHovered = hoveredConversationID == conversation.id

        return HStack(spacing: 4) {
            Button {
                onOpenConversation(conversation)
            } label: {
                HStack(spacing: 6) {
                    if conversation.active {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(NuiColors.accent)
                            .accessibilityLabel("Generating")
                    } else if conversation.isUnread && !isActive {
                        Circle()
                            .fill(NuiColors.accent)
                            .frame(width: 6, height: 6)
                            .accessibilityLabel("Unread")
                    }
                    Text(conversation.title.isEmpty ? "New Chat" : conversation.title)
                        .font(.system(size: 13))
                        .foregroundStyle(
                            isActive
                                ? NuiColors.macSidebarText
                                : NuiColors.macSidebarText.opacity(0.92)
                        )
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .layoutPriority(1)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if conversation.pinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(NuiColors.macSidebarTextFaint)
                    .accessibilityHidden(true)
            }

            if isHovered {
                Menu {
                    conversationMenu(conversation)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 11))
                        .foregroundStyle(NuiColors.macSidebarTextMuted)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .menuIndicator(.hidden)
                .buttonStyle(.plain)
                .accessibilityLabel("Chat options")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            isActive ? NuiColors.macSidebarSelection : (isHovered ? NuiColors.macSidebarHover : .clear),
            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
        )
        .onHover { hovering in
            if hovering {
                hoveredConversationID = conversation.id
            } else if hoveredConversationID == conversation.id {
                hoveredConversationID = nil
            }
        }
        .contextMenu {
            conversationMenu(conversation)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(conversation.title)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    @ViewBuilder
    private func conversationMenu(_ conversation: ConversationSummary) -> some View {
        Button {
            Task { await model.togglePinned(conversation) }
        } label: {
            Label(
                conversation.pinned ? "Unpin" : "Pin",
                systemImage: conversation.pinned ? "pin.slash" : "pin"
            )
        }

        Button {
            renameText = conversation.title
            renameTarget = conversation
        } label: {
            Label("Rename", systemImage: "pencil")
        }

        Button {
            model.presentConversationInfo(conversation)
        } label: {
            Label("Info", systemImage: "info.circle")
        }

        Button {
            Task { await model.cloneConversation(conversation) }
        } label: {
            Label("Clone", systemImage: "plus.square.on.square")
        }

        Button {
            Task { await model.toggleArchived(conversation) }
        } label: {
            Label("Archive", systemImage: "archivebox")
        }

        Menu {
            Button("No Folder") {
                Task { await model.moveConversation(conversation, to: nil) }
            }
            ForEach(model.folders) { folder in
                Button(folder.name) {
                    Task { await model.moveConversation(conversation, to: folder.id) }
                }
            }
        } label: {
            Label("Move to Folder", systemImage: "folder")
        }

        Button {
            Task {
                if let url = await model.shareConversation(conversation) {
                    NuiPasteboard.copy(url)
                    NuiToastCenter.shared.show("Share link copied")
                }
            }
        } label: {
            Label("Copy Share Link", systemImage: "link")
        }

        Divider()

        Button(role: .destructive) {
            deleteTarget = conversation
        } label: {
            Label("Delete", systemImage: "trash")
        }
    }

    @ViewBuilder
    private var loadMoreConversationsFooter: some View {
        if model.canLoadMoreConversations {
            HStack(spacing: 6) {
                if model.isLoadingMoreConversations {
                    ProgressView()
                        .controlSize(.mini)
                    Text("Loading more…")
                        .font(.system(size: 12))
                        .foregroundStyle(NuiColors.macSidebarTextMuted)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .onAppear {
                guard !model.isLoadingMoreConversations else { return }
                Task { await model.loadMoreConversations() }
            }
            .accessibilityIdentifier("conversations.loadMore")
        }
    }

    // MARK: - Account footer

    private var footer: some View {
        HStack(spacing: 6) {
            Button {
                connectionPopover.toggle()
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: "person.crop.circle")
                        .font(.system(size: 23, weight: .regular))
                        .foregroundStyle(NuiColors.macSidebarTextMuted)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(accountName)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(NuiColors.macSidebarText)
                            .lineLimit(1)
                        Text(accountDetail)
                            .font(.system(size: 11))
                            .foregroundStyle(NuiColors.macSidebarTextMuted)
                            .lineLimit(1)
                    }
                    .layoutPriority(1)

                    Spacer(minLength: 4)
                }
                .padding(.horizontal, 10)
                .frame(height: 46)
                .contentShape(Rectangle())
            }
            .buttonStyle(MacSidebarRowStyle(cornerRadius: 8))
            .frame(maxWidth: .infinity, alignment: .leading)
            .popover(isPresented: $connectionPopover, arrowEdge: .top) {
                connectionMenu
            }
            .accessibilityLabel("Account: \(accountName)")

            if footerHovered {
                Button(action: onSettings) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 13))
                        .foregroundStyle(NuiColors.macSidebarTextMuted)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(MacSidebarRowStyle(cornerRadius: 6))
                .help("Settings")
                .accessibilityLabel("Settings")
                .accessibilityIdentifier("sidebar.settings")
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .onHover { footerHovered = $0 }
    }

    private var connectionMenu: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let profile = model.profile {
                VStack(alignment: .leading, spacing: 2) {
                    Text(profile.name)
                        .font(.system(size: 13, weight: .semibold))
                    Text(profile.baseURL)
                        .font(.system(size: 11))
                        .foregroundStyle(NuiColors.textMuted)
                        .lineLimit(1)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                Divider()
                    .padding(.vertical, 2)
            }
            ForEach(model.savedAccounts) { account in
                Button {
                    connectionPopover = false
                    Task { await model.activateAccount(account) }
                } label: {
                    HStack(spacing: 6) {
                        Text(account.label)
                            .lineLimit(1)
                        Spacer()
                        if model.account?.id == account.id {
                            Image(systemName: "checkmark")
                        }
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 13))
                .padding(.horizontal, 8)
                .frame(height: 28, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            Divider()
                .padding(.vertical, 2)
            Button("Manage Accounts…") {
                connectionPopover = false
                accountsPresented = true
            }
            .buttonStyle(.plain)
            .font(.system(size: 13))
            .padding(.horizontal, 8)
            .frame(height: 28, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            Button("Settings…") {
                connectionPopover = false
                onSettings()
            }
            .buttonStyle(.plain)
            .font(.system(size: 13))
            .padding(.horizontal, 8)
            .frame(height: 28, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .padding(6)
        .frame(width: 280)
    }

    private var accountName: String {
        if let user = model.account?.user {
            if !user.name.isEmpty { return user.name }
            if !user.email.isEmpty { return user.email }
        }
        if let label = model.account?.label, !label.isEmpty {
            return label
        }
        return "Account"
    }

    private var accountDetail: String {
        guard let profile = model.profile else { return "No connection" }
        if let host = URL(string: profile.baseURL)?.host, !host.isEmpty {
            return host
        }
        return profile.kind.displayName
    }
}

/// Row hover/press fill used by the sidebar's flat rows.
struct MacSidebarRowStyle: ButtonStyle {
    var cornerRadius: CGFloat = 6

    func makeBody(configuration: Configuration) -> some View {
        Row(configuration: configuration, cornerRadius: cornerRadius)
    }

    private struct Row: View {
        let configuration: Configuration
        let cornerRadius: CGFloat
        @State private var hovering = false

        var body: some View {
            configuration.label
                .background(
                    (hovering || configuration.isPressed)
                        ? NuiColors.macSidebarHover
                        : Color.clear,
                    in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                )
                .onHover { hovering = $0 }
        }
    }
}

/// Outlined funnel used for the chat-list filter, matching the reference's
/// filter glyph (SF Symbols has no `funnel` on the macOS 14 runtime).
private struct MacFunnelShape: Shape {
    func path(in rect: CGRect) -> Path {
        let width = rect.width
        let height = rect.height
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + width * 0.08, y: rect.minY + height * 0.08))
        path.addLine(to: CGPoint(x: rect.maxX - width * 0.08, y: rect.minY + height * 0.08))
        path.addLine(to: CGPoint(x: rect.midX + width * 0.13, y: rect.minY + height * 0.55))
        path.addLine(to: CGPoint(x: rect.midX + width * 0.13, y: rect.maxY - height * 0.05))
        path.addLine(to: CGPoint(x: rect.midX - width * 0.13, y: rect.maxY - height * 0.24))
        path.addLine(to: CGPoint(x: rect.midX - width * 0.13, y: rect.minY + height * 0.55))
        path.closeSubpath()
        return path
    }
}

/// Persistent filled row used by the New chat button.
private struct MacSidebarFilledRowStyle: ButtonStyle {
    var cornerRadius: CGFloat = 10

    @ViewBuilder
    func makeBody(configuration: Configuration) -> some View {
        if #available(macOS 26.0, *) {
            configuration.label
                .glassEffect(
                    .regular.interactive(),
                    in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                )
                .opacity(configuration.isPressed ? 0.9 : 1)
        } else {
            Row(configuration: configuration, cornerRadius: cornerRadius)
        }
    }

    private struct Row: View {
        let configuration: Configuration
        let cornerRadius: CGFloat
        @State private var hovering = false

        var body: some View {
            configuration.label
                .background(
                    hovering ? NuiColors.macSidebarFillHover : NuiColors.macSidebarFill,
                    in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                )
                .opacity(configuration.isPressed ? 0.9 : 1)
                .onHover { hovering = $0 }
        }
    }
}
#endif
