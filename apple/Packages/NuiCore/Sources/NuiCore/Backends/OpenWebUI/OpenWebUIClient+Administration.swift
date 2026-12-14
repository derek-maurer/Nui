import Foundation

public extension OpenWebUIClient {
    /// Reads server configuration without assuming a fixed schema. Unknown
    /// fields survive in `ServerConfiguration.raw`.
    func configuration() async throws -> ServerConfiguration {
        let response = try await request(
            path: "/api/config",
            method: "GET",
            bearerToken: token
        )
        do {
            let raw = try JSONDecoder.nui.decode(JSONValue.self, from: response.data)
            return ServerConfiguration(raw: raw)
        } catch {
            throw NuiError.decoding("The server configuration could not be read.")
        }
    }

    /// Lists tools/MCP servers. Open WebUI returns either a bare array or a
    /// `{data:[...]}` envelope depending on version.
    func listTools(query: String? = nil) async throws -> [OpenWebUITool] {
        var path = "/api/v1/tools/"
        if let query, !query.isEmpty {
            let encoded = query.addingPercentEncoding(
                withAllowedCharacters: .urlQueryAllowed
            ) ?? query
            path += "?query=\(encoded)"
        }
        let response = try await request(
            path: path,
            method: "GET",
            bearerToken: token
        )
        guard let root = try? JSONDecoder.nui.decode(JSONValue.self, from: response.data) else {
            throw NuiError.decoding("The tool list could not be read.")
        }
        let rows: [JSONValue]
        if let array = root.arrayValue {
            rows = array
        } else if let array = root["data"]?.arrayValue {
            rows = array
        } else {
            throw NuiError.decoding("The tool list could not be read.")
        }
        return rows.compactMap(OpenWebUITool.init(raw:))
    }

    /// Removes a hosted MCP OAuth grant. The compound provider ID is
    /// `mcp:SERVER_ID` encoded as one path segment.
    func removeHostedMCPOAuth(serverID: String) async throws {
        let trimmed = serverID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw NuiError.invalidConfiguration("Enter an MCP server identifier.")
        }
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        guard let encoded = "mcp:\(trimmed)".addingPercentEncoding(
            withAllowedCharacters: allowed
        ) else {
            throw NuiError.invalidConfiguration("The MCP server identifier is invalid.")
        }
        _ = try await request(
            path: "/api/v1/auths/oauth/sessions/\(encoded)",
            method: "DELETE",
            bearerToken: token
        )
    }
}
