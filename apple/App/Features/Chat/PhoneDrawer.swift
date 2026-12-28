#if os(iOS)
import NuiCore
import SwiftUI

/// Conversation drawer shared by compact and regular-width layouts: a flat
/// sheet behind the page card, "Nui" title with a circular search button, tiles
/// for notes, automations and folders, then pinned and recent conversations,
/// with floating Chat and Settings controls at the bottom.
struct ConversationDrawer: View {
    @Environment(AppModel.self) private var model

    let onNewChat: () -> Void
    let onOpenConversation: (ConversationSummary) -> Void
    let onCollapse: () -> Void
    let onNotes: () -> Void
    let onFolders: () -> Void
    let onAutomations: () -> Void
    let onSettings: () -> Void
    let onSearch: () -> Void

    @State private var openFolderIDs: Set<String> = []
    @State private var renameTarget: ConversationSummary?
    @State private var renameText = ""
    @State private var deleteTarget: ConversationSummary?

    private let folderLimit = 3
    private static let footerClearance: CGFloat = 88

    private static func compactCount(_ count: Int) -> String {
        if count >= 1_000 {
            let value = Double(count) / 1_000
            return String(format: "%.1fk", value)
        }
        return "\(count)"
    }

    var body: some View {
        VStack(spacing: 0) {
            header

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    if model.capabilities.notes {
                        tile("Notes", systemImage: "doc.text", identifier: "sidebar.notes", action: onNotes)
                    }
                    if model.capabilities.automations {
                        tile("Automations", systemImage: "bolt", identifier: "sidebar.automations", action: onAutomations)
                    }
                    if model.capabilities.serverConversations {
                        tile(
                            "Archived Chats",
                            systemImage: "archivebox",
                            identifier: "sidebar.archived"
                        ) {
                            model.archivedPresented = true
                        }
                    }

                    foldersSection
                    pinnedSection
                    recentsSection

                    if model.isLoadingConversations && model.conversations.isEmpty {
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Loading conversations…")
                                .font(.system(size: 13))
                                .foregroundStyle(NuiColors.textMuted)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 14)
                    } else if visibleConversations.isEmpty && !model.isLoadingConversations {
                        Text("No conversations yet")
                            .font(.system(size: 14))
                            .foregroundStyle(NuiColors.textMuted)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 32)
                    }

                    loadMoreConversationsFooter
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, Self.footerClearance)
            }
            .scrollDismissesKeyboard(.immediately)
        }
        .background(NuiColors.drawerBackground.ignoresSafeArea())
        .overlay(alignment: .bottom) {
            footer
        }
        .sheet(item: $renameTarget) { conversation in
            renameSheet(conversation)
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
        #if os(iOS)
        // In the split sidebar this keeps the platform title ("Chats") from
        // stacking above the drawer's own header. Outside a navigation stack
        // (the compact overlay) it is a no-op.
        .toolbar(.hidden, for: .navigationBar)
        #endif
    }

    // MARK: - Header

    private var header: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                Text("Nui")
                    .font(.system(size: 26, weight: .bold))
                    .tracking(-0.6)
                    .foregroundStyle(NuiColors.text)

                Spacer(minLength: 8)

                Button {
                    Haptics.tap()
                    onSearch()
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(NuiColors.text)
                        .frame(width: 44, height: 44)
                        .background(NuiColors.text.opacity(0.06), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Search conversations")
                .accessibilityIdentifier("drawer.search")

                Button {
                    Haptics.tap()
                    NuiKeyboard.dismiss()
                    onCollapse()
                } label: {
                    Image(systemName: "sidebar.leading")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(NuiColors.text)
                        .frame(width: 44, height: 44)
                        .background(NuiColors.text.opacity(0.06), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Hide conversations")
                .accessibilityIdentifier("sidebar.toggle")
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    // MARK: - Sections

    private func tile(
        _ title: String,
        systemImage: String,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            Haptics.tap()
            NuiKeyboard.dismiss()
            action()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .font(.system(size: 17))
                    .frame(width: 22)
                Text(title)
                    .font(.system(size: 15))
                Spacer(minLength: 0)
            }
            .foregroundStyle(NuiColors.text)
            .padding(.horizontal, 8)
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(DrawerRowStyle())
        .accessibilityIdentifier(identifier)
    }

    @ViewBuilder
    private var foldersSection: some View {
        if model.capabilities.folders {
            HStack(spacing: 8) {
                Button("Folders") {
                    NuiKeyboard.dismiss()
                    onFolders()
                }
                    .buttonStyle(.plain)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(NuiColors.text)
                    .accessibilityIdentifier("sidebar.folders")
                Spacer()
                Button {
                    NuiKeyboard.dismiss()
                    onFolders()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(NuiColors.textMuted)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("New folder")
            }
            .padding(.horizontal, 8)
            .padding(.top, 20)
            .padding(.bottom, 4)

            ForEach(visibleFolders) { folder in
                folderTile(folder)
            }
        }
    }

    private func folderTile(_ folder: Folder) -> some View {
        let expanded = openFolderIDs.contains(folder.id)
        let conversations = model.conversations
            .filter { $0.folderID == folder.id }
            .sorted { $0.updatedAt > $1.updatedAt }

        return VStack(alignment: .leading, spacing: 1) {
            Button {
                Haptics.tap()
                if expanded {
                    openFolderIDs.remove(folder.id)
                } else {
                    openFolderIDs.insert(folder.id)
                }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: expanded ? "folder.fill" : "folder")
                        .font(.system(size: 17))
                        .frame(width: 22)
                        .foregroundStyle(NuiColors.textMuted)
                    Text(folder.name)
                        .font(.system(size: 15))
                        .foregroundStyle(NuiColors.text)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if folder.unreadCount > 0 {
                        Text(Self.compactCount(folder.unreadCount))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(NuiColors.accentText)
                            .padding(.horizontal, 5)
                            .frame(minWidth: 16, minHeight: 16)
                            .background(
                                NuiColors.accentSoft,
                                in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                            )
                            .accessibilityLabel("\(folder.unreadCount) unread")
                    }
                    if !conversations.isEmpty {
                        Text("\(conversations.count)")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(NuiColors.textMuted)
                    }
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(NuiColors.textFaint)
                }
                .padding(.horizontal, 8)
                .frame(height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(DrawerRowStyle())
            .accessibilityLabel("\(folder.name) folder")

            if expanded {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(conversations.prefix(4)) { conversation in
                        conversationRow(conversation, indented: true)
                    }
                    if conversations.isEmpty {
                        Text("No conversations in this folder")
                            .font(.system(size: 13))
                            .foregroundStyle(NuiColors.textFaint)
                            .padding(.leading, 42)
                            .padding(.vertical, 6)
                    }
                    Button("See all conversations") { onFolders() }
                        .buttonStyle(.plain)
                        .font(.system(size: 13))
                        .foregroundStyle(NuiColors.textMuted)
                        .padding(.leading, 42)
                        .padding(.vertical, 6)
                }
                .padding(.bottom, 4)
            }
        }
    }

    @ViewBuilder
    private var pinnedSection: some View {
        if !model.pinnedConversations.isEmpty {
            sectionHeader("Pinned")
            ForEach(model.pinnedConversations) { conversation in
                conversationRow(conversation)
            }
        }
    }

    @ViewBuilder
    private var recentsSection: some View {
        if !visibleConversations.isEmpty {
            sectionHeader("Recents")
            ForEach(visibleConversations) { conversation in
                conversationRow(conversation)
            }
        }
    }

    @ViewBuilder
    private var loadMoreConversationsFooter: some View {
        if model.canLoadMoreConversations {
            HStack(spacing: 8) {
                if model.isLoadingMoreConversations {
                    ProgressView()
                        .controlSize(.small)
                    Text("Loading more…")
                        .font(.system(size: 13))
                        .foregroundStyle(NuiColors.textMuted)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .onAppear {
                guard !model.isLoadingMoreConversations else { return }
                Task { await model.loadMoreConversations() }
            }
            .accessibilityIdentifier("conversations.loadMore")
        }
    }

    private var visibleConversations: [ConversationSummary] {
        model.recentConversations.sorted { $0.updatedAt > $1.updatedAt }
    }

    private var visibleFolders: [Folder] {
        let ranked = model.folders.sorted { lhs, rhs in
            let left = max(
                lhs.updatedAt,
                model.conversations.filter { $0.folderID == lhs.id }.map(\.updatedAt).max() ?? 0
            )
            let right = max(
                rhs.updatedAt,
                model.conversations.filter { $0.folderID == rhs.id }.map(\.updatedAt).max() ?? 0
            )
            if left == right { return lhs.name < rhs.name }
            return left > right
        }
        return Array(ranked.prefix(folderLimit))
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(NuiColors.text)
            .padding(.horizontal, 8)
            .padding(.top, 20)
            .padding(.bottom, 4)
    }

    private func conversationRow(
        _ conversation: ConversationSummary,
        indented: Bool = false
    ) -> some View {
        let isActive = model.activeConversationID == conversation.id
        return Button {
            Haptics.tap()
            NuiKeyboard.dismiss()
            onOpenConversation(conversation)
        } label: {
            HStack(spacing: 8) {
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
                    .font(.system(size: indented ? 14 : 15))
                    .foregroundStyle(isActive ? NuiColors.text : NuiColors.text.opacity(0.94))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.leading, indented ? 34 : 0)
            .frame(height: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(DrawerRowStyle(isActive: isActive))
        .contextMenu {
            Button {
                Task { await model.togglePinned(conversation) }
            } label: {
                Label(
                    conversation.pinned ? "Unpin" : "Pin",
                    systemImage: conversation.pinned ? "pin.slash" : "pin"
                )
            }
            Button("Rename") {
                renameText = conversation.title
                renameTarget = conversation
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
        .accessibilityLabel(conversation.title)
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 12) {
            Button {
                Haptics.tap()
                NuiKeyboard.dismiss()
                onNewChat()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus")
                        .font(.system(size: 15, weight: .semibold))
                    Text("Chat")
                        .font(.system(size: 15, weight: .semibold))
                }
                .foregroundStyle(NuiColors.onAccent)
                .padding(.horizontal, 18)
                .frame(height: 46)
                .modifier(DrawerChatGlassModifier())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("New chat")
            .accessibilityIdentifier("sidebar.newChat")

            Spacer(minLength: 8)

            NuiGlassIconButton(
                systemImage: "gearshape",
                label: "Settings",
                size: 46,
                identifier: "sidebar.settings"
            ) {
                Haptics.tap()
                NuiKeyboard.dismiss()
                onSettings()
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 10)
        .padding(.top, 8)
    }

    // MARK: - Rename

    private func renameSheet(_ conversation: ConversationSummary) -> some View {
        NavigationStack {
            Form {
                TextField("Title", text: $renameText)
                    .accessibilityIdentifier("conversation.rename")
            }
            .navigationTitle("Rename Conversation")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { renameTarget = nil }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let title = renameText
                        renameTarget = nil
                        Task { await model.renameConversation(conversation, to: title) }
                    }
                    .disabled(renameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .presentationDetents([.height(180)])
    }
}

/// Row fill for the drawer: plain at rest, tinted while pressed or selected.
struct DrawerRowStyle: ButtonStyle {
    var isActive: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                (isActive || configuration.isPressed)
                    ? NuiColors.text.opacity(0.07)
                    : Color.clear,
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
    }
}

/// The drawer's floating Chat pill: accented Liquid Glass on iOS 26+, with the
/// original teal capsule on earlier releases.
private struct DrawerChatGlassModifier: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(
                .regular.tint(NuiColors.accent).interactive(),
                in: Capsule()
            )
        } else {
            content.background(NuiColors.accent, in: Capsule())
        }
    }
}

private enum Haptics {
    static func tap() {
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #endif
    }
}
#endif
