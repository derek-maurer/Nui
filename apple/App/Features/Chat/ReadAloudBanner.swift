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

    private var sourceLabel: String {
        speaker.isServerBacked ? "Open WebUI voice" : "Device voice"
    }

    private var titleText: Text {
        if let title = speaker.title, !title.isEmpty {
            return Text("Reading ")
                .foregroundStyle(NuiColors.textMuted)
                + Text(title)
                .foregroundStyle(NuiColors.text)
        }
        return Text("Reading aloud")
            .foregroundStyle(NuiColors.text)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                voiceOrb

                VStack(alignment: .leading, spacing: 3) {
                    titleLine
                    if speaker.isServerBacked {
                        progressLine
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                controls
            }
            .padding(.leading, 9)
            .padding(.trailing, 8)
            .padding(.vertical, 8)
        }
        .frame(maxWidth: 620)
        .modifier(NuiReadAloudGlassModifier())
        .shadow(color: .black.opacity(0.28), radius: 16, x: 0, y: 6)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("readAloud.banner")
    }

    // MARK: - Leading voice orb

    /// Neutral voice indicator — the accent is reserved for playback state and
    /// primary actions, not the decorative waveform glyph.
    private var voiceOrb: some View {
        ZStack {
            Circle()
                .fill(NuiColors.text.opacity(0.07))
            Circle()
                .stroke(NuiColors.border, lineWidth: 0.75)
            HStack(spacing: 2) {
                ForEach(Array([5.0, 10.0, 15.0, 8.0, 11.0].enumerated()), id: \.offset) { _, height in
                    Capsule()
                        .fill(NuiColors.textMuted)
                        .frame(width: 2, height: height)
                }
            }
            .opacity(speaker.isPaused ? 0.72 : 1)
        }
        .frame(width: 34, height: 34)
        .accessibilityHidden(true)
    }

    // MARK: - Title + progress

    private var titleLine: some View {
        HStack(spacing: 5) {
            titleText
                .font(.system(size: 12.5, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.tail)
            if !isCompact || !speaker.isServerBacked {
                Text(sourceLabel)
                    .font(.system(size: 10))
                    .foregroundStyle(NuiColors.textFaint)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var progressLine: some View {
        HStack(spacing: 6) {
            Text(clock(speaker.currentTime))
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(NuiColors.textFaint)
                .fixedSize()
            progressBar
                .frame(height: 2.5)
            Text(clock(speaker.duration))
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(NuiColors.textFaint)
                .fixedSize()
        }
    }

    private var progressBar: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(NuiColors.text.opacity(0.12))
                Capsule()
                    .fill(NuiColors.accent)
                    .frame(
                        width: proxy.size.width
                            * min(max(speaker.progress, 0), 1)
                    )
            }
        }
    }

    // MARK: - Controls

    private var controls: some View {
        HStack(spacing: 4) {
            if speaker.isPreparing {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 34, height: 34)
            } else {
                if speaker.canSeek {
                    Button {
                        speaker.skip(by: -15)
                    } label: {
                        smallIcon("gobackward.15")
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
                    Image(systemName: speaker.isPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(NuiColors.accentText)
                        .frame(width: 34, height: 34)
                        .background(NuiColors.accentSoft, in: Circle())
                        .overlay {
                            Circle()
                                .stroke(NuiColors.accent.opacity(0.32), lineWidth: 0.75)
                        }
                        .contentShape(Circle())
                }
                .help(speaker.isPaused ? "Resume reading" : "Pause reading")
                .accessibilityLabel(
                    speaker.isPaused ? "Resume reading" : "Pause reading"
                )

                if speaker.canSeek {
                    Button {
                        speaker.skip(by: 15)
                    } label: {
                        smallIcon("goforward.15")
                    }
                    .help("Forward 15 seconds")
                    .accessibilityLabel("Forward 15 seconds")
                }
            }

            Button {
                speaker.stop()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(NuiColors.textMuted)
                    .frame(width: 29, height: 29)
                    .contentShape(Circle())
            }
            .help("Stop reading")
            .accessibilityLabel("Stop reading")
        }
        .buttonStyle(.plain)
    }

    private func smallIcon(_ systemImage: String) -> some View {
        Image(systemName: systemImage)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(NuiColors.textMuted)
            .frame(width: 29, height: 29)
            .background(NuiColors.text.opacity(0.055), in: Circle())
            .overlay {
                Circle()
                    .stroke(NuiColors.border, lineWidth: 0.75)
            }
            .contentShape(Circle())
    }

    private func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// Glass capsule for the floating reader. Uses real Liquid Glass on iOS/macOS
/// 26+, and a translucent surface capsule on earlier releases.
private struct NuiReadAloudGlassModifier: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            content.glassEffect(.regular, in: Capsule())
        } else {
            content
                .background(.regularMaterial, in: Capsule())
                .overlay {
                    Capsule()
                        .stroke(NuiColors.border, lineWidth: 0.75)
                }
        }
    }
}
