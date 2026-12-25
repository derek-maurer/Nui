#if os(macOS)
import NuiCore
import SwiftUI
import UniformTypeIdentifiers

/// Compact macOS HUD matching the Electron quick-chat bar: 680×72, glass
/// surface, plus/attach controls on the left, a combined model/connection pill,
/// and a rounded-square send button.
struct QuickChatView: View {
    @Environment(AppModel.self) private var model
    let onSubmit: () -> Void

    @State private var text = ""
    @State private var fileImporterPresented = false
    @State private var attachmentError: String?
    @State private var accountsPresented = false
    @AppStorage("nui.thinkingEnabled", store: NuiPreferences.defaults) private var thinkingEnabled = false
    @AppStorage("nui.thinkingEffort", store: NuiPreferences.defaults) private var thinkingEffort = "medium"
    @State private var focused = false

    private var bodyHeight: CGFloat {
        Self.preferredHeight(attachmentCount: model.pendingAttachments.count)
    }

    static func preferredHeight(attachmentCount: Int) -> CGFloat {
        attachmentCount == 0 ? 72 : 112
    }

    var body: some View {
        VStack(spacing: 0) {
            if !model.pendingAttachments.isEmpty {
                HStack(spacing: 6) {
                    ForEach(model.pendingAttachments) { attachment in
                        HStack(spacing: 5) {
                            AttachmentThumbnail(
                                attachment: attachment,
                                size: 18,
                                cornerRadius: 4
                            )
                            Text(attachment.name)
                                .font(.system(size: 11, weight: .medium))
                                .lineLimit(1)
                            Button {
                                model.removeAttachment(id: attachment.id)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 8, weight: .bold))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Remove \(attachment.name)")
                        }
                        .padding(.horizontal, 8)
                        .frame(height: 24)
                        .background(
                            NuiColors.text.opacity(0.08),
                            in: Capsule()
                        )
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, NuiSpacing.md)
                .padding(.top, 10)
                .frame(height: 38)
            }

            HStack(spacing: NuiSpacing.sm) {
                if supportsOptions {
                    optionsMenu
                }
                attachButton

                ComposerTextView(
                    text: $text,
                    isFocused: $focused,
                    placeholder: "What can I help you with today?",
                    fontSize: 15,
                    maxLines: 2,
                    accessibilityIdentifier: "quickchat.input",
                    onSubmit: { if canSubmit { submit() } },
                    onPasteAttachments: { attachments in
                        attachments.forEach(model.addAttachment)
                        attachmentError = nil
                    },
                    onPasteError: { message in
                        attachmentError = message
                    }
                )

                contextMenu

                Button(action: submit) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(NuiColors.onAccent)
                        .frame(width: 32, height: 32)
                        .background(
                            NuiColors.accent,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                        .opacity(canSubmit ? 1 : 0.25)
                }
                .buttonStyle(.plain)
                .disabled(!canSubmit)
                .accessibilityLabel("Send")
                .accessibilityIdentifier("quickchat.send")
            }
            .padding(.horizontal, NuiSpacing.md)
            .frame(height: 72)
        }
        .frame(width: 680, height: bodyHeight)
        .background(
            .ultraThinMaterial,
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(NuiColors.borderStrong, lineWidth: 1)
        }
        .onAppear {
            postResize()
            requestInputFocus()
        }
        .onReceive(
            NotificationCenter.default.publisher(for: .nuiQuickChatFocus)
        ) { _ in
            requestInputFocus()
        }
        .onChange(of: model.pendingAttachments.count) { postResize() }
        .fileImporter(
            isPresented: $fileImporterPresented,
            allowedContentTypes: [.image, .pdf, .plainText, .commaSeparatedText, .data],
            allowsMultipleSelection: true
        ) { result in
            handleFileImport(result)
        }
        .sheet(isPresented: $accountsPresented) {
            AccountSwitcherView()
        }
        .alert(
            "Attachment",
            isPresented: Binding(
                get: { attachmentError != nil },
                set: { if !$0 { attachmentError = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(attachmentError ?? "")
        }
        .task {
            await model.refreshModelsIfNeeded()
            if model.profile?.kind == .openWebUI, model.composerTools.isEmpty {
                await model.loadComposerTools()
            }
        }
        .onExitCommand {
            NSApp.keyWindow?.orderOut(nil)
        }
    }

    // MARK: - Controls

    private var supportsOptions: Bool {
        model.profile?.kind == .openWebUI
    }

    private var plusActive: Bool {
        model.webSearchEnabled || !model.selectedToolIDs.isEmpty
    }

    private var optionsMenu: some View {
        Menu {
            if model.webSearchAvailable {
                Toggle(
                    "Web search",
                    isOn: Binding(
                        get: { model.webSearchEnabled },
                        set: { model.webSearchEnabled = $0 }
                    )
                )
            }

            Divider()
            Toggle("Thinking", isOn: $thinkingEnabled)
            if thinkingEnabled {
                Picker("Thinking effort", selection: $thinkingEffort) {
                    Text("Low").tag("low")
                    Text("Medium").tag("medium")
                    Text("High").tag("high")
                }
            }

            if !model.composerTools.isEmpty {
                Divider()
                ForEach(model.composerTools) { tool in
                    Toggle(
                        tool.name,
                        isOn: Binding(
                            get: { model.selectedToolIDs.contains(tool.id) },
                            set: { _ in model.toggleComposerTool(tool.id) }
                        )
                    )
                    .disabled(!tool.authenticated)
                }
            } else if !model.webSearchAvailable {
                Button("No options available") {}
                    .disabled(true)
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(
                    plusActive ? NuiColors.accentText : NuiColors.textMuted
                )
                .frame(width: 32, height: 32)
                .background(
                    plusActive ? NuiColors.accentSoft : Color.clear,
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Options")
        .accessibilityLabel("Options")
        .accessibilityIdentifier("quickchat.options")
    }

    private var attachButton: some View {
        Button {
            fileImporterPresented = true
        } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: "paperclip")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(NuiColors.textMuted)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())

                if !model.pendingAttachments.isEmpty {
                    Text("\(model.pendingAttachments.count)")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(NuiColors.onAccent)
                        .frame(minWidth: 13, minHeight: 13)
                        .background(NuiColors.accent, in: Capsule())
                        .offset(x: 2, y: -2)
                }
            }
        }
        .buttonStyle(.plain)
        .help("Attach file")
        .accessibilityLabel("Attach file")
        .accessibilityIdentifier("quickchat.attach")
    }

    private var contextMenu: some View {
        Menu {
            if model.savedAccounts.count > 1 {
                Menu("Account") {
                    ForEach(model.savedAccounts) { account in
                        Button {
                            Task { await model.activateAccount(account) }
                        } label: {
                            if model.account?.id == account.id {
                                Label(account.label, systemImage: "checkmark")
                            } else {
                                Text(account.label)
                            }
                        }
                    }
                }
                Button("Manage Accounts…") {
                    accountsPresented = true
                }
                Divider()
            }
            if model.models.isEmpty {
                Button("No models available") {}
                    .disabled(true)
            } else {
                ForEach(model.models) { chatModel in
                    Button {
                        model.selectedModelID = chatModel.id
                    } label: {
                        if chatModel.id == model.selectedModel?.id {
                            Label(chatModel.name, systemImage: "checkmark")
                        } else {
                            Text(chatModel.name)
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "server")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(NuiColors.textMuted)
                Text(model.selectedModel?.name ?? "Select model")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(NuiColors.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(NuiColors.textMuted)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: 220, alignment: .leading)
            .background(NuiColors.surfaceMuted, in: Capsule())
            .contentShape(Capsule())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize(horizontal: false, vertical: true)
        .help(contextHelp)
        .accessibilityIdentifier("quickchat.model")
    }

    private var contextHelp: String {
        var parts = [model.profile?.name ?? "Connection"]
        if let account = model.account {
            parts.append(account.label)
        }
        parts.append("Switch model")
        return parts.joined(separator: " · ")
    }

    // MARK: - Actions

    /// Force a fresh focus pass even when `focused` was already true, so a
    /// repeated hotkey show always makes the panel's text view first responder.
    private func requestInputFocus() {
        focused = false
        DispatchQueue.main.async {
            focused = true
        }
    }

    private var canSubmit: Bool {
        model.isAuthenticated
            && model.selectedModel != nil
            && (!text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !model.pendingAttachments.isEmpty)
    }

    private func submit() {
        guard canSubmit else { return }
        let attachments = model.pendingAttachments
        let webSearch = model.webSearchEnabled
        let tools = model.selectedToolIDs
        let modelID = model.selectedModelID
        let folderID = model.composerFolderID

        model.startNewChat()

        if let modelID, model.models.contains(where: { $0.id == modelID }) {
            model.selectedModelID = modelID
        }
        model.webSearchEnabled = webSearch
        model.selectedToolIDs = tools
        model.composerFolderID = folderID
        for attachment in attachments {
            model.addAttachment(attachment)
        }
        model.composerText = text
        model.sendMessage()
        text = ""
        onSubmit()
    }

    private func postResize() {
        NotificationCenter.default.post(
            name: .nuiQuickChatResize,
            object: NSNumber(value: Double(bodyHeight))
        )
    }

    private func handleFileImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            for url in urls {
                let accessed = url.startAccessingSecurityScopedResource()
                defer {
                    if accessed {
                        url.stopAccessingSecurityScopedResource()
                    }
                }
                do {
                    model.addAttachment(try AttachmentProcessor.fromURL(url))
                } catch {
                    attachmentError = (error as? NuiError)?.userMessage
                        ?? "The attachment could not be read."
                }
            }
        case .failure(let error):
            attachmentError = error.localizedDescription
        }
    }
}

extension Notification.Name {
    static let nuiQuickChatResize = Notification.Name("Nui.quickChatResize")
}
#endif
