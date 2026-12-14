import NuiCore
import SwiftUI

struct NotesView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var usesSplitLayout = false
    @State private var path: [String] = []
    @State private var selectedNoteID: String?
    @State private var searchText = ""
    @State private var creating = false
    @State private var isLoading = true
    @State private var deleteTarget: Note?

    var body: some View {
        GeometryReader { proxy in
            Group {
                if proxy.size.width >= 700 {
                    splitBody
                } else {
                    compactBody
                }
            }
            .onAppear { usesSplitLayout = proxy.size.width >= 700 }
            .onChange(of: proxy.size.width) { _, width in
                usesSplitLayout = width >= 700
            }
        }
        .alert(
            "Delete Note?",
            isPresented: Binding(
                get: { deleteTarget != nil },
                set: { if !$0 { deleteTarget = nil } }
            ),
            presenting: deleteTarget
        ) { note in
            Button("Delete", role: .destructive) {
                deleteTarget = nil
                if selectedNoteID == note.id {
                    selectedNoteID = nil
                }
                Task { await model.deleteNote(id: note.id) }
            }
            Button("Cancel", role: .cancel) { deleteTarget = nil }
        } message: { note in
            Text("“\(note.title)” will be permanently deleted.")
        }
        .task {
            isLoading = true
            await model.loadNotes()
            isLoading = false
        }
    }

    private var compactBody: some View {
        NavigationStack(path: $path) {
            notesList(selectable: false)
                .refreshable { await model.loadNotes() }
                .searchable(text: $searchText, prompt: "Search notes")
                .overlay {
                    if isLoading && model.notes.isEmpty {
                        ProgressView("Loading notes…")
                    }
                }
                .safeAreaInset(edge: .top) { errorBanner }
                .navigationTitle("Notes")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { dismiss() }
                    }
                    ToolbarItem(placement: .primaryAction) { newNoteButton }
                }
                .navigationDestination(for: String.self) { noteID in
                    NoteEditorView(noteID: noteID)
                }
        }
    }

    private var splitBody: some View {
        NavigationSplitView {
            notesList(selectable: true)
                .refreshable { await model.loadNotes() }
                .searchable(text: $searchText, prompt: "Search notes")
                .overlay {
                    if isLoading && model.notes.isEmpty {
                        ProgressView("Loading notes…")
                    }
                }
                .safeAreaInset(edge: .top) { errorBanner }
                .navigationTitle("Notes")
                .navigationSplitViewColumnWidth(min: 260, ideal: 300, max: 360)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { dismiss() }
                    }
                    ToolbarItem(placement: .primaryAction) { newNoteButton }
                }
        } detail: {
            if let noteID = selectedNoteID {
                NoteEditorView(noteID: noteID, onDeleted: { selectedNoteID = nil })
                    .id(noteID)
            } else {
                ContentUnavailableView(
                    "No Note Selected",
                    systemImage: "note.text",
                    description: Text("Choose a note to start editing.")
                )
            }
        }
        .navigationSplitViewStyle(.balanced)
    }

    @ViewBuilder
    private func notesList(selectable: Bool) -> some View {
        if selectable {
            List(selection: $selectedNoteID) {
                listSections(selectable: true)
            }
            .nuiNotesListStyle()
        } else {
            List {
                listSections(selectable: false)
            }
            .nuiNotesListStyle()
        }
    }

    @ViewBuilder
    private func listSections(selectable: Bool) -> some View {
        if !pinnedNotes.isEmpty {
            Section("Pinned") {
                ForEach(pinnedNotes) { note in
                    noteRow(note, selectable: selectable)
                }
            }
        }

        Section("All Notes") {
            if regularNotes.isEmpty && pinnedNotes.isEmpty {
                ContentUnavailableView(
                    searchText.isEmpty ? "No Notes" : "No Results",
                    systemImage: searchText.isEmpty ? "note.text" : "magnifyingglass",
                    description: Text(
                        searchText.isEmpty
                            ? "Create a note to start writing."
                            : "Try a different search."
                    )
                )
            } else {
                ForEach(regularNotes) { note in
                    noteRow(note, selectable: selectable)
                }
            }
        }
    }

    @ViewBuilder
    private var errorBanner: some View {
        if let error = model.errorMessage {
            NuiErrorBanner(message: error)
                .padding(.horizontal, NuiSpacing.md)
                .padding(.vertical, NuiSpacing.xs)
        }
    }

    private var newNoteButton: some View {
        Button {
            createNote()
        } label: {
            if creating {
                ProgressView()
            } else {
                Label("New Note", systemImage: "square.and.pencil")
            }
        }
        .accessibilityIdentifier("notes.new")
        .disabled(creating)
    }

    private var pinnedNotes: [Note] {
        filtered.filter(\.isPinned)
    }

    private var regularNotes: [Note] {
        filtered.filter { !$0.isPinned }
    }

    private var filtered: [Note] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return model.notes }
        return model.notes.filter {
            $0.title.localizedCaseInsensitiveContains(query)
                || $0.markdown.localizedCaseInsensitiveContains(query)
        }
    }

    @ViewBuilder
    private func noteRow(_ note: Note, selectable: Bool) -> some View {
        if selectable {
            noteRowContent(note)
                .tag(note.id)
                .contextMenu { noteMenu(note) }
                .swipeActions {
                    Button(role: .destructive) {
                        deleteTarget = note
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                }
        } else {
            NavigationLink(value: note.id) {
                noteRowContent(note)
            }
            .contextMenu { noteMenu(note) }
            .swipeActions {
                Button(role: .destructive) {
                    deleteTarget = note
                } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
        }
    }

    private func noteRowContent(_ note: Note) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(note.title)
                    .font(NuiTypography.body.weight(.semibold))
                    .lineLimit(1)
                Spacer()
                if note.isPinned {
                    Image(systemName: "pin.fill")
                        .font(.caption)
                        .foregroundStyle(NuiColors.accentText)
                        .accessibilityLabel("Pinned")
                }
            }
            if !note.markdown.isEmpty {
                Text(note.markdown)
                    .font(NuiTypography.caption)
                    .foregroundStyle(NuiColors.textMuted)
                    .lineLimit(2)
            }
            Text(updatedText(note.updatedAt))
                .font(NuiTypography.caption)
                .foregroundStyle(NuiColors.textFaint)
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func noteMenu(_ note: Note) -> some View {
        Button {
            Task { await model.toggleNotePin(id: note.id) }
        } label: {
            Label(note.isPinned ? "Unpin" : "Pin", systemImage: note.isPinned ? "pin.slash" : "pin")
        }
        Button(role: .destructive) {
            deleteTarget = note
        } label: {
            Label("Delete", systemImage: "trash")
        }
    }

    private func updatedText(_ timestamp: Int64) -> String {
        let date = NuiTimestamp.date(from: timestamp)
        return date.formatted(.relative(presentation: .named))
    }

    private func createNote() {
        creating = true
        Task {
            defer { creating = false }
            if let note = await model.createNote() {
                if usesSplitLayout {
                    selectedNoteID = note.id
                } else {
                    path.append(note.id)
                }
            }
        }
    }
}

private extension View {
    @ViewBuilder
    func nuiNotesListStyle() -> some View {
        #if os(iOS)
        listStyle(.insetGrouped)
        #else
        listStyle(.inset)
        #endif
    }
}

private struct NoteEditorView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let noteID: String
    let onDeleted: (() -> Void)?

    @State private var title = ""
    @State private var markdown = ""
    @State private var loaded = false
    @State private var preview = false
    @State private var saveState = SaveState.idle
    @State private var isPinned = false
    @State private var deleteConfirmation = false
    @State private var originalTitle = ""
    @State private var originalMarkdown = ""

    init(noteID: String, onDeleted: (() -> Void)? = nil) {
        self.noteID = noteID
        self.onDeleted = onDeleted
    }

    private enum SaveState: Equatable {
        case idle
        case saving
        case saved
        case failed(String)
    }

    var body: some View {
        VStack(spacing: 0) {
            if loaded {
                TextField("Title", text: $title, axis: .vertical)
                    .font(NuiTypography.title)
                    .textFieldStyle(.plain)
                    .accessibilityIdentifier("note.title")
                    .padding(.horizontal, NuiSpacing.md)
                    .padding(.top, NuiSpacing.sm)

                Divider().overlay(NuiColors.border)

                if preview {
                    ScrollView {
                        NuiMarkdownView(markdown, horizontalBleed: 0)
                            .padding(NuiSpacing.md)
                    }
                } else {
                    TextEditor(text: $markdown)
                        .font(NuiTypography.body)
                        .accessibilityIdentifier("note.body")
                        .scrollContentBackground(.hidden)
                        .padding(.horizontal, NuiSpacing.sm)
                        .padding(.top, NuiSpacing.xs)
                }

                HStack {
                    saveLabel
                    Spacer()
                }
                .font(NuiTypography.caption)
                .foregroundStyle(NuiColors.textMuted)
                .padding(.horizontal, NuiSpacing.md)
                .padding(.vertical, NuiSpacing.sm)
                .background(NuiColors.surface)
            } else {
                ProgressView("Loading note…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(NuiColors.background)
        .navigationTitle("Note")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    preview.toggle()
                } label: {
                    Label(
                        preview ? "Edit" : "Preview",
                        systemImage: preview ? "pencil" : "eye"
                    )
                }
                .accessibilityIdentifier("note.preview")

                Button {
                    isPinned.toggle()
                    Task { await model.toggleNotePin(id: noteID) }
                } label: {
                    Label(isPinned ? "Unpin" : "Pin", systemImage: isPinned ? "pin.fill" : "pin")
                }
                .accessibilityIdentifier("note.pin")

                Button(role: .destructive) {
                    deleteConfirmation = true
                } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
        }
        .task {
            guard !loaded else { return }
            let fetched = await model.loadNote(id: noteID)
            if let note = fetched ?? model.notes.first(where: { $0.id == noteID }) {
                title = (note.title == "Untitled" && note.markdown.isEmpty)
                    ? ""
                    : note.title
                markdown = note.markdown
                originalTitle = title
                originalMarkdown = markdown
                isPinned = note.isPinned
                loaded = true
            }
        }
        .task(id: noteID) {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard loaded,
                      title == originalTitle,
                      markdown == originalMarkdown
                else { continue }
                guard let remote = await model.loadNote(id: noteID) else { continue }
                if remote.title != title || remote.markdown != markdown || remote.isPinned != isPinned {
                    title = remote.title
                    markdown = remote.markdown
                    originalTitle = remote.title
                    originalMarkdown = remote.markdown
                    isPinned = remote.isPinned
                }
            }
        }
        .task(id: "\(loaded)|\(title)|\(markdown)") {
            guard loaded else { return }
            guard title != originalTitle || markdown != originalMarkdown else { return }
            do {
                try await Task.sleep(for: .milliseconds(800))
                guard !Task.isCancelled else { return }
                saveState = .saving
                let saved = try await model.saveNote(
                    id: noteID,
                    title: title,
                    markdown: markdown
                )
                // Keep the field empty when the user has not named the note;
                // the list/save path presents "Untitled" as a placeholder.
                originalTitle = title
                originalMarkdown = saved.markdown
                isPinned = saved.isPinned
                saveState = .saved
            } catch is CancellationError {
                return
            } catch {
                saveState = .failed(
                    (error as? NuiError)?.userMessage ?? "Could not save the note."
                )
            }
        }
        .onDisappear {
            flushPendingChanges()
        }
        .alert("Delete Note?", isPresented: $deleteConfirmation) {
            Button("Delete", role: .destructive) {
                Task {
                    await model.deleteNote(id: noteID)
                    if let onDeleted {
                        onDeleted()
                    } else {
                        dismiss()
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This note will be permanently deleted.")
        }
    }

    /// Save a draft that is still inside the autosave debounce when the editor
    /// closes. Deleted notes are absent from the model list and are not
    /// resurrected by a late write.
    private func flushPendingChanges() {
        guard loaded,
              title != originalTitle || markdown != originalMarkdown,
              model.notes.contains(where: { $0.id == noteID })
        else { return }
        let id = noteID
        let pendingTitle = title
        let pendingMarkdown = markdown
        Task {
            _ = try? await model.saveNote(
                id: id,
                title: pendingTitle,
                markdown: pendingMarkdown
            )
        }
    }

    @ViewBuilder
    private var saveLabel: some View {
        switch saveState {
        case .idle:
            EmptyView()
        case .saving:
            Label("Saving…", systemImage: "arrow.triangle.2.circlepath")
        case .saved:
            Label("Saved", systemImage: "checkmark")
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(NuiColors.danger)
        }
    }
}
