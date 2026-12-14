import NuiCore
import SwiftUI

struct GatewayDecisionsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var answers: [String: String] = [:]

    var body: some View {
        NavigationStack {
            List {
                if model.gatewayDecisions.isEmpty {
                    Text("No pending gateway decisions.")
                        .foregroundStyle(NuiColors.textMuted)
                }
                ForEach(model.gatewayDecisions) { decision in
                    Section(decision.kind.displayName) {
                        Text(decision.prompt)
                            .font(NuiTypography.body)
                        switch decision.kind {
                        case .approval, .mcpSetup:
                            HStack {
                                Button("Approve") {
                                    model.resolveGatewayDecision(decision, approve: true)
                                }
                                .buttonStyle(.borderedProminent)
                                Button("Deny", role: .destructive) {
                                    model.resolveGatewayDecision(decision, approve: false)
                                }
                            }
                        case .clarify, .sudo, .secret:
                            TextField(
                                decision.kind == .sudo ? "Password" : "Answer",
                                text: Binding(
                                    get: { answers[decision.id] ?? "" },
                                    set: { answers[decision.id] = $0 }
                                )
                            )
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            #endif
                            .autocorrectionDisabled()
                            Button("Submit") {
                                model.resolveGatewayDecision(
                                    decision,
                                    answer: answers[decision.id] ?? ""
                                )
                            }
                            .disabled((answers[decision.id] ?? "").isEmpty)
                        }
                    }
                }
            }
            .navigationTitle("Gateway Decisions")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .frame(minWidth: 420, minHeight: 360)
        }
    }
}
