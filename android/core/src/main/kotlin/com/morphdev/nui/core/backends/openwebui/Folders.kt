package com.morphdev.nui.core.backends.openwebui

import com.morphdev.nui.core.NuiJson

import com.morphdev.nui.core.NuiError
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.RequestBody.Companion.toRequestBody

@Serializable
data class FolderData(
    @SerialName("system_prompt")
    val systemPrompt: String? = null,
    val files: JsonArray? = null,
)

@Serializable
data class Folder(
    val id: String,
    val name: String = "Folder",
    @SerialName("parent_id")
    val parentId: String? = null,
    @SerialName("is_expanded")
    val isExpanded: Boolean = false,
    val data: FolderData? = null,
    @SerialName("created_at")
    val createdAt: Long = 0,
    @SerialName("updated_at")
    val updatedAt: Long = 0,
    /** Server-computed unread chat count, including nested folders. */
    @SerialName("unread_count")
    val unreadCount: Int = 0,
)

suspend fun OpenWebUIClient.listFolders(): List<Folder> {
    val root = executeJsonElement(request("/api/v1/folders/").get().build())
    val array = root as? JsonArray
        ?: (root as? JsonObject)?.get("data") as? JsonArray
        ?: JsonArray(emptyList())
    return array.mapNotNull { item ->
        runCatching { decodeFolder(item) }.getOrNull()
    }.sortedBy { it.name.lowercase() }
}

suspend fun OpenWebUIClient.folder(id: String): Folder {
    val root = executeJson(request("/api/v1/folders/${encodePathSegment(id)}").get().build())
    return decodeFolder(root)
}

suspend fun OpenWebUIClient.createFolder(name: String): Folder {
    val trimmed = name.trim()
    if (trimmed.isEmpty()) throw NuiError.InvalidConfiguration("Enter a folder name.")
    val root = executeJson(
        request("/api/v1/folders/")
            .post(nameBody(trimmed).toString().toRequestBody(JSON_MEDIA))
            .build(),
    )
    return decodeFolder(root)
}

suspend fun OpenWebUIClient.renameFolder(id: String, name: String): Folder {
    val trimmed = name.trim()
    if (trimmed.isEmpty()) throw NuiError.InvalidConfiguration("Enter a folder name.")
    val root = executeJson(
        request("/api/v1/folders/${encodePathSegment(id)}/update")
            .post(nameBody(trimmed).toString().toRequestBody(JSON_MEDIA))
            .build(),
    )
    return decodeFolder(root)
}

suspend fun OpenWebUIClient.updateFolderData(
    id: String,
    systemPrompt: String?,
    files: JsonArray?,
): Folder {
    val body = buildJsonObject {
        put(
            "data",
            buildJsonObject {
                if (systemPrompt.isNullOrBlank()) {
                    put("system_prompt", JsonNull)
                } else {
                    put("system_prompt", systemPrompt.trim())
                }
                if (files != null) put("files", files) else put("files", JsonNull)
            },
        )
    }
    val root = executeJson(
        request("/api/v1/folders/${encodePathSegment(id)}/update")
            .post(body.toString().toRequestBody(JSON_MEDIA))
            .build(),
    )
    return decodeFolder(root)
}

@Serializable
data class Channel(
    val id: String,
    val name: String = "Channel",
    val type: String? = null,
)

suspend fun OpenWebUIClient.listChannels(): List<Channel> {
    val root = executeJsonElement(request("/api/v1/channels/").get().build())
    val array = root as? JsonArray
        ?: (root as? JsonObject)?.get("data") as? JsonArray
        ?: JsonArray(emptyList())
    return array.mapNotNull { item ->
        runCatching {
            NuiJson.decodeFromJsonElement(Channel.serializer(), item)
        }.getOrNull()
    }.filter { it.type?.lowercase() != "dm" }
}

suspend fun OpenWebUIClient.deleteFolder(id: String) {    executeUnit(
        request("/api/v1/folders/${encodePathSegment(id)}").delete().build(),
    )
}

suspend fun OpenWebUIClient.assignChat(id: String, folderId: String?) {
    val body = buildJsonObject {
        if (folderId != null) put("folder_id", folderId) else put("folder_id", JsonNull)
    }
    executeJson(
        request("/api/v1/chats/${encodePathSegment(id)}/folder")
            .post(body.toString().toRequestBody(JSON_MEDIA))
            .build(),
    )
}

suspend fun OpenWebUIClient.conversationsInFolder(id: String): List<ConversationSummary> {
    val root = executeJsonElement(
        request("/api/v1/chats/folder/${encodePathSegment(id)}").get().build(),
    )
    val array = root as? JsonArray
        ?: (root as? JsonObject)?.get("data") as? JsonArray
        ?: JsonArray(emptyList())
    return array.mapNotNull { item ->
        val objectValue = item as? JsonObject ?: return@mapNotNull null
        val conversationId = objectValue["id"]?.jsonPrimitive?.contentOrNull
            ?: return@mapNotNull null
        ConversationSummary(
            id = conversationId,
            title = objectValue["title"]?.jsonPrimitive?.contentOrNull ?: "New Chat",
            updatedAt = objectValue["updated_at"]?.jsonPrimitive?.contentOrNull
                ?.toLongOrNull() ?: 0,
            createdAt = objectValue["created_at"]?.jsonPrimitive?.contentOrNull
                ?.toLongOrNull() ?: 0,
            pinned = objectValue["pinned"]?.jsonPrimitive?.contentOrNull?.toBoolean() ?: false,
            folderId = objectValue["folder_id"]?.jsonPrimitive?.contentOrNull ?: id,
            lastReadAt = objectValue["last_read_at"]?.jsonPrimitive?.contentOrNull
                ?.toLongOrNull(),
            active = objectValue["active"]?.jsonPrimitive?.contentOrNull?.toBoolean()
                ?: false,
        )
    }
}

private fun nameBody(name: String): JsonObject = buildJsonObject { put("name", name) }

private fun decodeFolder(root: Any): Folder {
    val objectValue = (root as? JsonObject)?.let { value ->
        (value["folder"] as? JsonObject) ?: value
    } ?: throw NuiError.Decoding("The folder response could not be read.")
    return runCatching {
        NuiJson.decodeFromJsonElement(Folder.serializer(), objectValue)
    }.getOrElse {
        throw NuiError.Decoding("The folder response could not be read.")
    }
}

private val JSON_MEDIA = "application/json".toMediaType()
