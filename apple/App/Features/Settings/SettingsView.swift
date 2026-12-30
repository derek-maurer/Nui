import AVFoundation
import NuiCore
import SwiftUI
#if os(macOS)
import AppKit
#endif

struct SettingsView: View {
    var onClose: (() -> Void)? = nil
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @AppStorage("nui.appearance", store: NuiPreferences.defaults) private var appearance = "system"
    #if os(macOS)
    @AppStorage(QuickChatHotkey.storageKey, store: NuiPreferences.defaults)
    private var quickChatHotkey = QuickChatHotkey.optionSpace.rawValue
    @AppStorage(PushToTalkHotkey.talkStorageKey, store: NuiPreferences.defaults)
    private var pushToTalkHotkey = PushToTalkHotkey.controlSpace.rawValue
    @AppStorage(PushToTalkHotkey.speakStorageKey, store: NuiPreferences.defaults)
    private var pushToTalkSpeakHotkey = PushToTalkHotkey.shiftControlSpace.rawValue
    @State private var hotkeyPermissionGranted = GlobalHotkeyPermission.hasAccess
    #endif

    @State private var removeConfirmation = false
    @State private var backendPresented = false
    @State private var mcpPresented = false
    @State private var errorMessage: String?
    @AppStorage(StandardVoicePreferences.StorageKey.adapter, store: NuiPreferences.defaults) private var voiceAdapter = "auto"
    @AppStorage(StandardVoicePreferences.StorageKey.silence, store: NuiPreferences.defaults) private var voiceSilence = 1_200
    @AppStorage(StandardVoicePreferences.StorageKey.threshold, store: NuiPreferences.defaults) private var voiceThreshold = -45.0
    @AppStorage(StandardVoicePreferences.StorageKey.serverVoice, store: NuiPreferences.defaults) private var serverVoice = ""
    @AppStorage(StandardVoicePreferences.StorageKey.speed, store: NuiPreferences.defaults) private var voiceSpeed = 1.0
    @AppStorage(StandardVoicePreferences.StorageKey.serverTTS, store: NuiPreferences.defaults) private var serverTTS = false
    @AppStorage(StandardVoicePreferences.StorageKey.autoSpeakDictation, store: NuiPreferences.defaults) private var autoSpeakDictation = false
    @AppStorage(NuiChatTextScale.storageKey, store: NuiPreferences.defaults) private var chatTextScale = NuiChatTextScale.defaultValue
    @AppStorage("nui.chimeOnComplete", store: NuiPreferences.defaults) private var chimeOnComplete = true
    @AppStorage("nui.voiceModeChime", store: NuiPreferences.defaults) private var voiceModeChime = true
    @AppStorage("nui.hapticOnComplete", store: NuiPreferences.defaults) private var hapticOnComplete = false
    @AppStorage("nui.toolApprovalMode", store: NuiPreferences.defaults) private var toolApprovalMode = "full"
    @AppStorage("nui.deviceVoiceRate", store: NuiPreferences.defaults) private var deviceVoiceRate = 0.5
    @AppStorage("nui.deviceVoicePitch", store: NuiPreferences.defaults) private var deviceVoicePitch = 1.0
    @AppStorage("nui.deviceVoiceVolume", store: NuiPreferences.defaults) private var deviceVoiceVolume = 1.0
    @AppStorage("nui.deviceVoiceIdentifier", store: NuiPreferences.defaults) private var deviceVoiceIdentifier = ""
    @State private var defaultToolsPresented = false
    @State private var clearHistoryConfirmation = false
    @State private var accountsPresented = false
    @State private var voicePreview = ReadAloudSpeaker()
    @State private var serverVoices: [ServerVoice] = []
    @State private var voiceError: String?
    @State private var loadingVoices = false
    @State private var migrationImporterPresented = false
    @State private var modelPickerPresented = false

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                    if let errorMessage {
                        NuiErrorBanner(message: errorMessage)
                    }
                    if let profile = model.profile {
                        NuiSettingsCard("Account") {
                            infoRow("Name", profile.name)
                            NuiSettingsDivider()
                            infoRow("Provider", profile.kind.displayName)
                            NuiSettingsDivider()
                            NuiSettingsRow {
                                HStack {
                                    Text("Server")
                                    Spacer(minLength: 12)
                                    Text(profile.baseURL)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .textSelection(.enabled)
                                }
                            }
                            if let user = model.account?.user {
                                NuiSettingsDivider()
                                infoRow(
                                    "Account",
                                    user.name.isEmpty ? user.email : user.name
                                )
                            }
                            NuiSettingsDivider()
                            settingsButton(
                                "Switch Account",
                                identifier: "settings.accounts"
                            ) {
                                accountsPresented = true
                            }
                        }
                    }

                    NuiSettingsCard("Chat") {
                        settingsButton(
                            "Default model",
                            value: model.defaultModel?.name ?? "Server default",
                            identifier: "settings.defaultModel"
                        ) {
                            modelPickerPresented = true
                        }
                        if model.isOpenWebUI {
                            NuiSettingsDivider()
                            settingsButton(
                                "Default tools",
                                value: model.defaultToolIDs.isEmpty
                                    ? "None"
                                    : "\(model.defaultToolIDs.count) on",
                                identifier: "settings.defaultTools"
                            ) {
                                defaultToolsPresented = true
                            }
                        }
                        if model.profile?.kind == .openWebUI {
                            NuiSettingsDivider()
                            NuiSettingsRow {
                                Toggle(
                                    "Web search by default",
                                    isOn: Binding(
                                        get: { model.webSearchByDefault },
                                        set: { model.setWebSearchByDefault($0) }
                                    )
                                )
                                .disabled(!model.webSearchAvailable)
                                .accessibilityIdentifier("settings.webSearchByDefault")
                            }
                            Text("New conversations start with web search on.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                            NuiSettingsDivider()
                            NuiSettingsRow {
                                HStack {
                                    Text("Tool approval")
                                    Spacer(minLength: 12)
                                    Picker("Tool approval", selection: $toolApprovalMode) {
                                        Text("Automatic").tag("full")
                                        Text("Ask first").tag("ask")
                                    }
                                    .labelsHidden()
                                    .pickerStyle(.menu)
                                    .accessibilityIdentifier("settings.toolApproval")
                                }
                            }
                        }
                    }

                    #if os(macOS)
                    NuiSettingsCard("Quick Chat & Voice") {
                        NuiSettingsRow {
                            HStack {
                                Text("Quick Chat")
                                Spacer(minLength: 12)
                                Picker("Quick Chat hotkey", selection: $quickChatHotkey) {
                                    ForEach(quickChatHotkeyOptions) { hotkey in
                                        Text(hotkey.title).tag(hotkey.rawValue)
                                    }
                                }
                                .labelsHidden()
                                .pickerStyle(.menu)
                                .frame(width: 180)
                                .accessibilityIdentifier("settings.quickChatHotkey")
                                .onChange(of: quickChatHotkey) {
                                    postHotkeysChanged()
                                }
                            }
                        }
                        Text("Press once to toggle the Quick Chat bar.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                        NuiSettingsDivider()
                        NuiSettingsRow {
                            HStack {
                                Text("Push to talk")
                                Spacer(minLength: 12)
                                Picker("Push to talk", selection: $pushToTalkHotkey) {
                                    ForEach(pushToTalkOptions) { hotkey in
                                        Text(hotkey.title).tag(hotkey.rawValue)
                                    }
                                }
                                .labelsHidden()
                                .pickerStyle(.menu)
                                .frame(width: 180)
                                .accessibilityIdentifier("settings.pushToTalkHotkey")
                                .onChange(of: pushToTalkHotkey) {
                                    postHotkeysChanged()
                                }
                            }
                        }
                        Text("Hold from any app to dictate; release to send. The reply stays on screen silently.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                        NuiSettingsDivider()
                        NuiSettingsRow {
                            HStack {
                                Text("Push to talk & speak")
                                Spacer(minLength: 12)
                                Picker("Push to talk & speak", selection: $pushToTalkSpeakHotkey) {
                                    ForEach(pushToTalkSpeakOptions) { hotkey in
                                        Text(hotkey.title).tag(hotkey.rawValue)
                                    }
                                }
                                .labelsHidden()
                                .pickerStyle(.menu)
                                .frame(width: 180)
                                .accessibilityIdentifier("settings.pushToTalkSpeakHotkey")
                                .onChange(of: pushToTalkSpeakHotkey) {
                                    postHotkeysChanged()
                                }
                            }
                        }
                        Text("Hold from any app to dictate; release to send and read the reply aloud as it streams.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                        NuiSettingsDivider()
                        hotkeyPermissionRow
                    }
                    #endif

                    if model.profile?.kind == .openWebUI {
                        NuiSettingsCard("Voice") {
                            NuiSettingsRow {
                                Toggle("Speak dictated replies", isOn: $autoSpeakDictation)
                                    .accessibilityIdentifier("settings.autoSpeakDictation")
                            }
                            Text("Dictation replies start speaking as the first sentence streams in.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                            NuiSettingsDivider()
                            NuiSettingsRow {
                                HStack {
                                    Text("Recognition")
                                    Spacer()
                                    Picker("Recognition", selection: $voiceAdapter) {
                                        Text("Automatic").tag("auto")
                                        Text("Device").tag("device")
                                        Text("Server").tag("server")
                                    }
                                    .labelsHidden()
                                    .pickerStyle(.menu)
                                    .accessibilityIdentifier("settings.recognition")
                                }
                            }
                            if voiceAdapter == StandardVoiceAdapter.server.rawValue {
                                NuiSettingsDivider()
                                Text("Server transcription records audio and uploads it to /audio/transcriptions.")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 10)
                            }
                            NuiSettingsDivider()
                            NuiSettingsRow {
                                HStack {
                                    Text("Silence")
                                    Spacer()
                                    Stepper(
                                        "\(voiceSilence) ms",
                                        value: $voiceSilence,
                                        in: 600...3_000,
                                        step: 100
                                    )
                                }
                            }
                            NuiSettingsDivider()
                            NuiSettingsRow {
                                HStack(spacing: 12) {
                                    Text("Threshold")
                                    Slider(value: $voiceThreshold, in: -60 ... -25, step: 1)
                                    Text("\(Int(voiceThreshold)) dBFS")
                                        .monospacedDigit()
                                        .foregroundStyle(.secondary)
                                }
                            }
                            NuiSettingsDivider()
                            NuiSettingsRow {
                                Toggle("Server read-aloud", isOn: $serverTTS)
                                    .accessibilityIdentifier("settings.serverTTS")
                            }
                            if serverTTS {
                                NuiSettingsDivider()
                                serverVoiceRow
                                NuiSettingsDivider()
                                NuiSettingsRow {
                                    HStack(spacing: 12) {
                                        Text("Speed")
                                        Slider(value: $voiceSpeed, in: 0.5...2.0, step: 0.1)
                                        Text(String(format: "%.1f×", voiceSpeed))
                                            .monospacedDigit()
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                NuiSettingsDivider()
                                settingsButton(
                                    "Preview voice",
                                    identifier: "settings.previewVoice"
                                ) {
                                    voicePreview.toggle(
                                        "This is the selected server voice.",
                                        server: model.makeAudioClient(),
                                        voice: serverVoice.isEmpty ? nil : serverVoice,
                                        speed: voiceSpeed
                                    )
                                }
                            }
                            if !serverTTS {
                                NuiSettingsDivider()
                                NuiSettingsRow {
                                    HStack {
                                        Text("Device voice")
                                        Spacer(minLength: 12)
                                        Picker("Device voice", selection: $deviceVoiceIdentifier) {
                                            Text("System default").tag("")
                                            ForEach(deviceVoices, id: \.identifier) { voice in
                                                Text(voice.name).tag(voice.identifier)
                                            }
                                        }
                                        .labelsHidden()
                                        .pickerStyle(.menu)
                                    }
                                }
                                NuiSettingsDivider()
                                NuiSettingsRow {
                                    HStack(spacing: 12) {
                                        Text("Rate")
                                        Slider(value: $deviceVoiceRate, in: 0.3...0.7, step: 0.05)
                                        Text(String(format: "%.2f", deviceVoiceRate))
                                            .monospacedDigit()
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                NuiSettingsDivider()
                                NuiSettingsRow {
                                    HStack(spacing: 12) {
                                        Text("Pitch")
                                        Slider(value: $deviceVoicePitch, in: 0.5...2.0, step: 0.1)
                                        Text(String(format: "%.1f", deviceVoicePitch))
                                            .monospacedDigit()
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                NuiSettingsDivider()
                                NuiSettingsRow {
                                    HStack(spacing: 12) {
                                        Text("Volume")
                                        Slider(value: $deviceVoiceVolume, in: 0.2...1.0, step: 0.05)
                                        Text("\(Int(deviceVoiceVolume * 100))%")
                                            .monospacedDigit()
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        .task(id: serverTTS) {
                            guard serverTTS, serverVoices.isEmpty else { return }
                            await loadServerVoices()
                        }
                    } else {
                        NuiSettingsCard("Dictation") {
                            NuiSettingsRow {
                                Toggle("Speak dictated replies", isOn: $autoSpeakDictation)
                                    .accessibilityIdentifier("settings.autoSpeakDictation")
                            }
                            Text("Dictation replies start speaking as the first sentence streams in.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                        }
                    }

                    NuiSettingsCard("Appearance & Feedback") {
                        NuiSettingsRow {
                            Picker("Theme", selection: $appearance) {
                                Text("System").tag("system")
                                Text("Light").tag("light")
                                Text("Dark").tag("dark")
                            }
                            .pickerStyle(.segmented)
                            .padding(.vertical, 8)
                        }
                        NuiSettingsDivider()
                        NuiSettingsRow {
                            HStack {
                                Text("Text size")
                                Spacer(minLength: 12)
                                Picker("Text size", selection: $chatTextScale) {
                                    ForEach(NuiChatTextScale.options) { option in
                                        Text(option.label).tag(option.value)
                                    }
                                }
                                .labelsHidden()
                                .pickerStyle(.menu)
                                .accessibilityIdentifier("settings.textSize")
                            }
                        }
                        NuiSettingsDivider()
                        NuiSettingsRow {
                            Toggle("Chime on response", isOn: $chimeOnComplete)
                                .accessibilityIdentifier("settings.chime")
                        }
                        NuiSettingsDivider()
                        NuiSettingsRow {
                            Toggle("Voice mode chimes", isOn: $voiceModeChime)
                                .accessibilityIdentifier("settings.voiceModeChime")
                        }
                        #if os(iOS)
                        NuiSettingsDivider()
                        NuiSettingsRow {
                            Toggle("Haptic on response", isOn: $hapticOnComplete)
                                .accessibilityIdentifier("settings.haptics")
                        }
                        #endif
                    }

                    if showsServerCard {
                        NuiSettingsCard("Server & Integrations") {
                            if model.administration.hasAny {
                                settingsButton(
                                    "Backend Administration",
                                    identifier: "settings.backendAdmin"
                                ) {
                                    backendPresented = true
                                }
                            }
                            if model.supportsMCPTools {
                                if model.administration.hasAny {
                                    NuiSettingsDivider()
                                }
                                settingsButton(
                                    "MCP Servers",
                                    identifier: "settings.mcpServers"
                                ) {
                                    mcpPresented = true
                                }
                            }
                            if model.profile?.kind == .hermesDesktop {
                                if model.administration.hasAny || model.supportsMCPTools {
                                    NuiSettingsDivider()
                                }
                                settingsButton(
                                    model.gatewayOAuthConnected
                                        ? "Reconnect with OAuth"
                                        : "Sign in with OAuth",
                                    identifier: "settings.gatewayOAuth"
                                ) {
                                    Task { await model.startGatewayOAuth() }
                                }
                            }
                        }
                    }

                    NuiSettingsCard("Data & Privacy") {
                        if let summary = model.migrationSummary {
                            Text(summary)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                            NuiSettingsDivider()
                        }
                        settingsButton(
                            "Import Legacy Data",
                            identifier: "settings.importLegacy"
                        ) {
                            migrationImporterPresented = true
                        }
                        NuiSettingsDivider()
                        settingsButton(
                            "Archived Chats",
                            identifier: "settings.archivedChats"
                        ) {
                            closeSettings()
                            DispatchQueue.main.async {
                                model.archivedPresented = true
                            }
                        }
                        NuiSettingsDivider()
                        settingsButton(
                            "Clear Conversation History",
                            tint: NuiColors.danger,
                            identifier: "settings.clearHistory"
                        ) {
                            clearHistoryConfirmation = true
                        }
                    }

                    NuiSettingsCard("Session") {
                        settingsButton("Sign Out") {
                            Task {
                                do {
                                    try await model.signOut()
                                    closeSettings()
                                } catch {
                                    errorMessage = "Sign-out could not remove the saved credential."
                                }
                            }
                        }
                        NuiSettingsDivider()
                        settingsButton(
                            "Remove Connection",
                            tint: NuiColors.danger
                        ) {
                            removeConfirmation = true
                        }
                    }

                    Text(appVersion)
                        .font(.footnote)
                        .foregroundStyle(NuiColors.textFaint)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 4)
                    }
                    .frame(
                        width: max(0, geometry.size.width - 32),
                        alignment: .leading
                    )
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 32)
                }
                .background(NuiColors.background)
            }
            .onChange(of: model.gatewayOAuthURL) { _, url in
                if let url {
                    openURL(url)
                }
            }
            .sheet(isPresented: $backendPresented) {
                BackendSettingsView()
            }
            .sheet(isPresented: $modelPickerPresented) {
                ModelPickerView(mode: .defaultModel)
            }
            .sheet(isPresented: $defaultToolsPresented) {
                ComposerToolsView(editsDefaults: true)
            }
            .sheet(isPresented: $accountsPresented) {
                AccountSwitcherView()
            }
            .sheet(isPresented: $mcpPresented) {
                MCPServersView()
            }
            .fileImporter(
                isPresented: $migrationImporterPresented,
                allowedContentTypes: [.json],
                allowsMultipleSelection: false
            ) { result in
                do {
                    let url = try result.get().first
                    guard let url else { return }
                    let accessed = url.startAccessingSecurityScopedResource()
                    defer {
                        if accessed { url.stopAccessingSecurityScopedResource() }
                    }
                    _ = try model.importLegacyMigration(Data(contentsOf: url))
                } catch {
                    errorMessage = (error as? LegacyMigrationError).map { message in
                        switch message {
                        case .unsupportedFormat(let text), .malformed(let text): text
                        }
                    } ?? "The legacy import could not be completed."
                }
            }
            .confirmationDialog(
                "Clear conversation history?",
                isPresented: $clearHistoryConfirmation,
                titleVisibility: .visible
            ) {
                Button("Clear All", role: .destructive) {
                    Task { await model.clearAllConversationHistory() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This deletes all conversations and messages from the server. This cannot be undone.")
            }
            .confirmationDialog(
                "Remove this connection?",
                isPresented: $removeConfirmation,
                titleVisibility: .visible
            ) {
                Button("Remove Connection", role: .destructive) {
                    do {
                        try model.removeConnection()
                        closeSettings()
                    } catch {
                        errorMessage = "The connection could not be removed."
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The server profile and its saved credentials will be removed from this device.")
            }
        }
        .navigationTitle("Settings")
        .tint(NuiColors.accent)
        .toolbar {
            #if os(iOS)
            ToolbarItem(placement: .topBarTrailing) {
                closeButton
            }
            #else
            ToolbarItem(placement: .primaryAction) {
                closeButton
            }
            #endif
        }
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 420)
        #endif
    }

    private func closeSettings() {
        if let onClose {
            onClose()
        } else {
            dismiss()
        }
    }

    private var closeButton: some View {
        Button {
            closeSettings()
        } label: {
            Image(systemName: "xmark")
        }
        .accessibilityLabel("Close settings")
        .accessibilityIdentifier("settings.close")
    }

    #if os(macOS)
    private func postHotkeysChanged() {
        NotificationCenter.default.post(
            name: .nuiQuickChatHotkeyChanged,
            object: nil
        )
    }

    private func refreshHotkeyPermission() {
        hotkeyPermissionGranted = GlobalHotkeyPermission.hasAccess
    }

    private var quickChatHotkeyOptions: [QuickChatHotkey] {
        let talk = PushToTalkHotkey(rawValue: pushToTalkHotkey) ?? .controlSpace
        let current = QuickChatHotkey(rawValue: quickChatHotkey) ?? .optionSpace
        return QuickChatHotkey.allCases.filter {
            !$0.conflicts(with: talk) || $0 == current
        }
    }

    private var pushToTalkOptions: [PushToTalkHotkey] {
        let toggle = QuickChatHotkey(rawValue: quickChatHotkey) ?? .optionSpace
        let current = PushToTalkHotkey(rawValue: pushToTalkHotkey) ?? .controlSpace
        return PushToTalkHotkey.talkOptions.filter {
            !toggle.conflicts(with: $0) || $0 == current
        }
    }

    private var pushToTalkSpeakOptions: [PushToTalkHotkey] {
        let current = PushToTalkHotkey(rawValue: pushToTalkSpeakHotkey)
            ?? .shiftControlSpace
        return PushToTalkHotkey.speakOptions.contains(current)
            ? PushToTalkHotkey.speakOptions
            : PushToTalkHotkey.speakOptions + [current]
    }

    private var hotkeyPermissionRow: some View {
        NuiSettingsRow {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Global hotkey access")
                    Text(
                        hotkeyPermissionGranted
                            ? "Granted — hold hotkeys work from any app."
                            : "Needs Accessibility or Input Monitoring access."
                    )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }
                Spacer(minLength: 12)
                if !hotkeyPermissionGranted {
                    Button("Request") {
                        GlobalHotkeyPermission.requestAccess()
                        refreshHotkeyPermission()
                    }
                    .accessibilityIdentifier("settings.hotkeyAccessRequest")
                    Button("Open Settings") {
                        GlobalHotkeyPermission.openAccessibilitySettings()
                    }
                    .accessibilityIdentifier("settings.hotkeyAccessSettings")
                }
            }
        }
        .onAppear {
            refreshHotkeyPermission()
        }
        .onReceive(
            NotificationCenter.default.publisher(
                for: NSApplication.didBecomeActiveNotification
            )
        ) { _ in
            refreshHotkeyPermission()
        }
    }
    #endif

    private var showsServerCard: Bool {
        model.administration.hasAny
            || model.supportsMCPTools
            || model.profile?.kind == .hermesDesktop
    }

    private var appVersion: String {
        let version = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleShortVersionString"
        ) as? String ?? "1.0"
        guard let build = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleVersion"
        ) as? String, !build.isEmpty else {
            return "Nui \(version)"
        }
        return "Nui \(version) (\(build))"
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        NuiSettingsRow {
            HStack {
                Text(title)
                Spacer(minLength: 12)
                Text(value)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private func settingsButton(
        _ title: String,
        value: String? = nil,
        tint: Color = NuiColors.accentText,
        identifier: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            NuiSettingsRow {
                HStack {
                    Text(title)
                        .foregroundStyle(tint)
                    Spacer(minLength: 12)
                    if let value {
                        Text(value)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier ?? title)
    }

    @ViewBuilder
    private var serverVoiceRow: some View {
        if loadingVoices {
            NuiSettingsRow { ProgressView() }
        } else if let voiceError {
            NuiSettingsRow {
                Text(voiceError)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } else if !serverVoices.isEmpty {
            NuiSettingsRow {
                HStack {
                    Text("Server voice")
                    Spacer()
                    Picker("Server voice", selection: $serverVoice) {
                        Text("Server default").tag("")
                        ForEach(serverVoices) { voice in
                            Text(voice.name).tag(voice.id)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("settings.serverVoice")
                }
            }
        }
    }

    private var deviceVoices: [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix("en") }
            .sorted { $0.name < $1.name }
    }

    private func loadServerVoices() async {
        guard let client = model.makeAudioClient() else {
            voiceError = "Server voices need an active Open WebUI connection."
            return
        }
        loadingVoices = true
        defer { loadingVoices = false }
        do {
            serverVoices = try await client.listVoices()
            voiceError = serverVoices.isEmpty ? "The server did not list any voices." : nil
        } catch {
            voiceError = "Server voices could not be loaded."
        }
    }
}
