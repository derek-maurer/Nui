package com.morphdev.OpenNativeUI.core.backends.hermesgateway

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put

enum class GatewayPendingKind(val wire: String) {
    APPROVAL("approval"),
    CLARIFY("clarify"),
}

data class GatewaySessionRoute(
    val storedId: String,
    val runtimeId: String,
    val profile: String?,
    val updatedAtMs: Long,
)

data class GatewayPendingRecord(
    val sessionId: String,
    val runtimeId: String?,
    val id: String,
    val kind: GatewayPendingKind,
    val prompt: String,
    val choices: List<String>,
    val profile: String?,
    val createdAtMs: Long,
    val expiresAtMs: Long,
)

/**
 * Hermes Gateway session-profile routes and pending-decision metadata with the
 * contract bounds: 256 routes, 64 pending records, 24-hour TTL, 64 choices.
 */
class GatewayPendingMetadata(
    routes: List<GatewaySessionRoute> = emptyList(),
    pending: List<GatewayPendingRecord> = emptyList(),
) {
    var routes: List<GatewaySessionRoute> = routes
        private set
    var pending: List<GatewayPendingRecord> = pending
        private set

    fun upsertRoute(
        storedId: String,
        runtimeId: String,
        profile: String?,
        nowMs: Long,
    ): Boolean {
        if (profile != null && !isValidProfile(profile)) return false
        routes = (routes.filterNot { it.storedId == storedId } + GatewaySessionRoute(
            storedId = storedId,
            runtimeId = runtimeId,
            profile = profile,
            updatedAtMs = nowMs,
        ))
        pruneRoutes()
        return true
    }

    fun runtimeIdForStored(storedId: String): String? =
        routes.firstOrNull { it.storedId == storedId }?.runtimeId

    /**
     * `pending_approval:null` clears only approvals, `pending_clarify:null` clears
     * only clarifications, and omitted keys clear nothing.
     */
    fun applyResume(
        root: JsonObject,
        profile: String?,
        nowMs: Long,
        sessionId: String? = null,
    ) {
        applyKind(root, "pending_approval", GatewayPendingKind.APPROVAL, profile, sessionId, nowMs)
        applyKind(root, "pending_clarify", GatewayPendingKind.CLARIFY, profile, sessionId, nowMs)
    }

    fun resolve(id: String, sessionId: String? = null) {
        pending = pending.filterNot {
            it.id == id && (sessionId == null || it.sessionId == sessionId)
        }
    }

    fun resolveAll(kind: GatewayPendingKind, sessionId: String) {
        pending = pending.filterNot { it.kind == kind && it.sessionId == sessionId }
    }

    fun prune(nowMs: Long) {
        prunePending(nowMs)
        pruneRoutes()
    }

    fun toJson(): String = buildJsonObject {
        put(
            "routes",
            buildJsonArray {
                routes.forEach { route ->
                    add(
                        buildJsonObject {
                            put("storedID", route.storedId)
                            put("runtimeID", route.runtimeId)
                            route.profile?.let { put("profile", it) }
                            put("updatedAtMs", route.updatedAtMs)
                        },
                    )
                }
            },
        )
        put(
            "pending",
            buildJsonArray {
                pending.forEach { record ->
                    add(
                        buildJsonObject {
                            put("sessionID", record.sessionId)
                            record.runtimeId?.let { put("runtimeID", it) }
                            put("id", record.id)
                            put("kind", record.kind.wire)
                            put("prompt", record.prompt)
                            put("choices", buildJsonArray { record.choices.forEach { add(JsonPrimitive(it)) } })
                            record.profile?.let { put("profile", it) }
                            put("createdAtMs", record.createdAtMs)
                            put("expiresAtMs", record.expiresAtMs)
                        },
                    )
                }
            },
        )
    }.toString()

    private fun applyKind(
        root: JsonObject,
        key: String,
        kind: GatewayPendingKind,
        profile: String?,
        sessionId: String?,
        nowMs: Long,
    ) {
        val value = root[key] ?: return
        if (value is JsonNull) {
            pending = pending.filterNot {
                it.kind == kind && (profile == null || it.profile == profile)
            }
            return
        }
        val record = decodePending(value, kind, profile, sessionId, nowMs) ?: return
        pending = (pending.filterNot { it.id == record.id } + record)
        prunePending(nowMs)
    }

    private fun decodePending(
        element: JsonElement,
        kind: GatewayPendingKind,
        fallbackProfile: String?,
        fallbackSessionId: String?,
        nowMs: Long,
    ): GatewayPendingRecord? {
        val data = element as? JsonObject ?: return null
        val id = data["id"]?.jsonPrimitive?.contentOrNull
            ?: data["request_id"]?.jsonPrimitive?.contentOrNull
            ?: data["requestId"]?.jsonPrimitive?.contentOrNull
            ?: return null
        val sessionId = data["sessionId"]?.jsonPrimitive?.contentOrNull
            ?: data["session_id"]?.jsonPrimitive?.contentOrNull
            ?: fallbackSessionId
            ?: ""
        val prompt = data["prompt"]?.jsonPrimitive?.contentOrNull
            ?: data["message"]?.jsonPrimitive?.contentOrNull
            ?: data["question"]?.jsonPrimitive?.contentOrNull
            ?: kind.wire
        val choices = (data["choices"] as? JsonArray)
            ?.mapNotNull { it.jsonPrimitive.contentOrNull }
            ?.take(GatewayPendingMetadata.CHOICE_LIMIT)
            ?: emptyList()
        val expires = (data["expiresAt"] as? JsonPrimitive)?.longOrNull
            ?: (data["expiresAtMs"] as? JsonPrimitive)?.longOrNull
            ?: (nowMs + GatewayPendingMetadata.TTL_MS)
        return GatewayPendingRecord(
            sessionId = sessionId,
            runtimeId = data["runtimeId"]?.jsonPrimitive?.contentOrNull
                ?: data["runtime_id"]?.jsonPrimitive?.contentOrNull,
            id = id,
            kind = kind,
            prompt = prompt,
            choices = choices,
            profile = data["profile"]?.jsonPrimitive?.contentOrNull ?: fallbackProfile,
            createdAtMs = (data["createdAtMs"] as? JsonPrimitive)?.longOrNull ?: nowMs,
            expiresAtMs = expires,
        )
    }

    private fun prunePending(nowMs: Long) {
        pending = pending
            .filter { it.expiresAtMs > nowMs }
            .sortedByDescending { it.createdAtMs }
            .take(GatewayPendingMetadata.PENDING_LIMIT)
    }

    private fun pruneRoutes() {
        routes = routes
            .sortedByDescending { it.updatedAtMs }
            .take(GatewayPendingMetadata.ROUTE_LIMIT)
    }

    companion object {
        const val ROUTE_LIMIT = 256
        const val PENDING_LIMIT = 64
        const val TTL_MS = 24L * 60L * 60L * 1_000L
        const val CHOICE_LIMIT = 64

        fun isValidProfile(profile: String): Boolean {
            if (profile.isEmpty() || profile.length > 64) return false
            return profile.all { character ->
                character in 'a'..'z' || character in 'A'..'Z' ||
                    character in '0'..'9' || character == '_' || character == '.' ||
                    character == '-'
            }
        }

        fun fromJson(text: String?): GatewayPendingMetadata {
            if (text.isNullOrBlank()) return GatewayPendingMetadata()
            val root = runCatching { Json.parseToJsonElement(text).jsonObject }.getOrNull()
                ?: return GatewayPendingMetadata()
            val routes = (root["routes"] as? JsonArray).orEmpty().mapNotNull { element ->
                val objectValue = element as? JsonObject ?: return@mapNotNull null
                val storedId = objectValue["storedID"]?.jsonPrimitive?.contentOrNull
                    ?: return@mapNotNull null
                val runtimeId = objectValue["runtimeID"]?.jsonPrimitive?.contentOrNull
                    ?: return@mapNotNull null
                GatewaySessionRoute(
                    storedId = storedId,
                    runtimeId = runtimeId,
                    profile = objectValue["profile"]?.jsonPrimitive?.contentOrNull,
                    updatedAtMs = (objectValue["updatedAtMs"] as? JsonPrimitive)?.longOrNull ?: 0,
                )
            }
            val pending = (root["pending"] as? JsonArray).orEmpty().mapNotNull { element ->
                val objectValue = element as? JsonObject ?: return@mapNotNull null
                val id = objectValue["id"]?.jsonPrimitive?.contentOrNull ?: return@mapNotNull null
                val kind = when (objectValue["kind"]?.jsonPrimitive?.contentOrNull) {
                    "approval" -> GatewayPendingKind.APPROVAL
                    "clarify" -> GatewayPendingKind.CLARIFY
                    else -> return@mapNotNull null
                }
                GatewayPendingRecord(
                    sessionId = objectValue["sessionID"]?.jsonPrimitive?.contentOrNull.orEmpty(),
                    runtimeId = objectValue["runtimeID"]?.jsonPrimitive?.contentOrNull,
                    id = id,
                    kind = kind,
                    prompt = objectValue["prompt"]?.jsonPrimitive?.contentOrNull.orEmpty(),
                    choices = (objectValue["choices"] as? JsonArray)
                        ?.mapNotNull { it.jsonPrimitive.contentOrNull } ?: emptyList(),
                    profile = objectValue["profile"]?.jsonPrimitive?.contentOrNull,
                    createdAtMs = (objectValue["createdAtMs"] as? JsonPrimitive)?.longOrNull ?: 0,
                    expiresAtMs = (objectValue["expiresAtMs"] as? JsonPrimitive)?.longOrNull ?: 0,
                )
            }
            return GatewayPendingMetadata(routes, pending)
        }
    }
}
