import NuiCore
import SwiftUI

struct ConnectionEditorView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var kind: BackendKind = .openWebUI
    @State private var name = "Open WebUI"
    @State private var baseURL = ""
    @State private var apiKey = ""
    @State private var authMode = "bearer"
    @State private var apiVersion = ""
    @State private var errorMessage: String?

    private var availableKinds: [BackendKind] {
        BackendKind.allCases.filter(\.isImplemented)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Type", selection: $kind) {
                        ForEach(availableKinds, id: \.self) { kind in
                            Text(kind.displayName).tag(kind)
                        }
                    }
                    .accessibilityIdentifier("connection.kind")
                    .onChange(of: kind) { _, newKind in
                        if name == "Open WebUI" || availableKinds.contains(where: { $0.displayName == name }) {
                            name = newKind.displayName
                        }
                        errorMessage = nil
                    }

                    NuiFieldLabel(title: "Display name")
                    TextField(kind.displayName, text: $name)
                        .textContentType(.name)
                        .accessibilityIdentifier("connection.name")

                    NuiFieldLabel(title: "Server URL")
                    TextField(defaultBaseURL, text: $baseURL)
                        #if os(iOS)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("connection.baseURL")
                } header: {
                    Text("Connection")
                } footer: {
                    switch kind {
                    case .openWebUI:
                        Text("Use the base URL of your Open WebUI server, including any deployment path.")
                    case .openAI:
                        Text("Base URL of an OpenAI-compatible API, for example https://api.openai.com/v1.")
                    case .openRouter:
                        Text("Use https://openrouter.ai/api/v1.")
                    case .ollama:
                        Text("Use the Ollama server root, for example http://127.0.0.1:11434.")
                    case .hermes, .hermesDesktop:
                        Text("Hermes connections are not available in this build yet.")
                    }
                }

                if kind.isDirectProvider {
                    Section {
                        NuiFieldLabel(title: kind == .ollama ? "API key (optional)" : "API key")
                        SecureField("API key", text: $apiKey)
                            .textContentType(.password)
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            #endif
                            .autocorrectionDisabled()
                            .accessibilityIdentifier("connection.apiKey")

                        if kind == .openAI {
                            Picker("Authentication", selection: $authMode) {
                                Text("Bearer token").tag("bearer")
                                Text("api-key header").tag("api-key-header")
                            }
                            .accessibilityIdentifier("connection.authMode")

                            NuiFieldLabel(title: "API version (optional)")
                            TextField("2026-01-01", text: $apiVersion)
                                .autocorrectionDisabled()
                                .accessibilityIdentifier("connection.apiVersion")
                        }
                    } header: {
                        Text("Credentials")
                    } footer: {
                        Text("The key is stored in the device Keychain and only sent to this provider.")
                    }
                }

                if let errorMessage {
                    Section {
                        NuiErrorBanner(message: errorMessage)
                    }
                }
            }
            .nuiFormStyle()
            .navigationTitle("Add Connection")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .accessibilityIdentifier("connection.save")
                        .disabled(!canSave)
                }
            }
            .frame(minWidth: 420, minHeight: 360)
        }
    }

    private var canSave: Bool {
        let hasName = !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasURL = !baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let needsKey = kind == .openAI || kind == .openRouter
        let hasKey = !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return hasName && hasURL && (!needsKey || hasKey)
    }

    private var defaultBaseURL: String {
        switch kind {
        case .openWebUI: "https://openwebui.example.com"
        case .openAI: "https://api.openai.com/v1"
        case .openRouter: "https://openrouter.ai/api/v1"
        case .ollama: "http://127.0.0.1:11434"
        case .hermes, .hermesDesktop: "https://"
        }
    }

    private func save() {
        do {
            try model.saveConnection(
                name: name,
                baseURL: baseURL,
                kind: kind,
                apiKey: apiKey,
                authMode: authMode,
                apiVersion: apiVersion
            )
            dismiss()
            if kind.isDirectProvider {
                Task { await model.loadModels() }
            }
        } catch {
            errorMessage = (error as? NuiError)?.userMessage ?? "The connection could not be saved."
        }
    }
}
