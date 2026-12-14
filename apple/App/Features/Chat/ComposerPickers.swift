import NuiCore
import SwiftUI

/// Composer tool picker (Open WebUI). Each switch adds the tool to the
/// `tool_ids` sent with the next turn. OAuth-disconnected MCP servers can be
/// connected but not enabled.
struct ComposerToolsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    /// When true the switches edit the account's default tool set instead of
    /// the current conversation's per-turn selection.
    var editsDefaults = false

    private func isSelected(_ tool: OpenWebUITool) -> Bool {
        editsDefaults ? model.isDefaultTool(tool.id) : model.selectedToolIDs.contains(tool.id)
    }

    private func toggle(_ tool: OpenWebUITool) {
        if editsDefaults {
            model.toggleDefaultTool(tool.id)
        } else {
            model.toggleComposerTool(tool.id)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if model.isLoadingComposerTools {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                    .padding(.vertical, 24)
                } else if let error = model.composerToolsError {
                    Text(error)
                        .font(NuiTypography.caption)
                        .foregroundStyle(NuiColors.danger)
                } else if model.composerTools.isEmpty {
                    Text("No tools available.")
                        .font(NuiTypography.body)
                        .foregroundStyle(NuiColors.textMuted)
                } else {
                    Section {
                        ForEach(model.composerTools) { tool in
                            toolRow(tool)
                        }
                    } footer: {
                        Text(
                            editsDefaults
                                ? "These tools are enabled on every new chat."
                                : "Tools and MCP servers are sent with your next message."
                        )
                    }
                }
            }
            .navigationTitle("Tools")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        Task { await model.loadComposerTools() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("Refresh tools")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task { await model.loadComposerTools() }
            #if os(iOS)
            .presentationDetents([.medium, .large])
            #endif
        }
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 460)
        #endif
    }

    @ViewBuilder
    private func toolRow(_ tool: OpenWebUITool) -> some View {
        let canConnect = !tool.authenticated && tool.id.hasPrefix("server:mcp:")
        HStack(spacing: 12) {
            Image(systemName: "wrench.and.screwdriver")
                .foregroundStyle(
                    isSelected(tool)
                        ? NuiColors.accent
                        : NuiColors.textMuted
                )
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 2) {
                Text(tool.name)
                    .font(NuiTypography.body)
                    .foregroundStyle(NuiColors.text)
                if !tool.authenticated {
                    Text(canConnect ? "Sign in to connect" : "Unavailable")
                        .font(NuiTypography.caption)
                        .foregroundStyle(NuiColors.textMuted)
                } else if let description = tool.toolDescription, !description.isEmpty {
                    Text(description)
                        .font(NuiTypography.caption)
                        .foregroundStyle(NuiColors.textMuted)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            if tool.authenticated {
                Toggle(
                    tool.name,
                    isOn: Binding(
                        get: { isSelected(tool) },
                        set: { isOn in
                            if isOn != isSelected(tool) {
                                toggle(tool)
                            }
                        }
                    )
                )
                .labelsHidden()
                .accessibilityLabel(tool.name)
                .accessibilityIdentifier("composer.tool.\(tool.id)")
            } else if canConnect {
                Button("Connect") {
                    if let url = model.hostedMCPOAuthURL(for: tool.id) {
                        openURL(url)
                    }
                }
                .font(.system(size: 13, weight: .semibold))
                .buttonStyle(.borderless)
                .disabled(model.hostedMCPOAuthURL(for: tool.id) == nil)
                .accessibilityIdentifier("composer.tool.connect.\(tool.id)")
            } else {
                Text("Unavailable")
                    .font(NuiTypography.caption)
                    .foregroundStyle(NuiColors.textFaint)
            }
        }
        .padding(.vertical, 2)
    }
}

/// Composer folder picker. An existing chat is moved immediately; a new chat
/// stores the folder and applies it when the chat is created on send.
struct ComposerFolderView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    folderRow(
                        title: "None",
                        systemImage: "minus.circle",
                        selected: model.composerFolderID == nil
                    ) {
                        select(nil)
                    }
                    ForEach(model.folders) { folder in
                        folderRow(
                            title: folder.name,
                            systemImage: "folder",
                            selected: folder.id == model.composerFolderID
                        ) {
                            select(folder.id)
                        }
                    }
                } footer: {
                    if model.folders.isEmpty {
                        Text("No folders yet. Create one from the drawer or Settings.")
                    }
                }
            }
            .navigationTitle("Move to folder")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                if model.folders.isEmpty {
                    await model.loadFolders()
                }
            }
            #if os(iOS)
            .presentationDetents([.medium])
            #endif
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 420)
        #endif
    }

    private func select(_ folderID: String?) {
        model.setComposerFolder(folderID)
        dismiss()
    }

    private func folderRow(
        title: String,
        systemImage: String,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .foregroundStyle(selected ? NuiColors.accent : NuiColors.textMuted)
                    .frame(width: 22)
                Text(title)
                    .font(NuiTypography.body)
                    .foregroundStyle(NuiColors.text)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if selected {
                    Image(systemName: "checkmark")
                        .foregroundStyle(NuiColors.accent)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("composer.folder.\(title)")
    }
}
