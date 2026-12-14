import NuiCore
import SwiftUI

/// Saved connection/account switcher used by Settings, the macOS sidebar, and
/// Quick Chat. The native registry already supported multiple accounts; this is
/// the missing UI that lets users actually move between them.
struct AccountSwitcherView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var addConnectionPresented = false

    var body: some View {
        NavigationStack {
            List {
                if model.savedConnections.isEmpty {
                    ContentUnavailableView(
                        "No Connections",
                        systemImage: "server.rack",
                        description: Text("Add a server to get started.")
                    )
                } else {
                    ForEach(model.savedConnections) { connection in
                        Section(connection.name) {
                            let accounts = model.savedAccounts.filter {
                                $0.connectionID == connection.id
                            }
                            if accounts.isEmpty {
                                Text("No saved account")
                                    .font(NuiTypography.caption)
                                    .foregroundStyle(NuiColors.textMuted)
                            } else {
                                ForEach(accounts) { account in
                                    Button {
                                        Task {
                                            await model.activateAccount(account)
                                            dismiss()
                                        }
                                    } label: {
                                        HStack(spacing: 10) {
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(account.label)
                                                    .font(NuiTypography.body)
                                                    .foregroundStyle(NuiColors.text)
                                                Text(connection.baseURL)
                                                    .font(NuiTypography.caption)
                                                    .foregroundStyle(NuiColors.textMuted)
                                                    .lineLimit(1)
                                            }
                                            Spacer()
                                            if model.account?.id == account.id,
                                               model.profile?.id == connection.id {
                                                Image(systemName: "checkmark.circle.fill")
                                                    .foregroundStyle(NuiColors.accent)
                                            }
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Accounts")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        addConnectionPresented = true
                    } label: {
                        Label("Add Connection", systemImage: "plus")
                    }
                }
            }
            .sheet(isPresented: $addConnectionPresented) {
                ConnectionEditorView()
            }
            #if os(macOS)
            .frame(minWidth: 460, minHeight: 420)
            #endif
        }
    }
}
