#if os(macOS)
import NuiCore
import SwiftUI

/// macOS Automations workspace: list/detail split with an inline editor,
/// replacing the phone-style navigation stack in a modal sheet.
struct MacAutomationsWorkspace: View {
    @Environment(AppModel.self) private var model

    /// Clearance for the floating sidebar toggle when the sidebar is hidden.
    var topLeadingInset: CGFloat = 0

    let onOpenChat: (String) -> Void

    @State private var selection: String?
    @State private var query = ""
    @State private var filter = Filter.all
    @State private var editorMode = EditorMode.none
    @State private var hoveredID: String?
    @State private var loading = false
    @State private var deleteTarget: Automation?

    private enum Filter: String, CaseIterable, Identifiable {
        case all = "All"
        case active = "Active"
        case paused = "Paused"

        var id: String { rawValue }

        var status: String? {
            switch self {
            case .all: nil
            case .active: "active"
            case .paused: "paused"
            }
        }
    }

    private enum EditorMode: Equatable {
        case none
        case new
        case edit(String)

        var isEditing: Bool { self != .none }
    }

    private var filtered: [Automation] {
        let value = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return model.automations.filter { automation in
            let matchesFilter: Bool
            switch filter {
            case .all: matchesFilter = true
            case .active: matchesFilter = automation.isActive
            case .paused: matchesFilter = !automation.isActive
            }
            let matchesQuery = value.isEmpty
                || automation.name.localizedCaseInsensitiveContains(value)
                || automation.data.prompt.localizedCaseInsensitiveContains(value)
            return matchesFilter && matchesQuery
        }
    }

    private var selectedAutomation: Automation? {
        guard let selection else { return nil }
        return model.automations.first { $0.id == selection }
    }

    var body: some View {
        HSplitView {
            sidebar
                .frame(minWidth: 240, idealWidth: 300, maxWidth: 400)
            detail
                .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(NuiColors.background)
        .task {
            if model.channels.isEmpty {
                await model.loadChannels()
            }
            if model.folders.isEmpty {
                await model.loadFolders()
            }
        }
        .task(id: "\(query)|\(filter.rawValue)") {
            if !query.isEmpty || filter != .all {
                try? await Task.sleep(for: .milliseconds(300))
            }
            guard !Task.isCancelled else { return }
            loading = true
            await model.loadAutomations(
                query: query,
                status: filter.status,
                page: 1
            )
            loading = false
            selectFirstIfNeeded()
        }
        .onChange(of: model.automations.map(\.id)) {
            if let selection, !model.automations.contains(where: { $0.id == selection }) {
                self.selection = filtered.first?.id
            } else {
                selectFirstIfNeeded()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .nuiNewAutomation)) { _ in
            selection = nil
            editorMode = .new
        }
        .alert(
            "Delete Automation?",
            isPresented: Binding(
                get: { deleteTarget != nil },
                set: { if !$0 { deleteTarget = nil } }
            ),
            presenting: deleteTarget
        ) { automation in
            Button("Delete", role: .destructive) {
                deleteTarget = nil
                Task { await delete(automation) }
            }
            Button("Cancel", role: .cancel) { deleteTarget = nil }
        } message: { automation in
            Text("“\(automation.name)” and its schedule will be deleted.")
        }
    }

    // MARK: - List

    private var sidebar: some View {
        VStack(spacing: 0) {
            header
            searchField
            filterPicker

            Divider().overlay(NuiColors.border)

            if loading && model.automations.isEmpty {
                Spacer()
                ProgressView("Loading automations…")
                    .controlSize(.small)
                Spacer()
            } else if filtered.isEmpty {
                ContentUnavailableView(
                    query.isEmpty ? "No Automations" : "No Results",
                    systemImage: query.isEmpty ? "clock.arrow.circlepath" : "magnifyingglass",
                    description: Text(
                        query.isEmpty
                            ? "Schedule recurring prompts for your workspace."
                            : "Try a different search or filter."
                    )
                )
                .frame(minHeight: 260)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(filtered) { automation in
                            automationRow(automation)
                        }
                        if model.canLoadMoreAutomations {
                            HStack(spacing: 6) {
                                ProgressView()
                                    .controlSize(.mini)
                                Text("Loading more…")
                                    .font(.system(size: 11))
                                    .foregroundStyle(NuiColors.textMuted)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .onAppear {
                                Task { await model.loadMoreAutomations() }
                            }
                            .accessibilityIdentifier("automations.loadMore")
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
            Text("Automations")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(NuiColors.text)
            Spacer(minLength: 4)

            sidebarButton("arrow.clockwise", label: "Refresh automations") {
                Task { await reload() }
            }
            .disabled(loading)
            .accessibilityIdentifier("automations.refresh")

            sidebarButton("plus", label: "New Automation") {
                selection = nil
                editorMode = .new
            }
            .accessibilityIdentifier("automations.new")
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
            TextField("Search automations", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .accessibilityIdentifier("automations.search")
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
        .padding(.bottom, 6)
    }

    private var filterPicker: some View {
        Picker("Status", selection: $filter) {
            ForEach(Filter.allCases) { value in
                Text(value.rawValue).tag(value)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
        .accessibilityIdentifier("automations.filter")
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

    private func automationRow(_ automation: Automation) -> some View {
        let isSelected = selection == automation.id
        let isHovered = hoveredID == automation.id

        return Button {
            selection = automation.id
            editorMode = .none
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(automation.isActive ? NuiColors.accent : NuiColors.textFaint)
                        .frame(width: 6, height: 6)
                    Text(automation.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(NuiColors.text)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text(automation.isActive ? "Active" : "Paused")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(
                            automation.isActive
                                ? NuiColors.accentText
                                : NuiColors.textFaint
                        )
                }
                Text(AutomationSchedule.summary(automation.data.rrule))
                    .font(.system(size: 11))
                    .foregroundStyle(NuiColors.textMuted)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if let next = automation.nextRunAt {
                        Text(
                            "Next \(NuiTimestamp.date(from: next).formatted(.relative(presentation: .named)))"
                        )
                    } else {
                        Text(destinationLabel(automation))
                    }
                    Spacer(minLength: 0)
                }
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
                hoveredID = automation.id
            } else if hoveredID == automation.id {
                hoveredID = nil
            }
        }
        .contextMenu {
            Button {
                Task { await model.runAutomation(automation) }
            } label: {
                Label("Run Now", systemImage: "play.fill")
            }
            Button {
                selection = automation.id
                editorMode = .edit(automation.id)
            } label: {
                Label("Edit", systemImage: "pencil")
            }
            Button {
                Task {
                    if let copy = await model.duplicateAutomation(automation) {
                        selection = copy.id
                        editorMode = .none
                    }
                }
            } label: {
                Label("Duplicate", systemImage: "plus.square.on.square")
            }
            Button {
                Task { await model.toggleAutomation(automation) }
            } label: {
                Label(
                    automation.isActive ? "Pause" : "Resume",
                    systemImage: automation.isActive ? "pause" : "play"
                )
            }
            Divider()
            Button(role: .destructive) {
                deleteTarget = automation
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(automation.name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("automations.row.\(automation.id)")
    }

    // MARK: - Detail

    @ViewBuilder
    private var detail: some View {
        switch editorMode {
        case .none:
            if let automation = selectedAutomation {
                MacAutomationDetail(
                    automation: automation,
                    onEdit: {
                        selection = automation.id
                        editorMode = .edit(automation.id)
                    },
                    onOpenChat: onOpenChat
                )
                .id(automation.id)
            } else if loading {
                ProgressView("Loading automations…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView(
                    "Select an Automation",
                    systemImage: "clock.arrow.circlepath",
                    description: Text("Choose an automation or create a new one.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(NuiColors.background)
            }

        case .new:
            MacAutomationEditor(
                automation: nil,
                onCancel: { editorMode = .none },
                onSaved: { saved in
                    selection = saved.id
                    editorMode = .none
                }
            )

        case .edit(let id):
            if let automation = model.automations.first(where: { $0.id == id }) {
                MacAutomationEditor(
                    automation: automation,
                    onCancel: { editorMode = .none },
                    onSaved: { saved in
                        selection = saved.id
                        editorMode = .none
                    }
                )
                .id(automation.id)
            } else {
                ProgressView("Loading automation…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    // MARK: - Actions

    private func reload() async {
        loading = true
        defer { loading = false }
        await model.loadAutomations(
            query: query,
            status: filter.status,
            page: 1
        )
        selectFirstIfNeeded()
    }

    private func selectFirstIfNeeded() {
        guard selection == nil,
              !editorMode.isEditing,
              let first = filtered.first
        else { return }
        selection = first.id
    }

    private func delete(_ automation: Automation) async {
        await model.deleteAutomation(automation)
        if selection == automation.id {
            selection = filtered.first(where: { $0.id != automation.id })?.id
            editorMode = .none
        }
    }

    private func destinationLabel(_ automation: Automation) -> String {
        if automation.data.target?.type == "channel" {
            let id = automation.data.target?.channelID
            let name = model.channels.first { $0.id == id }?.name
            return name.map { "Channel · \($0)" } ?? "Channel"
        }
        if let folderID = automation.folderID,
           let folder = model.folders.first(where: { $0.id == folderID }) {
            return "Folder · \(folder.name)"
        }
        return "New Chat"
    }
}

// MARK: - Detail

private struct MacAutomationDetail: View {
    @Environment(AppModel.self) private var model

    let automation: Automation
    let onEdit: () -> Void
    let onOpenChat: (String) -> Void

    @State private var runs: [AutomationRun] = []
    @State private var loadingRuns = true
    @State private var confirmingDelete = false
    @State private var running = false

    private var live: Automation {
        model.automations.first { $0.id == automation.id } ?? automation
    }

    private var modelName: String {
        model.models.first { $0.id == live.data.modelID }?.name
            ?? (live.data.modelID.isEmpty ? "Default model" : live.data.modelID)
    }

    private var destination: String {
        if live.data.target?.type == "channel" {
            let name = model.channels
                .first { $0.id == live.data.target?.channelID }?
                .name
            return name.map { "Channel · \($0)" } ?? "Channel"
        }
        if let folderID = live.folderID,
           let folder = model.folders.first(where: { $0.id == folderID }) {
            return "Folder · \(folder.name)"
        }
        return "New Chat"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NuiSpacing.md) {
                header
                metadata
                promptCard
                runHistory
            }
            .padding(NuiSpacing.lg)
            .frame(maxWidth: 900, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(NuiColors.background)
        .task(id: live.id) {
            await loadRuns()
        }
        .confirmationDialog(
            "Delete this automation?",
            isPresented: $confirmingDelete,
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                Task {
                    await model.deleteAutomation(live)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("“\(live.name)” and its schedule will be deleted.")
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(live.name)
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(NuiColors.text)
                        .textSelection(.enabled)
                    HStack(spacing: 8) {
                        statusBadge
                        Text(AutomationSchedule.summary(live.data.rrule))
                            .font(.system(size: 12))
                            .foregroundStyle(NuiColors.textMuted)
                    }
                }
                Spacer(minLength: 12)
                Button {
                    running = true
                    Task {
                        await model.runAutomation(live)
                        await loadRuns()
                        running = false
                    }
                } label: {
                    Label(running ? "Running…" : "Run Now", systemImage: "play.fill")
                }
                .buttonStyle(NuiPrimaryButtonStyle())
                .disabled(running)
                .accessibilityIdentifier("automation.runNow")
            }

            HStack(spacing: 8) {
                Button {
                    Task { await model.toggleAutomation(live) }
                } label: {
                    Label(live.isActive ? "Pause" : "Resume", systemImage: live.isActive ? "pause" : "play")
                }
                .buttonStyle(NuiSecondaryButtonStyle())

                Button(action: onEdit) {
                    Label("Edit", systemImage: "pencil")
                }
                .buttonStyle(NuiSecondaryButtonStyle())
                .accessibilityIdentifier("automation.edit")

                Button(role: .destructive) {
                    confirmingDelete = true
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                .buttonStyle(NuiSecondaryButtonStyle(foreground: NuiColors.danger))
                .accessibilityIdentifier("automation.delete")
            }
            .controlSize(.regular)
        }
    }

    private var statusBadge: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(live.isActive ? NuiColors.accent : NuiColors.textFaint)
                .frame(width: 6, height: 6)
            Text(live.isActive ? "Active" : "Paused")
                .font(.system(size: 11, weight: .semibold))
        }
        .foregroundStyle(live.isActive ? NuiColors.accentText : NuiColors.textFaint)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(
            (live.isActive ? NuiColors.accentSoft : NuiColors.surfaceMuted),
            in: Capsule()
        )
    }

    private var metadata: some View {
        VStack(spacing: 0) {
            infoRow("Model", modelName)
            Divider().overlay(NuiColors.border)
            infoRow("Destination", destination)
            Divider().overlay(NuiColors.border)
            infoRow("Next Run", formatted(live.nextRunAt) ?? "Not scheduled")
            Divider().overlay(NuiColors.border)
            infoRow("Last Run", lastRunLabel)
        }
        .nuiCard(padding: 0)
    }

    private var promptCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("PROMPT")
                .font(.system(size: 11, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(NuiColors.textMuted)
            Text(live.data.prompt)
                .font(NuiTypography.body)
                .foregroundStyle(NuiColors.text)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .nuiCard()
    }

    private var runHistory: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("RUN HISTORY")
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(NuiColors.textMuted)
                Spacer()
                if loadingRuns {
                    ProgressView().controlSize(.mini)
                }
            }

            if runs.isEmpty && !loadingRuns {
                Text("No runs yet.")
                    .font(.system(size: 12))
                    .foregroundStyle(NuiColors.textFaint)
            } else {
                VStack(spacing: 0) {
                    ForEach(runs) { run in
                        HStack(alignment: .top, spacing: 10) {
                            Circle()
                                .fill(run.status.lowercased() == "success"
                                      ? NuiColors.accent
                                      : NuiColors.danger)
                                .frame(width: 6, height: 6)
                                .padding(.top, 6)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(run.status.capitalized)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(
                                        run.status.lowercased() == "success"
                                            ? NuiColors.accentText
                                            : NuiColors.danger
                                    )
                                Text(
                                    NuiTimestamp.date(from: run.createdAt)
                                        .formatted(date: .abbreviated, time: .shortened)
                                )
                                .font(.system(size: 11))
                                .foregroundStyle(NuiColors.textFaint)
                                if let error = run.error, !error.isEmpty {
                                    Text(error)
                                        .font(.system(size: 11))
                                        .foregroundStyle(NuiColors.danger)
                                        .textSelection(.enabled)
                                }
                            }
                            Spacer(minLength: 8)
                            if let chatID = run.chatID {
                                Button("View Chat") {
                                    onOpenChat(chatID)
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(NuiColors.accentText)
                            }
                        }
                        .padding(.vertical, 8)
                        if run.id != runs.last?.id {
                            Divider().overlay(NuiColors.border)
                        }
                    }
                }
            }
        }
        .nuiCard()
    }

    private var lastRunLabel: String {
        if let run = live.lastRun {
            return "\(run.status.capitalized) · \(formatted(run.createdAt) ?? "")"
        }
        return formatted(live.lastRunAt) ?? "Never"
    }

    private func formatted(_ timestamp: Int64?) -> String? {
        guard let timestamp else { return nil }
        return NuiTimestamp.date(from: timestamp)
            .formatted(date: .abbreviated, time: .shortened)
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(title)
                .foregroundStyle(NuiColors.textMuted)
            Spacer(minLength: 16)
            Text(value)
                .multilineTextAlignment(.trailing)
                .foregroundStyle(NuiColors.text)
                .textSelection(.enabled)
        }
        .font(NuiTypography.body)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func loadRuns() async {
        loadingRuns = true
        runs = await model.automationRuns(id: live.id)
        loadingRuns = false
    }
}

// MARK: - Editor

private struct MacAutomationEditor: View {
    @Environment(AppModel.self) private var model

    let automation: Automation?
    let onCancel: () -> Void
    let onSaved: (Automation) -> Void

    @State private var name: String
    @State private var prompt: String
    @State private var modelID: String
    @State private var schedule: AutomationSchedule.State
    @State private var folderID: String?
    @State private var destination: String
    @State private var channelID: String
    @State private var saving = false
    @State private var loaded = false

    init(
        automation: Automation?,
        onCancel: @escaping () -> Void,
        onSaved: @escaping (Automation) -> Void
    ) {
        self.automation = automation
        self.onCancel = onCancel
        self.onSaved = onSaved
        _name = State(initialValue: automation?.name ?? "")
        _prompt = State(initialValue: automation?.data.prompt ?? "")
        _modelID = State(initialValue: automation?.data.modelID ?? "")
        _schedule = State(
            initialValue: automation.map {
                AutomationSchedule.State(rrule: $0.data.rrule)
            } ?? AutomationSchedule.State()
        )
        _folderID = State(initialValue: automation?.folderID)
        _destination = State(
            initialValue: automation?.data.target?.type == "channel" ? "channel" : "chat"
        )
        _channelID = State(initialValue: automation?.data.target?.channelID ?? "")
    }

    private var channels: [Channel] { model.channels }

    private var canSave: Bool {
        !saving
            && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !modelID.isEmpty
            && (schedule.frequency != .custom
                || !schedule.customRrule.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            && (schedule.frequency != .once || schedule.once > Date())
            && (destination == "chat" || !channelID.isEmpty)
    }

    private var timeBinding: Binding<Date> {
        Binding(
            get: {
                Calendar.current.date(
                    from: DateComponents(hour: schedule.hour, minute: schedule.minute)
                ) ?? Date()
            },
            set: { value in
                let components = Calendar.current
                    .dateComponents([.hour, .minute], from: value)
                schedule.hour = components.hour ?? 9
                schedule.minute = components.minute ?? 0
            }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            editorHeader
            Divider().overlay(NuiColors.border)
            ScrollView {
                VStack(alignment: .leading, spacing: NuiSpacing.md) {
                    detailsSection
                    modelSection
                    scheduleSection
                    destinationSection
                }
                .padding(NuiSpacing.lg)
                .frame(maxWidth: 820, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(NuiColors.background)
        .task {
            guard !loaded else { return }
            loaded = true
            if modelID.isEmpty {
                modelID = automation?.data.modelID
                    ?? model.selectedModel?.id
                    ?? model.models.first?.id
                    ?? ""
            }
            if model.channels.isEmpty { await model.loadChannels() }
            if model.folders.isEmpty { await model.loadFolders() }
        }
    }

    private var editorHeader: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(automation == nil ? "New Automation" : "Edit Automation")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(NuiColors.text)
                Text("Scheduled prompts run with the model and destination below.")
                    .font(.system(size: 11))
                    .foregroundStyle(NuiColors.textFaint)
            }
            Spacer()
            Button("Cancel", action: onCancel)
                .keyboardShortcut(.cancelAction)
            Button(automation == nil ? "Create" : "Save") {
                save()
            }
            .buttonStyle(.borderedProminent)
            .tint(NuiColors.accent)
            .keyboardShortcut(.defaultAction)
            .disabled(!canSave)
            .accessibilityIdentifier("automation.create")
        }
        .padding(.horizontal, NuiSpacing.lg)
        .padding(.vertical, NuiSpacing.md)
    }

    private var detailsSection: some View {
        MacFormSection(title: "Automation") {
            field("Name") {
                TextField("Name", text: $name)
                    .textFieldStyle(.plain)
                    .macField()
                    .accessibilityIdentifier("automation.name")
            }
            field("Prompt") {
                TextEditor(text: $prompt)
                    .font(NuiTypography.body)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .frame(minHeight: 110)
                    .background(
                        NuiColors.background,
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(NuiColors.border, lineWidth: 1)
                    }
                    .accessibilityIdentifier("automation.prompt")
            }
        }
    }

    private var modelSection: some View {
        MacFormSection(title: "Model") {
            Picker("Model", selection: $modelID) {
                ForEach(model.models) { chatModel in
                    Text(chatModel.name).tag(chatModel.id)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
        }
    }

    private var scheduleSection: some View {
        MacFormSection(title: "Schedule") {
            Picker("Repeat", selection: $schedule.frequency) {
                ForEach(AutomationSchedule.Frequency.allCases, id: \.self) { frequency in
                    Text(frequency.label).tag(frequency)
                }
            }
            .pickerStyle(.menu)

            if schedule.frequency == .once {
                DatePicker(
                    "Date & Time",
                    selection: $schedule.once,
                    displayedComponents: [.date, .hourAndMinute]
                )
                .datePickerStyle(.compact)
            } else if schedule.frequency != .custom {
                if schedule.frequency != .hourly {
                    HStack(spacing: 12) {
                        DatePicker(
                            "Time",
                            selection: timeBinding,
                            displayedComponents: .hourAndMinute
                        )
                        .datePickerStyle(.compact)
                        Spacer()
                    }
                } else {
                    Picker("Minute", selection: $schedule.minute) {
                        ForEach(0..<60, id: \.self) { minute in
                            Text(String(format: ":%02d", minute)).tag(minute)
                        }
                    }
                    .pickerStyle(.menu)
                }

                if schedule.frequency == .weekly {
                    weekdayPicker
                }

                if schedule.frequency == .monthly {
                    Picker("Day of month", selection: $schedule.monthDay) {
                        ForEach(1...31, id: \.self) { day in
                            Text("\(day)").tag(day)
                        }
                    }
                    .pickerStyle(.menu)
                }

                Stepper(
                    intervalLabel,
                    value: $schedule.interval,
                    in: 1...99
                )
                .controlSize(.small)
            } else {
                field("RRULE") {
                    TextEditor(text: $schedule.customRrule)
                        .font(NuiTypography.mono)
                        .scrollContentBackground(.hidden)
                        .padding(8)
                        .frame(minHeight: 70)
                        .background(
                            NuiColors.background,
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(NuiColors.border, lineWidth: 1)
                        }
                        .accessibilityIdentifier("automation.rrule")
                }
            }

            Text(AutomationSchedule.summary(AutomationSchedule.rrule(for: schedule)))
                .font(.system(size: 11))
                .foregroundStyle(NuiColors.textMuted)
                .accessibilityIdentifier("automation.scheduleSummary")
        }
        .onChange(of: schedule.frequency) { _, frequency in
            if frequency == .weekly && schedule.weekdays.isEmpty {
                schedule.weekdays = ["MO"]
            }
        }
    }

    private var weekdayPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Days")
                .font(.system(size: 11))
                .foregroundStyle(NuiColors.textMuted)
            HStack(spacing: 6) {
                ForEach(AutomationSchedule.weekdayCodes, id: \.self) { code in
                    let selected = schedule.weekdays.contains(code)
                    Button {
                        if selected {
                            schedule.weekdays.removeAll { $0 == code }
                        } else {
                            schedule.weekdays.append(code)
                        }
                    } label: {
                        Text(AutomationSchedule.weekdayLabel(code))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(
                                selected ? NuiColors.onAccent : NuiColors.textMuted
                            )
                            .padding(.horizontal, 9)
                            .frame(height: 26)
                            .background(
                                selected ? NuiColors.accent : NuiColors.surfaceMuted,
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }

    private var destinationSection: some View {
        MacFormSection(title: "Destination") {
            Picker("Destination", selection: $destination) {
                Text("New Chat").tag("chat")
                if !channels.isEmpty {
                    Text("Channel").tag("channel")
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if destination == "chat" {
                Picker("Folder", selection: $folderID) {
                    Text("No Folder").tag(String?.none)
                    ForEach(model.folders) { folder in
                        Text(folder.name).tag(Optional(folder.id))
                    }
                }
                .pickerStyle(.menu)
            } else {
                Picker("Channel", selection: $channelID) {
                    Text("Select a channel").tag("")
                    ForEach(channels) { channel in
                        Text(channel.name).tag(channel.id)
                    }
                }
                .pickerStyle(.menu)
            }
        }
    }

    private var intervalLabel: String {
        let count = schedule.interval
        switch schedule.frequency {
        case .hourly: return count == 1 ? "Every hour" : "Every \(count) hours"
        case .daily: return count == 1 ? "Every day" : "Every \(count) days"
        case .weekly: return count == 1 ? "Every week" : "Every \(count) weeks"
        case .monthly: return count == 1 ? "Every month" : "Every \(count) months"
        default: return "Interval"
        }
    }

    @ViewBuilder
    private func field<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(NuiColors.textMuted)
            content()
        }
    }

    private func save() {
        saving = true
        let rrule = AutomationSchedule.rrule(for: schedule)
        let target = destination == "channel"
            ? AutomationTarget(type: "channel", channelID: channelID)
            : AutomationTarget(type: "chat")
        Task {
            defer { saving = false }
            let saved: Automation?
            if let automation {
                saved = await model.updateAutomation(
                    automation,
                    name: name,
                    prompt: prompt,
                    modelID: modelID,
                    rrule: rrule,
                    folderID: destination == "chat" ? folderID : nil,
                    target: target
                )
            } else {
                saved = await model.createAutomation(
                    name: name,
                    prompt: prompt,
                    modelID: modelID,
                    rrule: rrule,
                    folderID: destination == "chat" ? folderID : nil,
                    target: target
                )
            }
            if let saved {
                onSaved(saved)
            }
        }
    }
}

// MARK: - Shared form chrome

private struct MacFormSection<Content: View>: View {
    let title: String
    let content: Content

    init(title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased())
                .font(.system(size: 11, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(NuiColors.textMuted)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(NuiSpacing.md)
        .background(
            NuiColors.surface,
            in: RoundedRectangle(cornerRadius: NuiRadius.md, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: NuiRadius.md, style: .continuous)
                .stroke(NuiColors.border, lineWidth: 1)
        }
    }
}

private struct MacFieldModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.system(size: 13))
            .padding(.horizontal, 10)
            .frame(minHeight: 30)
            .background(
                NuiColors.background,
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(NuiColors.border, lineWidth: 1)
            }
    }
}

private extension View {
    func macField() -> some View {
        modifier(MacFieldModifier())
    }
}
#endif
