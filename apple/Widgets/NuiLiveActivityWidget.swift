import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

private enum NuiVoiceActivityPalette {
    static let background = Color(red: 0.96, green: 0.96, blue: 0.94)
    static let text = Color(red: 0.12, green: 0.12, blue: 0.11)
    static let textMuted = Color(red: 0.42, green: 0.42, blue: 0.39)
    static let accent = Color(red: 0.26, green: 0.80, blue: 0.74)
    static let danger = Color(red: 1.0, green: 0.26, blue: 0.27)
}

struct NuiVoiceLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: NuiVoiceActivityAttributes.self) { context in
            NuiVoiceCallRow(
                call: NuiVoiceCallDisplay(context.state, isStale: context.isStale),
                markHeight: 30,
                timerSize: 24
            )
            .padding(.vertical, 14)
            .padding(.leading, 18)
            .padding(.trailing, 14)
            .frame(minHeight: 76)
            .activityBackgroundTint(NuiVoiceActivityPalette.background)
            .activitySystemActionForegroundColor(NuiVoiceActivityPalette.text)
            .widgetURL(URL(string: "opennativeui://open"))
        } dynamicIsland: { context in
            let call = NuiVoiceCallDisplay(context.state, isStale: context.isStale)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) {
                    NuiVoiceCallRow(call: call, markHeight: 26, timerSize: 22)
                        .padding(.horizontal, 4)
                }
            } compactLeading: {
                activityIcon(state: context.state, size: 18)
            } compactTrailing: {
                NuiVoiceCompactTrailing(call: call)
            } minimal: {
                activityIcon(state: context.state, size: 16)
            }
            .widgetURL(URL(string: "opennativeui://open"))
            .keylineTint(call.state == .ended ? NuiVoiceActivityPalette.danger : NuiVoiceActivityPalette.accent)
        }
    }

    private func activityIcon(
        state: NuiVoiceActivityAttributes.ContentState,
        size: CGFloat
    ) -> some View {
        Image(systemName: state.mode == "realtime" ? "phone.connection" : "waveform")
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(NuiVoiceActivityPalette.accent)
            .accessibilityHidden(true)
    }
}

/// One state of the call, after staleness: an activity the app stopped
/// refreshing reads as ended.
private struct NuiVoiceCallDisplay {
    var state: NuiVoiceActivityAttributes.ContentState.Phase
    var isMuted: Bool
    var startedAt: Date?
    var mode: String

    init(_ content: NuiVoiceActivityAttributes.ContentState, isStale: Bool) {
        isMuted = content.isMuted
        startedAt = content.startedAt
        mode = content.mode
        state = isStale ? .ended : content.phase
    }

    /// The system counts the timer from the first connect.
    var timerStart: Date? {
        state == .live ? startedAt : nil
    }

    var status: String {
        switch state {
        case .connecting: "Connecting…"
        case .reconnecting: "Reconnecting…"
        case .live: ""
        case .ended: "Call ended"
        }
    }

    var icon: String {
        mode == "realtime" ? "phone.connection" : "waveform"
    }
}

private struct NuiVoiceCallRow: View {
    var call: NuiVoiceCallDisplay
    var markHeight: CGFloat
    var timerSize: CGFloat

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: call.icon)
                .font(.system(size: markHeight * 0.72, weight: .semibold))
                .foregroundStyle(
                    call.state == .ended
                        ? NuiVoiceActivityPalette.danger
                        : NuiVoiceActivityPalette.accent
                )
                .frame(width: markHeight * 0.9, height: markHeight)
                .accessibilityHidden(true)

            NuiVoiceCallStatus(call: call)
                .font(.system(size: timerSize, weight: .semibold))
                .frame(maxWidth: .infinity, alignment: .leading)

            NuiVoiceCallControls(call: call)
        }
    }
}

private struct NuiVoiceCallStatus: View {
    var call: NuiVoiceCallDisplay

    var body: some View {
        if let start = call.timerStart {
            Text(timerInterval: start...Date.distantFuture, countsDown: false)
                .monospacedDigit()
                .multilineTextAlignment(.leading)
                .lineLimit(1)
        } else {
            Text(call.status)
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(NuiVoiceActivityPalette.textMuted)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }
}

private struct NuiVoiceCompactTrailing: View {
    var call: NuiVoiceCallDisplay

    var body: some View {
        Group {
            if let start = call.timerStart {
                Text(timerInterval: start...Date.distantFuture, countsDown: false)
                    .monospacedDigit()
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 52, alignment: .trailing)
            } else if call.state == .ended {
                Image(systemName: "phone.down.fill")
                    .foregroundStyle(NuiVoiceActivityPalette.danger)
                    .accessibilityLabel(call.status)
            } else {
                Image(systemName: "ellipsis")
                    .foregroundStyle(NuiVoiceActivityPalette.textMuted)
                    .accessibilityLabel(call.status)
            }
        }
        .font(.system(size: 15, weight: .semibold))
        .padding(.trailing, 6)
    }
}

private struct NuiVoiceCallControls: View {
    var call: NuiVoiceCallDisplay

    var body: some View {
        if call.state != .ended {
            HStack(spacing: 10) {
                Button(intent: NuiVoiceToggleMuteIntent()) {
                    Image(systemName: call.isMuted ? "mic.slash.fill" : "mic.fill")
                        .font(.system(size: 19, weight: .medium))
                        .frame(width: 44, height: 44)
                        .background(.fill.tertiary, in: .circle)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(call.isMuted ? "Unmute" : "Mute")

                Button(intent: NuiVoiceEndIntent()) {
                    Image(systemName: "phone.down.fill")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(NuiVoiceActivityPalette.danger, in: .circle)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("End voice session")
            }
        }
    }
}
