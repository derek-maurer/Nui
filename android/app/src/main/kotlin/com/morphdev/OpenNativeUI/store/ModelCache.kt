package com.morphdev.OpenNativeUI.store

import com.morphdev.OpenNativeUI.core.backends.openwebui.ChatModel
import com.morphdev.OpenNativeUI.core.connections.AccountScope
import kotlinx.coroutines.CancellationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put

/** Persists discovered models as remote-resource rows and reloads them offline. */
class ModelCache(private val store: NuiStoreRepository) {
    suspend fun save(scope: AccountScope, models: List<ChatModel>) {
        val now = System.currentTimeMillis()
        models.forEach { model ->
            runCatching {
                store.saveRemoteResource(
                    RemoteResourceEntity(
                        recordKey = "${scope.connectionId}|${scope.accountId}|model|${model.id}",
                        connectionId = scope.connectionId,
                        accountId = scope.accountId,
                        kind = "model",
                        resourceId = model.id,
                        representation = "detail",
                        payloadJson = buildJsonObject {
                            put("id", model.id)
                            put("name", model.name)
                            put("ownedBy", model.ownedBy)
                        }.toString(),
                        fetchedAtMs = now,
                        lastUsedAtMs = now,
                    ),
                )
            }
        }
    }

    suspend fun load(scope: AccountScope): List<ChatModel> {
        val records = runCatching {
            store.resources(scope.connectionId, scope.accountId, "model")
        }.getOrDefault(emptyList())
        return records.mapNotNull { record ->
            val root = runCatching {
                Json.parseToJsonElement(record.payloadJson).jsonObject
            }.getOrNull() ?: return@mapNotNull null
            val id = root["id"]?.jsonPrimitive?.contentOrNull ?: return@mapNotNull null
            ChatModel(
                id = id,
                name = root["name"]?.jsonPrimitive?.contentOrNull ?: id,
                ownedBy = root["ownedBy"]?.jsonPrimitive?.contentOrNull.orEmpty(),
            )
        }
    }

    /** Runs discovery and falls back to the cache; rethrows when no cache exists. */
    suspend fun loadOrFallback(
        scope: AccountScope,
        loader: suspend () -> List<ChatModel>,
    ): List<ChatModel> = try {
        loader()
    } catch (error: CancellationException) {
        throw error
    } catch (error: Exception) {
        val cached = load(scope)
        if (cached.isEmpty()) throw error else cached
    }
}
