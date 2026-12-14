import SwiftUI

struct NuiBrowserRequest: Identifiable, Equatable {
    let id = UUID()
    let url: URL
}

/// Scoped in-app browser action. Citations, sources, and other deliberately
/// in-app links use this instead of the system `openURL`, leaving OAuth and
/// external documentation links on the system browser.
struct OpenBrowserAction: @unchecked Sendable {
    let action: (URL) -> Void

    func callAsFunction(_ url: URL) {
        action(url)
    }
}

private struct OpenBrowserKey: EnvironmentKey {
    static let defaultValue = OpenBrowserAction { _ in }
}

extension EnvironmentValues {
    var openBrowser: OpenBrowserAction {
        get { self[OpenBrowserKey.self] }
        set { self[OpenBrowserKey.self] = newValue }
    }
}

#if os(iOS)
import SafariServices

struct NuiBrowserView: UIViewControllerRepresentable {
    let request: NuiBrowserRequest
    let onDismiss: () -> Void

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let controller = SFSafariViewController(url: request.url)
        controller.delegate = context.coordinator
        controller.dismissButtonStyle = .close
        controller.preferredControlTintColor = UIColor(NuiColors.accentText)
        return controller
    }

    func updateUIViewController(
        _ uiViewController: SFSafariViewController,
        context: Context
    ) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onDismiss: onDismiss)
    }

    final class Coordinator: NSObject, SFSafariViewControllerDelegate {
        let onDismiss: () -> Void

        init(onDismiss: @escaping () -> Void) {
            self.onDismiss = onDismiss
        }

        func safariViewControllerDidFinish(_ controller: SFSafariViewController) {
            onDismiss()
        }
    }
}
#elseif os(macOS)
import AppKit
import WebKit

struct NuiBrowserView: View {
    let request: NuiBrowserRequest
    let onDismiss: () -> Void

    @StateObject private var model: NuiBrowserModel

    init(request: NuiBrowserRequest, onDismiss: @escaping () -> Void) {
        self.request = request
        self.onDismiss = onDismiss
        _model = StateObject(wrappedValue: NuiBrowserModel(url: request.url))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button("Done") { onDismiss() }
                    .keyboardShortcut(.cancelAction)

                Divider()
                    .frame(height: 16)

                Button { model.back() } label: {
                    Image(systemName: "chevron.left")
                }
                .disabled(!model.canGoBack)
                .accessibilityLabel("Back")

                Button { model.forward() } label: {
                    Image(systemName: "chevron.right")
                }
                .disabled(!model.canGoForward)
                .accessibilityLabel("Forward")

                Button { model.reload() } label: {
                    Image(systemName: model.isLoading ? "xmark" : "arrow.clockwise")
                }
                .accessibilityLabel(model.isLoading ? "Stop loading" : "Reload")

                Spacer(minLength: 8)

                Text(model.title.isEmpty ? request.url.absoluteString : model.title)
                    .font(.system(size: 12))
                    .foregroundStyle(NuiColors.textMuted)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 460)

                Spacer(minLength: 8)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 14)
            .frame(height: 42)
            .background(NuiColors.surface)

            Divider().overlay(NuiColors.border)

            NuiWebView(webView: model.webView)
        }
        .frame(minWidth: 920, minHeight: 640)
        .background(NuiColors.background)
    }
}

@MainActor
private final class NuiBrowserModel: NSObject, ObservableObject, WKNavigationDelegate {
    let webView: WKWebView
    @Published var title = ""
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var isLoading = true

    init(url: URL) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        webView.navigationDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.load(URLRequest(url: url))
    }

    func back() { webView.goBack() }
    func forward() { webView.goForward() }

    func reload() {
        if webView.isLoading {
            webView.stopLoading()
        } else {
            webView.reload()
        }
    }

    func webView(
        _ webView: WKWebView,
        didStartProvisionalNavigation navigation: WKNavigation!
    ) {
        isLoading = true
        updateState()
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        updateState()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoading = false
        updateState()
    }

    func webView(
        _ webView: WKWebView,
        didFail navigation: WKNavigation!,
        withError error: Error
    ) {
        isLoading = false
        updateState()
    }

    func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: Error
    ) {
        isLoading = false
        updateState()
    }

    private func updateState() {
        title = webView.title ?? ""
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
    }
}

private struct NuiWebView: NSViewRepresentable {
    let webView: WKWebView

    func makeNSView(context: Context) -> WKWebView {
        webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}
}
#endif
