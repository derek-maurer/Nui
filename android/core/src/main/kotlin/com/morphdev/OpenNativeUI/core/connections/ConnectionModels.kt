package com.morphdev.OpenNativeUI.core.connections

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import java.util.UUID

@Serializable
enum class BackendKind {
    @SerialName("openwebui")
    OPEN_WEB_UI,

    @SerialName("openai")
    OPEN_AI,

    @SerialName("openrouter")
    OPEN_ROUTER,

    @SerialName("ollama")
    OLLAMA,

    @SerialName("hermes")
    HERMES,

    @SerialName("hermes-desktop")
    HERMES_DESKTOP,
}

@Serializable
data class ConnectionProfile(
    val id: String = UUID.randomUUID().toString().lowercase(),
    val name: String,
    val kind: BackendKind = BackendKind.OPEN_WEB_UI,
    @SerialName("base_url")
    val baseUrl: String,
    val headers: Map<String, String> = emptyMap(),
    @SerialName("auth_mode")
    val authMode: String = "bearer",
    @SerialName("api_version")
    val apiVersion: String? = null,
    @SerialName("mcp_servers")
    val mcpServers: List<MCPServerConfig> = emptyList(),
)

@Serializable
data class MCPServerConfig(
    val id: String = java.util.UUID.randomUUID().toString().lowercase(),
    val name: String,
    val url: String,
    val enabled: Boolean = true,
    val useOAuth: Boolean = false,
)

@Serializable
data class MCPServerSecrets(
    val headers: Map<String, String> = emptyMap(),
    val token: String? = null,
)

@Serializable
data class UserInfo(
    val id: String = "",
    val email: String = "",
    val name: String = "",
    val role: String = "",
    @SerialName("profile_image_url")
    val profileImageUrl: String? = null,
)

@Serializable
data class ConnectionAccount(
    val id: String = UUID.randomUUID().toString().lowercase(),
    @SerialName("connection_id")
    val connectionId: String,
    val label: String,
    val user: UserInfo? = null,
) {
    val scope: AccountScope
        get() = AccountScope(connectionId, id)
}

@Serializable
data class AccountScope(
    @SerialName("connection_id")
    val connectionId: String,
    @SerialName("account_id")
    val accountId: String,
)

@Serializable
data class ConnectionCredentials(
    val token: String? = null,
    @SerialName("session_key")
    val sessionKey: String? = null,
    @SerialName("refresh_token")
    val refreshToken: String? = null,
    val cookies: String? = null,
    @SerialName("expires_at")
    val expiresAt: Long? = null,
)

/**
 * Registry with unknown top-level fields preserved in [extra] so newer
 * versions can add metadata without this client dropping it.
 */
data class ConnectionRegistry(
    val version: Int = 1,
    val revision: Int = 0,
    val connections: List<ConnectionProfile> = emptyList(),
    val accounts: List<ConnectionAccount> = emptyList(),
    val activeConnectionId: String? = null,
    val activeAccountId: String? = null,
    val extra: JsonObject = JsonObject(emptyMap()),
) {
    val activeProfile: ConnectionProfile?
        get() = connections.firstOrNull { it.id == activeConnectionId }

    val activeAccount: ConnectionAccount?
        get() = accounts.firstOrNull { it.id == activeAccountId }

    fun toJson(): JsonObject = buildJsonObject {
        put("version", version)
        put("revision", revision)
        putJsonArray("connections") {
            connections.forEach {
                add(Json.encodeToJsonElement(ConnectionProfile.serializer(), it))
            }
        }
        putJsonArray("accounts") {
            accounts.forEach {
                add(Json.encodeToJsonElement(ConnectionAccount.serializer(), it))
            }
        }
        put(
            "active_connection_id",
            activeConnectionId?.let { kotlinx.serialization.json.JsonPrimitive(it) }
                ?: JsonNull,
        )
        put(
            "active_account_id",
            activeAccountId?.let { kotlinx.serialization.json.JsonPrimitive(it) }
                ?: JsonNull,
        )
        extra.forEach { (key, value) -> put(key, value) }
    }

    companion object {
        private val knownKeys = setOf(
            "version",
            "revision",
            "connections",
            "accounts",
            "active_connection_id",
            "active_account_id",
        )

        fun fromJson(root: JsonObject): ConnectionRegistry {
            val connections = root["connections"]?.jsonArray?.map {
                Json.decodeFromJsonElement(ConnectionProfile.serializer(), it.jsonObject)
            } ?: emptyList()
            val accounts = root["accounts"]?.jsonArray?.map {
                Json.decodeFromJsonElement(ConnectionAccount.serializer(), it.jsonObject)
            } ?: emptyList()
            return ConnectionRegistry(
                version = root["version"]?.jsonPrimitive?.content?.toIntOrNull() ?: 1,
                revision = root["revision"]?.jsonPrimitive?.content?.toIntOrNull() ?: 0,
                connections = connections,
                accounts = accounts,
                activeConnectionId = root["active_connection_id"]
                    ?.jsonPrimitive?.contentOrNull,
                activeAccountId = root["active_account_id"]
                    ?.jsonPrimitive?.contentOrNull,
                extra = JsonObject(root.filterKeys { it !in knownKeys }),
            )
        }
    }
}

