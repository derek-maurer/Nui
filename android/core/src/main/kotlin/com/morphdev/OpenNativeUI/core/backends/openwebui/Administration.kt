package com.morphdev.OpenNativeUI.core.backends.openwebui

import com.morphdev.OpenNativeUI.core.NuiError
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonPrimitive
import java.net.URLEncoder

data class OpenWebUITool(
    val id: String,
    val name: String,
    val description: String? = null,
    val authenticated: Boolean = true,
)

/** Lists hosted tools/MCP servers; accepts both the bare-array and `{data}` shapes. */
suspend fun OpenWebUIClient.listTools(query: String? = null): List<OpenWebUITool> {
    val base = "/api/v1/tools/"
    val path = if (query.isNullOrBlank()) {
        base
    } else {
        base + "?query=" + URLEncoder.encode(query, "UTF-8").replace("+", "%20")
    }
    return parseTools(executeJsonElement(request(path).get().build()))
}

internal fun parseTools(root: JsonElement): List<OpenWebUITool> {
    val rows = when (root) {
        is JsonArray -> root
        is JsonObject -> root["data"] as? JsonArray ?: JsonArray(emptyList())
        else -> JsonArray(emptyList())
    }
    return rows.mapNotNull { element ->
        val objectValue = element as? JsonObject ?: return@mapNotNull null
        val id = objectValue["id"]?.jsonPrimitive?.contentOrNull
            ?.takeIf { it.isNotEmpty() }
            ?: return@mapNotNull null
        OpenWebUITool(
            id = id,
            name = objectValue["name"]?.jsonPrimitive?.contentOrNull ?: id,
            description = (objectValue["meta"] as? JsonObject)
                ?.get("description")?.jsonPrimitive?.contentOrNull,
            authenticated = objectValue["authenticated"]?.jsonPrimitive?.contentOrNull
                ?.toBoolean() ?: true,
        )
    }
}

/** Removes the hosted MCP OAuth grant for `mcp:<serverID>`. */
suspend fun OpenWebUIClient.removeHostedMCPOAuth(serverID: String) {
    val trimmed = serverID.trim()
    if (trimmed.isEmpty()) {
        throw NuiError.InvalidConfiguration("Enter an MCP server identifier.")
    }
    val encoded = URLEncoder.encode("mcp:$trimmed", "UTF-8").replace("+", "%20")
    executeUnit(
        request("/api/v1/auths/oauth/sessions/$encoded")
            .delete()
            .build(),
    )
}

internal fun JsonObject.toolString(key: String): String? =
    (this[key] as? JsonPrimitive)?.contentOrNull
