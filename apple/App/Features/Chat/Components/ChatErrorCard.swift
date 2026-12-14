import SwiftUI

/// Compact chat error presentation. Long provider/server messages are capped
/// so they cannot take over the transcript; "Show details" opens the full text
/// in a scrollable, selectable sheet.
struct ChatErrorCard: View {
    let message: String
    var onDismiss: (() -> Void)? = nil

    @Environment(\.nuiChatTextScale) private var chatTextScale
    @State private var detailsPresented = false

    private var isLong: Bool {
        message.count > 100 || message.contains("\n")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(NuiColors.danger)
                    .accessibilityHidden(true)
                Text(message)
                    .font(NuiChatTypography.caption(chatTextScale))
                    .foregroundStyle(NuiColors.text)
                    .lineLimit(isLong ? 3 : nil)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let onDismiss {
                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(NuiColors.textMuted)
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss error")
                }
            }
            if isLong {
                Button {
                    detailsPresented = true
                } label: {
                    HStack(spacing: 3) {
                        Text("Show details")
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .font(
                        NuiChatTypography.caption(chatTextScale)
                            .weight(.semibold)
                    )
                    .foregroundStyle(NuiColors.accentText)
                    .padding(.leading, 20)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(
            NuiColors.danger.opacity(0.1),
            in: RoundedRectangle(cornerRadius: NuiRadius.md, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: NuiRadius.md, style: .continuous)
                .stroke(NuiColors.danger.opacity(0.18), lineWidth: 0.5)
        }
        .sheet(isPresented: $detailsPresented) {
            ChatErrorDetailsView(message: message)
        }
        .accessibilityElement(children: .contain)
    }
}

private struct ChatErrorDetailsView: View {
    @Environment(\.dismiss) private var dismiss
    let message: String

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(message)
                    .font(NuiTypography.body)
                    .foregroundStyle(NuiColors.text)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(20)
            }
            .background(NuiColors.background)
            .navigationTitle("Error details")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 360)
        #endif
    }
}
