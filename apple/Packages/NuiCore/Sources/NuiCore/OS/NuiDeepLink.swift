import Foundation

public enum NuiRoute: Sendable, Equatable {
    case chat(id: String)
    case newChat(prompt: String?)
    case share(session: String?)
    case voice
    /// Foregrounds the app from a Live Activity without starting a new voice
    /// session or replacing the current chat.
    case open
    case mcpAuth
    case hermesAuth
}

public enum NuiDeepLink {
    public static let scheme = "opennativeui"

    public static func parse(_ url: URL) -> NuiRoute? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == scheme,
              components.user == nil,
              components.password == nil,
              components.port == nil,
              components.fragment == nil,
              let host = components.host?.lowercased()
        else { return nil }

        switch host {
        case "chat":
            let parts = components.path.split(separator: "/", omittingEmptySubsequences: true)
            guard parts.count == 1,
                  components.queryItems?.isEmpty != false,
                  let id = String(parts[0]).removingPercentEncoding,
                  !id.isEmpty
            else { return nil }
            return .chat(id: id)

        case "new-chat":
            let prompt = components.queryItems?.first { $0.name == "prompt" }?.value
            guard prompt.map({ $0.count <= 20_000 }) ?? true else { return nil }
            return .newChat(prompt: prompt)

        case "share":
            let session = components.queryItems?.first { $0.name == "session" }?.value
            guard session.map({ $0.count <= 256 }) ?? true else { return nil }
            return .share(session: session)

        case "voice":
            guard components.path.isEmpty, components.queryItems?.isEmpty != false else {
                return nil
            }
            return .voice

        case "open":
            guard components.path.isEmpty, components.queryItems?.isEmpty != false else {
                return nil
            }
            return .open

        case "mcp-auth":
            return .mcpAuth

        case "hermes-auth":
            return .hermesAuth

        default:
            return nil
        }
    }

    public static func chatURL(id: String) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "chat"
        components.path = "/\(id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id)"
        return components.url
    }

    public static func newChatURL(prompt: String? = nil) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "new-chat"
        if let prompt, !prompt.isEmpty {
            components.queryItems = [URLQueryItem(name: "prompt", value: String(prompt.prefix(20_000)))]
        }
        return components.url
    }

    public static func shareURL(session: String? = nil) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "share"
        if let session, !session.isEmpty {
            components.queryItems = [URLQueryItem(name: "session", value: session)]
        }
        return components.url
    }

    public static func voiceURL() -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "voice"
        return components.url
    }
}
