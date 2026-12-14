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

    @State private var dockWidth: CGFloat = 390

    private var retrying: Bool { error != nil && onRetry != nil }
    private var tight: Bool { dockWidth > 0 && dockWidth < 320 }
    private var compact: Bool { dockWidth > 0 && dockWidth < 380 }
    private var circleSize: CGFloat { tight ? 40 : compact ? 44 : 50 }
    private var controlsGap: CGFloat { tight ? 6 : 8 }
    private var iconSize: CGFloat { tight ? 18 : compact ? 20 : 22 }
    private var pillMinWidth: CGFloat { tight ? 48 : compact ? 60 : 72 }
    private var pillBarHeight: CGFloat { tight ? 18 : compact ? 21 : 24 }

    var body: some View {
        VStack(spacing: 8) {
            if let footer {
                footer
            }

            statusPill

            if let caption, !caption.isEmpty {
                Text(caption)
                    .font(.system(size: 12))
                    .foregroundStyle(error == nil ? NuiColors.textFaint : NuiColors.danger)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .accessibilityIdentifier("voice.caption")
            }

            controls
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

    // MARK: - Controls

    private var controls: some View {
        HStack(spacing: controlsGap) {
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
                        : NuiColors.surface.opacity(0.94),
                    border: muted ? NuiColors.accent.opacity(0.45) : NuiColors.border,
                    label: muted ? "Unmute microphone" : "Mute microphone",
                    identifier: "voice.mute",
                    action: onMute
                )

                waveformPill
            }

            if let onStop {
                circleButton(
                    systemImage: "stop.fill",
                    tint: NuiColors.text,
                    background: NuiColors.surface.opacity(0.94),
                    border: NuiColors.border,
                    label: "Stop the assistant's pending turn",
                    identifier: "voice.stopTurn"
                ) {
                    onStop()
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
    }

    private var waveformPill: some View {
        Button {
            if speaking { onInterrupt?() }
        } label: {
            TimelineView(.animation(minimumInterval: 1 / 30)) { timeline in
                let time = timeline.date.timeIntervalSinceReferenceDate
                HStack(spacing: 4) {
                    ForEach(0..<9, id: \.self) { index in
                        Capsule()
                            .fill(barColor)
                            .frame(width: 3.5, height: barHeight(index: index, time: time))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(pillGradient, in: Capsule())
                .shadow(
                    color: muted ? .clear : NuiColors.accent.opacity(0.35),
                    radius: 14,
                    y: 2
                )
            }
            .frame(height: circleSize)
        }
        .buttonStyle(.plain)
        .frame(minWidth: pillMinWidth, maxWidth: 220)
        .allowsHitTesting(speaking && onInterrupt != nil)
        .accessibilityLabel(speaking ? "Interrupt the assistant" : "Voice input")
        .accessibilityIdentifier("voice.interrupt")
    }

    private var pillGradient: LinearGradient {
        LinearGradient(
            colors: muted
                ? [
                    NuiColors.voicePillMutedLeading,
                    NuiColors.voicePillMutedCenter,
                    NuiColors.voicePillMutedTrailing,
                ]
                : [
                    NuiColors.accent.opacity(0.72),
                    NuiColors.accent,
                    NuiColors.accent.opacity(0.55),
                ],
            startPoint: .leading,
            endPoint: .trailing
        )
    }

    private var barColor: Color {
        muted ? NuiColors.background.opacity(0.35) : .black.opacity(0.55)
    }

    private func barHeight(index: Int, time: TimeInterval) -> CGFloat {
        let shape: [CGFloat] = [0.32, 0.52, 0.8, 0.58, 1, 0.58, 0.8, 0.52, 0.32]
        let barHeight = pillBarHeight
        let base = barHeight * 0.08
        let wobble = 0.5 + 0.5 * sin(time * 3.8 + Double(index) * 0.9)

        let target: CGFloat
        if speaking {
            target = 0.16 + (0.32 + wobble * 0.52) * shape[index]
        } else if listening {
            let energy = min(1, max(0, level) * 1.8)
            target = 0.16 + energy * (0.7 + wobble * 0.55) * shape[index]
        } else {
            target = 0.08 + wobble * 0.05
        }
        return max(base, barHeight * target)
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
        if status == .speaking { return "Tap the voice pill to interrupt" }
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
