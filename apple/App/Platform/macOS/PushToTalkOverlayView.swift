#if os(macOS)
import AppKit
import NuiCore
import SwiftUI

/// Shared metrics for the global push-to-talk overlay panel. The panel adds
/// transparent padding around the card so its SwiftUI drop shadow has room.
enum PushToTalkLayout {
    static let cardWidth: CGFloat = 580
    static let panelPadding: CGFloat = 20
    static let panelWidth: CGFloat = cardWidth + panelPadding * 2
    static let listeningHeight: CGFloat = 78
    static let sendingHeight: CGFloat = 44
    static let noticeHeight: CGFloat = 44
}

/// Root SwiftUI content hosted by the push-to-talk panel. Reports its ideal
/// height so the panel can resize while staying bottom-anchored on screen.
struct PushToTalkOverlayView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("nui.appearance", store: NuiPreferences.defaults)
    private var appearance = "system"
    let controller: PushToTalkController
    let onHeightChange: (CGFloat) -> Void

    private var preferredColorScheme: ColorScheme? {
        switch appearance {
        case "light": .light
        case "dark": .dark
        default: nil
        }
    }

    var body: some View {
        content
            .frame(width: PushToTalkLayout.cardWidth)
            .fixedSize(horizontal: false, vertical: true)
            .background {
                GeometryReader { proxy in
                    Color.clear
                        .onAppear {
                            onHeightChange(
                                proxy.size.height + PushToTalkLayout.panelPadding * 2
                            )
                        }
                        .onChange(of: proxy.size.height) { _, height in
                            onHeightChange(
                                height + PushToTalkLayout.panelPadding * 2
                            )
                        }
                }
            }
            .padding(PushToTalkLayout.panelPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .preferredColorScheme(preferredColorScheme)
    }

    @ViewBuilder
    private var content: some View {
        switch controller.phase {
        case .idle:
            Color.clear.frame(width: 0, height: 0)
        case .listening:
            ListeningCapsule(liveText: controller.dictation.liveText)
        case .sending:
            SendingPill()
        case .reply(let reply):
            ReplyCard(reply: reply, controller: controller)
        case .notice(let message):
            NoticePill(message: message)
        }
    }
}

// MARK: - Listening capsule

private struct ListeningCapsule: View {
    let liveText: String

    private var hasText: Bool {
        !liveText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        Text(liveText)
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(NuiColors.text)
            .lineLimit(1)
            .truncationMode(.head)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 28)
            .frame(width: PushToTalkLayout.cardWidth, height: PushToTalkLayout.listeningHeight)
            .background {
                ZStack {
                    Capsule().fill(.ultraThinMaterial)
                    DictationScopeView(
                        leadingInset: 24,
                        trailingInset: 24,
                        isPausedOverride: false
                    )
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    Capsule().stroke(NuiColors.borderStrong, lineWidth: 1)
                }
            }
            .clipShape(Capsule())
            .shadow(color: .black.opacity(0.28), radius: 18, x: 0, y: 10)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("ptt.listening")
            .accessibilityLabel(hasText ? liveText : "Listening")
    }
}

// MARK: - Sending / notice pills

private struct SendingPill: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var bouncing = false

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 3) {
                ForEach(0..<3, id: \.self) { index in
                    Circle()
                        .fill(NuiColors.accent)
                        .frame(width: 5, height: 5)
                        .offset(y: bouncing && !reduceMotion ? -3 : 0)
                        .opacity(bouncing && !reduceMotion ? 1 : 0.5)
                        .animation(
                            reduceMotion
                                ? nil
                                : .easeInOut(duration: 0.5)
                                    .repeatForever(autoreverses: true)
                                    .delay(Double(index) * 0.14),
                            value: bouncing
                        )
                }
            }
            Text("Sending…")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(NuiColors.text)
        }
        .padding(.horizontal, 18)
        .frame(height: PushToTalkLayout.sendingHeight)
        .background {
            ZStack {
                Capsule().fill(.ultraThinMaterial)
                Capsule().stroke(NuiColors.borderStrong, lineWidth: 1)
            }
        }
        .shadow(color: .black.opacity(0.22), radius: 14, x: 0, y: 8)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("ptt.sending")
        .onAppear { bouncing = true }
    }
}

private struct NoticePill: View {
    let message: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(NuiColors.accentText)
            Text(message)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(NuiColors.text)
                .lineLimit(2)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: PushToTalkLayout.noticeHeight)
        .background {
            ZStack {
                Capsule().fill(.ultraThinMaterial)
                Capsule().stroke(NuiColors.borderStrong, lineWidth: 1)
            }
        }
        .shadow(color: .black.opacity(0.22), radius: 14, x: 0, y: 8)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("ptt.notice")
    }
}

// MARK: - Reply card

private struct ReplyCard: View {
    let reply: PushToTalkController.Reply
    let controller: PushToTalkController

    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulsing = false

    private var message: ChatMessage? {
        model.chat?.messages.first(where: { $0.id == reply.messageID })
    }

    private var finished: Bool {
        message?.done == true && !model.isStreaming
    }

    private var isSpeakingNow: Bool {
        reply.kind == .speak
            && !reply.speechStopped
            && model.readAloud.isActive
            && model.readAloud.activeID == reply.messageID
    }

    private var canStopSpeech: Bool {
        reply.kind == .speak && !reply.speechStopped && isSpeakingNow
    }

    private var statusText: String {
        if reply.kind == .speak {
            if reply.speechStopped { return "Speech stopped" }
            if isSpeakingNow {
                return model.readAloud.isPaused ? "Paused" : "Speaking"
            }
            if finished { return "Spoken" }
            return "Replying…"
        }
        return finished ? "Reply" : "Replying…"
    }

    private var displayText: String {
        if let error = message?.errorMessage, !error.isEmpty {
            return error
        }
        let content = message?.content ?? ""
        if content.isEmpty {
            return finished ? "" : "Thinking…"
        }
        return content
    }

    private var isEmptyState: Bool {
        (message?.content.isEmpty ?? true) && (message?.errorMessage ?? "").isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            youLine
                .padding(.top, 11)
            replyText
                .padding(.top, 8)
            scopeStrip
                .padding(.top, 12)
        }
        .padding(.top, 15)
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
        .frame(width: PushToTalkLayout.cardWidth, alignment: .leading)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .stroke(NuiColors.borderStrong, lineWidth: 1)
            }
        }
        .shadow(color: .black.opacity(0.28), radius: 18, x: 0, y: 10)
        .accessibilityIdentifier("ptt.reply")
        .onAppear { pulsing = true }
    }

    private var header: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(NuiColors.accentSoft)
                    .overlay {
                        Circle().stroke(
                            NuiColors.accent.opacity(0.28),
                            lineWidth: 1
                        )
                    }
                    .frame(width: 34, height: 34)
                if reply.kind == .speak {
                    Image(systemName: "speaker.wave.2.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(NuiColors.accentText)
                        .opacity(isSpeakingNow && pulsing && !reduceMotion ? 0.55 : 1)
                        .animation(
                            reduceMotion
                                ? nil
                                : .easeInOut(duration: 0.7).repeatForever(autoreverses: true),
                            value: pulsing
                        )
                } else {
                    PushToTalkGlyph()
                }
            }
            .frame(width: 34, height: 34)
            .shadow(
                color: isSpeakingNow
                    ? NuiColors.accent.opacity(0.35)
                    : .clear,
                radius: 8
            )

            VStack(alignment: .leading, spacing: 2) {
                Text("Nui")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(NuiColors.text)
                Text(statusText)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(
                        isSpeakingNow ? NuiColors.accentText : NuiColors.textMuted
                    )
                    .accessibilityIdentifier("ptt.status")
            }
            Spacer(minLength: 0)

            HStack(spacing: 6) {
                if canStopSpeech {
                    Button {
                        controller.stopSpeech()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "stop.fill")
                                .font(.system(size: 8, weight: .bold))
                            Text("Stop")
                                .font(.system(size: 11.5, weight: .semibold))
                            PushToTalkKeycap(text: "esc", compact: true)
                        }
                        .foregroundStyle(NuiColors.accentText)
                        .padding(.leading, 10)
                        .padding(.trailing, 6)
                        .frame(height: 30)
                        .background(NuiColors.accentSoft, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Stop speaking (Esc)")
                    .accessibilityIdentifier("ptt.stop")
                }

                PushToTalkIconButton(
                    systemName: "arrow.up.right",
                    size: 12,
                    label: "Open in chat"
                ) {
                    controller.openInChat()
                }
                .accessibilityIdentifier("ptt.open")

                PushToTalkIconButton(
                    systemName: "xmark",
                    size: 11,
                    label: "Dismiss"
                ) {
                    controller.dismiss()
                }
                .accessibilityIdentifier("ptt.dismiss")
            }
        }
    }

    private var youLine: some View {
        HStack(spacing: 7) {
            Text("YOU")
                .font(.system(size: 9, weight: .bold))
                .tracking(0.7)
                .foregroundStyle(NuiColors.textMuted)
                .padding(.horizontal, 6)
                .frame(height: 18)
                .background(NuiColors.text.opacity(0.08), in: Capsule())
            Text(reply.userText)
                .font(.system(size: 12))
                .foregroundStyle(NuiColors.textMuted)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var replyText: some View {
        HStack(alignment: .lastTextBaseline, spacing: 2) {
            Text(displayText)
                .font(.system(size: 15))
                .lineSpacing(4)
                .foregroundStyle(
                    isEmptyState ? NuiColors.textFaint : NuiColors.text
                )
                .lineLimit(6)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("ptt.replyText")
            if !finished {
                DictationBlinkingCaret()
                    .scaleEffect(y: 0.78, anchor: .center)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var scopeStrip: some View {
        PushToTalkScopeStrip(isSpeaking: isSpeakingNow)
            .frame(height: 44)
            .background(
                NuiColors.voiceFieldBackground,
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(NuiColors.voiceFieldBorder, lineWidth: 1)
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// The dot-matrix strip in the reply card. Uses the shared Metal scope in its
/// agent palette: teal trace follows a synthetic speech envelope while the
/// reply is spoken, then settles to a quiet flat line.
private struct PushToTalkScopeStrip: View {
    let isSpeaking: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
            let level = speechLevel(
                at: timeline.date.timeIntervalSinceReferenceDate
            )
            DictationScopeView(
                leadingInset: 16,
                trailingInset: 16,
                youLevel: 0.03,
                agentLevel: level,
                useAgentPalette: true,
                isPausedOverride: false
            )
        }
        .allowsHitTesting(false)
    }

    private func speechLevel(at t: TimeInterval) -> Float {
        guard isSpeaking else { return 0.08 }
        let wave = 0.5
            + 0.22 * sin(t * 2.6)
            + 0.12 * sin(t * 6.3 + 1.2)
            + 0.06 * sin(t * 11.1)
        return Float(max(0.15, wave))
    }
}

// MARK: - Small parts

private struct PushToTalkKeycap: View {
    let text: String
    var compact = false

    var body: some View {
        Text(text)
            .font(.system(
                size: compact ? 9.5 : (text.count > 2 ? 9.5 : 11),
                weight: .semibold
            ))
            .foregroundStyle(NuiColors.text)
            .padding(.horizontal, compact ? 4 : 6)
            .frame(minWidth: compact ? 0 : 22, minHeight: compact ? 18 : 22)
            .background(
                NuiColors.surfaceMuted,
                in: RoundedRectangle(cornerRadius: compact ? 5 : 6, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: compact ? 5 : 6, style: .continuous)
                    .stroke(NuiColors.borderStrong, lineWidth: 1)
            }
    }
}

private struct PushToTalkIconButton: View {
    let systemName: String
    let size: CGFloat
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(NuiColors.textMuted)
                .frame(width: 30, height: 30)
                .background(NuiColors.text.opacity(0.07), in: Circle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

private struct PushToTalkGlyph: View {
    var body: some View {
        let opacities: [Double] = [1, 0.55, 0.3, 0.55, 1, 0.55, 0.3, 0.55, 1]
        VStack(spacing: 3.4) {
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: 3.4) {
                    ForEach(0..<3, id: \.self) { column in
                        Circle()
                            .fill(NuiColors.accentText)
                            .frame(width: 2.6, height: 2.6)
                            .opacity(opacities[row * 3 + column])
                    }
                }
            }
        }
    }
}
#endif
