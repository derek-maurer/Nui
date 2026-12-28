#if os(iOS)
import NuiCore
import SwiftUI

/// Modal conversation search opened from the drawer's magnifying glass.
///
/// The drawer itself no longer grows an inline text field; the button presents
/// this screen, focuses the field so the keyboard opens with it, and filters
/// the loaded conversations as the query changes.
struct ConversationSearchView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let onOpenConversation: (ConversationSummary) -> Void

    @State private var query = ""
    @FocusState private var searchFocused: Bool

    private var needle: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var results: [ConversationSummary] {
        model.conversations
            .filter { needle.isEmpty || $0.title.localizedCaseInsensitiveContains(needle) }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    var body: some View {
        VStack(spacing: 0) {
            searchHeader
            Divider()
            resultsContent
        }
        .background(NuiColors.drawerBackground.ignoresSafeArea())
        .task {
            // The sheet's presentation transition can swallow an immediate
            // focus request, so wait for it to settle before opening the
            // keyboard.
            try? await Task.sleep(for: .milliseconds(350))
            searchFocused = true
        }
        .onDisappear {
            searchFocused = false
        }
    }

    // MARK: - Search field

    private var searchHeader: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15))
                    .foregroundStyle(NuiColors.textMuted)

                TextField("Search conversations", text: $query)
                    .font(.system(size: 16))
                    .textFieldStyle(.plain)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .focused($searchFocused)
                    .accessibilityIdentifier("conversation.search")

                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(NuiColors.textMuted)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                    .accessibilityIdentifier("conversation.search.clear")
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 40)
            .background(NuiColors.text.opacity(0.06), in: Capsule())

            Button("Cancel") {
                dismiss()
            }
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(NuiColors.accentText)
            .accessibilityIdentifier("conversation.search.cancel")
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    // MARK: - Results

    @ViewBuilder
    private var resultsContent: some View {
        if model.isLoadingConversations && model.conversations.isEmpty {
            VStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                Text("Loading conversations…")
                    .font(.system(size: 13))
                    .foregroundStyle(NuiColors.textMuted)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if results.isEmpty {
            ContentUnavailableView(
                needle.isEmpty ? "No Conversations" : "No Results",
                systemImage: needle.isEmpty ? "bubble.left.and.bubble.right" : "magnifyingglass",
                description: Text(
                    needle.isEmpty
                        ? "Start a chat and it will show up here."
                        : "Try a different search."
                )
            )
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    sectionHeader(needle.isEmpty ? "All Conversations" : "Results")

                    ForEach(results) { conversation in
                        resultRow(conversation)
                    }

                    loadMoreFooter
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.immediately)
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(NuiColors.textMuted)
            .textCase(.uppercase)
            .tracking(0.4)
            .padding(.horizontal, 8)
            .padding(.top, 16)
            .padding(.bottom, 6)
    }

    private func resultRow(_ conversation: ConversationSummary) -> some View {
        Button {
            searchFocused = false
            onOpenConversation(conversation)
            dismiss()
        } label: {
            HStack(spacing: 10) {
                if conversation.active {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(NuiColors.accent)
                        .accessibilityLabel("Generating")
                } else if conversation.isUnread && model.activeConversationID != conversation.id {
                    Circle()
                        .fill(NuiColors.accent)
                        .frame(width: 6, height: 6)
                        .accessibilityLabel("Unread")
                }
                Image(systemName: conversation.pinned ? "pin.fill" : "bubble.left")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(NuiColors.textFaint)
                    .frame(width: 18)

                VStack(alignment: .leading, spacing: 3) {
                    Text(conversation.title.isEmpty ? "New Chat" : conversation.title)
                        .font(.system(size: 15))
                        .foregroundStyle(NuiColors.text)
                        .lineLimit(1)

                    Text(
                        NuiTimestamp.date(from: conversation.updatedAt)
                            .formatted(.relative(presentation: .named))
                    )
                    .font(.system(size: 11))
                    .foregroundStyle(NuiColors.textFaint)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(DrawerRowStyle(isActive: model.activeConversationID == conversation.id))
        .accessibilityLabel(conversation.title)
        .accessibilityIdentifier("conversation.search.row.\(conversation.id)")
    }

    @ViewBuilder
    private var loadMoreFooter: some View {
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
            .accessibilityIdentifier("conversation.search.loadMore")
        }
    }
}
#endif
