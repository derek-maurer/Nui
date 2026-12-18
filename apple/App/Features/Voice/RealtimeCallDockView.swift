import SwiftUI

/// Realtime call controls docked over the live conversation. The chat remains
/// visible and scrollable; only this row floats at the bottom. This mirrors the
/// React Native `RealtimeCallOverlay`.
struct RealtimeVoiceDockView: View {
    @Environment(AppModel.self) private var model

    private var controller: RealtimeCallController? {
        model.realtimeController
    }

    var body: some View {
        #if DEBUG
        if model.voiceDemoIsRealtime {
            RealtimeVoiceDemoDock()
        } else {
            liveDock
        }
        #else
        liveDock
        #endif
    }

    @ViewBuilder
    private var liveDock: some View {
        if let controller {
            NuiVoiceDock(
                status: statusLabel(controller),
                caption: controller.speaking ? "Tap the field to interrupt" : nil,
                listening: listening(controller),
                thinking: controller.working
                    && !controller.speaking
                    && !controller.approval
                    && controller.error == nil,
                speaking: controller.speaking,
                muted: controller.muted,
                level: controller.speaking ? controller.outputLevel : controller.inputLevel,
                error: controller.isReconnecting ? nil : controller.error,
                onMute: {
                    controller.toggleMute()
                },
                onInterrupt: {
                    controller.interrupt()
                },
                onStop: controller.working && !controller.speaking
                    ? { controller.stopAssistantTurn() }
                    : nil,
                onEnd: {
                    model.closeRealtimeCall()
                },
                onRetry: controller.error == nil || controller.isReconnecting ? nil : {
                    model.retryRealtime()
                },
                footer: footer(controller)
            )
        }
    }

    private func listening(_ controller: RealtimeCallController) -> Bool {
        controller.isActive
            && !controller.speaking
            && !controller.working
            && !controller.approval
            && !controller.muted
            && controller.error == nil
    }

    private func statusLabel(_ controller: RealtimeCallController) -> String {
        if controller.isReconnecting { return "Reconnecting…" }
        if controller.error != nil { return "Call disconnected" }
        if controller.isStarting { return "Connecting…" }
        if controller.approval { return "Review the approval in chat" }
        if controller.speaking { return "Speaking" }
        if controller.working {
            return controller.delegatedStatus ?? model.chatStatus ?? "Thinking…"
        }
        if controller.muted { return "Microphone muted" }
        return "Listening"
    }

    private func footer(_ controller: RealtimeCallController) -> AnyView? {
        if controller.isReconnecting { return nil }
        var views: [AnyView] = []
        if let error = controller.error {
            views.append(
                AnyView(
                    bannerText(error, color: NuiColors.danger, background: NuiColors.danger.opacity(0.14))
                )
            )
        } else if let warning = controller.warning {
            views.append(
                AnyView(
                    bannerText(warning, color: NuiColors.text, background: NuiColors.accent.opacity(0.12))
                )
            )
        }
        if controller.approval && controller.error == nil {
            views.append(
                AnyView(
                    Button {
                        model.toggleRealtimeMinimize(true)
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Approve the tool or answer the question in chat. The call stays connected.")
                                .font(.system(size: 13))
                                .foregroundStyle(NuiColors.text)
                                .multilineTextAlignment(.leading)
                            Text("Open chat")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(NuiColors.accent)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(NuiColors.accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 16))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Open chat to review the approval")
                )
            )
        }
        guard !views.isEmpty else { return nil }
        return AnyView(VStack(spacing: 8) { ForEach(0..<views.count, id: \.self) { views[$0] } })
    }

    private func bannerText(_ text: String, color: Color, background: Color) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(color)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(background, in: RoundedRectangle(cornerRadius: 16))
    }
}

#if DEBUG
/// Debug-only deterministic Realtime dock, mirroring Android's
/// `RealtimeDemoDock`, so the connected/approval/minimized states can be
/// exercised without a live call.
private struct RealtimeVoiceDemoDock: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        NuiVoiceDock(
            status: statusLabel,
            caption: model.voiceDemoSpeaking ? "Tap the field to interrupt" : nil,
            listening: !model.voiceDemoSpeaking
                && !model.voiceDemoWorking
                && !model.voiceDemoApproval
                && !model.voiceDemoMuted,
            thinking: model.voiceDemoWorking,
            speaking: model.voiceDemoSpeaking,
            muted: model.voiceDemoMuted,
            level: model.voiceDemoLevel,
            error: nil,
            onMute: {
                model.toggleVoiceDemoMute()
            },
            onInterrupt: {
                model.interruptVoiceDemo()
            },
            onStop: model.voiceDemoWorking && !model.voiceDemoSpeaking
                ? { model.interruptVoiceDemo() }
                : nil,
            onEnd: {
                model.stopVoiceDemo()
            },
            onRetry: nil,
            footer: approvalFooter
        )
    }

    private var statusLabel: String {
        if model.voiceDemoApproval { return "Review the approval in chat" }
        if model.voiceDemoSpeaking { return "Speaking" }
        if model.voiceDemoWorking { return "Thinking…" }
        if model.voiceDemoMuted { return "Microphone muted" }
        return "Listening"
    }

    private var approvalFooter: AnyView? {
        guard model.voiceDemoApproval else { return nil }
        return AnyView(
            Button {
                model.toggleVoiceDemoMinimize(true)
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Approve the tool or answer the question in chat. The call stays connected.")
                        .font(.system(size: 13))
                        .foregroundStyle(NuiColors.text)
                        .multilineTextAlignment(.leading)
                    Text("Open chat")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(NuiColors.accent)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(NuiColors.accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 16))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open chat to review the approval")
            .accessibilityIdentifier("realtime.approvalBanner")
        )
    }
}
#endif

/// Compact pill shown under the chat header while a Realtime call is minimized.
struct RealtimeMinimizedPill: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        #if DEBUG
        if model.voiceDemoIsRealtime,
           model.voiceDemoMinimized {
            pill(
                label: "Realtime call · \(demoStatusLabel)",
                action: { model.toggleVoiceDemoMinimize(false) }
            )
        } else if model.isRealtimeCallActive,
                  model.realtimeMinimized,
                  let controller = model.realtimeController {
            pill(
                label: "Realtime call · \(statusLabel(controller))",
                action: { model.toggleRealtimeMinimize(false) }
            )
        }
        #else
        if model.isRealtimeCallActive,
           model.realtimeMinimized,
           let controller = model.realtimeController {
            pill(
                label: "Realtime call · \(statusLabel(controller))",
                action: { model.toggleRealtimeMinimize(false) }
            )
        }
        #endif
    }

    private func pill(label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Circle()
                    .fill(Color(red: 0.06, green: 0.72, blue: 0.51))
                    .frame(width: 7, height: 7)
                Text(label)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(NuiColors.text)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(NuiColors.textMuted)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 42)
            .background(NuiColors.surface, in: Capsule())
            .overlay {
                Capsule().stroke(NuiColors.border, lineWidth: 0.5)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Return to the realtime call. \(label)")
        .accessibilityIdentifier("realtime.minimizedPill")
    }

    private func statusLabel(_ controller: RealtimeCallController) -> String {
        if controller.error != nil { return "Call disconnected" }
        if controller.isStarting { return "Connecting…" }
        if controller.approval { return "Approval required" }
        if controller.speaking { return "Speaking" }
        if controller.working {
            return controller.delegatedStatus ?? model.chatStatus ?? "Thinking…"
        }
        if controller.muted { return "Microphone muted" }
        return "Listening"
    }

    #if DEBUG
    private var demoStatusLabel: String {
        if model.voiceDemoApproval { return "Approval required" }
        if model.voiceDemoSpeaking { return "Speaking" }
        if model.voiceDemoWorking { return "Thinking…" }
        if model.voiceDemoMuted { return "Microphone muted" }
        return "Listening"
    }
    #endif
}
