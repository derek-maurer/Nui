import Foundation
import Security

public protocol SecretDataStore: Sendable {
    func read(key: String) throws -> Data?
    func write(_ data: Data, key: String) throws
    func delete(key: String) throws
}

public struct KeychainCredentialStore: SecretDataStore {
    /// The keychain service is a persistence contract: changing it makes
    /// existing credentials invisible to updated builds. Legacy services are
    /// read and copied forward once so renamed builds keep their connections.
    public static let defaultLegacyServices = [
        "com.morphdev.OpenNativeUI.native-secrets",
    ]

    private let service: String
    private let legacyServices: [String]

    public init(
        service: String = "com.morphdev.nui.native-secrets",
        legacyServices: [String] = KeychainCredentialStore.defaultLegacyServices
    ) {
        self.service = service
        self.legacyServices = legacyServices
    }

    public func read(key: String) throws -> Data? {
        if let data = try readRaw(key: key, service: service) {
            return data
        }
        for legacy in legacyServices {
            guard let data = try? readRaw(key: key, service: legacy) else { continue }
            // Copy forward so later launches do not depend on the legacy item.
            try? writeRaw(data, key: key, service: service)
            return data
        }
        return nil
    }

    public func write(_ data: Data, key: String) throws {
        try writeRaw(data, key: key, service: service)
    }

    public func delete(key: String) throws {
        try deleteRaw(key: key, service: service)
        for legacy in legacyServices {
            try? deleteRaw(key: key, service: legacy)
        }
    }

    private func readRaw(key: String, service: String) throws -> Data? {
        var query = baseQuery(key: key, service: service)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            return result as? Data
        case errSecItemNotFound:
            return nil
        default:
            throw keychainError(status)
        }
    }

    private func writeRaw(_ data: Data, key: String, service: String) throws {
        let query = baseQuery(key: key, service: service)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else {
            throw keychainError(updateStatus)
        }

        var insert = query
        for (key, value) in attributes {
            insert[key] = value
        }
        let addStatus = SecItemAdd(insert as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw keychainError(addStatus)
        }
    }

    private func deleteRaw(key: String, service: String) throws {
        let status = SecItemDelete(baseQuery(key: key, service: service) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw keychainError(status)
        }
    }

    private func baseQuery(key: String, service: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
    }

    private func keychainError(_ status: OSStatus) -> NuiError {
        let message = SecCopyErrorMessageString(status, nil) as String? ?? "Keychain error \(status)"
        return .invalidConfiguration("Secure storage failed: \(message)")
    }
}

public struct CredentialVault: Sendable {
    private let store: any SecretDataStore

    public init(store: any SecretDataStore) {
        self.store = store
    }

    public func loadRegistry() throws -> ConnectionRegistry {
        guard let data = try store.read(key: "connection-registry-v1") else {
            return ConnectionRegistry()
        }
        do {
            return try JSONDecoder.nui.decode(ConnectionRegistry.self, from: data)
        } catch {
            throw NuiError.decoding("The saved connection registry could not be read.")
        }
    }

    @discardableResult
    public func saveRegistry(_ registry: ConnectionRegistry) throws -> ConnectionRegistry {
        var next = registry
        next.revision += 1
        let data = try JSONEncoder.nui.encode(next)
        try store.write(data, key: "connection-registry-v1")
        return next
    }

    public func removeRegistry() throws {
        try store.delete(key: "connection-registry-v1")
    }

    public func loadCredentials(scope: AccountScope) throws -> ConnectionCredentials? {
        guard let data = try store.read(key: credentialKey(scope)) else { return nil }
        return try JSONDecoder.nui.decode(ConnectionCredentials.self, from: data)
    }

    public func saveCredentials(_ credentials: ConnectionCredentials, scope: AccountScope) throws {
        let data = try JSONEncoder.nui.encode(credentials)
        try store.write(data, key: credentialKey(scope))
    }

    public func deleteCredentials(scope: AccountScope) throws {
        try store.delete(key: credentialKey(scope))
    }

    public func loadMCPServerSecrets(
        scope: AccountScope,
        serverID: String
    ) throws -> MCPServerSecrets? {
        guard let data = try store.read(key: mcpSecretKey(scope, serverID)) else {
            return nil
        }
        return try JSONDecoder.nui.decode(MCPServerSecrets.self, from: data)
    }

    public func saveMCPServerSecrets(
        _ secrets: MCPServerSecrets,
        scope: AccountScope,
        serverID: String
    ) throws {
        let data = try JSONEncoder.nui.encode(secrets)
        try store.write(data, key: mcpSecretKey(scope, serverID))
    }

    public func deleteMCPServerSecrets(
        scope: AccountScope,
        serverID: String
    ) throws {
        try store.delete(key: mcpSecretKey(scope, serverID))
    }

    public func loadMCPOAuthPending(
        scope: AccountScope,
        serverID: String
    ) throws -> MCPOAuthPending? {
        guard let data = try store.read(key: mcpOAuthPendingKey(scope, serverID)) else {
            return nil
        }
        return try JSONDecoder.nui.decode(MCPOAuthPending.self, from: data)
    }

    public func saveMCPOAuthPending(
        _ pending: MCPOAuthPending,
        scope: AccountScope,
        serverID: String
    ) throws {
        try store.write(
            try JSONEncoder.nui.encode(pending),
            key: mcpOAuthPendingKey(scope, serverID)
        )
    }

    public func deleteMCPOAuthPending(scope: AccountScope, serverID: String) throws {
        try store.delete(key: mcpOAuthPendingKey(scope, serverID))
    }

    public func loadMCPOAuthGrant(
        scope: AccountScope,
        serverID: String
    ) throws -> MCPOAuthGrant? {
        guard let data = try store.read(key: mcpOAuthGrantKey(scope, serverID)) else {
            return nil
        }
        return try JSONDecoder.nui.decode(MCPOAuthGrant.self, from: data)
    }

    public func saveMCPOAuthGrant(
        _ grant: MCPOAuthGrant,
        scope: AccountScope,
        serverID: String
    ) throws {
        try store.write(
            try JSONEncoder.nui.encode(grant),
            key: mcpOAuthGrantKey(scope, serverID)
        )
    }

    public func deleteMCPOAuthGrant(scope: AccountScope, serverID: String) throws {
        try store.delete(key: mcpOAuthGrantKey(scope, serverID))
    }

    private func credentialKey(_ scope: AccountScope) -> String {
        "connection-account-\(scope.accountID.rawValue)"
    }

    private func mcpSecretKey(_ scope: AccountScope, _ serverID: String) -> String {
        "mcp-server-\(scope.accountID.rawValue)-\(serverID)"
    }

    private func mcpOAuthPendingKey(_ scope: AccountScope, _ serverID: String) -> String {
        "mcp-oauth-pending-\(scope.accountID.rawValue)-\(serverID)"
    }

    private func mcpOAuthGrantKey(_ scope: AccountScope, _ serverID: String) -> String {
        "mcp-oauth-grant-\(scope.accountID.rawValue)-\(serverID)"
    }
}
