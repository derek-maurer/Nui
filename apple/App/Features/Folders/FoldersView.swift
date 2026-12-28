import NuiCore
import SwiftUI
import UniformTypeIdentifiers

struct FoldersView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let onOpenConversation: (ConversationSummary) -> Void

    @State private var path: [String]
    @State private var name = ""
    @State private var renameTarget: Folder?
    @State private var deleteTarget: Folder?
    @State private var nameAlertPresented = false

    init(
        initialFolderID: String? = nil,
        onOpenConversation: @escaping (ConversationSummary) -> Void
    ) {
        self.onOpenConversation = onOpenConversation
        _path = State(initialValue: initialFolderID.map { [$0] } ?? [])
    }

    private var rankedFolders: [Folder] {
        model.folders.sorted { lhs, rhs in
            let left = model.conversations
                .filter { $0.folderID == lhs.id }
                .map(\.updatedAt)
                .max() ?? lhs.updatedAt
            let right = model.conversations
                .filter { $0.folderID == rhs.id }
                .map(\.updatedAt)
                .max() ?? rhs.updatedAt
            return left > right
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if model.folders.isEmpty {
                    ContentUnavailableView(
                        "No Folders",
                        systemImage: "folder",
                        description: Text("Create a folder to organize conversations.")
                    )
                } else {
                    ForEach(rankedFolders) { folder in
                        NavigationLink(value: folder.id) {
                            HStack(spacing: 10) {
                                Image(systemName: "folder.fill")
                                    .foregroundStyle(NuiColors.accentText)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(folder.name)
                                        .font(NuiTypography.body)
                                    let count = model.conversations.filter {
                                        $0.folderID == folder.id
                                    }.count
                                    Text("\(count) conversation\(count == 1 ? "" : "s")")
                                        .font(NuiTypography.caption)
                                        .foregroundStyle(NuiColors.textFaint)
                                }
                                Spacer()
                                if folder.unreadCount > 0 {
                                    Text("\(folder.unreadCount)")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(NuiColors.accentText)
                                        .padding(.horizontal, 5)
                                        .frame(minWidth: 16, minHeight: 16)
                                        .background(
                                            NuiColors.accentSoft,
                                            in: RoundedRectangle(
                                                cornerRadius: 5,
                                                style: .continuous
                                            )
                                        )
                                        .accessibilityLabel("\(folder.unreadCount) unread")
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        .contextMenu {
                            Button {
                                renameTarget = folder
                                name = folder.name
                                nameAlertPresented = true
                            } label: {
                                Label("Rename", systemImage: "pencil")
                            }
                            Button(role: .destructive) {
                                deleteTarget = folder
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                        .swipeActions {
                            Button(role: .destructive) {
                                deleteTarget = folder
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                }
            }
            .navigationTitle("Folders")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        renameTarget = nil
                        name = ""
                        nameAlertPresented = true
                    } label: {
                        Label("New Folder", systemImage: "folder.badge.plus")
                    }
                    .accessibilityIdentifier("folders.new")
                }
            }
            .navigationDestination(for: String.self) { folderID in
                FolderDetailView(
                    folderID: folderID,
                    onOpenConversation: onOpenConversation
                )
            }
            .task {
                await model.loadFolders()
                await model.loadAutomations()
            }
            .alert(
                renameTarget == nil ? "New Folder" : "Rename Folder",
                isPresented: $nameAlertPresented
            ) {
                TextField("Folder name", text: $name)
                Button("Cancel", role: .cancel) {
                    name = ""
                    renameTarget = nil
                }
                Button("Save") {
                    let value = name
                    let target = renameTarget
                    name = ""
                    renameTarget = nil
                    Task {
                        if let target {
                            await model.renameFolder(target, name: value)
                        } else if let folder = await model.createFolder(name: value) {
                            path.append(folder.id)
                        }
                    }
                }
            }
            .alert(
                "Delete Folder?",
                isPresented: Binding(
                    get: { deleteTarget != nil },
                    set: { if !$0 { deleteTarget = nil } }
                ),
                presenting: deleteTarget
            ) { folder in
                Button("Delete", role: .destructive) {
                    deleteTarget = nil
                    Task { await model.deleteFolder(folder) }
                }
                Button("Cancel", role: .cancel) { deleteTarget = nil }
            } message: { folder in
                Text("“\(folder.name)” will be deleted. Its conversations remain available.")
            }
        }
        #if os(macOS)
        // A macOS sheet sizes itself to its content. Without an explicit frame
        // the NavigationStack collapses to the toolbar height and clips the
        // folder list and conversation detail.
        .frame(minWidth: 560, idealWidth: 640, minHeight: 480, idealHeight: 560)
        #endif
    }
}

private struct FolderDetailView: View {
    @Environment(AppModel.self) private var model

    let folderID: String
    let onOpenConversation: (ConversationSummary) -> Void

    @State private var folder: Folder?
    @State private var conversations: [ConversationSummary] = []
    @State private var loading = true
    @State private var editorPresented = false

    private var folderAutomations: [Automation] {
        model.automations.filter { $0.folderID == folderID }
    }

    private var attachedFiles: [JSONValue] {
        folder?.data?.files ?? []
    }

    var body: some View {
        List {
            if let prompt = folder?.data?.systemPrompt, !prompt.isEmpty {
                Section("System Prompt") {
                    Text(prompt)
                        .font(NuiTypography.callout)
                        .foregroundStyle(NuiColors.textMuted)
                        .textSelection(.enabled)
                }
            }

            if !attachedFiles.isEmpty {
                Section("Files") {
                    ForEach(Array(attachedFiles.enumerated()), id: \.offset) { _, file in
                        if let object = file.objectValue {
                            Label(
                                object["name"]?.stringValue ?? "File",
                                systemImage: "doc.fill"
                            )
                            .font(NuiTypography.callout)
                        }
                    }
                }
            }

            Section("Conversations") {
                if loading {
                    ProgressView()
                } else if conversations.isEmpty {
                    ContentUnavailableView(
                        "No Conversations",
                        systemImage: "bubble.left",
                        description: Text("Move a chat into this folder to see it here.")
                    )
                } else {
                    ForEach(conversations) { conversation in
                        Button {
                            onOpenConversation(conversation)
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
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
                            .padding(.horizontal, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .listRowInsets(
                            EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16)
                        )
                    }
                }
            }

            if !folderAutomations.isEmpty {
                Section("Folder Automations") {
                    ForEach(folderAutomations) { automation in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(automation.name)
                                    .font(NuiTypography.callout.weight(.semibold))
                                Text(AutomationSchedule.summary(automation.data.rrule))
                                    .font(NuiTypography.caption)
                                    .foregroundStyle(NuiColors.textMuted)
                            }
                            Spacer()
                            Button {
                                Task { await model.runAutomation(automation) }
                            } label: {
                                Image(systemName: "play.fill")
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Run \(automation.name)")
                            Button {
                                Task { await model.toggleAutomation(automation) }
                            } label: {
                                Image(systemName: automation.isActive ? "pause.fill" : "play.circle")
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(
                                automation.isActive ? "Pause \(automation.name)" : "Resume \(automation.name)"
                            )
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle(folder?.name ?? "Folder")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    editorPresented = true
                } label: {
                    Label("Edit Folder", systemImage: "pencil")
                }
                .accessibilityIdentifier("folder.edit")
            }
        }
        .sheet(isPresented: $editorPresented) {
            if let folder {
                FolderEditorView(folder: folder) { updated in
                    self.folder = updated
                }
            }
        }
        .task { await reload() }
        .refreshable { await reload() }
    }

    private func reload() async {
        async let loadedFolder = model.folder(id: folderID)
        async let loadedConversations = model.conversationsInFolder(id: folderID)
        folder = await loadedFolder
        conversations = await loadedConversations
        await model.loadAutomationsForFolder(id: folderID)
        loading = false
    }
}

/// Folder editor matching the RN/Electron detail sheet: name, system prompt,
/// and attached files. Files are uploaded through the same file API as chat
/// attachments and stored in `data.files` so the server applies them to every
/// conversation in the folder.
private struct FolderEditorView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let folder: Folder
    let onSaved: (Folder) -> Void

    @State private var name: String
    @State private var prompt: String
    @State private var files: [JSONValue]
    @State private var importerPresented = false
    @State private var saving = false
    @State private var uploading = false
    @State private var errorMessage: String?

    init(folder: Folder, onSaved: @escaping (Folder) -> Void) {
        self.folder = folder
        self.onSaved = onSaved
        _name = State(initialValue: folder.name)
        _prompt = State(initialValue: folder.data?.systemPrompt ?? "")
        _files = State(initialValue: folder.data?.files ?? [])
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Folder") {
                    TextField("Name", text: $name)
                        .accessibilityIdentifier("folder.name")
                    TextField("System prompt", text: $prompt, axis: .vertical)
                        .lineLimit(4...10)
                        .accessibilityIdentifier("folder.systemPrompt")
                }

                Section("Files") {
                    ForEach(Array(files.enumerated()), id: \.offset) { index, file in
                        if let object = file.objectValue {
                            HStack {
                                Image(systemName: "doc.fill")
                                    .foregroundStyle(NuiColors.accentText)
                                Text(object["name"]?.stringValue ?? "File")
                                    .lineLimit(1)
                                Spacer()
                                Button(role: .destructive) {
                                    files.remove(at: index)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Remove file")
                            }
                        }
                    }
                    Button {
                        importerPresented = true
                    } label: {
                        if uploading {
                            HStack {
                                ProgressView()
                                Text("Uploading…")
                            }
                        } else {
                            Label("Add File", systemImage: "paperclip")
                        }
                    }
                    .disabled(uploading)
                }

                if let errorMessage {
                    Section {
                        NuiErrorBanner(message: errorMessage)
                    }
                }
            }
            .nuiFormStyle()
            .navigationTitle("Edit Folder")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(saving || uploading || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("folder.save")
                }
            }
            .fileImporter(
                isPresented: $importerPresented,
                allowedContentTypes: [.data, .image, .pdf, .plainText],
                allowsMultipleSelection: true
            ) { result in
                upload(result)
            }
            #if os(macOS)
            .frame(minWidth: 500, minHeight: 520)
            #endif
        }
    }

    private func upload(_ result: Result<[URL], Error>) {
        do {
            let urls = try result.get()
            uploading = true
            errorMessage = nil
            Task {
                defer { uploading = false }
                for url in urls {
                    let accessed = url.startAccessingSecurityScopedResource()
                    defer {
                        if accessed { url.stopAccessingSecurityScopedResource() }
                    }
                    guard let data = try? Data(contentsOf: url) else {
                        errorMessage = "\(url.lastPathComponent) could not be read."
                        continue
                    }
                    let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType
                        ?? "application/octet-stream"
                    do {
                        let value = try await model.uploadFolderFile(
                            name: url.lastPathComponent,
                            mimeType: type,
                            data: data
                        )
                        files.append(value)
                    } catch {
                        errorMessage = "\(url.lastPathComponent) could not be uploaded."
                    }
                }
            }
        } catch {
            errorMessage = "The selected files could not be opened."
        }
    }

    private func save() {
        saving = true
        errorMessage = nil
        Task {
            defer { saving = false }
            if let updated = await model.updateFolder(
                folder,
                name: name,
                systemPrompt: prompt,
                files: files
            ) {
                onSaved(updated)
                dismiss()
            } else {
                errorMessage = "The folder could not be saved."
            }
        }
    }
}
