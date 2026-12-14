import Foundation
import Network

/// Minimal loopback callback listener used on macOS. The redirect path is fixed
/// at `/mcp-oauth/callback`; the port is ephemeral.
public final class MCPOAuthLoopbackServer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.morphdev.nui.mcp-oauth-loopback")
    private let onCallback: @Sendable (URL) -> Void
    private var listener: NWListener?
    private var didResume = false

    public init(onCallback: @escaping @Sendable (URL) -> Void) {
        self.onCallback = onCallback
    }

    public func start() async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            do {
                let listener = try NWListener(using: .tcp, on: .any)
                self.listener = listener
                listener.stateUpdateHandler = { [weak self] state in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        guard !self.didResume,
                              let port = listener.port
                        else { return }
                        self.didResume = true
                        guard let url = URL(
                            string: "http://127.0.0.1:\(port.rawValue)/mcp-oauth/callback"
                        ) else {
                            continuation.resume(
                                throwing: NuiError.invalidConfiguration(
                                    "The MCP loopback callback URL is invalid."
                                )
                            )
                            return
                        }
                        continuation.resume(returning: url)
                    case .failed(let error):
                        guard !self.didResume else { return }
                        self.didResume = true
                        continuation.resume(
                            throwing: NuiError.network(
                                "The MCP loopback listener failed: \(error.localizedDescription)"
                            )
                        )
                    default:
                        break
                    }
                }
                listener.newConnectionHandler = { [weak self] connection in
                    self?.accept(connection)
                }
                listener.start(queue: queue)
            } catch {
                continuation.resume(
                    throwing: NuiError.invalidConfiguration(
                        "The MCP loopback listener could not start."
                    )
                )
            }
        }
    }

    public func stop() {
        listener?.cancel()
        listener = nil
    }

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1_024) {
            [weak self] data, _, _, _ in
            guard let self else {
                connection.cancel()
                return
            }
            guard let data,
                  let request = String(data: data, encoding: .utf8),
                  let requestLine = request.split(separator: "\r\n").first
            else {
                self.respond(connection)
                return
            }
            let parts = requestLine.split(separator: " ")
            guard parts.count >= 2 else {
                self.respond(connection)
                return
            }
            let target = String(parts[1])
            let port = self.listener?.port?.rawValue ?? 0
            if let url = URL(string: "http://127.0.0.1:\(port)\(target)") {
                self.onCallback(url)
            }
            self.respond(connection)
        }
    }

    private func respond(_ connection: NWConnection) {
        let body = """
        <!doctype html><meta charset="utf-8">
        <title>Nui MCP authorization</title>
        <p>Authorization complete. You can close this window and return to Nui.</p>
        """
        let response = """
        HTTP/1.1 200 OK\r
        Content-Type: text/html; charset=utf-8\r
        Cache-Control: no-store\r
        Connection: close\r
        Content-Length: \(body.utf8.count)\r
        \r
        \(body)
        """
        connection.send(
            content: Data(response.utf8),
            completion: .contentProcessed { _ in connection.cancel() }
        )
    }
}
