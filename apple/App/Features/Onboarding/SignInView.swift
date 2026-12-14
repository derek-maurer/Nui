import NuiCore
import SwiftUI

struct SignInView: View {
    @Environment(AppModel.self) private var model
    @State private var email = ""
    @State private var password = ""
    @State private var apiKey = ""
    @State private var removeConfirmation = false

    private var isDirectProvider: Bool {
        model.profile?.kind.isDirectProvider == true
    }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 20) {
                    VStack(spacing: 6) {
                        Image("NuiGlyph")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 72, height: 72)
                            .accessibilityHidden(true)

                        Text("Nui")
                            .font(.system(size: 28, weight: .bold))
                            .foregroundStyle(NuiColors.text)

                        Text(subtitle)
                            .font(.system(size: 16))
                            .foregroundStyle(NuiColors.textMuted)

                        if let profile = model.profile {
                            Text(profile.baseURL)
                                .font(.system(size: 12))
                                .foregroundStyle(NuiColors.textFaint)
                                .textSelection(.enabled)
                        }
                    }

                    VStack(alignment: .leading, spacing: 14) {
                        if isDirectProvider {
                            field("API key") {
                                SecureField("", text: $apiKey)
                                    .textContentType(.password)
                                    #if os(iOS)
                                    .textInputAutocapitalization(.never)
                                    #endif
                                    .autocorrectionDisabled()
                                    .onSubmit { submit() }
                                    .nuiInput()
                                    .overlay(alignment: .leading) {
                                        if apiKey.isEmpty {
                                            inputPlaceholder("API key")
                                        }
                                    }
                                    .accessibilityLabel("API key")
                                    .accessibilityIdentifier("signin.apiKey")
                            }
                        } else {
                            field("Email") {
                                TextField("", text: $email)
                                    .textContentType(.username)
                                    #if os(iOS)
                                    .keyboardType(.emailAddress)
                                    .textInputAutocapitalization(.never)
                                    #endif
                                    .autocorrectionDisabled()
                                    .nuiInput()
                                    .overlay(alignment: .leading) {
                                        if email.isEmpty {
                                            inputPlaceholder("you@example.com")
                                        }
                                    }
                                    .accessibilityLabel("Email")
                                    .accessibilityIdentifier("signin.email")
                            }

                            field("Password") {
                                SecureField("", text: $password)
                                    .textContentType(.password)
                                    .onSubmit { submit() }
                                    .nuiInput()
                                    .overlay(alignment: .leading) {
                                        if password.isEmpty {
                                            inputPlaceholder("Password")
                                        }
                                    }
                                    .accessibilityLabel("Password")
                                    .accessibilityIdentifier("signin.password")
                            }
                        }

                        if let error = model.errorMessage {
                            NuiErrorBanner(message: error)
                        }

                        Button {
                            submit()
                        } label: {
                            if model.isSigningIn {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(NuiColors.onAccent)
                            } else {
                                Text(isDirectProvider ? "Connect" : "Sign in")
                            }
                        }
                        .buttonStyle(NuiFilledButtonStyle())
                        .accessibilityIdentifier("signin.submit")
                        .disabled(model.isSigningIn || !canSubmit)

                        Button {
                            removeConfirmation = true
                        } label: {
                            Text("Change server")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(NuiColors.text)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(
                                    NuiColors.surfaceMuted,
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: 440)
                .padding(20)
                .frame(
                    maxWidth: .infinity,
                    minHeight: proxy.size.height,
                    alignment: .center
                )
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(NuiColors.background)
        .onAppear {
            if email.isEmpty {
                email = model.account?.user?.email ?? ""
            }
        }
        .confirmationDialog(
            "Remove this connection?",
            isPresented: $removeConfirmation,
            titleVisibility: .visible
        ) {
            Button("Remove Connection", role: .destructive) {
                do {
                    try model.removeConnection()
                } catch {
                    // The model retains the existing connection if secure storage fails.
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Saved credentials for this server will be deleted from this device.")
        }
    }

    private var subtitle: String {
        let name = model.profile?.name ?? "Open WebUI"
        return isDirectProvider ? "Connect to \(name)" : "Sign in to \(name)"
    }

    private func field<Content: View>(
        _ label: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(NuiColors.text)
            content()
        }
    }

    /// The system placeholder picks up the focus/link tint on macOS (the email
    /// prompt rendered blue). Use an explicit muted prompt that matches the
    /// password field instead.
    private func inputPlaceholder(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 16))
            .foregroundStyle(NuiColors.textFaint)
            .padding(.leading, 13)
            .allowsHitTesting(false)
    }

    private var canSubmit: Bool {
        if isDirectProvider {
            return model.profile?.kind == .ollama || !apiKey.isEmpty
        }
        return !email.isEmpty && !password.isEmpty
    }

    private func submit() {
        Task {
            if isDirectProvider {
                await model.reconnectDirect(apiKey: apiKey)
                apiKey = ""
            } else {
                await model.signIn(email: email, password: password)
                password = ""
            }
        }
    }
}
