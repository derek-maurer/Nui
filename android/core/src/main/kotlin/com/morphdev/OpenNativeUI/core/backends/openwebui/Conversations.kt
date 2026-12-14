package com.morphdev.OpenNativeUI.core.backends.openwebui

import com.morphdev.OpenNativeUI.core.NuiError
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.put
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.RequestBody.Companion.toRequestBody

suspend fun OpenWebUIClient.renameConversation(id: String, title: String) {
    val trimmed = title.trim()
    if (trimmed.isEmpty()) {
        throw NuiError.InvalidConfiguration("Enter a conversation title.")
    }
    val body = buildJsonObject {
        put(
            "chat",
            buildJsonObject {
                put("title", trimmed)
            },
        )
    }
    executeJson(
        request("/api/v1/chats/${encodePathSegment(id)}")
            .post(body.toString().toRequestBody("application/json".toMediaType()))
            .build(),
    )
}

suspend fun OpenWebUIClient.deleteConversation(id: String) {
    executeUnit(
        request("/api/v1/chats/${encodePathSegment(id)}")
            .delete()
            .build(),
    )
}

/** Full server conversation document, pretty-printed for export. */
suspend fun OpenWebUIClient.exportConversation(id: String): String {
    val root = executeJsonElement(
        request("/api/v1/chats/${encodePathSegment(id)}").get().build(),
    )
    return PrettyExportJson.encodeToString(JsonElement.serializer(), root)
}

private val PrettyExportJson = Json { prettyPrint = true }

internal fun encodePathSegment(value: String): String =
    java.net.URLEncoder.encode(value, "UTF-8").replace("+", "%20")

private val JSON_MEDIA = "application/json".toMediaType()

suspend fun OpenWebUIClient.pinnedStatus(id: String): Boolean {
    val element = executeJsonElement(
        request("/api/v1/chats/${encodePathSegment(id)}/pinned").get().build(),
    )
    return when (element) {
        is JsonPrimitive ->
            element.contentOrNull?.toBoolean() ?: false
        is JsonObject ->
            (element["pinned"] as? JsonPrimitive)
                ?.contentOrNull?.toBoolean() ?: false
        else -> false
    }
}

suspend fun OpenWebUIClient.setPinned(id: String, pinned: Boolean) {
    if (pinnedStatus(id) == pinned) return
    val body = buildJsonObject { put("is_pinned", pinned) }
    executeUnit(
        request("/api/v1/chats/${encodePathSegment(id)}/pin")
            .post(body.toString().toRequestBody(JSON_MEDIA))
            .build(),
    )
}

suspend fun OpenWebUIClient.toggleArchived(id: String) {
    executeUnit(
        request("/api/v1/chats/${encodePathSegment(id)}/archive")
            .post("{}".toRequestBody(JSON_MEDIA))
            .build(),
    )
}

suspend fun OpenWebUIClient.cloneConversation(id: String): String {
    val element = executeJsonElement(
        request("/api/v1/chats/${encodePathSegment(id)}/clone")
            .post("{}".toRequestBody(JSON_MEDIA))
            .build(),
    )
    val root = element as? JsonObject
    return (root?.get("id") as? JsonPrimitive)
        ?.contentOrNull
        ?: ((root?.get("chat") as? JsonObject)
            ?.get("id") as? JsonPrimitive)
            ?.contentOrNull
        ?: id
}

suspend fun OpenWebUIClient.shareConversation(id: String): String {
    val root = executeJson(
        request("/api/v1/chats/${encodePathSegment(id)}/share")
            .post("{}".toRequestBody(JSON_MEDIA))
            .build(),
    )
    val shareId = (root["share_id"] as? JsonPrimitive)
        ?.contentOrNull
        ?.takeIf { it.isNotEmpty() }
        ?: throw NuiError.Decoding("The server did not return a share identifier.")
    return "${baseUrl.trimEnd('/')}/s/$shareId"
}
