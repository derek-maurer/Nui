import NuiCore
import SwiftUI

struct BackendSettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var model: BackendAdminModel?
    @State private var oauthServerID = ""
    @State private var pullName = ""
    @State private var jobName = ""
    @State private var jobPrompt = ""
    @State private var jobSchedule = ""

    var body: some View {
        NavigationStack {
            Group {
                if let model {
                    Form {
                        if let error = model.errorMessage {
                            Section {
                                NuiErrorBanner(message: error)
                            }
                        }
                        if model.capabilities.tools {
                            if model.capabilities.bots {
                                botsSection(model)
                            }
                            toolsSection(model)
                        }
                        if model.capabilities.mcpServers {
                            mcpSection(model)
                        }
                        if model.capabilities.ollamaModels {
                            ollamaSection(model)
                        }
                        if model.capabilities.jobs {
                            jobsSection(model)
                        }
                        if model.capabilities.skills && !model.skills.isEmpty {
                            Section("Skills") {
                                ForEach(Array(model.skills.enumerated()), id: \.offset) { _, skill in
                                    Text(model.displayName(skill))
                                }
                            }
                        }
                        if model.capabilities.toolsets && !model.toolsets.isEmpty {
                            Section("Toolsets") {
                                ForEach(Array(model.toolsets.enumerated()), id: \.offset) { _, toolset in
                                    Text(model.displayName(toolset))
                                }
                            }
                        }
                    }
                    .nuiFormStyle()
                    .refreshable { await model.load() }
                } else {
                    ContentUnavailableView(
                        "No Backend Administration",
                        systemImage: "gear.badge.questionmark",
                        description: Text("This account or provider has no administrative operations.")
                    )
                }
            }
            .navigationTitle("Backend Administration")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                if model == nil {
                    model = app.makeBackendAdminModel()
                    await model?.load()
                }
            }
            .frame(minWidth: 460, minHeight: 460)
        }
    }

    @ViewBuilder
    private func botsSection(_ model: BackendAdminModel) -> some View {
        Section("Bots") {
            if model.bots.isEmpty {
                Text("No bots are available.")
                    .foregroundStyle(.secondary)
            }
            ForEach(model.bots) { bot in
                VStack(alignment: .leading, spacing: 2) {
                    Text(bot.displayName)
                    Text(bot.name)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .accessibilityIdentifier("admin.bot.\(bot.name)")
            }
            Button("Refresh Bots") {
                Task { await model.loadBots() }
            }
            .accessibilityIdentifier("admin.bots.refresh")
        }
        .task { await model.loadBots() }
    }

    private func toolsSection(_ model: BackendAdminModel) -> some View {
        Section("Tools & MCP") {
            ForEach(model.tools) { tool in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tool.name)
                            .font(NuiTypography.body)
                        Text(tool.id)
                            .font(NuiTypography.caption)
                            .foregroundStyle(NuiColors.textMuted)
                    }
                    Spacer()
                    Text(tool.authenticated ? "Authenticated" : "Needs auth")
                        .font(NuiTypography.caption)
                        .foregroundStyle(
                            tool.authenticated ? NuiColors.textMuted : NuiColors.accentText
                        )
                }
                .accessibilityIdentifier("admin.tool.\(tool.id)")
            }

            TextField("MCP server ID", text: $oauthServerID)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .accessibilityIdentifier("admin.oauth.server")
            Button("Remove Hosted OAuth Grant") {
                let id = oauthServerID
                oauthServerID = ""
                Task { await model.removeHostedOAuth(serverID: id) }
            }
            .disabled(oauthServerID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityIdentifier("admin.oauth.remove")
        }
    }

    @ViewBuilder
    private func mcpSection(_ model: BackendAdminModel) -> some View {
        Section("MCP Servers") {
            if model.mcpServers.isEmpty {
                Text("No MCP servers are configured.")
                    .foregroundStyle(NuiColors.textMuted)
            }
            ForEach(Array(model.mcpServers.enumerated()), id: \.offset) { _, server in
                HStack {
                    Text(model.displayName(server))
                    Spacer()
                    if let enabled = server["enabled"]?.boolValue {
                        Text(enabled ? "Enabled" : "Disabled")
                            .font(NuiTypography.caption)
                            .foregroundStyle(NuiColors.textMuted)
                    }
                }
                .accessibilityIdentifier("admin.mcp")
            }
        }
    }

    @ViewBuilder
    private func ollamaSection(_ model: BackendAdminModel) -> some View {
        Section("Ollama Models") {
            if model.runningModels.isEmpty {
                Text("No models are currently loaded.")
                    .foregroundStyle(NuiColors.textMuted)
                    .accessibilityIdentifier("admin.ollama.empty")
            }
            ForEach(model.runningModels) { running in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(running.id)
                            .accessibilityIdentifier("admin.model.\(running.id)")
                        Text(byteLabel(running.vramSize) + " VRAM")
                            .font(NuiTypography.caption)
                            .foregroundStyle(NuiColors.textMuted)
                    }
                    Spacer()
                    Button("Delete", role: .destructive) {
                        Task { await model.deleteModel(running) }
                    }
                    .accessibilityIdentifier("admin.model.delete.\(running.id)")
                }
            }

            TextField("Model to pull", text: $pullName)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .accessibilityIdentifier("admin.pull.name")
            Button {
                let name = pullName
                pullName = ""
                Task { await model.pullModel(name) }
            } label: {
                if model.isPulling, let progress = model.pullStatus {
                    HStack {
                        ProgressView(value: progress.fraction)
                        Text(progress.status)
                            .font(NuiTypography.caption)
                    }
                } else {
                    Text(model.isPulling ? "Pulling…" : "Pull Model")
                }
            }
            .disabled(
                model.isPulling
                    || pullName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            )
            .accessibilityIdentifier("admin.pull.submit")
        }
    }

    @ViewBuilder
    private func jobsSection(_ model: BackendAdminModel) -> some View {
        Section("Jobs") {
            ForEach(model.jobs) { job in
                VStack(alignment: .leading, spacing: NuiSpacing.xs) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(job.name)
                            Text(job.schedule)
                                .font(NuiTypography.caption)
                                .foregroundStyle(NuiColors.textMuted)
                        }
                        Spacer()
                        if job.disabled {
                            Text("Paused")
                                .font(NuiTypography.caption)
                                .foregroundStyle(NuiColors.textMuted)
                        }
                    }
                    HStack {
                        Button("Pause") {
                            Task { await model.jobAction(job, action: "pause") }
                        }
                        Button("Resume") {
                            Task { await model.jobAction(job, action: "resume") }
                        }
                        Button("Run") {
                            Task { await model.jobAction(job, action: "run") }
                        }
                        Spacer()
                        Button("Delete", role: .destructive) {
                            Task { await model.deleteJob(job) }
                        }
                    }
                    .font(NuiTypography.caption)
                }
                .accessibilityIdentifier("admin.job.\(job.id)")
            }

            TextField("Job name", text: $jobName)
                .accessibilityIdentifier("admin.job.name")
            TextField("Prompt", text: $jobPrompt, axis: .vertical)
                .accessibilityIdentifier("admin.job.prompt")
            TextField("Schedule (cron)", text: $jobSchedule)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .accessibilityIdentifier("admin.job.schedule")
            Button("Create Job") {
                let name = jobName
                let prompt = jobPrompt
                let schedule = jobSchedule
                Task {
                    if await model.createJob(
                        name: name,
                        prompt: prompt,
                        schedule: schedule
                    ) {
                        jobName = ""
                        jobPrompt = ""
                        jobSchedule = ""
                    }
                }
            }
            .disabled(
                jobName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || jobPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || jobSchedule.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            )
            .accessibilityIdentifier("admin.job.create")
        }
    }

    private func byteLabel(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .memory)
    }
}
