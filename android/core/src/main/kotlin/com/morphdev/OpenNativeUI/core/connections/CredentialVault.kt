package com.morphdev.OpenNativeUI.core.connections

import com.morphdev.OpenNativeUI.core.NuiError
import com.morphdev.OpenNativeUI.core.NuiJson
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject

interface SecretStore {
    fun read(key: String): ByteArray?
    fun write(key: String, value: ByteArray)
    fun delete(key: String)
}

class InMemorySecretStore : SecretStore {
    private val values = linkedMapOf<String, ByteArray>()

    override fun read(key: String): ByteArray? = values[key]?.copyOf()

    override fun write(key: String, value: ByteArray) {
        values[key] = value.copyOf()
    }

    override fun delete(key: String) {
        values.remove(key)
    }
}

class CredentialVault(private val store: SecretStore) {
    fun loadRegistry(): ConnectionRegistry {
        val data = store.read(REGISTRY_KEY) ?: return ConnectionRegistry()
        return try {
            ConnectionRegistry.fromJson(
                Json.parseToJsonElement(String(data, Charsets.UTF_8)).jsonObject,
            )
        } catch (error: NuiError) {
            throw error
        } catch (_: Exception) {
            throw NuiError.Decoding("The saved connection registry could not be read.")
        }
    }

    fun saveRegistry(registry: ConnectionRegistry): ConnectionRegistry {
        val next = registry.copy(revision = registry.revision + 1)
        store.write(
            REGISTRY_KEY,
            next.toJson().toString().toByteArray(Charsets.UTF_8),
        )
        return next
    }

    fun removeRegistry() {
        store.delete(REGISTRY_KEY)
    }

    fun loadCredentials(scope: AccountScope): ConnectionCredentials? {
        val data = store.read(credentialKey(scope)) ?: return null
        return try {
            NuiJson.decodeFromString(
                ConnectionCredentials.serializer(),
                String(data, Charsets.UTF_8),
            )
        } catch (_: Exception) {
            throw NuiError.Decoding("The saved credentials could not be read.")
        }
    }

    fun saveCredentials(scope: AccountScope, credentials: ConnectionCredentials) {
        store.write(
            credentialKey(scope),
            NuiJson.encodeToString(ConnectionCredentials.serializer(), credentials)
                .toByteArray(Charsets.UTF_8),
        )
    }

    fun deleteCredentials(scope: AccountScope) {
        store.delete(credentialKey(scope))
    }

    fun loadMCPServerSecrets(scope: AccountScope, serverId: String): MCPServerSecrets? {
        val data = store.read(mcpKey(scope, serverId)) ?: return null
        return try {
            NuiJson.decodeFromString(
                MCPServerSecrets.serializer(),
                String(data, Charsets.UTF_8),
            )
        } catch (_: Exception) {
            throw NuiError.Decoding("The saved MCP credentials could not be read.")
        }
    }

    fun saveMCPServerSecrets(
        scope: AccountScope,
        serverId: String,
        secrets: MCPServerSecrets,
    ) {
        store.write(
            mcpKey(scope, serverId),
            NuiJson.encodeToString(MCPServerSecrets.serializer(), secrets)
                .toByteArray(Charsets.UTF_8),
        )
    }

    fun deleteMCPServerSecrets(scope: AccountScope, serverId: String) {
        store.delete(mcpKey(scope, serverId))
    }

    fun loadMCPOAuthGrant(scope: AccountScope, serverId: String): com.morphdev.OpenNativeUI.core.backends.mcp.MCPOAuthGrant? {
        val data = store.read(mcpOAuthGrantKey(scope, serverId)) ?: return null
        return try {
            NuiJson.decodeFromString(
                com.morphdev.OpenNativeUI.core.backends.mcp.MCPOAuthGrant.serializer(),
                String(data, Charsets.UTF_8),
            )
        } catch (_: Exception) {
            throw NuiError.Decoding("The saved MCP OAuth grant could not be read.")
        }
    }

    fun saveMCPOAuthGrant(
        scope: AccountScope,
        serverId: String,
        grant: com.morphdev.OpenNativeUI.core.backends.mcp.MCPOAuthGrant,
    ) {
        store.write(
            mcpOAuthGrantKey(scope, serverId),
            NuiJson.encodeToString(
                com.morphdev.OpenNativeUI.core.backends.mcp.MCPOAuthGrant.serializer(),
                grant,
            ).toByteArray(Charsets.UTF_8),
        )
    }

    fun deleteMCPOAuthGrant(scope: AccountScope, serverId: String) {
        store.delete(mcpOAuthGrantKey(scope, serverId))
    }

    fun loadMCPOAuthPending(scope: AccountScope, serverId: String): com.morphdev.OpenNativeUI.core.backends.mcp.MCPOAuthPending? {
        val data = store.read(mcpOAuthPendingKey(scope, serverId)) ?: return null
        return try {
            NuiJson.decodeFromString(
                com.morphdev.OpenNativeUI.core.backends.mcp.MCPOAuthPending.serializer(),
                String(data, Charsets.UTF_8),
            )
        } catch (_: Exception) {
            throw NuiError.Decoding("The saved MCP OAuth request could not be read.")
        }
    }

    fun saveMCPOAuthPending(
        scope: AccountScope,
        serverId: String,
        pending: com.morphdev.OpenNativeUI.core.backends.mcp.MCPOAuthPending,
    ) {
        store.write(
            mcpOAuthPendingKey(scope, serverId),
            NuiJson.encodeToString(
                com.morphdev.OpenNativeUI.core.backends.mcp.MCPOAuthPending.serializer(),
                pending,
            ).toByteArray(Charsets.UTF_8),
        )
    }

    fun deleteMCPOAuthPending(scope: AccountScope, serverId: String) {
        store.delete(mcpOAuthPendingKey(scope, serverId))
    }

    private fun mcpOAuthGrantKey(scope: AccountScope, serverId: String): String =
        "mcp-oauth-grant-${scope.accountId}-$serverId"

    private fun mcpOAuthPendingKey(scope: AccountScope, serverId: String): String =
        "mcp-oauth-pending-${scope.accountId}-$serverId"

    private fun mcpKey(scope: AccountScope, serverId: String): String =
        "mcp-server-${scope.accountId}-$serverId"

    private fun credentialKey(scope: AccountScope): String =
        "connection-account-${scope.accountId}"

    private companion object {
        const val REGISTRY_KEY = "connection-registry-v1"
    }
}
