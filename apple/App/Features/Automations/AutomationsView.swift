import NuiCore
import SwiftUI

struct AutomationsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var usesSplitLayout = false

    let onOpenChat: (String) -> Void

    @State private var path: [String] = []
    @State private var selectedAutomationID: String?
    @State private var query = ""
    @State private var filter = "all"
    @State private var editorPresented = false
    @State private var editorTarget: Automation?
    @State private var deleteTarget: Automation?
    @State private var isLoading = true
    @State private var hasLoaded = false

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
        .sheet(isPresented: $editorPresented) {
            AutomationEditorView(automation: editorTarget)
        }
        .task {
            await model.loadChannels()
        }
        .task(id: "\(query)|\(filter)") {
            if !hasLoaded {
                isLoading = true
            }
            if !query.isEmpty || filter != "all" {
                try? await Task.sleep(for: .milliseconds(300))
            }
            guard !Task.isCancelled else { return }
            await model.loadAutomations(
                query: query,
                status: filter == "all" ? nil : filter,
                page: 1
            )
            isLoading = false
            hasLoaded = true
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
                if selectedAutomationID == automation.id {
                    selectedAutomationID = nil
                }
                Task { await model.deleteAutomation(automation) }
            }
            Button("Cancel", role: .cancel) { deleteTarget = nil }
        } message: { automation in
            Text("“\(automation.name)” and its schedule will be deleted.")
        }
    }

    private var compactBody: some View {
        NavigationStack(path: $path) {
            automationsList(selectable: false)
                .searchable(text: $query, prompt: "Search automations")
                .refreshable {
                    await model.loadAutomations(
                        query: query,
                        status: filter == "all" ? nil : filter,
                        page: 1
                    )
                    await model.loadChannels()
                }
                .overlay {
                    if isLoading && model.automations.isEmpty {
                        ProgressView("Loading automations…")
                    }
                }
                .safeAreaInset(edge: .top) { errorBanner }
                .navigationTitle("Automations")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { dismiss() }
                    }
                    ToolbarItem(placement: .primaryAction) { newAutomationButton }
                }
                .navigationDestination(for: String.self) { id in
                    AutomationDetailView(id: id, onOpenChat: onOpenChat)
                }
        }
    }

    private var splitBody: some View {
        NavigationSplitView {
            automationsList(selectable: true)
                .searchable(text: $query, prompt: "Search automations")
                .refreshable {
                    await model.loadAutomations(
                        query: query,
                        status: filter == "all" ? nil : filter,
                        page: 1
                    )
                    await model.loadChannels()
                }
                .overlay {
                    if isLoading && model.automations.isEmpty {
                        ProgressView("Loading automations…")
                    }
                }
                .safeAreaInset(edge: .top) { errorBanner }
                .navigationTitle("Automations")
                .navigationSplitViewColumnWidth(min: 280, ideal: 320, max: 380)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { dismiss() }
                    }
                    ToolbarItem(placement: .primaryAction) { newAutomationButton }
                }
        } detail: {
            if let id = selectedAutomationID {
                AutomationDetailView(
                    id: id,
                    onOpenChat: onOpenChat,
                    onDeleted: { selectedAutomationID = nil }
                )
                .id(id)
            } else {
                ContentUnavailableView(
                    "No Automation Selected",
                    systemImage: "clock.arrow.circlepath",
                    description: Text("Choose an automation to see its details.")
                )
            }
        }
        .navigationSplitViewStyle(.balanced)
    }

    @ViewBuilder
    private func automationsList(selectable: Bool) -> some View {
        if selectable {
            List(selection: $selectedAutomationID) {
                listSections(selectable: true)
            }
        } else {
            List {
                listSections(selectable: false)
            }
        }
    }

    @ViewBuilder
    private func listSections(selectable: Bool) -> some View {
        Picker("Status", selection: $filter) {
            Text("All").tag("all")
            Text("Active").tag("active")
            Text("Paused").tag("paused")
        }
        .pickerStyle(.segmented)
        .listRowSeparator(.hidden)

        if filtered.isEmpty {
            ContentUnavailableView(
                query.isEmpty ? "No Automations" : "No Results",
                systemImage: query.isEmpty ? "clock.arrow.circlepath" : "magnifyingglass",
                description: Text(
                    query.isEmpty
                        ? "Schedule recurring prompts for your workspace."
                        : "Try a different search."
                )
            )
        } else {
            ForEach(filtered) { automation in
                automationRow(automation, selectable: selectable)
            }
            if model.canLoadMoreAutomations {
                HStack(spacing: 8) {
                    Spacer()
                    ProgressView()
                        .controlSize(.small)
                    Text("Loading more…")
                        .font(NuiTypography.caption)
                        .foregroundStyle(NuiColors.textMuted)
                    Spacer()
                }
                .padding(.vertical, 8)
                .onAppear {
                    Task { await model.loadMoreAutomations() }
                }
                .accessibilityIdentifier("automations.loadMore")
            }
        }
    }

    private var newAutomationButton: some View {
        Button {
            editorTarget = nil
            editorPresented = true
        } label: {
            Label("New Automation", systemImage: "plus")
        }
        .accessibilityIdentifier("automations.new")
    }

    @ViewBuilder
    private var errorBanner: some View {
        if let error = model.errorMessage {
            NuiErrorBanner(message: error)
                .padding(.horizontal, NuiSpacing.md)
                .padding(.vertical, NuiSpacing.xs)
        }
    }

    @ViewBuilder
    private func automationRow(_ automation: Automation, selectable: Bool) -> some View {
        if selectable {
            automationRowContent(automation)
                .tag(automation.id)
                .swipeActions { automationSwipeActions(automation) }
                .contextMenu { automationMenu(automation) }
        } else {
            NavigationLink(value: automation.id) {
                automationRowContent(automation)
            }
            .swipeActions { automationSwipeActions(automation) }
            .contextMenu { automationMenu(automation) }
        }
    }

    private func automationRowContent(_ automation: Automation) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(automation.name)
                    .font(NuiTypography.body.weight(.semibold))
                    .lineLimit(1)
                Spacer()
                Text(automation.isActive ? "Active" : "Paused")
                    .font(NuiTypography.caption.weight(.semibold))
                    .foregroundStyle(
                        automation.isActive
                            ? NuiColors.accentText
                            : NuiColors.textFaint
                    )
            }
            Text(AutomationSchedule.summary(automation.data.rrule))
                .font(NuiTypography.caption)
                .foregroundStyle(NuiColors.textMuted)
            if let target = automation.data.target,
               target.type == "channel" {
                Text("Posts to a channel")
                    .font(NuiTypography.caption)
                    .foregroundStyle(NuiColors.textFaint)
            }
            if let next = automation.nextRunAt {
                Text("Next \(NuiTimestamp.date(from: next).formatted(.relative(presentation: .named)))")
                    .font(NuiTypography.caption)
                    .foregroundStyle(NuiColors.textFaint)
            }
        }
        .padding(.vertical, 3)
    }

    @ViewBuilder
    private func automationSwipeActions(_ automation: Automation) -> some View {
        Button(role: .destructive) {
            deleteTarget = automation
        } label: {
            Label("Delete", systemImage: "trash")
        }
        Button {
            Task { await model.toggleAutomation(automation) }
        } label: {
            Label(
                automation.isActive ? "Pause" : "Resume",
                systemImage: automation.isActive ? "pause" : "play"
            )
        }
        .tint(.orange)
    }

    @ViewBuilder
    private func automationMenu(_ automation: Automation) -> some View {
        Button {
            Task { await model.runAutomation(automation) }
        } label: {
            Label("Run Now", systemImage: "play.fill")
        }
        Button {
            editorTarget = automation
            editorPresented = true
        } label: {
            Label("Edit", systemImage: "pencil")
        }
        Button {
            Task { await model.duplicateAutomation(automation) }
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
        Button(role: .destructive) {
            deleteTarget = automation
        } label: {
            Label("Delete", systemImage: "trash")
        }
    }

    private var filtered: [Automation] {
        model.automations.filter { automation in
            let matchesFilter = filter == "all"
                || (filter == "active" && automation.isActive)
                || (filter == "paused" && !automation.isActive)
            let value = query.trimmingCharacters(in: .whitespacesAndNewlines)
            let matchesQuery = value.isEmpty
                || automation.name.localizedCaseInsensitiveContains(value)
                || automation.data.prompt.localizedCaseInsensitiveContains(value)
            return matchesFilter && matchesQuery
        }
    }
}

private struct AutomationEditorView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let automation: Automation?

    @State private var name = ""
    @State private var prompt = ""
    @State private var modelID = ""
    @State private var schedule = AutomationSchedule.State()
    @State private var folderID: String?
    @State private var destination = "chat"
    @State private var channelID = ""
    @State private var saving = false
    @State private var saveError: String?
    @State private var confirmDiscard = false
    @State private var loaded = false

    init(automation: Automation? = nil) {
        self.automation = automation
        _name = State(initialValue: automation?.name ?? "")
        _prompt = State(initialValue: automation?.data.prompt ?? "")
        _modelID = State(initialValue: automation?.data.modelID ?? "")
        _schedule = State(
            initialValue: AutomationSchedule.State(rrule: automation?.data.rrule ?? "")
        )
        _folderID = State(initialValue: automation?.folderID)
        _destination = State(
            initialValue: automation?.data.target?.type == "channel" ? "channel" : "chat"
        )
        _channelID = State(initialValue: automation?.data.target?.channelID ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                if let saveError {
                    Section {
                        Text(saveError)
                            .font(NuiTypography.caption)
                            .foregroundStyle(NuiColors.danger)
                    }
                }
                Section("Automation") {
                    TextField("Name", text: $name)
                        .accessibilityIdentifier("automation.name")
                    TextField("Prompt", text: $prompt, axis: .vertical)
                        .lineLimit(3...8)
                        .accessibilityIdentifier("automation.prompt")
                }

                Section("Model") {
                    Picker("Model", selection: $modelID) {
                        ForEach(model.models) { chatModel in
                            Text(chatModel.name).tag(chatModel.id)
                        }
                    }
                }

                Section("Schedule") {
                    Picker("Repeat", selection: $schedule.frequency) {
                        ForEach(AutomationSchedule.Frequency.allCases, id: \.self) { frequency in
                            Text(frequency.label).tag(frequency)
                        }
                    }

                    if schedule.frequency == .once {
                        DatePicker(
                            "Date & Time",
                            selection: $schedule.once,
                            displayedComponents: [.date, .hourAndMinute]
                        )
                    } else if schedule.frequency == .custom {
                        TextField("RRULE", text: $schedule.customRrule, axis: .vertical)
                            .font(NuiTypography.mono)
                            .lineLimit(2...5)
                            .accessibilityIdentifier("automation.rrule")
                    } else {
                        if schedule.frequency == .hourly {
                            Picker("Minute", selection: $schedule.minute) {
                                ForEach(0..<60, id: \.self) { minute in
                                    Text(String(format: ":%02d", minute)).tag(minute)
                                }
                            }
                        } else {
                            DatePicker(
                                "Time",
                                selection: timeBinding,
                                displayedComponents: .hourAndMinute
                            )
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
                        }

                        Stepper(intervalLabel, value: $schedule.interval, in: 1...99)
                    }

                    Text(AutomationSchedule.summary(AutomationSchedule.rrule(for: schedule)))
                        .font(NuiTypography.caption)
                        .foregroundStyle(NuiColors.textMuted)
                }
                .onChange(of: schedule.frequency) { _, frequency in
                    if frequency == .weekly && schedule.weekdays.isEmpty {
                        schedule.weekdays = ["MO"]
                    }
                }

                Section("Destination") {
                    Picker("Destination", selection: $destination) {
                        Text("New Chat").tag("chat")
                        if !channels.isEmpty {
                            Text("Channel").tag("channel")
                        }
                    }
                    .pickerStyle(.segmented)
                    if destination == "chat" {
                        Picker("Folder", selection: $folderID) {
                            Text("No Folder").tag(String?.none)
                            ForEach(model.folders) { folder in
                                Text(folder.name).tag(Optional(folder.id))
                            }
                        }
                    } else {
                        Picker("Channel", selection: $channelID) {
                            Text("Select a channel").tag("")
                            ForEach(channels) { channel in
                                Text(channel.name).tag(channel.id)
                            }
                        }
                    }
                }
            }
            .nuiFormStyle()
            .interactiveDismissDisabled()
            .confirmationDialog(
                "Discard changes?",
                isPresented: $confirmDiscard,
                titleVisibility: .visible
            ) {
                Button("Discard", role: .destructive) { dismiss() }
                Button("Keep Editing", role: .cancel) {}
            }
            .navigationTitle(automation == nil ? "New Automation" : "Edit Automation")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if hasUnsavedChanges {
                            confirmDiscard = true
                        } else {
                            dismiss()
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(automation == nil ? "Create" : "Save") { save() }
                        .accessibilityIdentifier("automation.create")
                        .disabled(
                            saving
                                || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                || prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                || modelID.isEmpty
                                || (schedule.frequency == .custom
                                    && schedule.customRrule.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                || (schedule.frequency == .once && schedule.once <= Date())
                                || (destination == "channel" && channelID.isEmpty)
                        )
                }
            }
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
            #if os(macOS)
            .frame(minWidth: 460, minHeight: 520)
            #endif
        }
    }

    private var channels: [Channel] {
        model.channels
    }

    private var hasUnsavedChanges: Bool {
        guard !saving else { return false }
        if let automation {
            return name != automation.name
                || prompt != automation.data.prompt
        }
        return !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var target: AutomationTarget? {
        destination == "channel"
            ? AutomationTarget(type: "channel", channelID: channelID)
            : AutomationTarget(type: "chat")
    }

    private func save() {
        saving = true
        saveError = nil
        let rrule = AutomationSchedule.rrule(for: schedule)
        Task {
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
            saving = false
            if saved != nil {
                dismiss()
            } else {
                saveError = model.errorMessage
                    ?? "The automation could not be saved."
            }
        }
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

    private var weekdayPicker: some View {
        HStack(spacing: 4) {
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
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(
                            selected ? NuiColors.onAccent : NuiColors.textMuted
                        )
                        .frame(maxWidth: .infinity)
                        .frame(height: 28)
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

private struct AutomationDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let id: String
    let onOpenChat: (String) -> Void
    var onDeleted: (() -> Void)? = nil

    @State private var automation: Automation?
    @State private var runs: [AutomationRun] = []
    @State private var loading = true
    @State private var deleteConfirmation = false
    @State private var editorPresented = false

    var body: some View {
        List {
            if let automation {
                Section {
                    VStack(alignment: .leading, spacing: NuiSpacing.sm) {
                        Text(AutomationSchedule.summary(automation.data.rrule))
                            .foregroundStyle(NuiColors.accentText)
                        Text(automation.data.prompt)
                            .font(NuiTypography.body)
                            .textSelection(.enabled)
                        if let target = automation.data.target,
                           target.type == "channel" {
                            Label("Posts to a channel", systemImage: "number")
                                .font(NuiTypography.caption)
                                .foregroundStyle(NuiColors.textMuted)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("Run") {
                    Button {
                        Task {
                            await model.runAutomation(automation)
                            await reload()
                        }
                    } label: {
                        Label("Run Now", systemImage: "play.fill")
                    }
                    .accessibilityIdentifier("automation.runNow")
                    Button {
                        Task {
                            await model.toggleAutomation(automation)
                            await reload()
                        }
                    } label: {
                        Label(automation.isActive ? "Pause" : "Resume", systemImage: automation.isActive ? "pause" : "play")
                    }
                    if let next = automation.nextRunAt {
                        LabeledContent(
                            "Next Run",
                            value: NuiTimestamp.date(from: next).formatted(date: .abbreviated, time: .shortened)
                        )
                    }
                    if let last = automation.lastRunAt {
                        LabeledContent(
                            "Last Run",
                            value: NuiTimestamp.date(from: last).formatted(date: .abbreviated, time: .shortened)
                        )
                    }
                }

                Section("Details") {
                    LabeledContent("Model", value: modelName(for: automation))
                    LabeledContent("Destination", value: destination(for: automation))
                }

                Section("Run History") {
                    if runs.isEmpty {
                        Text("No runs yet.")
                            .foregroundStyle(NuiColors.textMuted)
                    } else {
                        ForEach(runs) { run in
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(run.status.capitalized)
                                        .font(NuiTypography.callout.weight(.semibold))
                                        .foregroundStyle(run.status == "success" ? NuiColors.accentText : NuiColors.danger)
                                    Text(
                                        NuiTimestamp.date(from: run.createdAt)
                                            .formatted(date: .abbreviated, time: .shortened)
                                    )
                                    .font(NuiTypography.caption)
                                    .foregroundStyle(NuiColors.textMuted)
                                    if let error = run.error, !error.isEmpty {
                                        Text(error)
                                            .font(NuiTypography.caption)
                                            .foregroundStyle(NuiColors.danger)
                                    }
                                }
                                Spacer()
                                if let chatID = run.chatID {
                                    Button("View Chat") {
                                        onOpenChat(chatID)
                                    }
                                    .buttonStyle(.plain)
                                    .foregroundStyle(NuiColors.accentText)
                                }
                            }
                        }
                    }
                }

                Section {
                    Button("Delete Automation", role: .destructive) {
                        deleteConfirmation = true
                    }
                }
            } else if loading {
                ProgressView("Loading automation…")
            }
        }
        .navigationTitle(automation?.name ?? "Automation")
        .tint(NuiColors.accent)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    editorPresented = true
                } label: {
                    Label("Edit", systemImage: "pencil")
                }
                .disabled(automation == nil)
            }
        }
        .sheet(isPresented: $editorPresented) {
            if let automation {
                AutomationEditorView(automation: automation)
            }
        }
        .task { await reload() }
        .alert("Delete Automation?", isPresented: $deleteConfirmation) {
            Button("Delete", role: .destructive) {
                if let automation {
                    Task {
                        await model.deleteAutomation(automation)
                        if let onDeleted {
                            onDeleted()
                        } else {
                            dismiss()
                        }
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func reload() async {
        async let loaded = model.automation(id: id)
        async let loadedRuns = model.automationRuns(id: id)
        automation = await loaded
        runs = await loadedRuns
        loading = false
    }

    private func modelName(for automation: Automation) -> String {
        model.models.first { $0.id == automation.data.modelID }?.name
            ?? (automation.data.modelID.isEmpty ? "Default model" : automation.data.modelID)
    }

    private func destination(for automation: Automation) -> String {
        if automation.data.target?.type == "channel" {
            let name = model.channels
                .first { $0.id == automation.data.target?.channelID }?
                .name
            return name.map { "Channel · \($0)" } ?? "Channel"
        }
        if let folderID = automation.folderID,
           let folder = model.folders.first(where: { $0.id == folderID }) {
            return "Folder · \(folder.name)"
        }
        return "New Chat"
    }
}
