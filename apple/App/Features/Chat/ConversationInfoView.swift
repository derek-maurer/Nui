import NuiCore
import SwiftUI
import UniformTypeIdentifiers

#if canImport(AppKit)
import AppKit
#endif

/// Metadata and the full action set for a conversation, mirroring the RN
/// `ConversationInfoSheet` / Electron `ConversationInfoModal`.
struct ConversationInfoView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let conversation: ConversationSummary

    @State private var renamePresented = false
    @State private var renameText = ""
    @State private var deletePresented = false
    @State private var copied = false
    @State private var exporting = false
    @State private var exportURL: URL?

    private var liveConversation: ConversationSummary {
        model.conversations.first { $0.id == conversation.id }
            ?? model.archivedConversations.first { $0.id == conversation.id }
            ?? conversation
    }

    private var folderName: String {
        guard let folderID = liveConversation.folderID else { return "None" }
        return model.folders.first { $0.id == folderID }?.name ?? "Folder"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    metadata
                    actions
                }
                .padding(18)
            }
            .background(NuiColors.background)
            .navigationTitle("Conversation Info")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .alert("Rename Conversation", isPresented: $renamePresented) {
                TextField("Title", text: $renameText)
                Button("Cancel", role: .cancel) {}
                Button("Save") {
                    let value = renameText
                    Task {
                        await model.renameConversation(liveConversation, to: value)
                        dismiss()
                    }
                }
            }
            .confirmationDialog(
                "Delete this conversation?",
                isPresented: $deletePresented,
                titleVisibility: .visible
            ) {
                Button("Delete", role: .destructive) {
                    Task {
                        await model.deleteConversation(liveConversation)
                        dismiss()
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This removes the conversation from the server.")
            }
            #if os(iOS)
            .sheet(
                isPresented: Binding(
                    get: { exportURL != nil },
                    set: { if !$0 { exportURL = nil } }
                )
            ) {
                if let exportURL {
                    NuiShareSheet(items: [exportURL])
                }
            }
            #endif
            #if os(macOS)
            .frame(minWidth: 440, minHeight: 420)
            #endif
        }
    }

    @MainActor
    private func exportConversation() {
        exporting = true
        Task {
            defer { exporting = false }
            guard let url = await model.exportConversationJSON(liveConversation) else {
                return
            }
            #if os(macOS)
            saveExportedFile(url)
            #else
            exportURL = url
            #endif
        }
    }

    #if os(macOS)
    private func saveExportedFile(_ source: URL) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = source.lastPathComponent
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        do {
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.copyItem(at: source, to: destination)
            NuiToastCenter.shared.show("Conversation exported")
        } catch {
            NuiToastCenter.shared.show("Could not save the export")
        }
    }
    #endif

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(liveConversation.title)
                .font(NuiTypography.title)
                .foregroundStyle(NuiColors.text)
            HStack(spacing: 8) {
                if liveConversation.pinned {
                    Label("Pinned", systemImage: "pin.fill")
                }
                if liveConversation.archived {
                    Label("Archived", systemImage: "archivebox")
                }
                Text(liveConversation.model ?? model.selectedModel?.name ?? "No model")
                    .lineLimit(1)
            }
            .font(NuiTypography.caption)
            .foregroundStyle(NuiColors.textMuted)
        }
    }

    private var metadata: some View {
        VStack(spacing: 0) {
            infoRow("Created", NuiTimestamp.date(from: liveConversation.createdAt)
                .formatted(date: .abbreviated, time: .shortened))
            Divider().overlay(NuiColors.border)
            infoRow("Updated", NuiTimestamp.date(from: liveConversation.updatedAt)
                .formatted(date: .abbreviated, time: .shortened))
            Divider().overlay(NuiColors.border)
            infoRow("Folder", folderName)
            Divider().overlay(NuiColors.border)
            infoRow("Messages", messageCount)
            Divider().overlay(NuiColors.border)
            infoRow("Conversation ID", liveConversation.id, monospaced: true)
        }
        .nuiCard(padding: 0)
    }

    private var messageCount: String {
        guard model.chat?.conversationID == liveConversation.id else { return "—" }
        return "\(model.chat?.messages.count ?? 0)"
    }

    private var actions: some View {
        VStack(spacing: 2) {
            Button {
                renameText = liveConversation.title
                renamePresented = true
            } label: {
                Label("Rename", systemImage: "pencil")
            }
            Button {
                Task { await model.togglePinned(liveConversation) }
            } label: {
                Label(liveConversation.pinned ? "Unpin" : "Pin", systemImage: "pin")
            }
            Button {
                Task { await model.cloneConversation(liveConversation) }
            } label: {
                Label("Clone", systemImage: "plus.square.on.square")
            }
            Menu {
                Button("No Folder") {
                    Task { await model.moveConversation(liveConversation, to: nil) }
                }
                ForEach(model.folders) { folder in
                    Button(folder.name) {
                        Task { await model.moveConversation(liveConversation, to: folder.id) }
                    }
                }
            } label: {
                Label("Move to Folder", systemImage: "folder")
            }
            Button {
                Task {
                    if let url = await model.shareConversation(liveConversation) {
                        NuiPasteboard.copy(url)
                        copied = true
                        NuiToastCenter.shared.show("Share link copied")
                    }
                }
            } label: {
                Label(copied ? "Share Link Copied" : "Copy Share Link", systemImage: "link")
            }
            if model.capabilities.serverConversations {
                Button {
                    exportConversation()
                } label: {
                    Label(
                        exporting ? "Exporting…" : "Export JSON",
                        systemImage: "square.and.arrow.down"
                    )
                }
                .disabled(exporting)
                .accessibilityIdentifier("conversation.export")
            }
            Button {
                Task {
                    if liveConversation.archived {
                        await model.unarchiveConversation(liveConversation)
                    } else {
                        await model.toggleArchived(liveConversation)
                    }
                    dismiss()
                }
            } label: {
                Label(
                    liveConversation.archived ? "Move Back to Chats" : "Archive",
                    systemImage: liveConversation.archived ? "tray.and.arrow.up" : "archivebox"
                )
            }
            Button(role: .destructive) {
                deletePresented = true
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        .buttonStyle(NuiInfoActionStyle())
        .nuiCard(padding: 6)
    }

    private func infoRow(
        _ title: String,
        _ value: String,
        monospaced: Bool = false
    ) -> some View {
        HStack(alignment: .top) {
            Text(title)
                .foregroundStyle(NuiColors.textMuted)
            Spacer(minLength: 16)
            Text(value)
                .font(monospaced ? NuiTypography.mono : NuiTypography.body)
                .multilineTextAlignment(.trailing)
                .foregroundStyle(NuiColors.text)
                .textSelection(.enabled)
        }
        .font(NuiTypography.body)
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }
}

private struct NuiInfoActionStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(NuiTypography.body)
            .foregroundStyle(NuiColors.text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(
                configuration.isPressed ? NuiColors.surfaceMuted : Color.clear,
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .contentShape(Rectangle())
    }
}
