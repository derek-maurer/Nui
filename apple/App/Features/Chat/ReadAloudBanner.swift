import SwiftUI

/// Floating player shown at the top of the chat while a reply is being read
/// aloud. The server path supports pause/resume and 15-second seeks within the
/// generated audio; the device voice path supports pause/resume only.
struct ReadAloudBanner: View {
    let speaker: ReadAloudSpeaker

    @Environment(\.horizontalSizeClass) private var sizeClass

    private var isCompact: Bool {
        sizeClass == .compact
    }

    var body: some View {
        VStack(spacing: isCompact ? 6 : 8) {
            HStack(spacing: isCompact ? 8 : 10) {
                if !isCompact {
                    Image(systemName: "waveform")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(NuiColors.accentText)
                        .frame(width: 24)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(speaker.title ?? "Reading aloud")
                        .font(
                            .system(
                                size: isCompact ? 11 : 12,
                                weight: .semibold
                            )
                        )
                        .foregroundStyle(NuiColors.text)
                        .lineLimit(1)
                    if !isCompact {
                        Text(
                            speaker.isServerBacked
                                ? "Open WebUI voice"
                                : "Device voice"
                        )
                        .font(.system(size: 10))
                        .foregroundStyle(NuiColors.textMuted)
                    }
                }

                Spacer(minLength: isCompact ? 4 : 8)
                controls
            }

            if speaker.isServerBacked {
                if isCompact {
                    progressBar
                        .frame(height: 2)
                } else {
                    HStack(spacing: 8) {
                        Text(clock(speaker.currentTime))
                        progressBar
                            .frame(height: 4)
                        Text(clock(speaker.duration))
                    }
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(NuiColors.textFaint)
                }
            }
        }
        .padding(.horizontal, isCompact ? 8 : 10)
        .padding(.vertical, isCompact ? 7 : 10)
        .frame(maxWidth: 620)
        .background(
            NuiColors.surface,
            in: RoundedRectangle(
                cornerRadius: isCompact ? 12 : 16,
                style: .continuous
            )
        )
        .overlay {
            RoundedRectangle(
                cornerRadius: isCompact ? 12 : 16,
                style: .continuous
            )
            .stroke(NuiColors.border, lineWidth: 1)
        }
        .shadow(
            color: .black.opacity(isCompact ? 0.1 : 0.14),
            radius: isCompact ? 10 : 16,
            x: 0,
            y: isCompact ? 4 : 6
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("readAloud.banner")
    }

    private var progressBar: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(NuiColors.surfaceMuted)
                Capsule()
                    .fill(NuiColors.accent)
                    .frame(
                        width: proxy.size.width
                            * speaker.progress
                    )
            }
        }
    }

    private var controls: some View {
        HStack(spacing: isCompact ? 2 : 4) {
            if speaker.isPreparing {
                ProgressView()
                    .controlSize(.small)
                    .frame(
                        width: isCompact ? 26 : 30,
                        height: isCompact ? 26 : 30
                    )
            } else {
                if speaker.canSeek {
                    Button {
                        speaker.skip(by: -15)
                    } label: {
                        icon("gobackward.15")
                    }
                    .help("Back 15 seconds")
                    .accessibilityLabel("Back 15 seconds")
                }

                Button {
                    if speaker.isPaused {
                        speaker.resume()
                    } else {
                        speaker.pause()
                    }
                } label: {
                    icon(speaker.isPaused ? "play.fill" : "pause.fill")
                }
                .help(speaker.isPaused ? "Resume reading" : "Pause reading")
                .accessibilityLabel(
                    speaker.isPaused ? "Resume reading" : "Pause reading"
                )

                if speaker.canSeek {
                    Button {
                        speaker.skip(by: 15)
                    } label: {
                        icon("goforward.15")
                    }
                    .help("Forward 15 seconds")
                    .accessibilityLabel("Forward 15 seconds")
                }
            }

            Button {
                speaker.stop()
            } label: {
                icon("xmark")
            }
            .help("Stop reading")
            .accessibilityLabel("Stop reading")
        }
        .buttonStyle(.plain)
    }

    private func icon(_ systemImage: String) -> some View {
        Image(systemName: systemImage)
            .font(
                .system(
                    size: isCompact ? 11 : 12,
                    weight: .semibold
                )
            )
            .foregroundStyle(NuiColors.textMuted)
            .frame(
                width: isCompact ? 26 : 30,
                height: isCompact ? 26 : 30
            )
            .background(NuiColors.text.opacity(0.06), in: Circle())
            .contentShape(Circle())
    }

    private func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
