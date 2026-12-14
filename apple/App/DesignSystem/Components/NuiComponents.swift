import SwiftUI

#if os(iOS)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

#if os(iOS)
/// Wraps the native share sheet so views that fetch a file asynchronously can
/// present it after download.
struct NuiShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(
        _ uiViewController: UIActivityViewController,
        context: Context
    ) {}
}
#endif

struct NuiLogoMark: View {
    var size: CGFloat = 64

    var body: some View {
        Image("NuiGlyph")
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// Circular icon action. Uses the platform's Liquid Glass material on
/// iOS/macOS 26+, and the drawer's flat circle on earlier releases.
struct NuiGlassIconButton: View {
    let systemImage: String
    let label: String
    var size: CGFloat = 44
    var identifier: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size * 0.39, weight: .medium))
                .foregroundStyle(NuiColors.text)
                .frame(width: size, height: size)
        }
        .buttonStyle(.plain)
        .modifier(NuiGlassCircleModifier())
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier ?? "")
    }
}

/// The shared Liquid Glass circle: real glass on iOS/macOS 26+, the drawer's
/// faint flat fill on earlier releases. Reused by the chat's Jump to latest.
struct NuiGlassCircleModifier: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            content.glassEffect(.regular.interactive(), in: Circle())
        } else {
            content.background(NuiColors.text.opacity(0.06), in: Circle())
        }
    }
}

/// A left-to-right highlight sweep used by live thinking, tool/search and
/// model-wait labels. Active text shimmers; inactive text stays muted.
struct NuiShimmerText: View {
    let text: String
    let font: Font
    var isActive: Bool
    var baseColor: Color = NuiColors.textMuted
    var highlightColor: Color = NuiColors.text

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: CGFloat = -0.4

    var body: some View {
        Text(text)
            .font(font)
            .foregroundStyle(baseColor)
            .overlay {
                if isActive, !reduceMotion {
                    GeometryReader { proxy in
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0),
                                .init(color: highlightColor, location: 0.5),
                                .init(color: .clear, location: 1),
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: proxy.size.width * 0.4)
                        .offset(x: phase * proxy.size.width)
                    }
                    .mask(Text(text).font(font))
                }
            }
            .onAppear { restartIfNeeded() }
            .onChange(of: isActive) { _, active in
                if active { restartIfNeeded() }
            }
    }

    private func restartIfNeeded() {
        guard isActive, !reduceMotion else { return }
        phase = -0.4
        withAnimation(.linear(duration: 1.4).repeatForever(autoreverses: false)) {
            phase = 1
        }
    }
}

enum NuiKeyboard {
    @MainActor
    static func dismiss() {
        #if os(iOS)
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder),
            to: nil,
            from: nil,
            for: nil
        )
        #endif
    }
}

struct NuiCardModifier: ViewModifier {
    var padding: CGFloat = NuiSpacing.md

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(NuiColors.surface, in: RoundedRectangle(cornerRadius: NuiRadius.lg, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: NuiRadius.lg, style: .continuous)
                    .stroke(NuiColors.border, lineWidth: 1)
            }
    }
}

extension View {
    func nuiCard(padding: CGFloat = NuiSpacing.md) -> some View {
        modifier(NuiCardModifier(padding: padding))
    }
}

struct NuiPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(NuiTypography.body.weight(.semibold))
            .foregroundStyle(NuiColors.onAccent)
            .padding(.horizontal, NuiSpacing.md)
            .frame(minHeight: 44)
            .background(
                NuiColors.accent.opacity(
                    isEnabled ? (configuration.isPressed ? 0.78 : 1) : 0.42
                ),
                in: Capsule()
            )
    }
}

struct NuiSecondaryButtonStyle: ButtonStyle {
    var foreground: Color = NuiColors.text
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(NuiTypography.body)
            .foregroundStyle(foreground.opacity(isEnabled ? 1 : 0.45))
            .padding(.horizontal, NuiSpacing.md)
            .frame(minHeight: 44)
            .background(
                NuiColors.surfaceMuted.opacity(
                    isEnabled ? (configuration.isPressed ? 0.65 : 1) : 0.4
                ),
                in: Capsule()
            )
            .overlay {
                Capsule().stroke(NuiColors.border, lineWidth: 1)
            }
    }
}

/// Filled accent CTA matching the React Native primary button: 52 pt tall,
/// 14 pt radius, bold 15 pt label.
struct NuiFilledButtonStyle: ButtonStyle {
    var height: CGFloat = 52
    var radius: CGFloat = 14
    var fontSize: CGFloat = 15
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: fontSize, weight: .bold))
            .foregroundStyle(NuiColors.onAccent)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(
                NuiColors.accent.opacity(
                    isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.45
                ),
                in: RoundedRectangle(cornerRadius: radius, style: .continuous)
            )
    }
}

/// Text input matching the React Native form fields: 46 pt tall, 12 pt radius,
/// hairline border, 16 pt text.
struct NuiInputFieldModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .font(.system(size: 16))
            .padding(.horizontal, 13)
            .frame(minHeight: 46)
            .background(
                NuiColors.surface,
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(NuiColors.border, lineWidth: 1)
            }
    }
}

extension View {
    func nuiInput() -> some View {
        modifier(NuiInputFieldModifier())
    }
}

struct NuiErrorBanner: View {
    let message: String

    private var displayMessage: String {
        let normalized = message
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: ".!"))
            .lowercased()
        if normalized == "something went wrong"
            || normalized == "an error occurred"
            || normalized == "unknown error" {
            return "The server couldn't complete that request. Check your connection and try again."
        }
        return message
    }

    var body: some View {
        HStack(alignment: .top, spacing: NuiSpacing.sm) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(NuiColors.danger)
                .accessibilityHidden(true)
            Text(displayMessage)
                .font(NuiTypography.callout)
                .foregroundStyle(NuiColors.text)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(NuiSpacing.sm)
        .background(NuiColors.danger.opacity(0.1), in: RoundedRectangle(cornerRadius: NuiRadius.md))
        .accessibilityElement(children: .combine)
    }
}

struct NuiSearchField: View {
    let prompt: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: NuiSpacing.xs) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(NuiColors.textFaint)
                .accessibilityHidden(true)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(NuiTypography.body)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(NuiColors.textFaint)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, NuiSpacing.sm)
        .frame(minHeight: 40)
        .background(NuiColors.surfaceMuted, in: Capsule())
        .accessibilityElement(children: .contain)
    }
}

struct NuiFieldLabel: View {
    let title: String

    var body: some View {
        Text(title)
            .font(NuiTypography.caption.weight(.semibold))
            .foregroundStyle(NuiColors.textMuted)
    }
}

extension View {
    /// macOS grouped forms already have the system margin; iOS's `.grouped`
    /// style is edge-to-edge, so use inset-grouped there.
    @ViewBuilder
    func nuiFormStyle() -> some View {
        #if os(macOS)
        formStyle(.grouped)
        #else
        // iOS's `.grouped` is edge-to-edge; the default is inset-grouped.
        formStyle(.automatic)
        #endif
    }
}

/// A settings section rendered as an explicit card, so its horizontal margin
/// matches the navigation title instead of the system form's tighter inset.
struct NuiSettingsCard<Content: View>: View {
    var title: String?
    @ViewBuilder var content: Content

    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(NuiColors.textMuted)
            }
            VStack(spacing: 0) {
                content
            }
            .background(
                NuiColors.surface,
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
        }
    }
}

struct NuiSettingsRow<Content: View>: View {
    @ViewBuilder var content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
    }
}

struct NuiSettingsDivider: View {
    var body: some View {
        Divider()
            .overlay(NuiColors.border)
            .padding(.leading, 16)
    }
}

enum NuiPasteboard {
    static func copy(_ text: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = text
        #elseif canImport(AppKit)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}

/// A compact copy affordance with the same copied/checkmark feedback used by
/// the code-block header. Callers choose the icon size and tap frame so it can
/// sit in the trailing gutter, a table header, or the message action row.
struct NuiCopyButton: View {
    let text: String
    var accessibilityLabel = "Copy"
    var iconSize: CGFloat = 12
    var frameSize: CGFloat = 28
    var tint: Color = NuiColors.textFaint

    @State private var copied = false

    var body: some View {
        Button {
            NuiPasteboard.copy(text)
            NuiToastCenter.shared.show(NuiToastCenter.copiedMessage)
            copied = true
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1.5))
                copied = false
            }
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.system(size: iconSize, weight: .medium))
                .foregroundStyle(copied ? NuiColors.accentText : tint)
                .frame(width: frameSize, height: frameSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(copied ? "Copied" : accessibilityLabel)
    }
}

/// Compact Siri-style intelligence orb used while the assistant is preparing a
/// reply. The blobs drift inside a small circle, so the transcript only gains a
/// little life instead of a full-screen effect.
/// Three dots bouncing in a staggered wave, matching the lightweight
/// Lottie-style loader used on the web clients.
struct NuiThinkingDots: View {
    var dotSize: CGFloat = 7
    var spacing: CGFloat = 4
    var lift: CGFloat = 6

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The reference animation loops every 33 frames at 30 fps. The right dot
    /// lifts first, then the middle and left dots follow in 4–5 frame steps.
    private static let cycle: Double = 33.0 / 30.0
    private static let bounce: Double = 25.0 / 33.0
    private static let phases: [Double] = [9.0 / 33.0, 4.0 / 33.0, 0]

    var body: some View {
        TimelineView(
            .animation(
                minimumInterval: reduceMotion ? nil : 1 / 30,
                paused: reduceMotion
            )
        ) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: spacing) {
                ForEach(0..<3, id: \.self) { index in
                    Circle()
                        .fill(NuiColors.textMuted.opacity(0.92 - 0.2 * Double(index)))
                        .frame(width: dotSize, height: dotSize)
                        .offset(y: -offset(for: index, at: time))
                }
            }
            .frame(height: dotSize + lift, alignment: .bottom)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Thinking")
    }

    private func offset(for index: Int, at time: Double) -> CGFloat {
        guard !reduceMotion else { return 0 }
        let active = Self.bounce * Self.cycle
        var elapsed = time.truncatingRemainder(dividingBy: Self.cycle)
            - Self.phases[index] * Self.cycle
        if elapsed < 0 { elapsed += Self.cycle }
        guard elapsed < active else { return 0 }
        return lift * sin(.pi * elapsed / active)
    }
}

struct NuiThinkingIndicator: View {
    var body: some View {
        NuiThinkingDots()
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
