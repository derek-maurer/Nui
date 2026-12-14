import Foundation

public struct ConnectionID: RawRepresentable, Codable, Sendable, Hashable, Identifiable {
    public let rawValue: String
    public var id: String { rawValue }

    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }
}

public struct AccountID: RawRepresentable, Codable, Sendable, Hashable, Identifiable {
    public let rawValue: String
    public var id: String { rawValue }

    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }
}

public struct ConversationID: RawRepresentable, Codable, Sendable, Hashable, Identifiable {
    public let rawValue: String
    public var id: String { rawValue }

    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }
}

public struct AccountScope: Codable, Sendable, Hashable {
    public let connectionID: ConnectionID
    public let accountID: AccountID

    public init(connectionID: ConnectionID, accountID: AccountID) {
        self.connectionID = connectionID
        self.accountID = accountID
    }

    public var storageKey: String {
        "\(connectionID.rawValue).\(accountID.rawValue)"
    }
}
