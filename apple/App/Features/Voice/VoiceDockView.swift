import NuiCore
import SwiftUI

/// Shared voice dock used by Standard voice and Realtime. This is the Apple
/// counterpart of `packages/mobile/src/components/voice/VoiceDock.tsx`: a
/// floating row with a status pill, mute, waveform pill, stop/end controls,
/// and an optional footer for approval/error banners.
struct NuiVoiceDock: View {
    let status: String
    var caption: String?
    var listening = false
    var thinking = false
    var speaking = false
    var muted = false
    var level: Double = 0
    var error: String?
    var onMute: (() -> Void)?
    var onInterrupt: (() -> Void)?
    var onStop: (() -> Void)?
    var onEnd: () -> Void
    var onRetry: (() -> Void)?
    var footer: AnyView?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dockWidth: CGFloat = 390
    @State private var fieldRevealed = false
    @State private var statusRevealed = false

    private var fieldShown: Bool { reduceMotion || fieldRevealed }
    private var statusShown: Bool { reduceMotion || statusRevealed }
    private var retrying: Bool { error != nil && onRetry != nil }
    private var tight: Bool { dockWidth > 0 && dockWidth < 320 }
    private var compact: Bool { dockWidth > 0 && dockWidth < 380 }
    private var circleSize: CGFloat { tight ? 40 : compact ? 44 : 50 }
    private var controlsGap: CGFloat { tight ? 6 : 8 }
    private var fieldControlGap: CGFloat { tight ? 4 : 6 }
    private var iconSize: CGFloat { tight ? 18 : compact ? 20 : 22 }
    private var fieldHeight: CGFloat { circleSize + 14 }
    private var trailingButtonCount: Int {
        1 + (stopTurnAction == nil ? 0 : 1)
    }
    private var leadingControlsWidth: CGFloat {
        8 + circleSize
    }
    private var trailingControlsWidth: CGFloat {
        let count = trailingButtonCount
        return 8 + CGFloat(count) * circleSize
            + CGFloat(max(0, count - 1)) * fieldControlGap
    }
    private var fieldScopeLeadingInset: Float {
        Float(leadingControlsWidth + 14)
    }
    private var fieldScopeTrailingInset: Float {
        Float(trailingControlsWidth + 14)
    }
    private var stopTurnAction: (() -> Void)? {
        if speaking, let onInterrupt { return onInterrupt }
        if let onStop { return onStop }
        return nil
    }
    private var scopeLevels: (you: Float, agent: Float) {
        let current = Float(min(1, max(0, level)))
        if muted || error != nil { return (0, 0) }
        if speaking {
            return (0.04, amplifiedScopeLevel(max(current, 0.34)))
        }
        if listening {
            return (amplifiedScopeLevel(max(current, 0.05)), 0.04)
        }
        return (0.16, 0.16)
    }

    /// The dock's RMS meters peak far lower than the dictation scope's dB
    /// scale, which made the voice trace barely move. Lift the response with a
    /// square-root curve so normal speech clearly moves the warm/cool traces
    /// while silence stays gentle.
    private func amplifiedScopeLevel(_ raw: Float) -> Float {
        min(1, max(0, sqrt(max(0, raw)) * 1.35))
    }

    var body: some View {
        VStack(spacing: 8) {
            if let footer {
                footer
            }

            statusPill
                .opacity(statusShown ? 1 : 0)
                .offset(y: statusShown || reduceMotion ? 0 : 10)
                .animation(
                    reduceMotion ? nil : NuiMotion.voiceStatusSettle,
                    value: statusRevealed
                )

            if let caption, !caption.isEmpty, !speaking {
                Text(caption)
                    .font(.system(size: 12))
                    .foregroundStyle(error == nil ? NuiColors.textFaint : NuiColors.danger)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .accessibilityIdentifier("voice.caption")
            }

            voiceField
                .scaleEffect(
                    x: fieldShown ? 1 : 0.42,
                    y: 1,
                    anchor: .bottom
                )
                .animation(
                    reduceMotion ? nil : NuiMotion.voiceFieldBloom,
                    value: fieldRevealed
                )
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
        .background(alignment: .bottom) {
            LinearGradient(
                colors: [
                    NuiColors.background.opacity(0),
                    NuiColors.background.opacity(0.82),
                    NuiColors.background.opacity(0.96),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 220)
            .allowsHitTesting(false)
            .ignoresSafeArea(edges: .bottom)
        }
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { dockWidth = proxy.size.width }
                    .onChange(of: proxy.size.width) { _, width in
                        dockWidth = width
                    }
            }
        }
        .task {
            guard !reduceMotion else { return }
            // Let the hidden first frame land before blooming the field; the
            // status pill follows one beat later, as in the mockup.
            await Task.yield()
            guard !Task.isCancelled else { return }
            fieldRevealed = true
            try? await Task.sleep(for: .milliseconds(70))
            guard !Task.isCancelled else { return }
            statusRevealed = true
        }
    }

    // MARK: - Status

    private var statusPill: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(dotColor)
                .frame(width: 7, height: 7)
                .accessibilityHidden(true)
            if thinking, error == nil {
                NuiShimmerText(
                    text: status,
                    font: .system(size: 12, weight: .semibold),
                    isActive: true,
                    baseColor: NuiColors.textMuted,
                    highlightColor: NuiColors.text
                )
                .lineLimit(2)
                .accessibilityIdentifier("voice.status")
            } else {
                Text(status)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(error == nil ? NuiColors.textMuted : NuiColors.danger)
                    .lineLimit(2)
                    .accessibilityIdentifier("voice.status")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(NuiColors.surface.opacity(0.9), in: Capsule())
        .overlay {
            Capsule().stroke(NuiColors.border, lineWidth: 0.5)
        }
    }

    private var dotColor: Color {
        if error != nil { return NuiColors.danger }
        if muted { return NuiColors.textFaint }
        if listening { return Color(red: 0.20, green: 0.83, blue: 0.60) }
        return NuiColors.accent
    }

    // MARK: - Dot-matrix voice field

    private var voiceField: some View {
        ZStack {
            Button {
                if speaking { onInterrupt?() }
            } label: {
                ZStack(alignment: .bottom) {
                    DictationScopeView(
                        leadingInset: fieldScopeLeadingInset,
                        trailingInset: fieldScopeTrailingInset,
                        youLevel: scopeLevels.you,
                        agentLevel: scopeLevels.agent,
                        useAgentPalette: true
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .mask {
                        DotScopeControlsMask(
                            leadingClear: leadingControlsWidth,
                            trailingClear: trailingControlsWidth
                        )
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)

                    if speaking, let caption, !caption.isEmpty {
                        Text(caption)
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(NuiColors.text.opacity(0.46))
                            .lineLimit(1)
                            .padding(.bottom, 4)
                            .allowsHitTesting(false)
                            .accessibilityIdentifier("voice.caption")
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: fieldHeight)
                .background(NuiColors.voiceFieldBackground, in: Capsule())
                .overlay {
                    Capsule().stroke(NuiColors.voiceFieldBorder, lineWidth: 0.75)
                }
                .clipShape(Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .allowsHitTesting(speaking && onInterrupt != nil)
            .accessibilityLabel(speaking ? "Interrupt the assistant" : "Voice input")
            .accessibilityIdentifier("voice.interrupt")

            HStack(spacing: fieldControlGap) {
                if retrying {
                    circleButton(
                        systemImage: "arrow.clockwise",
                        tint: NuiColors.accent,
                        background: NuiColors.accent.opacity(0.18),
                        border: NuiColors.accent.opacity(0.4),
                        label: "Retry voice mode",
                        identifier: "voice.retry"
                    ) {
                        onRetry?()
                    }
                } else {
                    circleButton(
                        systemImage: muted ? "mic.slash.fill" : "mic.fill",
                        tint: muted ? NuiColors.accent : NuiColors.text,
                        background: muted
                            ? NuiColors.accent.opacity(0.2)
                            : NuiColors.surface.opacity(0.82),
                        border: muted ? NuiColors.accent.opacity(0.45) : NuiColors.border,
                        label: muted ? "Unmute microphone" : "Mute microphone",
                        identifier: "voice.mute",
                        action: onMute
                    )
                }

                Spacer(minLength: 0)

                if let stopTurnAction {
                    circleButton(
                        systemImage: "stop.fill",
                        tint: NuiColors.text,
                        background: NuiColors.surface.opacity(0.82),
                        border: NuiColors.border,
                        label: speaking
                            ? "Stop speaking"
                            : "Stop the assistant's pending turn",
                        identifier: "voice.stopTurn"
                    ) {
                        stopTurnAction()
                    }
                }

                circleButton(
                    systemImage: "xmark",
                    tint: NuiColors.danger,
                    background: NuiColors.danger.opacity(0.18),
                    border: NuiColors.danger.opacity(0.4),
                    label: "End voice mode",
                    identifier: "voice.end"
                ) {
                    onEnd()
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 8)
        }
        .frame(maxWidth: .infinity)
        .frame(height: fieldHeight)
        .shadow(color: .black.opacity(0.3), radius: 12, x: 0, y: 5)
    }

    private func circleButton(
        systemImage: String,
        tint: Color,
        background: Color,
        border: Color,
        label: String,
        identifier: String,
        action: (() -> Void)? = nil
    ) -> some View {
        Button {
            action?()
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: iconSize * 0.9, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: circleSize, height: circleSize)
                .background(background, in: Circle())
                .overlay {
                    Circle().stroke(border, lineWidth: 0.5)
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(action == nil)
        .opacity(action == nil ? 0.45 : 1)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }
}

/// Standard hands-free voice wrapper.
struct VoiceDockView: View {
    @Environment(AppModel.self) private var model
    @State private var heardTurn = false
    @State private var wasListening = false

    private var isDemo: Bool {
        #if DEBUG
        model.voiceDemoIsStandard
        #else
        false
        #endif
    }

    private var status: StandardVoiceLoop.Status {
        #if DEBUG
        if model.voiceDemoIsStandard { return model.voiceDemoStatus }
        #endif
        return model.voiceLoopStatus
    }

    private var muted: Bool {
        #if DEBUG
        if model.voiceDemoIsStandard { return model.voiceDemoMuted }
        #endif
        return model.voiceLoopMuted
    }

    private var level: Double {
        #if DEBUG
        if model.voiceDemoIsStandard { return model.voiceDemoLevel }
        #endif
        return model.voiceLoopLevel
    }

    private var failedMessage: String? {
        if case .failed(let message) = status { return message }
        return nil
    }

    private var statusText: String {
        switch status {
        case .off: return "Hands-free off"
        case .starting: return "Connecting…"
        case .listening: return muted ? "Mic muted" : "Listening"
        case .thinking: return muted ? "Mic muted · replying" : (model.chatStatus ?? "Thinking…")
        case .speaking: return muted ? "Mic muted · replying" : "Speaking"
        case .paused: return "Tap the mic to resume"
        case .waitingForDecision: return "Waiting for your decision"
        case .failed: return "Something went wrong"
        }
    }

    private var caption: String? {
        if let failedMessage { return failedMessage }
        if status == .speaking { return "Tap the field to interrupt" }
        if status == .paused { return "Tap the mic to resume." }
        return nil
    }

    var body: some View {
        NuiVoiceDock(
            status: statusText,
            caption: caption,
            listening: status == .listening && !muted,
            thinking: status == .thinking,
            speaking: status == .speaking,
            muted: muted,
            level: level,
            error: failedMessage,
            onMute: {
                if isDemo {
                    #if DEBUG
                    if status == .paused {
                        model.resumeVoiceDemo()
                    } else {
                        model.toggleVoiceDemoMute()
                    }
                    #endif
                } else if status == .paused {
                    model.resumeHandsFreeVoice()
                } else {
                    model.toggleHandsFreeMute()
                }
            },
            onInterrupt: {
                if isDemo {
                    #if DEBUG
                    model.interruptVoiceDemo()
                    #endif
                } else {
                    model.interruptHandsFreeVoice()
                }
            },
            onEnd: {
                if isDemo {
                    #if DEBUG
                    model.stopVoiceDemo()
                    #endif
                } else {
                    model.stopHandsFreeVoice()
                }
            },
            onRetry: failedMessage == nil ? nil : {
                if isDemo {
                    #if DEBUG
                    model.retryVoiceDemo()
                    #endif
                } else {
                    model.stopHandsFreeVoice()
                    model.startHandsFreeVoice()
                }
            }
        )
        .onChange(of: status) { _, next in
            guard !isDemo else { return }
            if next == .thinking || next == .speaking {
                heardTurn = true
            }
            if next == .listening && heardTurn && !wasListening {
                model.playVoiceTurnChime()
            }
            wasListening = next == .listening
        }
    }
}
