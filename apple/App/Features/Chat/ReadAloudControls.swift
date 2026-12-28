import SwiftUI

/// Compact playback controls replacing the top player bar. Non-Duo devices
/// float these at the composer's leading corner; iPhone Duo hosts the same
/// pause/resume and stop actions in the native bottom toolbar tray.
struct ReadAloudFloatingControls: View {
    let speaker: ReadAloudSpeaker

    var body: some View {
        HStack(spacing: 0) {
            control(
                symbol: speaker.isPaused ? "play.fill" : "pause.fill",
                label: speaker.isPaused ? "Resume reading" : "Pause reading",
                identifier: "readAloud.pause"
            ) {
                if speaker.isPaused {
                    speaker.resume()
                } else {
                    speaker.pause()
                }
            }
            control(
                symbol: "xmark",
                label: "Stop reading",
                identifier: "readAloud.stop"
            ) {
                speaker.stop()
            }
        }
    }

    private func control(
        symbol: String,
        label: String,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(NuiColors.text)
                .frame(width: 34, height: 34)
                .modifier(NuiGlassCircleModifier())
                .padding(5)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }
}
