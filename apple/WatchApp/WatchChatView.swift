import NuiCore
import SwiftUI

struct WatchChatView: View {
    @Environment(WatchModel.self) private var model
    @State private var showOptions = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                transcript
                composer
            }
            .navigationTitle(model.chatTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showOptions = true
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("Chat options")
                    .accessibilityIdentifier("watch.menu")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        model.startRealtimeCall()
                    } label: {
                        Image(systemName: "waveform.circle.fill")
                    }
                    .disabled(!model.canStartRealtimeCall)
                    .accessibilityLabel("Start voice call")
                    .accessibilityIdentifier("watch.call")
                }
            }
            .sheet(isPresented: $showOptions) {
                WatchOptionsView()
                    .environment(model)
            }
        }
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if model.messages.isEmpty {
                        VStack(spacing: 6) {
                            Image(systemName: "mic.fill")
                                .font(.system(size: 20))
                                .foregroundStyle(WatchTheme.accent)
                            Text("Hold the button and speak.\nRelease to send.")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 12)
                    }
                    ForEach(model.messages) { message in
                        if message.role == "user" {
                            WatchUserBubble(message: message)
                                .id(message.id)
                        } else if message.role == "assistant" {
                            WatchAssistantBubble(message: message)
                                .id(message.id)
                        }
                    }
                    Color.clear
                        .frame(height: 1)
                        .id("watch.bottom")
                }
                .padding(.horizontal, 4)
                .padding(.top, 4)
            }
            .onChange(of: model.messages) { _, messages in
                guard !messages.isEmpty else { return }
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo("watch.bottom", anchor: .bottom)
                }
            }
        }
    }

    private var composer: some View {
        VStack(spacing: 4) {
            if model.isSending {
                HStack(spacing: 4) {
                    Text(model.statusText ?? "Responding…")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Button("Stop") {
                        model.cancelSending()
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .buttonStyle(.plain)
                    .foregroundStyle(WatchTheme.accent)
                    .accessibilityIdentifier("watch.stop")
                }
                .padding(.horizontal, 4)
            }
            if let error = model.errorMessage, model.pushToTalkState == .idle {
                Text(error)
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .padding(.horizontal, 4)
            }
            WatchPushToTalkButton()
        }
        .padding(.horizontal, 3)
        .padding(.bottom, 2)
    }
}

private struct WatchUserBubble: View {
    let message: ChatMessage

    var body: some View {
        HStack {
            Spacer(minLength: 10)
            Text(message.content)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(
                    WatchTheme.userBubble,
                    in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                )
        }
    }
}

private struct WatchAssistantBubble: View {
    @Environment(WatchModel.self) private var model
    let message: ChatMessage

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if message.content.isEmpty, !message.done {
                Text(model.statusText ?? "Thinking…")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            } else {
                Text(message.content)
                    .font(.system(size: 14))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let error = message.errorMessage, !error.isEmpty {
                Text(error)
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
            }
            if message.done, !message.content.isEmpty {
                Button {
                    model.toggleReadAloud(message)
                } label: {
                    Image(
                        systemName: model.speaker.speakingID == message.id
                            ? "stop.circle.fill"
                            : "speaker.wave.2.fill"
                    )
                    .font(.system(size: 16))
                    .foregroundStyle(
                        model.speaker.speakingID == message.id
                            ? WatchTheme.accent
                            : Color.secondary
                    )
                    .frame(width: 30, height: 28)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    model.speaker.speakingID == message.id
                        ? "Stop reading reply"
                        : "Read reply aloud"
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct WatchPushToTalkButton: View {
    @Environment(WatchModel.self) private var model

    var body: some View {
        let state = model.pushToTalkState
        let enabled = model.canPushToTalk
        ZStack {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(WatchTheme.field)
            if state == .recording {
                WatchVoiceScope(
                    level: model.recordLevel,
                    color: WatchTheme.warm,
                    isActive: true
                )
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            } else if enabled {
                WatchVoiceScope(level: 0.08, color: WatchTheme.warm, isActive: false)
                    .opacity(0.45)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
            VStack(spacing: 3) {
                switch state {
                case .idle:
                    Image(systemName: "mic.fill")
                        .font(.system(size: 19, weight: .semibold))
                    Text(enabled ? "Hold to talk" : "Waiting…")
                        .font(.system(size: 12, weight: .semibold))
                case .recording:
                    Image(systemName: "waveform")
                        .font(.system(size: 19, weight: .semibold))
                    Text("Release to send")
                        .font(.system(size: 12, weight: .semibold))
                case .transcribing:
                    ProgressView()
                        .controlSize(.small)
                    Text("Transcribing…")
                        .font(.system(size: 12, weight: .semibold))
                case .sending:
                    ProgressView()
                        .controlSize(.small)
                    Text(model.statusText ?? "Thinking…")
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                }
            }
            .foregroundStyle(state == .idle && !enabled ? Color.secondary : Color.white)
            .padding(.horizontal, 6)
        }
        .frame(height: 66)
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(
                    state == .recording ? WatchTheme.warm.opacity(0.8) : Color.white.opacity(0.08),
                    lineWidth: state == .recording ? 1.5 : 1
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    model.pushToTalkPressed()
                }
                .onEnded { _ in
                    model.pushToTalkReleased()
                }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel(for: state, enabled: enabled))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("watch.ptt")
    }

    private func accessibilityLabel(for state: WatchModel.PushToTalkState, enabled: Bool) -> String {
        switch state {
        case .idle: enabled ? "Hold to talk" : "Push to talk unavailable"
        case .recording: "Recording. Release to send"
        case .transcribing: "Transcribing"
        case .sending: "Waiting for reply"
        }
    }
}

struct WatchOptionsView: View {
    @Environment(WatchModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        model.startNewChat()
                        dismiss()
                    } label: {
                        Label("New Chat", systemImage: "plus.bubble")
                            .font(.system(size: 13, weight: .medium))
                    }
                    .disabled(!model.canPushToTalk)
                    .accessibilityIdentifier("watch.newChat")
                }
                Section("Model") {
                    ForEach(model.models) { item in
                        Button {
                            model.selectModel(item.id)
                            dismiss()
                        } label: {
                            HStack(spacing: 6) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.name)
                                        .font(.system(size: 13, weight: .medium))
                                        .lineLimit(2)
                                    if !item.ownedBy.isEmpty, item.ownedBy != "unknown" {
                                        Text(item.ownedBy)
                                            .font(.system(size: 10))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer(minLength: 0)
                                if item.id == model.selectedModel?.id {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(WatchTheme.accent)
                                }
                            }
                        }
                        .disabled(!model.canChangeModel)
                    }
                }
            }
            .navigationTitle("Options")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                    .font(.system(size: 12, weight: .semibold))
                }
            }
        }
    }
}
