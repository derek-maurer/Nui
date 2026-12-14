package com.morphdev.OpenNativeUI.core.backends.openwebui

import com.morphdev.OpenNativeUI.core.NuiError
import kotlinx.coroutines.CancellationException
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.MultipartBody
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.IOException
import java.util.Base64

private val JSON_MEDIA = "application/json".toMediaType()

data class ServerVoice(
    val id: String,
    val name: String,
)

data class ServerSpeechAudio(
    val data: ByteArray,
    val mimeType: String,
) {
    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is ServerSpeechAudio) return false
        return data.contentEquals(other.data) && mimeType == other.mimeType
    }

    override fun hashCode(): Int = 31 * data.contentHashCode() + mimeType.hashCode()
}

/** Open WebUI server speech endpoints with 30-second bounds. */
suspend fun OpenWebUIClient.listServerVoices(): List<ServerVoice> {
    val element = executeJsonElement(request("/api/v1/audio/voices").get().build())
    val rows = when (element) {
        is JsonArray -> element
        is JsonObject -> element["voices"]?.jsonArray ?: JsonArray(emptyList())
        else -> JsonArray(emptyList())
    }
    return rows.mapNotNull { row ->
        when (row) {
            is JsonPrimitive -> row.contentOrNull
                ?.trim()
                ?.takeIf { it.isNotEmpty() }
                ?.let { ServerVoice(id = it, name = it) }
            is JsonObject -> {
                val id = row["id"]?.jsonPrimitive?.contentOrNull
                    ?: row["voice"]?.jsonPrimitive?.contentOrNull
                    ?: row["value"]?.jsonPrimitive?.contentOrNull
                id?.takeIf { it.isNotEmpty() }?.let {
                    ServerVoice(
                        id = it,
                        name = row["name"]?.jsonPrimitive?.contentOrNull
                            ?: row["label"]?.jsonPrimitive?.contentOrNull
                            ?: it,
                    )
                }
            }
            else -> null
        }
    }
}

suspend fun OpenWebUIClient.synthesizeSpeech(
    input: String,
    voice: String? = null,
    speed: Double? = null,
): ServerSpeechAudio {
    val trimmed = input.trim()
    if (trimmed.isEmpty()) {
        throw NuiError.InvalidConfiguration("There is no text to read aloud.")
    }
    return try {
        requestSpeech(trimmed, voice, speed)
    } catch (error: NuiError) {
        val code = error.code
        if ((code == 400 || code == 422) && speed != null && kotlin.math.abs(speed - 1.0) > 0.0001) {
            requestSpeech(trimmed, voice, null)
        } else {
            throw error
        }
    }
}

suspend fun OpenWebUIClient.transcribeSpeech(
    audio: ByteArray,
    filename: String = "utterance.m4a",
    mimeType: String = "audio/mp4",
    language: String? = null,
): String {
    if (audio.isEmpty()) {
        throw NuiError.InvalidConfiguration("There is no audio to transcribe.")
    }
    val safeName = filename.replace("\"", "")
    val body = MultipartBody.Builder()
        .setType(MultipartBody.FORM)
        .addFormDataPart(
            "file",
            safeName,
            audio.toRequestBody(mimeType.toMediaType()),
        )
        .apply {
            if (!language.isNullOrBlank()) {
                addFormDataPart("language", language)
            }
        }
        .build()
    val root = executeJson(
        request("/api/v1/audio/transcriptions")
            .post(body)
            .build(),
    )
    val text = root["text"]?.jsonPrimitive?.contentOrNull
        ?: throw NuiError.Decoding("The transcription response did not include text.")
    return text.trim()
}

private suspend fun OpenWebUIClient.requestSpeech(
    input: String,
    voice: String?,
    speed: Double?,
): ServerSpeechAudio {
    val payload = buildJsonObject {
        put("input", input)
        if (!voice.isNullOrEmpty()) put("voice", voice)
        if (speed != null && kotlin.math.abs(speed - 1.0) > 0.0001) put("speed", speed)
    }
    val response = executeAudio(
        request("/api/v1/audio/speech")
            .header("Accept", "audio/*, application/json")
            .post(payload.toString().toRequestBody(JSON_MEDIA))
            .build(),
    )
    val mime = response.mimeType
    if (mime.lowercase().startsWith("audio/")) {
        return ServerSpeechAudio(response.data, mime)
    }
    val root = try {
        kotlinx.serialization.json.Json.parseToJsonElement(
            response.data.toString(Charsets.UTF_8),
        ).jsonObject
    } catch (_: Exception) {
        throw NuiError.Decoding("The server returned invalid speech audio.")
    }
    val encoded = root["audio"]?.jsonPrimitive?.contentOrNull
        ?: root["audio_base64"]?.jsonPrimitive?.contentOrNull
        ?: root["data"]?.jsonPrimitive?.contentOrNull
    if (encoded.isNullOrEmpty()) {
        throw NuiError.Decoding("The server did not return speech audio.")
    }
    val data = decodeAudio(encoded)
        ?: throw NuiError.Decoding("The server returned invalid speech audio.")
    return ServerSpeechAudio(
        data = data,
        mimeType = root["mime_type"]?.jsonPrimitive?.contentOrNull
            ?: root["type"]?.jsonPrimitive?.contentOrNull
            ?: mime,
    )
}

private data class AudioHttpResult(val data: ByteArray, val mimeType: String)

private suspend fun OpenWebUIClient.executeAudio(request: Request): AudioHttpResult {
    val response = try {
        withIo { audioHttpClient().newCall(request).execute() }
    } catch (error: CancellationException) {
        throw error
    } catch (_: IOException) {
        throw NuiError.Network("The server could not be reached.")
    }
    response.use {
        if (!it.isSuccessful) throw httpError(it)
        val data = it.body?.bytes()
            ?: throw NuiError.Decoding("The server returned no body.")
        return AudioHttpResult(
            data = data,
            mimeType = it.header("Content-Type") ?: "audio/mpeg",
        )
    }
}

private fun decodeAudio(value: String): ByteArray? {
    val comma = value.indexOf(',')
    if (comma >= 0 && value.substring(0, comma).lowercase().contains("base64")) {
        return runCatching { Base64.getDecoder().decode(value.substring(comma + 1)) }.getOrNull()
    }
    return runCatching { Base64.getDecoder().decode(value) }.getOrNull()
}
