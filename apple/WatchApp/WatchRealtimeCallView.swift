import SwiftUI

struct WatchRealtimeCallView: View {
    @Environment(WatchModel.self) private var model
    let controller: RealtimeCallController

    private var scopeLevel: Double {
        if controller.speaking { return controller.outputLevel }
        return controller.muted ? 0 : controller.inputLevel
    }

    private var scopeColor: Color {
        controller.speaking ? WatchTheme.cool : WatchTheme.warm
    }

    private var failed: Bool {
        controller.error != nil && !controller.isActive && !controller.isStarting
    }

    var body: some View {
        VStack(spacing: 7) {
            HStack(spacing: 5) {
                Circle()
                    .fill(controller.isActive ? Color.green : Color.orange)
                    .frame(width: 6, height: 6)
                Text(controller.status)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 3)

            WatchVoiceScope(
                level: scopeLevel,
                color: scopeColor,
                isActive: controller.isActive || controller.isStarting || controller.speaking
            )
            .frame(height: 56)
            .background(
                WatchTheme.field,
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
            )

            ScrollView {
                VStack(alignment: .leading, spacing: 5) {
                    if !controller.userTranscript.isEmpty {
                        Text(controller.userTranscript)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(WatchTheme.warm)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    if let delegatedStatus = controller.delegatedStatus,
                       !delegatedStatus.isEmpty {
                        Text(delegatedStatus)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    if !controller.transcript.isEmpty {
                        Text(controller.transcript)
                            .font(.system(size: 13))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if controller.approval {
                        Text("Needs approval")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.orange)
                    }
                    if let warning = controller.warning, !warning.isEmpty {
                        Text(warning)
                            .font(.system(size: 11))
                            .foregroundStyle(.orange)
                    }
                    if let error = controller.error, !error.isEmpty {
                        Text(error)
                            .font(.system(size: 11))
                            .foregroundStyle(.orange)
                    }
                }
                .padding(.horizontal, 2)
            }
            .frame(maxHeight: .infinity)

            HStack(spacing: 10) {
                Button {
                    controller.toggleMute()
                } label: {
                    Image(systemName: controller.muted ? "mic.slash.fill" : "mic.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(width: 42, height: 42)
                        .background(
                            controller.muted
                                ? Color.orange.opacity(0.35)
                                : Color.white.opacity(0.12),
                            in: Circle()
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(controller.muted ? "Unmute" : "Mute")
                .accessibilityIdentifier("watch.call.mute")

                if failed {
                    Button {
                        model.retryRealtimeCall()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 16, weight: .semibold))
                            .frame(width: 42, height: 42)
                            .background(Color.white.opacity(0.12), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Retry call")
                    .accessibilityIdentifier("watch.call.retry")
                } else if controller.speaking || controller.working {
                    Button {
                        if controller.speaking {
                            controller.interrupt()
                        } else {
                            controller.stopAssistantTurn()
                        }
                    } label: {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .frame(width: 42, height: 42)
                            .background(Color.white.opacity(0.12), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(controller.speaking ? "Stop speaking" : "Stop turn")
                    .accessibilityIdentifier("watch.call.stop")
                }

                Spacer(minLength: 0)

                Button {
                    model.endRealtimeCall()
                } label: {
                    Image(systemName: "phone.down.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(WatchTheme.danger, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("End call")
                .accessibilityIdentifier("watch.call.end")
            }
            .padding(.horizontal, 3)
        }
        .padding(.horizontal, 4)
        .padding(.top, 2)
    }
}
