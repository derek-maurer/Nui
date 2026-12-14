import NuiCore
import SwiftUI

/// Message metadata panel. Open WebUI persists the model and timestamps but
/// not a per-message duration once the socket stream ends, so the native panel
/// reports what the DTO actually carries plus an approximate token count.
struct MessageInfoView: View {
    @Environment(\.dismiss) private var dismiss
    let message: ChatMessage

    private var approximateTokens: Int {
        let words = message.content.split { $0.isWhitespace || $0.isPunctuation }.count
        return Int((Double(words) / 0.75).rounded())
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Message") {
                    LabeledContent("Role", value: message.role.capitalized)
                    LabeledContent("Model", value: message.model ?? "Unknown")
                    LabeledContent("Created", value: timestamp)
                    LabeledContent("Status", value: message.done ? "Complete" : "Streaming")
                }
                Section("Content") {
                    LabeledContent("Characters", value: "\(message.content.count)")
                    LabeledContent("Approx. tokens", value: "~\(approximateTokens)")
                    if let reasoning = message.reasoning, !reasoning.isEmpty {
                        LabeledContent(
                            "Reasoning tokens",
                            value: "~\(max(1, reasoning.count / 4))"
                        )
                    }
                }
                Section("Identity") {
                    Text(message.id)
                        .font(NuiTypography.mono)
                        .textSelection(.enabled)
                    if let parent = message.parentID {
                        Text(parent)
                            .font(NuiTypography.mono)
                            .foregroundStyle(NuiColors.textMuted)
                            .textSelection(.enabled)
                    }
                }
                if let error = message.errorMessage {
                    Section("Error") {
                        Text(error)
                            .foregroundStyle(NuiColors.danger)
                    }
                }
            }
            .navigationTitle("Message Info")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            #if os(macOS)
            .frame(minWidth: 420, minHeight: 380)
            #endif
        }
    }

    private var timestamp: String {
        guard message.timestamp > 0 else { return "Unknown" }
        return NuiTimestamp.date(from: message.timestamp)
            .formatted(date: .abbreviated, time: .standard)
    }
}
