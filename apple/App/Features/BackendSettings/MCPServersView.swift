import NuiCore
import SwiftUI

struct MCPServersView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var adding = false
    @State private var editing: MCPServerConfiguration?

    var body: some View {
        NavigationStack {
            List {
                if model.mcpServers.isEmpty {
                    Section {
                        Text("Add a Streamable HTTP MCP server to expose tools to direct providers.")
                            .font(NuiTypography.caption)
                            .foregroundStyle(NuiColors.textMuted)
                    }
                }
                Section("Servers") {
                    ForEach(model.mcpServers) { server in
                        Button {
                            editing = server
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(server.name)
                                    Text(server.url)
                                        .font(NuiTypography.caption)
                                        .foregroundStyle(NuiColors.textMuted)
                                        .lineLimit(1)
                                }
                                Spacer()
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text(server.enabled ? "Enabled" : "Disabled")
                                        .font(NuiTypography.caption)
                                        .foregroundStyle(NuiColors.textMuted)
                                    if server.useOAuth == true {
                                        Text("OAuth")
                                            .font(NuiTypography.caption)
                                            .foregroundStyle(NuiColors.accentText)
                                    }
                                }
                            }
                        }
                        .accessibilityIdentifier("mcp.row.\(server.name)")
                    }
                    .onDelete { offsets in
                        for index in offsets {
                            try? model.deleteMCPServer(id: model.mcpServers[index].id)
                        }
                    }
                }
                Section {
                    Button("Add MCP Server") { adding = true }
                        .accessibilityIdentifier("mcp.add")
                }
            }
            .navigationTitle("MCP Servers")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $adding) {
                MCPServerEditorView(server: nil)
            }
            .sheet(item: $editing) { server in
                MCPServerEditorView(server: server)
            }
            .onChange(of: model.mcpOAuthURL) { _, url in
                if let url {
                    openURL(url)
                }
            }
        }
    }
}

private struct MCPServerEditorView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let server: MCPServerConfiguration?

    @State private var name: String
    @State private var url: String
    @State private var token = ""
    @State private var enabled: Bool
    @State private var errorMessage: String?

    init(server: MCPServerConfiguration?) {
        self.server = server
        _name = State(initialValue: server?.name ?? "")
        _url = State(initialValue: server?.url ?? "")
        _enabled = State(initialValue: server?.enabled ?? true)
    }

    private var hasStoredToken: Bool {
        guard let server else { return false }
        return model.mcpServerSecrets(for: server.id)?.bearerToken?.isEmpty == false
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                        .accessibilityIdentifier("mcp.name")
                    TextField("https://mcp.example.com/mcp", text: $url)
                        #if os(iOS)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("mcp.url")
                    SecureField(
                        hasStoredToken ? "Leave blank to keep token" : "Bearer token (optional)",
                        text: $token
                    )
                    .textContentType(.password)
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("mcp.token")
                    Toggle("Enabled", isOn: $enabled)
                        .accessibilityIdentifier("mcp.enabled")
                } header: {
                    Text("Server")
                } footer: {
                    Text("The bearer token is stored in the Keychain, not in the connection registry.")
                }

                if let server {
                    Section("OAuth") {
                        if server.useOAuth == true {
                            Label("OAuth connected", systemImage: "checkmark.seal")
                                .foregroundStyle(NuiColors.accentText)
                        }
                        Button("Connect with OAuth") {
                            Task { await model.startMCPOAuth(serverID: server.id) }
                        }
                        .accessibilityIdentifier("mcp.oauth")
                    }
                }

                if let errorMessage {
                    Section {
                        NuiErrorBanner(message: errorMessage)
                    }
                }
            }
            .nuiFormStyle()
            .navigationTitle(server == nil ? "Add MCP Server" : "Edit MCP Server")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .accessibilityIdentifier("mcp.save")
                        .disabled(
                            name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                || url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        )
                }
            }
        }
    }

    private func save() {
        do {
            try model.saveMCPServer(
                id: server?.id,
                name: name,
                url: url,
                enabled: enabled,
                bearerToken: token.isEmpty ? nil : token
            )
            dismiss()
        } catch {
            errorMessage = (error as? NuiError)?.userMessage
                ?? "The MCP server could not be saved."
        }
    }
}
