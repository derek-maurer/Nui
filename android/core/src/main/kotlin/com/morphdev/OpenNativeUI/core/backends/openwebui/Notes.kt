package com.morphdev.OpenNativeUI.core.backends.openwebui

import com.morphdev.OpenNativeUI.core.NuiError
import com.morphdev.OpenNativeUI.core.NuiJson
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.RequestBody.Companion.toRequestBody

@Serializable
data class NoteContent(
    val json: JsonElement? = null,
    val html: String? = "",
    val md: String? = null,
)

@Serializable
data class NoteData(
    val content: NoteContent? = null,
    val files: JsonArray? = null,
    val versions: JsonArray? = null,
)

@Serializable
data class Note(
    val id: String,
    val title: String = "Untitled",
    val data: NoteData? = null,
    @SerialName("user_id")
    val userId: String? = null,
    @SerialName("is_pinned")
    val isPinned: Boolean = false,
    @SerialName("created_at")
    val createdAt: Long = 0,
    @SerialName("updated_at")
    val updatedAt: Long = 0,
) {
    val markdown: String get() = data?.content?.md.orEmpty()
}

data class NoteDraft(
    val id: String,
    val title: String,
    val markdown: String,
)

/** Debounced autosave; only the latest draft survives. */
class NoteAutosave(
    private val scope: CoroutineScope,
    private val delayMillis: Long = 600,
    private val save: suspend (NoteDraft) -> Unit,
) {
    private var job: Job? = null

    fun schedule(draft: NoteDraft) {
        job?.cancel()
        job = scope.launch {
            delay(delayMillis)
            save(draft)
        }
    }

    fun cancel() {
        job?.cancel()
        job = null
    }
}

suspend fun OpenWebUIClient.listNotes(): List<Note> {
    val root = executeJsonElement(request("/api/v1/notes/").get().build())
    return parseNotes(root).sortedByDescending { it.updatedAt }
}

suspend fun OpenWebUIClient.listPinnedNotes(): List<Note> {
    val root = executeJsonElement(request("/api/v1/notes/pinned").get().build())
    return parseNotes(root)
}

suspend fun OpenWebUIClient.note(id: String): Note {
    val root = executeJson(
        request("/api/v1/notes/${encodePathSegment(id)}").get().build(),
    )
    return decodeNote(root)
}

suspend fun OpenWebUIClient.createNote(
    title: String = "Untitled",
    markdown: String = "",
): Note {
    val root = executeJson(
        request("/api/v1/notes/create")
            .post(noteBody(title, markdown).toString().toRequestBody(JSON_MEDIA))
            .build(),
    )
    return decodeNote(root)
}

suspend fun OpenWebUIClient.updateNote(
    id: String,
    title: String,
    markdown: String,
): Note {
    val root = executeJson(
        request("/api/v1/notes/${encodePathSegment(id)}/update")
            .post(noteBody(title, markdown).toString().toRequestBody(JSON_MEDIA))
            .build(),
    )
    return decodeNote(root)
}

suspend fun OpenWebUIClient.deleteNote(id: String) {
    executeUnit(
        request("/api/v1/notes/${encodePathSegment(id)}/delete")
            .delete()
            .build(),
    )
}

suspend fun OpenWebUIClient.toggleNotePin(id: String): Note {
    val root = executeJson(
        request("/api/v1/notes/${encodePathSegment(id)}/pin")
            .post("{}".toRequestBody(JSON_MEDIA))
            .build(),
    )
    return decodeNote(root)
}

private fun noteBody(title: String, markdown: String): JsonObject = buildJsonObject {
    put("title", title.ifBlank { "Untitled" })
    put(
        "data",
        buildJsonObject {
            put(
                "content",
                buildJsonObject {
                    put("json", JsonNull)
                    put("html", "")
                    put("md", markdown)
                },
            )
        },
    )
}

private fun parseNotes(root: JsonElement): List<Note> {
    val array = root as? JsonArray
        ?: (root as? JsonObject)?.get("data") as? JsonArray
        ?: JsonArray(emptyList())
    return array.mapNotNull { item ->
        runCatching { decodeNote(item) }.getOrNull()
    }
}

private fun decodeNote(root: JsonElement): Note {
    val objectValue = (root as? JsonObject)?.let { objectValue ->
        (objectValue["note"] as? JsonObject) ?: objectValue
    } ?: throw NuiError.Decoding("The note response could not be read.")
    return runCatching {
        NuiJson.decodeFromJsonElement(Note.serializer(), objectValue)
    }.getOrElse {
        throw NuiError.Decoding("The note response could not be read.")
    }
}

private val JSON_MEDIA = "application/json".toMediaType()
