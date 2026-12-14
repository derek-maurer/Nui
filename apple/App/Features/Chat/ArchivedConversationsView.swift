import NuiCore
import SwiftUI

/// Archived chats are a first-class destination, matching RN `archived.tsx`
/// and Electron `ArchivedScreen`. Without this screen archiving was one-way.
struct ArchivedConversationsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let onOpenConversation: (ConversationSummary) -> Void

    @State private var query = ""
    @State private var deleteTarget: ConversationSummary?

    private var filtered: [ConversationSummary] {
        let value = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return model.archivedConversations }
        return model.archivedConversations.filter {
            $0.title.localizedCaseInsensitiveContains(value)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if model.isLoadingArchived && model.archivedConversations.isEmpty {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                    .padding(.vertical, 30)
                } else if filtered.isEmpty {
                    ContentUnavailableView(
                        query.isEmpty ? "No Archived Chats" : "No Results",
                        systemImage: query.isEmpty ? "archivebox" : "magnifyingglass",
                        description: Text(
                            query.isEmpty
                                ? "Chats you archive will appear here."
                                : "Try a different search."
                        )
                    )
                } else {
                    ForEach(filtered) { conversation in
                        Button {
                            onOpenConversation(conversation)
                            dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(conversation.title)
                                    .font(NuiTypography.body)
                                    .foregroundStyle(NuiColors.text)
                                    .lineLimit(1)
                                Text(
                                    NuiTimestamp.date(from: conversation.updatedAt)
                                        .formatted(.relative(presentation: .named))
                                )
                                .font(NuiTypography.caption)
                                .foregroundStyle(NuiColors.textFaint)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .swipeActions {
                            Button {
                                Task { await model.unarchiveConversation(conversation) }
                            } label: {
                                Label("Unarchive", systemImage: "tray.and.arrow.up")
                            }
                            .tint(.teal)
                            Button(role: .destructive) {
                                deleteTarget = conversation
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                        .contextMenu {
                            Button {
                                Task { await model.unarchiveConversation(conversation) }
                            } label: {
                                Label("Move Back to Chats", systemImage: "tray.and.arrow.up")
                            }
                            Button {
                                model.presentConversationInfo(conversation)
                            } label: {
                                Label("Info", systemImage: "info.circle")
                            }
                            Button(role: .destructive) {
                                deleteTarget = conversation
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                }
            }
            .searchable(text: $query, prompt: "Search archived chats")
            .navigationTitle("Archived Chats")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .refreshable { await model.loadArchivedConversations() }
            .task { await model.loadArchivedConversations() }
            .confirmationDialog(
                "Delete this conversation?",
                isPresented: Binding(
                    get: { deleteTarget != nil },
                    set: { if !$0 { deleteTarget = nil } }
                ),
                presenting: deleteTarget
            ) { conversation in
                Button("Delete", role: .destructive) {
                    deleteTarget = nil
                    Task {
                        await model.deleteConversation(conversation)
                        await model.loadArchivedConversations()
                    }
                }
                Button("Cancel", role: .cancel) { deleteTarget = nil }
            } message: { _ in
                Text("This removes the conversation from the server.")
            }
            #if os(macOS)
            .frame(minWidth: 480, minHeight: 460)
            #endif
        }
    }
}
