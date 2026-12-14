import SwiftUI

struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    @State private var editorPresented = false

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
                        Text("Your AI, connected")
                            .font(.system(size: 16))
                            .foregroundStyle(NuiColors.textMuted)
                    }

                    if let error = model.errorMessage {
                        NuiErrorBanner(message: error)
                    }

                    Button {
                        editorPresented = true
                    } label: {
                        Label("Set up a connection", systemImage: "plus.circle")
                    }
                    .buttonStyle(NuiFilledButtonStyle())
                    .accessibilityIdentifier("onboarding.setUpConnection")
                    .accessibilityHint("Opens the server connection editor")

                    Text("First add your AI server, then add or sign in to an account.")
                        .font(.system(size: 13))
                        .foregroundStyle(NuiColors.textMuted)
                        .multilineTextAlignment(.center)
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
        .sheet(isPresented: $editorPresented) {
            ConnectionEditorView()
        }
    }
}
