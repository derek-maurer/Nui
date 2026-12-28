import NuiCore
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

#if os(iOS)
import AVFoundation
import UIKit
#endif

/// Two-row composer matching the Electron app: text field on top, then a
/// controls row with the options menu, model pill, and a single trailing action
/// (send / stop / voice).
struct ChatComposer: View {
    @Environment(AppModel.self) private var model
    @Environment(\.nuiChatTextScale) private var chatTextScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(StandardVoicePreferences.StorageKey.autoSpeakDictation, store: NuiPreferences.defaults)
    private var autoSpeakDictation = false
    @State private var fileImporterPresented = false
    #if os(iOS)
    @State private var cameraPresented = false
    #endif
    @State private var optionsPresented = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var attachmentError: String?
    @State private var isDropTargeted = false
    @State private var dictation = DictationController()
    @State private var dictationBase = ""
    @State private var holdActive = false
    @State private var holdFinishing = false
    @State private var holdSuppressMicEnd = false
    @State private var holdTarget: DictationGestureTarget?
    @State private var micPressStart = Date()
    @State private var micMoved = false
    @State private var micDragTranslation: CGSize = .zero
    @State private var micFrame: CGRect = .zero
    @State private var holdConfirmingTarget: DictationGestureTarget?
    @State private var modelPickerPresented = false
    @State private var toolsPickerPresented = false
    @State private var folderPickerPresented = false
    @AppStorage("nui.thinkingEnabled", store: NuiPreferences.defaults) private var thinkingEnabled = false
    @AppStorage("nui.thinkingEffort", store: NuiPreferences.defaults) private var thinkingEffort = "medium"
    @State private var composerFocused = false
    /// Hide the card while iOS slides the keyboard away after Send. The
    /// keyboard's autocorrect/prediction bar animates at its own pace, so
    /// leaving the field on screen makes the suggestions visibly cross the
    /// composer and leaves stale glyphs behind.
    @State private var hidesForSendTransition = false
    /// The draft's text frame (global) at the instant Send is tapped; it is the
    /// origin of the bubble flight into the transcript.
    @State private var composerTextFrame: CGRect = .zero

    var body: some View {
        @Bindable var model = model

        VStack(alignment: .leading, spacing: NuiSpacing.xs) {
            if let attachmentError {
                NuiErrorBanner(message: attachmentError)
                    .font(NuiTypography.caption)
            }

            VStack(alignment: .leading, spacing: 6) {
                if !model.pendingAttachments.isEmpty, !holdMode, !dictation.isActive {
                    attachmentPreviews
                }

                composerTextField

                // Keep the controls and dictation bar in one slot so they
                // cross-fade while the card springs to its shorter height
                // instead of stacking and stretching the card mid-transition.
                ZStack(alignment: .center) {
                    if dictation.isActive, !holdMode {
                        dictationBar
                            .transition(dictationBarTransition)
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            if holdMode {
                                holdTranscriptRow
                            } else if case .failed(let message) = dictation.state {
                                HStack(spacing: 6) {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .font(.system(size: 11))
                                        .foregroundStyle(NuiColors.danger)
                                    Text(message)
                                        .font(.system(size: 12))
                                        .foregroundStyle(NuiColors.danger)
                                        .lineLimit(2)
                                    Spacer(minLength: 6)
                                    Button("Dismiss") {
                                        Task { await dictation.cancel() }
                                    }
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(NuiColors.text)
                                    .buttonStyle(.plain)
                                }
                            }

                            HStack(spacing: 8) {
                                if holdMode {
                                    holdCancelButton
                                } else {
                                    optionsButton
                                }
                                if holdMode {
                                    holdWaveform
                                } else {
                                    modelMenu
                                    Spacer(minLength: 8)
                                }
                                dictationButton
                                if holdMode {
                                    Color.clear.frame(width: 36, height: 36)
                                } else {
                                    trailingAction
                                }
                            }
                        }
                        .transition(composerControlsTransition)
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 8)
            .modifier(NuiComposerGlassModifier())
            .animation(
                holdMode
                    ? NuiMotion.composerHold(reduceMotion: reduceMotion)
                    : NuiMotion.composerMorph(reduceMotion: reduceMotion),
                value: dictationSurfaceActive
            )
            #if os(iOS)
            .opacity(hidesForSendTransition ? 0 : 1)
            .animation(.easeOut(duration: 0.12), value: hidesForSendTransition)
            #endif
        }
        .padding(.horizontal, 10)
        #if os(iOS)
        .padding(.top, 8)
        .padding(.bottom, 4)
        #else
        .padding(.top, 4)
        .padding(.bottom, 10)
        #endif
        .coordinateSpace(name: DictationCoordinateSpace.holdActions)
        .overlay(alignment: .topLeading) {
            if showsHoldFloatingActions {
                GeometryReader { _ in
                    holdFloatingActions
                }
            }
        }
        .fileImporter(
            isPresented: $fileImporterPresented,
            allowedContentTypes: [.image, .pdf, .plainText, .commaSeparatedText, .data],
            allowsMultipleSelection: true
        ) { result in
            handleFileImport(result)
        }
        #if os(iOS)
        .fullScreenCover(isPresented: $cameraPresented) {
            CameraPicker(
                onImage: { image in
                    cameraPresented = false
                    addCapturedPhoto(image)
                },
                onCancel: {
                    cameraPresented = false
                }
            )
            .ignoresSafeArea()
        }
        #endif
        .onDrop(
            of: [.fileURL, .image],
            isTargeted: $isDropTargeted
        ) { providers in
            handleDrop(providers)
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: NuiRadius.lg, style: .continuous)
                    .stroke(NuiColors.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .background(
                        NuiColors.accentSoft,
                        in: RoundedRectangle(cornerRadius: NuiRadius.lg, style: .continuous)
                    )
                    .allowsHitTesting(false)
            }
        }
        .sheet(isPresented: $modelPickerPresented) {
            ModelPickerView(mode: .chat)
        }
        .sheet(isPresented: $toolsPickerPresented) {
            ComposerToolsView()
        }
        .sheet(isPresented: $folderPickerPresented) {
            ComposerFolderView()
        }
        .onChange(of: photoItems) {
            loadPhotos()
        }
        .task {
            dictation.onFinish = { text in
                model.composerText = joinDictation(
                    dictationBase,
                    DictationPolish.apply(text)
                )
            }
            dictation.onCancel = {
                model.composerText = dictationBase
            }
            dictation.prepare()
            focusComposerForNewChat()
            #if DEBUG
            runHoldDemoIfRequested()
            #endif
        }
        .onDisappear {
            if holdActive || holdFinishing {
                holdActive = false
                holdFinishing = false
                holdTarget = nil
                Task { await dictation.cancel() }
            }
        }
        .onChange(of: model.phase) {
            focusComposerForNewChat()
        }
        .onChange(of: model.activeConversationID) {
            if model.activeConversationID == nil {
                focusComposerForNewChat()
            }
        }
        // Starting a new chat while already on a blank one is a nil→nil
        // change, so the conversation-id hook above never fires. The request
        // token re-opens the keyboard for that case (toolbar, ⌘N, deep links).
        .onChange(of: model.newChatFocusRequest) {
            focusComposerForNewChat()
        }
        .onReceive(NotificationCenter.default.publisher(for: .nuiFocusComposer)) { _ in
            composerFocused = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .nuiShareImported)) { _ in
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(350))
                composerFocused = true
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .nuiShowModelPicker)) { _ in
            modelPickerPresented = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .nuiAttachFile)) { _ in
            fileImporterPresented = true
        }
    }

    // MARK: - Composer field

    private var composerTextField: some View {
        @Bindable var model = model
        return ComposerTextView(
            text: $model.composerText,
            isFocused: $composerFocused,
            placeholder: composerPlaceholder,
            fontSize: composerFontSize,
            accessibilityIdentifier: "chat.composer",
            onSubmit: { if hasDraft { sendDraft() } },
            onPasteAttachments: { attachments in
                attachments.forEach(model.addAttachment)
                attachmentError = nil
            },
            onPasteError: { message in
                attachmentError = message
            }
        )
        .padding(.horizontal, 2)
        .background {
            GeometryReader { geometry in
                let frame = geometry.frame(in: .global)
                Color.clear
                    .onAppear { composerTextFrame = frame }
                    .onChange(of: frame) { _, newFrame in
                        composerTextFrame = newFrame
                    }
            }
        }
        .onChange(of: model.composerText) {
            if model.composerText.count > 10_000 {
                model.composerText = String(model.composerText.prefix(10_000))
            }
        }
        .opacity(dictationSurfaceActive || hidesForSendTransition ? 0 : 1)
        .animation(nil, value: hidesForSendTransition)
        .offset(y: dictationSurfaceActive && !reduceMotion ? -8 : 0)
        .frame(height: dictationSurfaceActive ? 0 : nil)
    }

    private var holdMode: Bool {
        holdActive || holdFinishing
    }

    private var dictationSurfaceActive: Bool {
        dictation.isActive || holdActive || holdFinishing
    }

    /// Option A "Morphing Glass": the dictation row springs open from the
    /// center of the composer card, while the controls fold away.
    private var dictationBarTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .modifier(
            active: DictationBarTransitionModifier(scaleX: 0.35, opacity: 0),
            identity: DictationBarTransitionModifier(scaleX: 1, opacity: 1)
        )
    }

    private var composerControlsTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .opacity.combined(with: .scale(scale: 0.94, anchor: .center))
    }

    private var composerPlaceholder: String {
        #if os(iOS)
        "Chat with Nui"
        #else
        "Message…"
        #endif
    }

    private var composerFontSize: CGFloat {
        #if os(iOS)
        17 * chatTextScale
        #else
        15 * chatTextScale
        #endif
    }

    /// A blank workspace is the new-chat screen, so the field becomes first
    /// responder as soon as the app (or a new chat) settles. The short delay
    /// avoids losing the focus request to the launch/navigation transition.
    private func focusComposerForNewChat() {
        #if DEBUG
        // UI tests that only exercise the workspace can keep the software
        // keyboard down, so system sheets over the composer stay tappable.
        guard !ProcessInfo.processInfo.arguments.contains("--ui-testing-no-autofocus")
        else { return }
        #endif
        guard isBlankChat, model.phase == .workspace else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            guard isBlankChat, model.phase == .workspace else { return }
            composerFocused = true
        }
    }

    private var isBlankChat: Bool {
        model.chat?.messages.isEmpty ?? true
    }

    // MARK: - Pieces

    private var attachmentPreviews: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(model.pendingAttachments) { attachment in
                    if attachment.isImage {
                        imageAttachmentPreview(attachment)
                    } else {
                        fileAttachmentPreview(attachment)
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    /// ChatGPT-style image card: a large rounded thumbnail with the remove
    /// control floating in its top-right corner.
    private func imageAttachmentPreview(_ attachment: ChatAttachment) -> some View {
        AttachmentThumbnail(attachment: attachment, size: 96, cornerRadius: 14)
            .overlay(alignment: .topTrailing) {
                Button {
                    model.removeAttachment(id: attachment.id)
                } label: {
                    ZStack {
                        Circle()
                            .fill(.black.opacity(0.55))
                            .frame(width: 20, height: 20)
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                    }
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contentShape(Rectangle())
                .help("Remove \(attachment.name)")
                .accessibilityLabel("Remove \(attachment.name)")
            }
    }

    private func fileAttachmentPreview(_ attachment: ChatAttachment) -> some View {
        HStack(spacing: 6) {
            AttachmentThumbnail(attachment: attachment, size: 22)
            Text(attachment.name)
                .lineLimit(1)
            Button {
                model.removeAttachment(id: attachment.id)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 15))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contentShape(Rectangle())
            .help("Remove \(attachment.name)")
            .accessibilityLabel("Remove \(attachment.name)")
        }
        .font(NuiTypography.caption)
        .foregroundStyle(NuiColors.text)
        .padding(.horizontal, NuiSpacing.xs)
        .frame(minHeight: 26)
        .background(NuiColors.text.opacity(0.06), in: Capsule())
    }

    private var dictationButton: some View {
        Image(systemName: "mic")
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(NuiColors.text)
            .frame(width: 36, height: 36)
            .background(
                holdMode
                    ? NuiColors.accent.opacity(0.18)
                    : NuiColors.text.opacity(0.08),
                in: Circle()
            )
            .background {
                GeometryReader { proxy in
                    let frame = proxy.frame(in: .named(DictationCoordinateSpace.holdActions))
                    Color.clear
                        .onAppear { micFrame = frame }
                        .onChange(of: frame) { _, newFrame in micFrame = newFrame }
                }
            }
            .contentShape(Circle())
            .scaleEffect(holdActive ? 0.94 : 1)
            .animation(NuiMotion.composerHold(reduceMotion: reduceMotion), value: holdMode)
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named(DictationCoordinateSpace.holdActions))
                    .onChanged { value in
                        handleMicDrag(value)
                    }
                    .onEnded { value in
                        if holdSuppressMicEnd {
                            holdSuppressMicEnd = false
                            return
                        }
                        guard !holdFinishing else { return }
                        guard holdActive else {
                            toggleDictationBarFromTap()
                            return
                        }
                        micDragTranslation = value.translation
                        updateHoldTarget()
                        finishHold()
                    }
            )
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(
                "Start dictation. Hold and release to stop, or slide up to the send or send and speak buttons."
            )
            .accessibilityIdentifier("chat.dictate")
            .accessibilityAction {
                toggleDictationBarFromTap()
            }
    }

    private var dictationBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .bottom, spacing: 2) {
                Text(dictation.liveText.isEmpty ? "Listening…" : dictation.liveText)
                    .font(.system(size: 15))
                    .foregroundStyle(
                        dictation.liveText.isEmpty ? NuiColors.textFaint : NuiColors.text
                    )
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                DictationBlinkingCaret()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
            .accessibilityIdentifier("dictation.liveText")

            HStack(spacing: DictationBarMetrics.spacing) {
                Button {
                    Task {
                        await dictation.cancel()
                        composerFocused = true
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(NuiColors.text)
                        .frame(
                            width: DictationBarMetrics.buttonSize,
                            height: DictationBarMetrics.buttonSize
                        )
                        .background(NuiColors.text.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Cancel dictation")
                .accessibilityIdentifier("dictation.cancel")

                Spacer(minLength: 0)

                Button {
                    Task {
                        await dictation.finish()
                        composerFocused = true
                    }
                } label: {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(NuiColors.text)
                        .frame(
                            width: DictationBarMetrics.buttonSize,
                            height: DictationBarMetrics.buttonSize
                        )
                        .background(NuiColors.text.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Stop dictation")
                .accessibilityIdentifier("dictation.stop")

                Button {
                    Task {
                        if await dictation.finish() != nil {
                            sendDraft(autoSpeakDictationReply: autoSpeakDictation)
                        }
                    }
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(NuiColors.onAccent)
                        .frame(
                            width: DictationBarMetrics.buttonSize,
                            height: DictationBarMetrics.buttonSize
                        )
                        .background(NuiColors.accent, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Send dictation")
                .accessibilityIdentifier("dictation.send")
            }
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background {
                // OpenCode's LED dot-matrix oscilloscope: the voice arrives as a
                // warm pearl trace with phosphor trails. Mask to the span between
                // Cancel on the left and Stop/Send on the right so the field never
                // draws underneath the buttons.
                DictationScopeView(
                    leadingInset: DictationBarMetrics.scopeLeadingInset,
                    trailingInset: DictationBarMetrics.scopeTrailingInset
                )
                .mask {
                    DotScopeControlsMask(
                        leadingClear: DictationBarMetrics.leadingControlsWidth,
                        trailingClear: DictationBarMetrics.trailingControlsWidth
                    )
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }

    // MARK: - Press-and-hold dictation

    private var holdHintText: String? {
        if let confirming = holdConfirmingTarget {
            switch confirming {
            case .send: return "Sending…"
            case .sendAndSpeak: return "Sending & speaking…"
            }
        }
        switch holdTarget {
        case .send: return "Release to send"
        case .sendAndSpeak: return "Release to send & speak"
        case nil: return nil
        }
    }

    private var showsHoldFloatingActions: Bool {
        guard holdMode, micFrame != .zero else { return false }
        // Keep the buttons up while the confirmed action pops; hide them on a
        // plain release or cancel.
        return holdConfirmingTarget != nil || !holdFinishing
    }

    @ViewBuilder
    private var holdFloatingActions: some View {
        let finger = CGPoint(x: micDragTranslation.width, y: micDragTranslation.height)
        ZStack(alignment: .topLeading) {
            holdActionBubble(.send, finger: finger)
            holdActionBubble(.sendAndSpeak, finger: finger)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func holdActionBubble(
        _ target: DictationGestureTarget,
        finger: CGPoint
    ) -> some View {
        let isSend = target == .send
        let offset: CGPoint
        if isSend {
            offset = CGPoint(
                x: DictationGesture.sendTargetOffsetX,
                y: DictationGesture.sendTargetOffsetY
            )
        } else {
            offset = CGPoint(
                x: DictationGesture.sendAndSpeakTargetOffsetX,
                y: DictationGesture.sendAndSpeakTargetOffsetY
            )
        }
        let dx = finger.x - offset.x
        let dy = finger.y - offset.y
        let distance = (dx * dx + dy * dy).squareRoot()
        let proximity = max(0, min(1, (96 - distance) / 76))
        let magnet = CGSize(
            width: dx * 0.16 * proximity,
            height: dy * 0.16 * proximity
        )
        let active = holdTarget == target && !holdFinishing
        let confirming = holdConfirmingTarget == target
        return HoldActionBubble(
            title: isSend ? "Send" : "Send & speak",
            icon: isSend ? "arrow.up" : "speaker.wave.2.fill",
            isPrimary: isSend,
            isActive: active,
            isConfirming: confirming,
            proximity: proximity,
            identifier: isSend ? "dictation.holdSend" : "dictation.holdSendSpeak"
        ) {
            commitHoldFromButton(target)
        }
        .position(
            x: micFrame.midX + offset.x,
            y: micFrame.midY + offset.y
        )
        .offset(x: magnet.width, y: magnet.height)
    }

    private var holdTranscriptRow: some View {
        HStack(alignment: .bottom, spacing: 8) {
            HStack(alignment: .bottom, spacing: 2) {
                Text(dictation.liveText.isEmpty ? "Listening…" : dictation.liveText)
                    .font(.system(size: 15))
                    .foregroundStyle(
                        dictation.liveText.isEmpty ? NuiColors.textFaint : NuiColors.text
                    )
                    .lineLimit(1)
                    .truncationMode(.tail)
                DictationBlinkingCaret()
            }
            Spacer(minLength: 6)
            if let hint = holdHintText {
                Text(hint)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(holdTarget == nil ? NuiColors.textMuted : NuiColors.accentText)
                    .lineLimit(1)
                    .contentTransition(.opacity)
                    .accessibilityIdentifier("dictation.holdHint")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
        .accessibilityIdentifier("dictation.liveText")
    }

    private var holdCancelButton: some View {
        Button {
            cancelHoldFromButton()
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(NuiColors.text)
                .frame(width: 36, height: 36)
                .background(NuiColors.text.opacity(0.08), in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(holdFinishing)
        .accessibilityLabel("Cancel dictation")
        .accessibilityIdentifier("dictation.holdCancel")
    }

    private var holdWaveform: some View {
        DictationScopeView(leadingInset: 8, trailingInset: 8)
            .frame(maxWidth: .infinity)
            .frame(height: 36)
            .background(NuiColors.voiceFieldBackground, in: Capsule())
            .clipShape(Capsule())
            .overlay {
                Capsule().stroke(NuiColors.voiceFieldBorder, lineWidth: 0.75)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func handleMicDrag(_ value: DragGesture.Value) {
        guard !holdFinishing else { return }
        if !holdActive {
            beginHold()
        }
        guard holdActive else { return }
        micDragTranslation = value.translation
        let distance = (value.translation.width * value.translation.width
            + value.translation.height * value.translation.height).squareRoot()
        if distance > DictationGesture.tapMaxMovement {
            micMoved = true
        }
        updateHoldTarget()
    }

    private func updateHoldTarget() {
        guard holdActive else {
            holdTarget = nil
            return
        }
        let newTarget = DictationGesture.buttonTarget(
            dx: micDragTranslation.width,
            dy: micDragTranslation.height,
            previous: holdTarget
        )
        if newTarget != holdTarget {
            holdTarget = newTarget
            if newTarget != nil { playHoldHaptic() }
        }
    }

    private func finishHold() {
        guard holdActive, !holdFinishing else { return }
        let elapsed = Date().timeIntervalSince(micPressStart) * 1_000
        let translation = micDragTranslation
        let distance = (translation.width * translation.width
            + translation.height * translation.height).squareRoot()
        let moved = micMoved
            || distance >= DictationGesture.tapMaxMovement
            || holdTarget != nil
        let sendTarget = holdTarget

        if !moved,
           elapsed < Double(DictationGesture.tapMaxDurationMilliseconds) {
            // Quick tap keeps the session alive and opens the toggle bar.
            holdTarget = nil
            holdConfirmingTarget = nil
            micDragTranslation = .zero
            withAnimation(NuiMotion.composerMorph(reduceMotion: reduceMotion)) {
                holdActive = false
            }
            composerFocused = true
            return
        }

        holdFinishing = true
        holdTarget = nil
        micDragTranslation = .zero
        holdConfirmingTarget = sendTarget
        if sendTarget != nil { playHoldConfirmHaptic() }
        Task { @MainActor in
            let text = await dictation.finish()
            if sendTarget != nil {
                // Let the confirmation pop complete before the buttons fold away.
                try? await Task.sleep(for: .milliseconds(140))
            }
            holdFinishing = false
            withAnimation(NuiMotion.composerHold(reduceMotion: reduceMotion)) {
                holdActive = false
            }
            holdConfirmingTarget = nil
            guard text != nil else { return }
            switch sendTarget {
            case .sendAndSpeak:
                // One-off: speak this reply without changing the saved setting.
                sendDraft(autoSpeakDictationReply: true)
            case .send:
                sendDraft(autoSpeakDictationReply: autoSpeakDictation)
            case nil:
                // Release without choosing a button stops dictation and keeps
                // the text in the composer for editing.
                composerFocused = true
            }
        }
    }

    private func commitHoldFromButton(_ target: DictationGestureTarget) {
        guard holdActive, !holdFinishing else { return }
        holdSuppressMicEnd = true
        holdTarget = target
        micMoved = true
        finishHold()
    }

    private func cancelHoldFromButton() {
        guard holdActive, !holdFinishing else { return }
        holdSuppressMicEnd = true
        holdFinishing = true
        holdTarget = nil
        holdConfirmingTarget = nil
        micDragTranslation = .zero
        Task { @MainActor in
            await dictation.cancel()
            holdFinishing = false
            withAnimation(NuiMotion.composerHold(reduceMotion: reduceMotion)) {
                holdActive = false
            }
            composerFocused = true
        }
    }

    #if DEBUG
    /// Deterministic press-and-hold state for the snapshot harness, driven by
    /// `--hold-demo send|sendAndSpeak` alongside `--dictation-replay`.
    private func runHoldDemoIfRequested() {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "--hold-demo"),
              arguments.indices.contains(index + 1)
        else { return }
        let target: DictationGestureTarget = arguments[index + 1] == "send"
            ? .send
            : .sendAndSpeak
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(800))
            guard !holdActive, !holdFinishing, !dictation.isActive else { return }
            beginHold()
            try? await Task.sleep(for: .milliseconds(700))
            guard holdActive, !holdFinishing else { return }
            micMoved = true
            holdTarget = target
            micDragTranslation = target == .send
                ? CGSize(
                    width: DictationGesture.sendTargetOffsetX,
                    height: DictationGesture.sendTargetOffsetY
                )
                : CGSize(
                    width: DictationGesture.sendAndSpeakTargetOffsetX,
                    height: DictationGesture.sendAndSpeakTargetOffsetY
                )
        }
    }
    #endif

    private func beginHold() {
        guard !holdActive, !holdFinishing, !dictation.isActive else { return }
        optionsPresented = false
        dictationBase = model.composerText
        holdFinishing = false
        holdSuppressMicEnd = false
        holdTarget = nil
        holdConfirmingTarget = nil
        micPressStart = Date()
        micMoved = false
        micDragTranslation = .zero
        // Flip the UI immediately; stop any speech and bring the mic up on
        // the next runloop turn instead of delaying the visual activation.
        withAnimation(NuiMotion.composerHold(reduceMotion: reduceMotion)) {
            holdActive = true
        }
        playHoldStartHaptic()
        Task { @MainActor in
            model.interruptDictationSpeechForInput()
            // Give SwiftUI one frame to paint the hold controls before audio
            // session and engine startup take the main actor.
            try? await Task.sleep(for: .milliseconds(16))
            await dictation.start()
        }
    }

    private func toggleDictationBarFromTap() {
        guard !dictation.isActive else { return }
        model.interruptDictationSpeechForInput()
        dictationBase = model.composerText
        composerFocused = true
        Task { await dictation.start() }
    }

    private func playHoldHaptic() {
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #endif
    }

    private func playHoldStartHaptic() {
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        #endif
    }

    private func playHoldConfirmHaptic() {
        #if os(iOS)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        #endif
    }

    private func joinDictation(_ base: String, _ text: String) -> String {
        let left = base.trimmingCharacters(in: .whitespacesAndNewlines)
        let right = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !left.isEmpty else { return right }
        guard !right.isEmpty else { return base }
        let separator = base.hasSuffix(" ") || base.hasSuffix("\n") ? "" : " "
        return base + separator + right
    }

    private var optionsButton: some View {
        Button {
            optionsPresented.toggle()
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(
                    model.webSearchEnabled ? NuiColors.onAccent : NuiColors.text
                )
                .frame(width: 36, height: 36)
                .background(
                    model.webSearchEnabled
                        ? NuiColors.accent
                        : NuiColors.text.opacity(0.08),
                    in: Circle()
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add attachment or option")
        .accessibilityIdentifier("chat.addAttachment")
        .popover(isPresented: $optionsPresented, arrowEdge: .bottom) {
            optionsMenu
                #if os(iOS)
                .presentationCompactAdaptation(.popover)
                #endif
        }
    }

    private var optionsMenu: some View {
        ScrollView {
            optionsMenuContent
        }
        .frame(width: 280)
        .frame(maxHeight: 420)
        .scrollBounceBehavior(.basedOnSize)
    }

    private var optionsMenuContent: some View {
        VStack(alignment: .leading, spacing: 1) {
            Toggle(isOn: $autoSpeakDictation) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Speak dictated replies")
                        .font(.system(size: 15))
                    Text("Starts when the first sentence streams in")
                        .font(.system(size: 11.5))
                        .foregroundStyle(NuiColors.textMuted)
                }
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 54)
            .accessibilityIdentifier("chat.autoSpeakDictation")

            Divider()
                .padding(.vertical, 4)

            optionRow("Choose File", systemImage: "folder") {
                optionsPresented = false
                fileImporterPresented = true
            }

            PhotosPicker(selection: $photoItems, maxSelectionCount: 5, matching: .images) {
                optionLabel("Add Photos", systemImage: "photo")
            }
            .buttonStyle(.plain)

            #if os(iOS)
            if CameraPicker.isAvailable {
                Button {
                    takePhoto()
                } label: {
                    optionLabel("Take Photo", systemImage: "camera")
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("chat.takePhoto")
            }
            #endif

            if model.webSearchAvailable {
                Divider()
                    .padding(.vertical, 4)
                webSearchRow
            }

            if model.isOpenWebUI {
                Divider()
                    .padding(.vertical, 4)
                Toggle("Thinking", isOn: $thinkingEnabled)
                    .font(.system(size: 15))
                    .padding(.horizontal, 10)
                    .frame(height: 42)
                    .accessibilityIdentifier("chat.thinking")
                if thinkingEnabled {
                    Picker("Thinking effort", selection: $thinkingEffort) {
                        Text("Low").tag("low")
                        Text("Medium").tag("medium")
                        Text("High").tag("high")
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 4)
                }
            }

            if model.isOpenWebUI {
                Divider()
                    .padding(.vertical, 4)
                optionValueRow(
                    "Tools",
                    systemImage: "wrench.and.screwdriver",
                    value: model.selectedToolIDs.isEmpty
                        ? "None"
                        : "\(model.selectedToolIDs.count) on"
                ) {
                    optionsPresented = false
                    toolsPickerPresented = true
                }
                optionValueRow(
                    "Folder",
                    systemImage: "folder",
                    value: model.composerFolderName ?? "None"
                ) {
                    optionsPresented = false
                    folderPickerPresented = true
                }
            }

        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
    }

    private var webSearchRow: some View {
        Button {
            model.webSearchEnabled.toggle()
        } label: {
            HStack(spacing: NuiSpacing.xs) {
                Image(systemName: "globe")
                    .frame(width: 22)
                Text("Web Search")
                Spacer(minLength: 0)
                Capsule()
                    .fill(
                        model.webSearchEnabled
                            ? NuiColors.accent
                            : NuiColors.text.opacity(0.16)
                    )
                    .frame(width: 36, height: 22)
                    .overlay(alignment: model.webSearchEnabled ? .trailing : .leading) {
                        Circle()
                            .fill(.white)
                            .frame(width: 18, height: 18)
                            .padding(2)
                    }
            }
            .font(.system(size: 15))
            .foregroundStyle(NuiColors.text)
            .padding(.horizontal, 10)
            .frame(height: 42)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("chat.webSearch")
        .accessibilityValue(model.webSearchEnabled ? "On" : "Off")
    }

    private func optionRow(
        _ title: String,
        systemImage: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            optionLabel(title, systemImage: systemImage)
        }
        .buttonStyle(.plain)
    }

    private func optionValueRow(
        _ title: String,
        systemImage: String,
        value: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: NuiSpacing.xs) {
                Image(systemName: systemImage)
                    .frame(width: 22)
                Text(title)
                Spacer(minLength: 8)
                Text(value)
                    .font(.system(size: 14))
                    .foregroundStyle(NuiColors.textMuted)
                    .lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(NuiColors.textFaint)
            }
            .font(.system(size: 15))
            .foregroundStyle(NuiColors.text)
            .padding(.horizontal, 10)
            .frame(height: 42)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("chat.\(title.lowercased())")
    }

    nonisolated private func optionLabel(_ title: String, systemImage: String) -> some View {
        HStack(spacing: NuiSpacing.xs) {
            Image(systemName: systemImage)
                .frame(width: 22)
            Text(title)
            Spacer(minLength: 0)
        }
        .font(.system(size: 15))
        .foregroundStyle(NuiColors.text)
        .padding(.horizontal, 10)
        .frame(height: 42)
        .contentShape(Rectangle())
    }

    private var modelMenu: some View {
        Button {
            modelPickerPresented = true
        } label: {
            HStack(spacing: 6) {
                Text(model.selectedModel?.name ?? "Select model")
                    .lineLimit(1)
                    .truncationMode(.tail)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(NuiColors.textMuted)
            }
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(NuiColors.text)
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .frame(maxWidth: 210)
            .background(NuiColors.text.opacity(0.08), in: Capsule())
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Choose model")
        .accessibilityValue(model.selectedModel?.name ?? "No model")
        .accessibilityIdentifier("chat.modelPicker")
    }

    @ViewBuilder
    private var trailingAction: some View {
        if model.isStreaming {
            if hasDraft {
                Button {
                    model.queueCurrentMessage()
                } label: {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(NuiColors.text)
                        .frame(width: 36, height: 36)
                        .background(NuiColors.text.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Queue message")
            }
            Button {
                model.stopStreaming()
            } label: {
                Image(systemName: "stop.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(NuiColors.text)
                    .frame(width: 36, height: 36)
                    .background(NuiColors.surfaceStrong, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Stop response")
        } else if hasDraft {
            Button {
                sendDraft()
            } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(model.canSend ? NuiColors.actionIcon : NuiColors.textFaint)
                    .frame(width: 36, height: 36)
                    .background(
                        model.canSend ? NuiColors.actionBackground : NuiColors.text.opacity(0.08),
                        in: Circle()
                    )
            }
            .buttonStyle(.plain)
            .disabled(!model.canSend)
            .accessibilityLabel("Send message")
            .accessibilityIdentifier("chat.send")
        } else {
            Button {
                model.startVoiceSession()
            } label: {
                Image(systemName: "phone.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(NuiColors.onAccent)
                    .frame(width: 36, height: 36)
                    .background(
                        NuiColors.accent,
                        in: Circle()
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Start voice mode")
            .accessibilityIdentifier("chat.handsFree")
        }
    }

    /// On iOS, end editing before sending: the keyboard's marked/autocorrect
    /// text can otherwise land back in the field after the draft is cleared.
    /// macOS keeps focus so Enter can send consecutive messages.
    private func sendDraft(autoSpeakDictationReply: Bool = false) {
        let sourceFrame = composerTextFrame
        #if os(iOS)
        hidesForSendTransition = true
        composerFocused = false
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder),
            to: nil,
            from: nil,
            for: nil
        )
        #endif
        Task { @MainActor in
            await Task.yield()
            model.sendMessage(
                sourceFrame: sourceFrame,
                autoSpeakDictationReply: autoSpeakDictationReply
            )
            #if os(iOS)
            // The keyboard's dismissal animation is the reason the composer
            // hides at all; bring it back once the field has settled.
            try? await Task.sleep(for: .milliseconds(380))
            hidesForSendTransition = false
            #endif
        }
    }

    private var hasDraft: Bool {
        !model.composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !model.pendingAttachments.isEmpty
    }

    // MARK: - Actions

    #if os(iOS)
    private func takePhoto() {
        optionsPresented = false
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            cameraPresented = true
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                Task { @MainActor in
                    if granted {
                        cameraPresented = true
                    } else {
                        attachmentError = "Camera access is off. Enable it in Settings to take photos."
                    }
                }
            }
        case .denied, .restricted:
            attachmentError = "Camera access is off. Enable it in Settings to take photos."
        @unknown default:
            cameraPresented = true
        }
    }

    private func addCapturedPhoto(_ image: UIImage) {
        guard let data = image.jpegData(compressionQuality: 0.92) else {
            attachmentError = "The photo could not be added."
            return
        }
        do {
            model.addAttachment(
                try AttachmentProcessor.fromData(
                    data,
                    name: "Camera Photo.jpg",
                    mimeType: "image/jpeg"
                )
            )
            attachmentError = nil
        } catch {
            attachmentError = (error as? NuiError)?.userMessage
                ?? "The photo could not be added."
        }
    }
    #endif

    private func handleFileImport(_ result: Result<[URL], Error>) {
        do {
            for url in try result.get() {
                let accessed = url.startAccessingSecurityScopedResource()
                defer {
                    if accessed { url.stopAccessingSecurityScopedResource() }
                }
                model.addAttachment(try AttachmentProcessor.fromURL(url))
            }
            attachmentError = nil
        } catch {
            attachmentError = (error as? NuiError)?.userMessage
                ?? "The attachment could not be read."
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                accepted = true
                provider.loadDataRepresentation(
                    forTypeIdentifier: UTType.fileURL.identifier
                ) { data, _ in
                    guard let data,
                          let url = URL(dataRepresentation: data, relativeTo: nil)
                    else { return }
                    Task { @MainActor in
                        do {
                            model.addAttachment(try AttachmentProcessor.fromURL(url))
                            attachmentError = nil
                        } catch {
                            attachmentError = (error as? NuiError)?.userMessage
                                ?? "The dropped file could not be read."
                        }
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                accepted = true
                provider.loadDataRepresentation(
                    forTypeIdentifier: UTType.image.identifier
                ) { data, _ in
                    guard let data else { return }
                    Task { @MainActor in
                        do {
                            model.addAttachment(
                                try AttachmentProcessor.fromData(
                                    data,
                                    name: "Dropped Image.png",
                                    mimeType: "image/png"
                                )
                            )
                            attachmentError = nil
                        } catch {
                            attachmentError = (error as? NuiError)?.userMessage
                                ?? "The dropped image could not be read."
                        }
                    }
                }
            }
        }
        return accepted
    }

    private func loadPhotos() {
        optionsPresented = false
        let items = photoItems
        guard !items.isEmpty else { return }
        photoItems = []
        Task {
            for item in items {
                do {
                    guard let data = try await item.loadTransferable(type: Data.self) else {
                        continue
                    }
                    model.addAttachment(
                        try AttachmentProcessor.fromData(
                            data,
                            name: "Photo.jpg",
                            mimeType: "image/jpeg"
                        )
                    )
                } catch {
                    attachmentError = (error as? NuiError)?.userMessage
                        ?? "The photo could not be added."
                }
            }
        }
    }
}

/// Liquid Glass disc for the hold-to-act buttons, with a tinted accent when
/// the finger is hovering or confirming. Falls back to a translucent material
/// on pre-26 systems.
private struct HoldActionGlassModifier: ViewModifier {
    let primary: Bool
    let active: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            let tint: Color = active
                ? NuiColors.accent.opacity(0.72)
                : NuiColors.accent.opacity(primary ? 0.34 : 0.16)
            content.glassEffect(
                .regular.tint(tint).interactive(),
                in: Circle()
            )
        } else {
            content
                .background(
                    Circle().fill(
                        NuiColors.accent.opacity(active ? 0.55 : (primary ? 0.18 : 0.08))
                    )
                )
                .background(.regularMaterial, in: Circle())
                .overlay {
                    Circle().stroke(NuiColors.border, lineWidth: 0.75)
                }
        }
    }
}

/// Floating hold-to-act button shown above the composer. It pops in with the
/// hold, leans toward the finger as it approaches, and plays a confirm burst
/// when released over it.
private struct HoldActionBubble: View {
    let title: String
    let icon: String
    let isPrimary: Bool
    let isActive: Bool
    let isConfirming: Bool
    let proximity: Double
    let identifier: String
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false
    @State private var confirmBurst = false
    @State private var entryDelay = 0.0

    init(
        title: String,
        icon: String,
        isPrimary: Bool,
        isActive: Bool,
        isConfirming: Bool,
        proximity: Double,
        identifier: String,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.icon = icon
        self.isPrimary = isPrimary
        self.isActive = isActive
        self.isConfirming = isConfirming
        self.proximity = proximity
        self.identifier = identifier
        self.action = action
        self.entryDelay = isPrimary ? 0 : 0.025
    }

    private var scale: CGFloat {
        guard appeared else { return 0.7 }
        if isConfirming { return 1.24 }
        if isActive { return 1.16 }
        return 0.92 + 0.1 * proximity
    }

    private var foreground: Color {
        if isActive || isConfirming { return NuiColors.onAccent }
        return NuiColors.accentText
    }

    var body: some View {
        Button(action: action) {
            ZStack {
                if isConfirming, !reduceMotion {
                    Circle()
                        .stroke(NuiColors.accent, lineWidth: 2)
                        .frame(width: 48, height: 48)
                        .scaleEffect(confirmBurst ? 1.85 : 1)
                        .opacity(confirmBurst ? 0 : 0.9)
                }
                Image(systemName: isConfirming ? "checkmark" : icon)
                    .font(.system(size: isPrimary ? 17 : 14.5, weight: .semibold))
                    .foregroundStyle(foreground)
                    .contentTransition(.symbolEffect(.replace))
                    .symbolEffect(.bounce, value: isActive)
                    .frame(width: 48, height: 48)
                    .modifier(
                        HoldActionGlassModifier(
                            primary: isPrimary,
                            active: isActive || isConfirming
                        )
                    )
            }
            .frame(width: 48, height: 48)
            .scaleEffect(scale)
            .shadow(
                color: isActive || isConfirming
                    ? NuiColors.accent.opacity(0.6)
                    : Color.black.opacity(0.22),
                radius: isActive || isConfirming ? 16 : 8,
                y: isActive || isConfirming ? 0 : 4
            )
            .overlay(alignment: .bottom) {
                Text(title)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(isActive || isConfirming ? NuiColors.text : NuiColors.textMuted)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(NuiColors.surface.opacity(0.92), in: Capsule())
                    .overlay {
                        Capsule().stroke(NuiColors.border, lineWidth: 0.75)
                    }
                    .fixedSize()
                    .offset(y: 18)
            }
            .contentShape(Circle())
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared ? 0 : 12)
        }
        .buttonStyle(.plain)
        .disabled(isConfirming)
        .animation(spring, value: isActive)
        .animation(spring, value: isConfirming)
        .animation(.interactiveSpring(response: 0.14, dampingFraction: 0.86), value: proximity)
        .onAppear {
            withAnimation(entryAnimation.delay(entryDelay)) {
                appeared = true
            }
        }
        .onChange(of: isConfirming) { _, confirming in
            guard confirming else {
                confirmBurst = false
                return
            }
            confirmBurst = false
            withAnimation(.easeOut(duration: 0.34)) {
                confirmBurst = true
            }
        }
        .accessibilityLabel(title)
        .accessibilityIdentifier(identifier)
    }

    private var spring: Animation {
        reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.22, dampingFraction: 0.64)
    }

    private var entryAnimation: Animation {
        reduceMotion ? .easeOut(duration: 0.08) : .spring(response: 0.16, dampingFraction: 0.74)
    }
}

/// Horizontal bloom used when the dictation row takes over the composer's
/// controls slot.
private struct DictationBarTransitionModifier: ViewModifier {
    let scaleX: CGFloat
    let opacity: Double

    func body(content: Content) -> some View {
        content
            .scaleEffect(x: scaleX, y: 1, anchor: .center)
            .opacity(opacity)
    }
}

private enum DictationBarMetrics {
    static let buttonSize: CGFloat = 36
    static let spacing: CGFloat = 10
    static let leadingControlsWidth = buttonSize
    static let trailingControlsWidth = buttonSize * 2 + spacing
    static let scopeLeadingInset: Float = 50
    static let scopeTrailingInset: Float = 96
}

/// The composer card: real Liquid Glass on iOS/macOS 26+, with the previous
/// material/flat surface as the fallback on earlier systems.
private struct NuiComposerGlassModifier: ViewModifier {
    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: NuiRadius.xl, style: .continuous)
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            #if os(iOS)
            content
                .background {
                    shape.fill(.regularMaterial)
                }
                .overlay {
                    shape.stroke(NuiColors.border, lineWidth: 0.5)
                }
            #else
            content
                .background {
                    shape.fill(NuiColors.surface.opacity(0.92))
                }
                .overlay {
                    shape.stroke(NuiColors.borderStrong, lineWidth: 1)
                }
            #endif
        }
    }
}
