package com.morphdev.OpenNativeUI.core.migration

import com.morphdev.OpenNativeUI.core.connections.AccountScope
import com.morphdev.OpenNativeUI.core.connections.ConnectionAccount
import com.morphdev.OpenNativeUI.core.connections.ConnectionCredentials
import com.morphdev.OpenNativeUI.core.connections.ConnectionProfile
import com.morphdev.OpenNativeUI.core.connections.CredentialVault
import com.morphdev.OpenNativeUI.core.connections.SecretStore
import com.morphdev.OpenNativeUI.core.connections.UserInfo
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

data class LegacySecureItem(
    val key: String,
    val data: ByteArray,
) {
    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is LegacySecureItem) return false
        return key == other.key && data.contentEquals(other.data)
    }

    override fun hashCode(): Int = 31 * key.hashCode() + data.contentHashCode()
}

fun interface LegacySecureItemSource {
    fun items(): List<LegacySecureItem>
}

/** Reads known legacy secure keys from the platform secret store. */
class SecretStoreLegacySource(
    private val store: SecretStore,
    private val keys: List<String>,
) : LegacySecureItemSource {
    override fun items(): List<LegacySecureItem> = keys.mapNotNull { key ->
        store.read(key)?.let { LegacySecureItem(key, it) }
    }
}

data class LegacyCredentialImportReport(
    val connectionsImported: Int,
    val accountsImported: Int,
    val credentialsImported: Int,
    val needsReauth: Int,
    val skipped: Int,
)

/**
 * Imports a legacy `{connections, accounts}` registry payload into the native
 * registry and credential vault. Existing accounts/credentials are never
 * overwritten, making the import idempotent.
 */
class LegacyRegistryCredentialImporter(
    private val vault: CredentialVault,
) {
    private val json = Json { ignoreUnknownKeys = true }

    fun import(items: List<LegacySecureItem>): LegacyCredentialImportReport {
        var connections = 0
        var accounts = 0
        var credentials = 0
        var needsReauth = 0
        var skipped = 0
        var registry = vault.loadRegistry()
        var changed = false

        for (item in items) {
            val root = runCatching {
                Json.parseToJsonElement(item.data.toString(Charsets.UTF_8)).jsonObject
            }.getOrNull()
            if (root == null) {
                skipped += 1
                continue
            }
            for (element in root["connections"]?.jsonArray.orEmpty()) {
                val profile = runCatching {
                    json.decodeFromJsonElement(ConnectionProfile.serializer(), element)
                }.getOrNull()
                if (profile == null) {
                    skipped += 1
                    continue
                }
                if (registry.connections.any { it.id == profile.id }) {
                    skipped += 1
                } else {
                    registry = registry.copy(connections = registry.connections + profile)
                    connections += 1
                    changed = true
                }
            }
            for (element in root["accounts"]?.jsonArray.orEmpty()) {
                val accountObject = element as? JsonObject
                if (accountObject == null) {
                    skipped += 1
                    continue
                }
                val connectionId = accountObject.string("connectionId")
                    ?: accountObject.string("connectionID")
                val accountId = accountObject.string("accountId")
                    ?: accountObject.string("accountID")
                if (connectionId.isNullOrEmpty() || accountId.isNullOrEmpty()) {
                    skipped += 1
                    continue
                }
                if (registry.accounts.none { it.id == accountId }) {
                    registry = registry.copy(
                        accounts = registry.accounts + ConnectionAccount(
                            id = accountId,
                            connectionId = connectionId,
                            label = accountObject.string("label") ?: "Imported account",
                            user = decodeUser(accountObject["user"]),
                        ),
                    )
                    accounts += 1
                    changed = true
                } else {
                    skipped += 1
                }

                val scope = AccountScope(connectionId, accountId)
                val parsed = decodeCredentials(accountObject["credentials"])
                if (parsed != null) {
                    if (vault.loadCredentials(scope) == null) {
                        vault.saveCredentials(scope, parsed)
                        credentials += 1
                    } else {
                        skipped += 1
                    }
                } else {
                    needsReauth += 1
                }
            }
        }
        if (changed) {
            vault.saveRegistry(registry)
        }
        return LegacyCredentialImportReport(
            connectionsImported = connections,
            accountsImported = accounts,
            credentialsImported = credentials,
            needsReauth = needsReauth,
            skipped = skipped,
        )
    }

    private fun decodeCredentials(element: JsonElement?): ConnectionCredentials? {
        if (element == null) return null
        val value = runCatching {
            json.decodeFromJsonElement(ConnectionCredentials.serializer(), element)
        }.getOrNull() ?: return null
        val empty = value.token == null &&
            value.sessionKey == null &&
            value.refreshToken == null &&
            value.cookies == null
        return if (empty) null else value
    }

    private fun decodeUser(element: JsonElement?): UserInfo? {
        if (element == null) return null
        return runCatching {
            json.decodeFromJsonElement(UserInfo.serializer(), element)
        }.getOrNull()
    }

    private fun JsonObject.string(key: String): String? =
        this[key]?.jsonPrimitive?.contentOrNull
}
