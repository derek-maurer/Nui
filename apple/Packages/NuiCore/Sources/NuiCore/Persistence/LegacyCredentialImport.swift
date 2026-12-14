import Foundation

public struct LegacySecureItem: Sendable, Equatable {
    public var key: String
    public var data: Data

    public init(key: String, data: Data) {
        self.key = key
        self.data = data
    }
}

public protocol LegacySecureItemSource: Sendable {
    func items() throws -> [LegacySecureItem]
}

/// Reads legacy secure items from the Keychain using known legacy keys.
public struct LegacyKeychainSource: LegacySecureItemSource {
    private let store: any SecretDataStore
    private let keys: [String]

    public init(store: any SecretDataStore, keys: [String]) {
        self.store = store
        self.keys = keys
    }

    public func items() throws -> [LegacySecureItem] {
        try keys.compactMap { key in
            try store.read(key: key).map { LegacySecureItem(key: key, data: $0) }
        }
    }
}

public struct LegacyCredentialImportReport: Sendable, Equatable {
    public var connectionsImported: Int
    public var accountsImported: Int
    public var credentialsImported: Int
    public var needsReauth: Int
    public var skipped: Int
}

/// Imports a legacy `{connections, accounts}` registry payload into the native
/// registry and credential vault. Existing accounts/credentials are never
/// overwritten, making the import idempotent.
public struct LegacyRegistryCredentialImporter {
    private let vault: CredentialVault

    public init(vault: CredentialVault) {
        self.vault = vault
    }

    @discardableResult
    public func importItems(_ items: [LegacySecureItem]) throws -> LegacyCredentialImportReport {
        var report = LegacyCredentialImportReport(
            connectionsImported: 0,
            accountsImported: 0,
            credentialsImported: 0,
            needsReauth: 0,
            skipped: 0
        )
        var registry = try vault.loadRegistry()
        var changed = false

        for item in items {
            guard let root = try? JSONDecoder.nui.decode(JSONValue.self, from: item.data),
                  let object = root.objectValue
            else {
                report.skipped += 1
                continue
            }
            for element in object["connections"]?.arrayValue ?? [] {
                guard let data = try? JSONEncoder.nui.encode(element),
                      let profile = try? JSONDecoder.nui.decode(ConnectionProfile.self, from: data)
                else {
                    report.skipped += 1
                    continue
                }
                if registry.connections.contains(where: { $0.id == profile.id }) {
                    report.skipped += 1
                } else {
                    registry.connections.append(profile)
                    report.connectionsImported += 1
                    changed = true
                }
            }
            for element in object["accounts"]?.arrayValue ?? [] {
                guard let accountObject = element.objectValue,
                      let connectionID = (accountObject["connectionId"] ?? accountObject["connectionID"])?.stringValue,
                      let accountID = (accountObject["accountId"] ?? accountObject["accountID"])?.stringValue,
                      !connectionID.isEmpty, !accountID.isEmpty
                else {
                    report.skipped += 1
                    continue
                }
                let connection = ConnectionID(connectionID)
                let account = AccountID(accountID)
                if !registry.accounts.contains(where: { $0.id == account }) {
                    registry.accounts.append(
                        ConnectionAccount(
                            id: account,
                            connectionID: connection,
                            label: accountObject["label"]?.stringValue ?? "Imported account",
                            user: decodeUser(accountObject["user"])
                        )
                    )
                    report.accountsImported += 1
                    changed = true
                } else {
                    report.skipped += 1
                }

                let scope = AccountScope(connectionID: connection, accountID: account)
                let credentials = decodeCredentials(accountObject["credentials"])
                if let credentials {
                    if try vault.loadCredentials(scope: scope) == nil {
                        try vault.saveCredentials(credentials, scope: scope)
                        report.credentialsImported += 1
                    } else {
                        report.skipped += 1
                    }
                } else {
                    report.needsReauth += 1
                }
            }
        }

        if changed {
            _ = try vault.saveRegistry(registry)
        }
        return report
    }

    private func decodeCredentials(_ element: JSONValue?) -> ConnectionCredentials? {
        guard let element,
              let data = try? JSONEncoder.nui.encode(element)
        else { return nil }
        let credentials = try? JSONDecoder.nui.decode(ConnectionCredentials.self, from: data)
        guard let credentials else { return nil }
        let empty = credentials.token == nil
            && credentials.sessionKey == nil
            && credentials.refreshToken == nil
            && credentials.cookies == nil
        return empty ? nil : credentials
    }

    private func decodeUser(_ element: JSONValue?) -> UserInfo? {
        guard let element,
              let data = try? JSONEncoder.nui.encode(element)
        else { return nil }
        return try? JSONDecoder.nui.decode(UserInfo.self, from: data)
    }
}
