package com.morphdev.OpenNativeUI.core.backends.direct

import com.morphdev.OpenNativeUI.core.NuiError
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.job
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.RequestBody.Companion.toRequestBody

private val JSON = "application/json".toMediaType()

data class OllamaModelInfo(
    val id: String,
    val size: Long = 0,
    val vramSize: Long = 0,
    val expiresAt: String? = null,
)

data class OllamaPullProgress(
    val status: String,
    val completed: Long = 0,
    val total: Long = 0,
) {
    val fraction: Double
        get() = if (total > 0) (completed.toDouble() / total).coerceIn(0.0, 1.0) else 0.0
}

suspend fun OllamaClient.listRunningModels(): List<OllamaModelInfo> {
    val response = try {
        withContext(Dispatchers.IO) {
            httpClient.newCall(request("/api/ps").get().build()).execute()
        }
    } catch (error: CancellationException) {
        throw error
    } catch (_: Exception) {
        throw NuiError.Network("Ollama could not be reached.")
    }
    response.use {
        if (!it.isSuccessful) {
            throw NuiError.Remote("Ollama returned ${it.code}.", it.code)
        }
        val text = it.body?.string()
            ?: throw NuiError.Decoding("Ollama returned no body.")
        val root = runCatching { Json.parseToJsonElement(text) as? JsonObject }
            .getOrNull() ?: throw NuiError.Decoding("Ollama's response could not be read.")
        return (root["models"] as? JsonArray)
            ?.mapNotNull(::parseRunningModel)
            .orEmpty()
    }
}

internal fun parseRunningModel(element: kotlinx.serialization.json.JsonElement): OllamaModelInfo? {
    val objectValue = element as? JsonObject ?: return null
    val name = objectValue["name"]?.jsonPrimitive?.contentOrNull
        ?: objectValue["model"]?.jsonPrimitive?.contentOrNull
        ?: return null
    fun long(key: String): Long =
        objectValue[key]?.jsonPrimitive?.contentOrNull?.toLongOrNull() ?: 0
    return OllamaModelInfo(
        id = name,
        size = long("size"),
        vramSize = long("size_vram"),
        expiresAt = objectValue["expires_at"]?.jsonPrimitive?.contentOrNull,
    )
}

fun OllamaClient.pullModel(name: String): Flow<OllamaPullProgress> = flow {
    val model = name.trim()
    if (model.isEmpty()) throw NuiError.InvalidConfiguration("Enter a model name.")
    val body = buildJsonObject {
        put("name", model)
        put("stream", true)
    }
    val request = request("/api/pull")
        .post(body.toString().toRequestBody(JSON))
        .build()
    val call = httpClient.newCall(request)
    val job = currentCoroutineContext().job
    val cancellation = job.invokeOnCompletion { call.cancel() }
    try {
        val response = call.execute()
        response.use {
            if (!it.isSuccessful) throw NuiError.Remote("Ollama returned ${it.code}.", it.code)
            val source = it.body?.source()
                ?: throw NuiError.Decoding("Ollama returned no body.")
            while (!source.exhausted()) {
                currentCoroutineContext().ensureActive()
                val line = source.readUtf8Line() ?: break
                if (line.isBlank()) continue
                val root = runCatching { Json.parseToJsonElement(line) as? JsonObject }
                    .getOrNull() ?: continue
                val error = root["error"]?.jsonPrimitive?.contentOrNull
                if (!error.isNullOrBlank()) throw NuiError.Remote(error, null)
                emit(
                    OllamaPullProgress(
                        status = root["status"]?.jsonPrimitive?.contentOrNull ?: "",
                        completed = root["completed"]?.jsonPrimitive?.contentOrNull
                            ?.toLongOrNull() ?: 0,
                        total = root["total"]?.jsonPrimitive?.contentOrNull
                            ?.toLongOrNull() ?: 0,
                    ),
                )
                if (root["status"]?.jsonPrimitive?.contentOrNull == "success") break
            }
        }
    } catch (error: CancellationException) {
        throw error
    } finally {
        cancellation.dispose()
    }
}.flowOn(Dispatchers.IO)

suspend fun OllamaClient.deleteModel(name: String) {
    val body = buildJsonObject { put("name", name.trim()) }
    val response = try {
        withContext(Dispatchers.IO) {
            httpClient.newCall(
                request("/api/delete")
                    .delete(body.toString().toRequestBody(JSON))
                    .build(),
            ).execute()
        }
    } catch (error: CancellationException) {
        throw error
    } catch (_: Exception) {
        throw NuiError.Network("Ollama could not be reached.")
    }
    response.use {
        if (!it.isSuccessful) throw NuiError.Remote("Ollama returned ${it.code}.", it.code)
    }
}
