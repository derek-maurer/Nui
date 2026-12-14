#if os(macOS)
import NuiCore
import SwiftUI

/// macOS Notes workspace: a resizable list/editor split that replaces the
/// phone-style modal sheet. Selecting a conversation in the main sidebar
/// returns to chat; Notes behaves like a first-class destination.
struct MacNotesWorkspace: View {
    @Environment(AppModel.self) private var model

    /// Clearance for the floating sidebar toggle when the sidebar is hidden.
    var topLeadingInset: CGFloat = 0

    @State private var selection: String?
    @State private var query = ""
    @State private var hoveredID: String?
    @State private var loading = false
    @State private var creating = false
    @State private var deleteTarget: Note?

    private var filtered: [Note] {
        let value = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return model.notes }
        return model.notes.filter {
            $0.title.localizedCaseInsensitiveContains(value)
                || $0.markdown.localizedCaseInsensitiveContains(value)
        }
    }

    private var pinned: [Note] { filtered.filter(\.isPinned) }
    private var regular: [Note] { filtered.filter { !$0.isPinned } }
    private var visibleNotes: [Note] { pinned + regular }

    var body: some View {
        HSplitView {
            sidebar
                .frame(minWidth: 240, idealWidth: 290, maxWidth: 380)
            detail
                .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(NuiColors.background)
        .task {
            selectFirstIfNeeded()
            await reload()
        }
        .onChange(of: model.notes.map(\.id)) {
            if let selection, !model.notes.contains(where: { $0.id == selection }) {
                self.selection = visibleNotes.first?.id
            } else {
                selectFirstIfNeeded()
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
                Task { await delete(note) }
            }
            Button("Cancel", role: .cancel) { deleteTarget = nil }
        } message: { note in
            Text("“\(note.title)” will be permanently deleted.")
        }
    }

    // MARK: - List

    private var sidebar: some View {
        VStack(spacing: 0) {
            header
            searchField

            Divider().overlay(NuiColors.border)

            if loading && model.notes.isEmpty {
                Spacer()
                ProgressView("Loading notes…")
                    .controlSize(.small)
                Spacer()
            } else if filtered.isEmpty {
                ContentUnavailableView(
                    query.isEmpty ? "No Notes" : "No Results",
                    systemImage: query.isEmpty ? "note.text" : "magnifyingglass",
                    description: Text(
                        query.isEmpty
                            ? "Create a note to start writing."
                            : "Try a different search."
                    )
                )
                .frame(minHeight: 280)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        if !pinned.isEmpty {
                            sectionHeader("Pinned", systemImage: "pin.fill")
                            ForEach(pinned) { note in
                                noteRow(note)
                            }
                        }
                        sectionHeader(pinned.isEmpty ? "All Notes" : "Notes")
                        ForEach(regular) { note in
                            noteRow(note)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.top, 4)
                    .padding(.bottom, 12)
                }
            }
        }
        .background(NuiColors.drawerBackground)
    }

    private var header: some View {
        HStack(spacing: 2) {
            Text("Notes")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(NuiColors.text)
            Spacer(minLength: 4)

            sidebarButton("arrow.clockwise", label: "Refresh notes") {
                Task { await reload() }
            }
            .disabled(loading)
            .accessibilityIdentifier("notes.refresh")

            sidebarButton("square.and.pencil", label: "New Note") {
                createNote()
            }
            .disabled(creating)
            .accessibilityIdentifier("notes.new")
        }
        .padding(.leading, 12 + topLeadingInset)
        .padding(.trailing, 12)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(NuiColors.textMuted)
            TextField("Search notes", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .accessibilityIdentifier("notes.search")
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(NuiColors.textFaint)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(NuiColors.text.opacity(0.06), in: Capsule())
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
    }

    private func sidebarButton(
        _ systemImage: String,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(NuiColors.textMuted)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
        .accessibilityLabel(label)
    }

    private func sectionHeader(_ title: String, systemImage: String? = nil) -> some View {
        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 9))
            }
            Text(title)
                .font(.system(size: 11, weight: .medium))
            Spacer()
        }
        .foregroundStyle(NuiColors.textMuted)
        .padding(.horizontal, 10)
        .padding(.top, 10)
        .padding(.bottom, 3)
    }

    private func noteRow(_ note: Note) -> some View {
        let isSelected = selection == note.id
        let isHovered = hoveredID == note.id

        return Button {
            selection = note.id
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(note.title.isEmpty ? "Untitled" : note.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(NuiColors.text)
                        .lineLimit(1)
                    if note.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(NuiColors.accentText)
                            .accessibilityLabel("Pinned")
                    }
                    Spacer(minLength: 0)
                }
                if !note.markdown.isEmpty {
                    Text(note.markdown)
                        .font(.system(size: 11))
                        .foregroundStyle(NuiColors.textMuted)
                        .lineLimit(2)
                }
                Text(
                    NuiTimestamp.date(from: note.updatedAt)
                        .formatted(.relative(presentation: .named))
                )
                .font(.system(size: 10))
                .foregroundStyle(NuiColors.textFaint)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                isSelected
                    ? NuiColors.text.opacity(0.08)
                    : (isHovered ? NuiColors.text.opacity(0.05) : Color.clear),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering {
                hoveredID = note.id
            } else if hoveredID == note.id {
                hoveredID = nil
            }
        }
        .contextMenu {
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
        .accessibilityElement(children: .combine)
        .accessibilityLabel(note.title.isEmpty ? "Untitled" : note.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("notes.row.\(note.id)")
    }

    // MARK: - Detail

    @ViewBuilder
    private var detail: some View {
        if let selection {
            MacNoteEditor(noteID: selection)
                .id(selection)
        } else if loading {
            ProgressView("Loading notes…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ContentUnavailableView(
                "Select a Note",
                systemImage: "note.text",
                description: Text("Choose a note from the list or create a new one.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(NuiColors.background)
        }
    }

    // MARK: - Actions

    private func reload() async {
        loading = true
        defer { loading = false }
        await model.loadNotes()
        selectFirstIfNeeded()
    }

    private func selectFirstIfNeeded() {
        guard selection == nil else { return }
        selection = visibleNotes.first?.id
    }

    private func createNote() {
        creating = true
        Task {
            defer { creating = false }
            if let note = await model.createNote() {
                selection = note.id
            }
        }
    }

    private func delete(_ note: Note) async {
        await model.deleteNote(id: note.id)
        if selection == note.id {
            selection = visibleNotes.first(where: { $0.id != note.id })?.id
        }
    }
}

/// macOS note editor. Loads one note, autosaves a debounced draft, polls for
/// remote edits while clean, and flushes pending edits when the selection
/// changes so nothing is lost when switching notes or leaving the workspace.
private struct MacNoteEditor: View {
    @Environment(AppModel.self) private var model

    let noteID: String

    @State private var title = ""
    @State private var markdown = ""
    @State private var loaded = false
    @State private var preview = false
    @State private var saveState = SaveState.idle
    @State private var isPinned = false
    @State private var deleteConfirmation = false
    @State private var originalTitle = ""
    @State private var originalMarkdown = ""
    @FocusState private var titleFocused: Bool

    private enum SaveState: Equatable {
        case idle
        case saving
        case saved
        case failed(String)
    }

    var body: some View {
        VStack(spacing: 0) {
            if loaded {
                header
                Divider().overlay(NuiColors.border)
                editor
                footer
            } else {
                ProgressView("Loading note…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(NuiColors.background)
        .task {
            guard !loaded else { return }
            let fetched = await model.loadNote(id: noteID)
            if let note = fetched ?? model.notes.first(where: { $0.id == noteID }) {
                title = note.title
                markdown = note.markdown
                originalTitle = note.title
                originalMarkdown = note.markdown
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
                if remote.title != title
                    || remote.markdown != markdown
                    || remote.isPinned != isPinned {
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
                if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    title = saved.title
                }
                originalTitle = saved.title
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
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This note will be permanently deleted.")
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                TextField("Title", text: $title, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(NuiColors.text)
                    .focused($titleFocused)
                    .accessibilityIdentifier("note.title")
                Spacer(minLength: 12)
                trailingActions
            }

            HStack(spacing: 8) {
                if isPinned {
                    Label("Pinned", systemImage: "pin.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(NuiColors.accentText)
                }
                Text(updatedText)
                    .font(.system(size: 11))
                    .foregroundStyle(NuiColors.textFaint)
                Spacer()
            }
        }
        .padding(.horizontal, NuiSpacing.lg)
        .padding(.top, NuiSpacing.md)
        .padding(.bottom, NuiSpacing.sm)
    }

    private var trailingActions: some View {
        HStack(spacing: 4) {
            Button {
                preview.toggle()
            } label: {
                Image(systemName: preview ? "pencil" : "eye")
                    .font(.system(size: 13))
            }
            .buttonStyle(.plain)
            .foregroundStyle(NuiColors.accentText)
            .help(preview ? "Edit note" : "Preview markdown")
            .accessibilityLabel(preview ? "Edit note" : "Preview note")
            .accessibilityIdentifier("note.preview")

            Button {
                isPinned.toggle()
                Task { await model.toggleNotePin(id: noteID) }
            } label: {
                Image(systemName: isPinned ? "pin.fill" : "pin")
                    .font(.system(size: 13))
            }
            .buttonStyle(.plain)
            .foregroundStyle(isPinned ? NuiColors.accentText : NuiColors.textMuted)
            .help(isPinned ? "Unpin note" : "Pin note")
            .accessibilityLabel(isPinned ? "Unpin" : "Pin")
            .accessibilityIdentifier("note.pin")

            Button(role: .destructive) {
                deleteConfirmation = true
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 13))
            }
            .buttonStyle(.plain)
            .foregroundStyle(NuiColors.danger)
            .help("Delete note")
            .accessibilityLabel("Delete")
        }
    }

    private var editor: some View {
        Group {
            if preview {
                ScrollView {
                    NuiMarkdownView(markdown, horizontalBleed: 0)
                        .padding(NuiSpacing.lg)
                        .frame(maxWidth: 820, alignment: .leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                TextEditor(text: $markdown)
                    .font(.system(size: 14))
                    .lineSpacing(3)
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, NuiSpacing.lg - 4)
                    .padding(.vertical, NuiSpacing.sm)
                    .accessibilityIdentifier("note.body")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(NuiColors.background)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            saveLabel
            Spacer()
            Text(preview ? "Previewing Markdown" : "\(markdown.count) characters")
                .font(.system(size: 11))
                .foregroundStyle(NuiColors.textFaint)
        }
        .font(.system(size: 11))
        .foregroundStyle(NuiColors.textMuted)
        .padding(.horizontal, NuiSpacing.lg)
        .padding(.vertical, 8)
        .background(NuiColors.surface)
        .overlay(alignment: .top) {
            Divider().overlay(NuiColors.border)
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

    private var updatedText: String {
        guard let note = model.notes.first(where: { $0.id == noteID }) else {
            return ""
        }
        let date = NuiTimestamp.date(from: note.updatedAt)
        return "Edited \(date.formatted(.relative(presentation: .named)))"
    }

    /// Flush a pending debounce before the editor disappears. Deleted notes
    /// are gone from the model list, so they are not resurrected by a late
    /// save.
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
}
#endif
