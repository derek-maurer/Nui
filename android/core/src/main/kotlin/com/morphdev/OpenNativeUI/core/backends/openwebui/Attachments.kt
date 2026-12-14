package com.morphdev.OpenNativeUI.core.backends.openwebui

import com.morphdev.OpenNativeUI.core.NuiError
import kotlinx.coroutines.delay
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonObject
import kotlinx.serialization.json.Json
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.MultipartBody
import okhttp3.RequestBody.Companion.toRequestBody
import java.util.UUID

data class ChatAttachment(
    val id: String = UUID.randomUUID().toString().lowercase(),
    val name: String,
    val mimeType: String,
    val bytes: ByteArray,
) {
    val isImage: Boolean get() = mimeType.startsWith("image/")
}

suspend fun OpenWebUIClient.uploadFile(attachment: ChatAttachment): String {
    val mediaType = attachment.mimeType.toMediaTypeOrNull()
        ?: "application/octet-stream".toMediaTypeOrNull()!!
    val body = MultipartBody.Builder()
        .setType(MultipartBody.FORM)
        .addFormDataPart(
            "file",
            attachment.name,
            attachment.bytes.toRequestBody(mediaType),
        )
        .build()
    val root = executeJson(
        request("/api/v1/files/")
            .post(body)
            .build(),
    )
    return root["id"]?.jsonPrimitive?.contentOrNull
        ?.takeIf { it.isNotEmpty() }
        ?: throw NuiError.Decoding("The uploaded file is missing an identifier.")
}

suspend fun OpenWebUIClient.waitForFileProcessing(
    id: String,
    pollDelayMillis: Long = 1_000,
    attempts: Int = 20,
) {
    repeat(attempts) {
        val root = executeJson(
            request("/api/v1/files/${encodePathSegment(id)}/process/status").get().build(),
        )
        when (root["status"]?.jsonPrimitive?.contentOrNull?.lowercase()) {
            "completed", "ready", "processed" -> return
            "failed", "error" -> throw NuiError.Remote(
                "The file could not be processed.",
                null,
            )
        }
        delay(pollDelayMillis)
    }
    throw NuiError.Timeout("The file did not finish processing.")
}

suspend fun OpenWebUIClient.resolveToolCall(
    chatId: String,
    messageId: String,
    callId: String,
    approve: Boolean,
) {
    val payload = JsonObject(
        mapOf(
            "call_id" to JsonPrimitive(callId),
            "action" to JsonPrimitive(if (approve) "approve" else "reject"),
        ),
    )
    executeJson(
        request(
            "/api/v1/chats/${encodePathSegment(chatId)}/messages/" +
                "${encodePathSegment(messageId)}/resolve",
        )
            .post(payload.toString().toRequestBody(JSON_MEDIA))
            .build(),
    )
}

suspend fun OpenWebUIClient.answerSocketAskUser(
    socket: SocketIOClient,
    acknowledgementId: Int,
    answers: kotlinx.serialization.json.JsonElement,
) {
    socket.acknowledge(
        acknowledgementId,
        JsonObject(
            mapOf(
                "status" to JsonPrimitive("answered"),
                "answers" to answers,
            ),
        ),
    )
}

/** Resolves a modern `ask_user` prompt that pauses the assistant message. */
suspend fun OpenWebUIClient.resolveAskUser(
    chatId: String,
    messageId: String,
    callId: String,
    answers: JsonElement,
    cancelled: Boolean,
) {
    val payload = JsonObject(
        mapOf(
            "call_id" to JsonPrimitive(callId),
            "action" to JsonPrimitive(if (cancelled) "reject" else "answer"),
            "answers" to answers,
        ),
    )
    executeJson(
        request(
            "/api/v1/chats/${encodePathSegment(chatId)}/messages/" +
                "${encodePathSegment(messageId)}/resolve",
        )
            .post(payload.toString().toRequestBody(JSON_MEDIA))
            .build(),
    )
}

private val JSON_MEDIA = "application/json".toMediaTypeOrNull()!!

