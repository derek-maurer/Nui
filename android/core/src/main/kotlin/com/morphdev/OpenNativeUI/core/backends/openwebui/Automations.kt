package com.morphdev.OpenNativeUI.core.backends.openwebui

import com.morphdev.OpenNativeUI.core.NuiJson
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import java.net.URLEncoder
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.RequestBody.Companion.toRequestBody

@Serializable
data class AutomationTarget(
    val type: String = "chat",
    @SerialName("channel_id")
    val channelId: String? = null,
)

@Serializable
data class AutomationData(
    val prompt: String = "",
    @SerialName("model_id")
    val modelId: String = "",
    val rrule: String = "",
    val target: AutomationTarget? = null,
)

@Serializable
data class AutomationRun(
    val id: String,
    @SerialName("automation_id")
    val automationId: String = "",
    @SerialName("chat_id")
    val chatId: String? = null,
    val status: String = "",
    val error: String? = null,
    @SerialName("created_at")
    val createdAt: Long = 0,
)

@Serializable
data class Automation(
    val id: String,
    val name: String,
    val data: AutomationData = AutomationData(),
    @SerialName("user_id")
    val userId: String? = null,
    @SerialName("folder_id")
    val folderId: String? = null,
    @SerialName("is_active")
    val isActive: Boolean = true,
    @SerialName("last_run_at")
    val lastRunAt: Long? = null,
    @SerialName("next_run_at")
    val nextRunAt: Long? = null,
    @SerialName("created_at")
    val createdAt: Long = 0,
    @SerialName("updated_at")
    val updatedAt: Long = 0,
    @SerialName("last_run")
    val lastRun: AutomationRun? = null,
    @SerialName("next_runs")
    val nextRuns: List<Long>? = null,
)

@Serializable
data class AutomationListResponse(
    val items: List<Automation> = emptyList(),
    val total: Int = 0,
)

suspend fun OpenWebUIClient.listAutomations(
    query: String? = null,
    status: String? = null,
    folderId: String? = null,
    page: Int? = null,
): AutomationListResponse {
    val params = buildList {
        query?.takeIf { it.isNotBlank() }?.let { add("query" to it) }
        status?.takeIf { it.isNotBlank() }?.let { add("status" to it) }
        folderId?.takeIf { it.isNotBlank() }?.let { add("folder_id" to it) }
        page?.let { add("page" to it.toString()) }
    }
    val suffix = if (params.isEmpty()) {
        ""
    } else {
        "?" + params.joinToString("&") { (key, value) ->
            "$key=${URLEncoder.encode(value, "UTF-8")}"
        }
    }
    val root = executeJsonElement(request("/api/v1/automations/list$suffix").get().build())
    return when (root) {
        is JsonArray -> AutomationListResponse(
            items = root.mapNotNull { decodeAutomation(it) },
            total = root.size,
        )
        is JsonObject -> {
            val items = (root["items"] as? JsonArray)?.mapNotNull { decodeAutomation(it) }
                ?: (root["data"] as? JsonArray)?.mapNotNull { decodeAutomation(it) }
                ?: emptyList()
            val total = root["total"]?.jsonPrimitive?.contentOrNull?.toIntOrNull()
                ?: items.size
            AutomationListResponse(
                items = items,
                total = total,
            )
        }
        else -> AutomationListResponse()
    }
}

suspend fun OpenWebUIClient.automation(id: String): Automation {
    val root = executeJson(request("/api/v1/automations/${encodePathSegment(id)}").get().build())
    return decodeAutomation(root) ?: throw com.morphdev.OpenNativeUI.core.NuiError.Decoding(
        "The automation could not be read.",
    )
}

suspend fun OpenWebUIClient.createAutomation(
    name: String,
    prompt: String,
    modelId: String,
    rrule: String,
    folderId: String? = null,
    target: AutomationTarget? = null,
): Automation {
    val body = automationBody(name, prompt, modelId, rrule, folderId, target, isActive = true)
    val root = executeJson(
        request("/api/v1/automations/create")
            .post(body.toString().toRequestBody(JSON_MEDIA))
            .build(),
    )
    return decodeAutomation(root) ?: throw com.morphdev.OpenNativeUI.core.NuiError.Decoding(
        "The automation could not be read.",
    )
}

suspend fun OpenWebUIClient.updateAutomation(
    id: String,
    name: String,
    prompt: String,
    modelId: String,
    rrule: String,
    folderId: String? = null,
    target: AutomationTarget? = null,
): Automation {
    val body = automationBody(name, prompt, modelId, rrule, folderId, target, isActive = null)
    val root = executeJson(
        request("/api/v1/automations/${encodePathSegment(id)}/update")
            .post(body.toString().toRequestBody(JSON_MEDIA))
            .build(),
    )
    return decodeAutomation(root) ?: throw com.morphdev.OpenNativeUI.core.NuiError.Decoding(
        "The automation could not be read.",
    )
}

suspend fun OpenWebUIClient.toggleAutomation(id: String): Automation {
    val root = executeJson(
        request("/api/v1/automations/${encodePathSegment(id)}/toggle")
            .post("{}".toRequestBody(JSON_MEDIA))
            .build(),
    )
    return decodeAutomation(root) ?: throw com.morphdev.OpenNativeUI.core.NuiError.Decoding(
        "The automation could not be read.",
    )
}

suspend fun OpenWebUIClient.runAutomation(id: String): Automation {
    val root = executeJson(
        request("/api/v1/automations/${encodePathSegment(id)}/run")
            .post("{}".toRequestBody(JSON_MEDIA))
            .build(),
    )
    return decodeAutomation(root) ?: throw com.morphdev.OpenNativeUI.core.NuiError.Decoding(
        "The automation could not be read.",
    )
}

suspend fun OpenWebUIClient.deleteAutomation(id: String) {
    executeUnit(
        request("/api/v1/automations/${encodePathSegment(id)}/delete").delete().build(),
    )
}

suspend fun OpenWebUIClient.automationRuns(
    id: String,
    skip: Int = 0,
    limit: Int = 50,
): List<AutomationRun> {
    val root = executeJsonElement(
        request("/api/v1/automations/${encodePathSegment(id)}/runs?skip=$skip&limit=$limit")
            .get()
            .build(),
    )
    val array = root as? JsonArray
        ?: (root as? JsonObject)?.get("data") as? JsonArray
        ?: JsonArray(emptyList())
    return array.mapNotNull { item ->
        runCatching {
            NuiJson.decodeFromJsonElement(
                AutomationRun.serializer(),
                item as JsonObject,
            )
        }.getOrNull()
    }
}

private fun automationBody(
    name: String,
    prompt: String,
    modelId: String,
    rrule: String,
    folderId: String? = null,
    target: AutomationTarget? = null,
    isActive: Boolean? = true,
): JsonObject = buildJsonObject {
    put("name", name)
    if (folderId == null) put("folder_id", JsonNull) else put("folder_id", folderId)
    put(
        "data",
        buildJsonObject {
            put("prompt", prompt)
            put("model_id", modelId)
            put("rrule", rrule)
            if (target != null) {
                put(
                    "target",
                    buildJsonObject {
                        put("type", target.type)
                        target.channelId?.let { put("channel_id", it) }
                    },
                )
            }
        },
    )
    if (isActive != null) put("is_active", isActive)
}

private fun decodeAutomation(root: Any): Automation? {
    val objectValue = (root as? JsonObject)?.let { value ->
        (value["automation"] as? JsonObject) ?: value
    } ?: return null
    return runCatching {
        NuiJson.decodeFromJsonElement(
            Automation.serializer(),
            objectValue,
        )
    }.getOrNull()
}

private val JSON_MEDIA = "application/json".toMediaType()
