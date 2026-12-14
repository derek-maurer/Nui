import NuiCore
import SwiftUI

/// The logo + greeting shown when a chat has no messages. Matches the iOS
/// empty state; the old macOS 2×2 suggestion grid was removed.
struct ChatEmptyState: View {
    @Environment(AppModel.self) private var model
    @Environment(\.nuiChatTextScale) private var chatTextScale
    var bottomInset: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)

            Image("NuiGlyph")
                .resizable()
                .scaledToFit()
                #if os(iOS)
                .frame(width: 72, height: 60)
                .padding(.bottom, 22)
                #else
                .frame(height: 56)
                .padding(.bottom, 20)
                #endif
                .accessibilityHidden(true)

            VStack(spacing: 4) {
                Text(greeting.heading)
                    .font(.system(size: 22 * chatTextScale, weight: .bold))
                    .tracking(-0.3)
                    .foregroundStyle(NuiColors.text)
                Text(greeting.sub)
                    .font(.system(size: 14 * chatTextScale))
                    .foregroundStyle(NuiColors.textMuted)
            }
            .multilineTextAlignment(.center)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, NuiSpacing.lg)
        .padding(.vertical, NuiSpacing.lg)
        .padding(.bottom, bottomInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture {
            NuiKeyboard.dismiss()
        }
    }

    private var firstName: String {
        let name = model.account?.user?.name ?? ""
        let first = name.split(separator: " ").first.map(String.init) ?? ""
        return first.isEmpty ? "there" : first
    }

    private var greeting: (heading: String, sub: String) {
        let name = firstName
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<12:
            return ("Good morning, \(name)", "What can I help you with today?")
        case 12..<17:
            return ("Good afternoon, \(name)", "What's on your mind?")
        case 17..<21:
            return ("Good evening, \(name)", "What can I help you with?")
        default:
            return ("Working late, \(name)?", "I'm here whenever you need me.")
        }
    }
}
