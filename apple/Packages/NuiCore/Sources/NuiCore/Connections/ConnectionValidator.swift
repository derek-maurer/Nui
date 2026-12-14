import Foundation

public enum ConnectionValidator {
    private static let reservedHeaders: Set<String> = [
        "host", "content-length", "connection", "upgrade",
    ]

    public static func normalizedBaseURL(_ input: String) throws -> String {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw NuiError.invalidConfiguration("Enter an HTTP or HTTPS server URL.")
        }
        guard trimmed.utf8.count <= 2_048 else {
            throw NuiError.invalidConfiguration("The server URL is too long.")
        }
        guard !trimmed.contains(where: { $0 == "\r" || $0 == "\n" || $0 == "\0" }) else {
            throw NuiError.invalidConfiguration("The server URL contains invalid characters.")
        }
        guard var components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host,
              !host.isEmpty,
              components.user == nil,
              components.password == nil,
              components.query == nil,
              components.fragment == nil
        else {
            throw NuiError.invalidConfiguration(
                "Enter an HTTP or HTTPS server URL without credentials, a query, or a fragment."
            )
        }

        components.scheme = scheme
        if components.path == "/" {
            components.path = ""
        }
        while components.path.hasSuffix("/") {
            components.path.removeLast()
        }
        guard let url = components.url else {
            throw NuiError.invalidConfiguration("The server URL is invalid.")
        }
        return url.absoluteString
    }

    public static func validateHeaders(_ headers: [String: String]) throws {
        var names = Set<String>()
        let validName = try NSRegularExpression(pattern: "^[!#$%&'*+.^_`|~0-9A-Za-z-]+$")

        for (name, value) in headers {
            let range = NSRange(name.startIndex..<name.endIndex, in: name)
            guard validName.firstMatch(in: name, range: range) != nil else {
                throw NuiError.invalidConfiguration("Custom headers must have valid names.")
            }
            let lowercased = name.lowercased()
            guard names.insert(lowercased).inserted else {
                throw NuiError.invalidConfiguration("Custom header names must be unique.")
            }
            guard !reservedHeaders.contains(lowercased),
                  !lowercased.hasPrefix("sec-websocket-")
            else {
                throw NuiError.invalidConfiguration("\(name) is a reserved header.")
            }
            guard !value.contains(where: { $0 == "\r" || $0 == "\n" || $0 == "\0" }),
                  value.utf8.count <= 16_384
            else {
                throw NuiError.invalidConfiguration("Custom header values must be single-line and bounded.")
            }
        }

        let totalBytes = headers.reduce(0) { $0 + $1.key.utf8.count + $1.value.utf8.count }
        guard totalBytes <= 65_536 else {
            throw NuiError.invalidConfiguration("Custom headers are too large.")
        }
    }

    public static func validate(profile: ConnectionProfile) throws {
        guard !profile.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw NuiError.invalidConfiguration("Give this connection a name.")
        }
        _ = try normalizedBaseURL(profile.baseURL)
        try validateHeaders(profile.headers)

        let hasCertificate = !(profile.options.mtlsCertificateChainPEM ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasKey = !(profile.options.mtlsPrivateKeyPEM ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard hasCertificate == hasKey else {
            throw NuiError.invalidConfiguration(
                "Provide both the client certificate and its private key."
            )
        }
    }
}
