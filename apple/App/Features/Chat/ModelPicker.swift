import NuiCore
import SwiftUI

enum ModelPickerMode {
    /// Selecting a model switches the current conversation.
    case chat
    /// Selecting a model stores the default for new chats.
    case defaultModel
}

/// Model picker shared by the composer and Settings: favorites first, then one
/// collapsible section per inference provider, with per-row actions to favorite
/// a model or make it the default.
struct ModelPickerView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var mode: ModelPickerMode = .chat

    @State private var query = ""
    @State private var collapsed: Set<String> = []

    private static let sourceNames: [String: String] = [
        "ollama": "Ollama",
        "opencode": "OpenCode",
        "openai": "OpenAI",
        "openrouter": "OpenRouter",
        "anthropic": "Anthropic",
        "groq": "Groq",
        "zen": "Zen",
        "google": "Google",
        "mistral": "Mistral",
        "hermes": "Hermes"
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                searchField
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        if mode == .defaultModel {
                            serverDefaultRow
                        }
                        ForEach(sections) { section in
                            // Scope row identity per section: a pinned model is
                            // rendered in Favorites and again under its provider,
                            // and a flat LazyVStack would otherwise drop the
                            // duplicate ids from the second section.
                            VStack(alignment: .leading, spacing: 1) {
                                sectionHeader(section)
                                if !isCollapsed(section) {
                                    ForEach(section.models) { chatModel in
                                        modelRow(chatModel)
                                    }
                                }
                            }
                        }
                        if sections.isEmpty {
                            Text(emptyText)
                                .font(.system(size: 14))
                                .foregroundStyle(NuiColors.textMuted)
                                .frame(maxWidth: .infinity)
                                .padding(.top, 40)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                }
            }
            .background(NuiColors.background)
            .navigationTitle(mode == .defaultModel ? "Default Model" : "Select Model")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        #endif
        .task {
            await model.refreshModelsIfNeeded()
        }
    }

    // MARK: - Header

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13))
                .foregroundStyle(NuiColors.textMuted)
            TextField("Filter models or providers", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .autocorrectionDisabled()
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(NuiColors.textMuted)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(NuiColors.text.opacity(0.06), in: Capsule())
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var serverDefaultRow: some View {
        Button {
            model.setDefaultModel(nil)
            dismiss()
        } label: {
            HStack(spacing: 10) {
                checkmark(visible: model.defaultModelID == nil)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Server default")
                        .font(.system(size: 15))
                        .foregroundStyle(NuiColors.text)
                    Text("Use whichever model is first in the list")
                        .font(.system(size: 12))
                        .foregroundStyle(NuiColors.textMuted)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func sectionHeader(_ section: ModelSourceGroup) -> some View {
        Button {
            toggle(section)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isCollapsed(section) ? "chevron.right" : "chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(NuiColors.textFaint)
                    .frame(width: 14)
                Text(section.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(NuiColors.text)
                Spacer(minLength: 0)
                Text("\(section.models.count)")
                    .font(.system(size: 11))
                    .foregroundStyle(NuiColors.textFaint)
            }
            .padding(.horizontal, 10)
            .padding(.top, 14)
            .padding(.bottom, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(section.title), \(section.models.count) models")
        .accessibilityValue(isCollapsed(section) ? "Collapsed" : "Expanded")
    }

    // MARK: - Rows

    private func modelRow(_ chatModel: ChatModel) -> some View {
        let selected = isSelected(chatModel)
        let isDefault = chatModel.id == model.defaultModelID
        let isPinned = model.isPinnedModel(chatModel.id)

        return HStack(spacing: 6) {
            Button {
                select(chatModel)
            } label: {
                HStack(spacing: 10) {
                    checkmark(visible: selected)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(chatModel.name.isEmpty ? chatModel.id : chatModel.name)
                            .font(.system(size: 15))
                            .foregroundStyle(NuiColors.text)
                            .lineLimit(2)
                        if !chatModel.name.isEmpty, chatModel.name != chatModel.id {
                            Text(chatModel.id)
                                .font(.system(size: 12))
                                .foregroundStyle(NuiColors.textMuted)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)

                    if isDefault {
                        Image(systemName: "bookmark.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(NuiColors.accentText)
                            .accessibilityLabel("Default model")
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(chatModel.name.isEmpty ? chatModel.id : chatModel.name)

            Menu {
                Button {
                    model.setDefaultModel(isDefault ? nil : chatModel.id)
                } label: {
                    Label(
                        isDefault ? "Remove as default for new chats" : "Set as default for new chats",
                        systemImage: isDefault ? "bookmark.slash" : "bookmark"
                    )
                }
                Button {
                    model.togglePinnedModel(chatModel.id)
                } label: {
                    Label(
                        isPinned ? "Unpin from favorites" : "Pin to favorites",
                        systemImage: isPinned ? "heart.slash" : "heart"
                    )
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(NuiColors.textMuted)
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .accessibilityLabel("Model actions for \(chatModel.name)")
        }
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .frame(minHeight: 44)
        .background(
            selected ? NuiColors.text.opacity(0.06) : Color.clear,
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .contextMenu {
            Button {
                model.setDefaultModel(isDefault ? nil : chatModel.id)
            } label: {
                Label(
                    isDefault ? "Remove as default" : "Set as default",
                    systemImage: isDefault ? "bookmark.slash" : "bookmark"
                )
            }
            Button {
                model.togglePinnedModel(chatModel.id)
            } label: {
                Label(
                    isPinned ? "Unpin from favorites" : "Pin to favorites",
                    systemImage: isPinned ? "heart.slash" : "heart"
                )
            }
        }
    }

    private func checkmark(visible: Bool) -> some View {
        Image(systemName: "checkmark")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(NuiColors.accentText)
            .frame(width: 18)
            .opacity(visible ? 1 : 0)
    }

    // MARK: - Data

    private var sections: [ModelSourceGroup] {
        ModelGrouping.sections(
            models: model.models,
            query: query,
            pinnedIDs: model.pinnedModelIDs
        )
    }

    private var emptyText: String {
        if model.models.isEmpty {
            return "No models available"
        }
        return "No models match \u{201C}\(query)\u{201D}"
    }

    // MARK: - Selection

    private func isSelected(_ chatModel: ChatModel) -> Bool {
        switch mode {
        case .chat: chatModel.id == model.selectedModelID
        case .defaultModel: chatModel.id == model.defaultModelID
        }
    }

    private func select(_ chatModel: ChatModel) {
        switch mode {
        case .chat:
            model.selectedModelID = chatModel.id
        case .defaultModel:
            model.setDefaultModel(chatModel.id)
        }
        dismiss()
    }

    private func isCollapsed(_ section: ModelSourceGroup) -> Bool {
        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return false
        }
        return collapsed.contains(section.id)
    }

    private func toggle(_ section: ModelSourceGroup) {
        if collapsed.contains(section.id) {
            collapsed.remove(section.id)
        } else {
            collapsed.insert(section.id)
        }
    }
}
