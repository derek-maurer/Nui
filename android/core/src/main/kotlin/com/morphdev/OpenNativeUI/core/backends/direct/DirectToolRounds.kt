package com.morphdev.OpenNativeUI.core.backends.direct

import com.morphdev.OpenNativeUI.core.NuiError
import com.morphdev.OpenNativeUI.core.backends.DirectToolCall
import com.morphdev.OpenNativeUI.core.backends.DirectToolDefinition
import com.morphdev.OpenNativeUI.core.backends.DirectToolMessage
import com.morphdev.OpenNativeUI.core.backends.ToolRoundEvent
import com.morphdev.OpenNativeUI.core.backends.ToolRoundProvider
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.job
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.IOException

class OpenAIToolRoundProvider(
    private val client: OpenAICompatibleClient,
) : ToolRoundProvider {
    override fun streamToolRound(
        model: String,
        messages: List<DirectToolMessage>,
        tools: List<DirectToolDefinition>,
    ): Flow<ToolRoundEvent> = client.streamToolRound(model, messages, tools)
}

class OllamaToolRoundProvider(
    private val client: OllamaClient,
) : ToolRoundProvider {
    override fun streamToolRound(
        model: String,
        messages: List<DirectToolMessage>,
        tools: List<DirectToolDefinition>,
    ): Flow<ToolRoundEvent> = client.streamToolRound(model, messages, tools)
}

private fun OpenAICompatibleClient.streamToolRound(
    model: String,
    messages: List<DirectToolMessage>,
    tools: List<DirectToolDefinition>,
): Flow<ToolRoundEvent> = flow {
    val body = buildJsonObject {
        put("model", model)
        put("stream", true)
        put("messages", JsonArray(messages.map { encodeOpenAIMessage(it) }))
        if (tools.isNotEmpty()) {
            put("tools", JsonArray(tools.map { it.openAIJson }))
        }
    }
    val request = request("/chat/completions")
        .post(body.toString().toRequestBody(JSON_MEDIA))
        .build()
    val call = httpClient.newCall(request)
    val job = currentCoroutineContext().job
    val cancellation = job.invokeOnCompletion { call.cancel() }
    try {
        val response = call.execute()
        response.use { streamResponse ->
            if (!streamResponse.isSuccessful) throw httpError(streamResponse)
            val source = streamResponse.body?.source()
                ?: throw NuiError.Decoding("The provider returned no body.")
            val accums = linkedMapOf<Int, Accumulator>()
            var terminal = false
            while (!source.exhausted()) {
                currentCoroutineContext().ensureActive()
                val line = source.readUtf8Line() ?: break
                if (!line.startsWith("data:")) continue
                val payload = line.removePrefix("data:").trim()
                if (payload == "[DONE]") {
                    terminal = true
                    break
                }
                val root = runCatching { Json.parseToJsonElement(payload).jsonObject }
                    .getOrNull() ?: continue
                (root["error"] as? JsonObject)?.get("message")
                    ?.jsonPrimitive?.contentOrNull
                    ?.let { throw NuiError.Remote(it, null) }
                val choice = root["choices"]?.jsonArray?.firstOrNull() as? JsonObject
                val delta = choice?.get("delta") as? JsonObject
                delta?.get("reasoning_content")?.jsonPrimitive?.contentOrNull
                    ?.takeIf { it.isNotEmpty() }
                    ?.let { emit(ToolRoundEvent.Reasoning(it)) }
                delta?.get("content")?.jsonPrimitive?.contentOrNull
                    ?.takeIf { it.isNotEmpty() }
                    ?.let { emit(ToolRoundEvent.Text(it)) }
                for (value in delta?.get("tool_calls")?.jsonArray ?: JsonArray(emptyList())) {
                    val objectValue = value as? JsonObject ?: continue
                    val index = objectValue["index"]?.jsonPrimitive?.contentOrNull
                        ?.toIntOrNull() ?: 0
                    val accumulator = accums.getOrPut(index) { Accumulator() }
                    objectValue["id"]?.jsonPrimitive?.contentOrNull
                        ?.takeIf { it.isNotEmpty() }
                        ?.let { accumulator.id = it }
                    val function = objectValue["function"] as? JsonObject
                    function?.get("name")?.jsonPrimitive?.contentOrNull
                        ?.takeIf { it.isNotEmpty() }
                        ?.let { accumulator.name = it }
                    function?.get("arguments")?.jsonPrimitive?.contentOrNull
                        ?.let { accumulator.arguments.append(it) }
                }
                when (choice?.get("finish_reason")?.jsonPrimitive?.contentOrNull) {
                    "tool_calls" -> {
                        terminal = true
                        emit(ToolRoundEvent.ToolCalls(parseCalls(accums)))
                    }
                    "stop", "length", "content_filter" -> {
                        terminal = true
                        emit(ToolRoundEvent.Completed)
                    }
                }
                if (terminal) break
            }
            if (!terminal && accums.isNotEmpty()) {
                emit(ToolRoundEvent.ToolCalls(parseCalls(accums)))
            } else if (!terminal) {
                emit(ToolRoundEvent.Interrupted("The provider stream ended before completion."))
            }
        }
    } catch (error: CancellationException) {
        throw error
    } catch (error: IOException) {
        if (job.isCancelled) throw CancellationException("The request was cancelled.")
        throw NuiError.Network("The provider could not be reached.")
    } finally {
        cancellation.dispose()
    }
}.flowOn(Dispatchers.IO)

private fun OllamaClient.streamToolRound(
    model: String,
    messages: List<DirectToolMessage>,
    tools: List<DirectToolDefinition>,
): Flow<ToolRoundEvent> = flow {
    val body = buildJsonObject {
        put("model", model)
        put("stream", true)
        put("messages", JsonArray(messages.map { encodeOllamaMessage(it) }))
        if (tools.isNotEmpty()) {
            put("tools", JsonArray(tools.map { it.openAIJson }))
        }
    }
    val request = request("/api/chat")
        .post(body.toString().toRequestBody(JSON_MEDIA))
        .build()
    val call = httpClient.newCall(request)
    val job = currentCoroutineContext().job
    val cancellation = job.invokeOnCompletion { call.cancel() }
    try {
        val response = call.execute()
        response.use { streamResponse ->
            if (!streamResponse.isSuccessful) throw httpError(streamResponse)
            val source = streamResponse.body?.source()
                ?: throw NuiError.Decoding("Ollama returned no body.")
            val calls = mutableListOf<DirectToolCall>()
            var done = false
            while (!source.exhausted()) {
                currentCoroutineContext().ensureActive()
                val line = source.readUtf8Line() ?: break
                if (line.isBlank()) continue
                val root = runCatching { Json.parseToJsonElement(line).jsonObject }
                    .getOrNull() ?: continue
                root["error"]?.jsonPrimitive?.contentOrNull?.let { throw NuiError.Remote(it, null) }
                val message = root["message"] as? JsonObject
                message?.get("thinking")?.jsonPrimitive?.contentOrNull
                    ?.takeIf { it.isNotEmpty() }
                    ?.let { emit(ToolRoundEvent.Reasoning(it)) }
                message?.get("content")?.jsonPrimitive?.contentOrNull
                    ?.takeIf { it.isNotEmpty() }
                    ?.let { emit(ToolRoundEvent.Text(it)) }
                for (value in message?.get("tool_calls")?.jsonArray ?: JsonArray(emptyList())) {
                    val objectValue = value as? JsonObject ?: continue
                    val function = objectValue["function"] as? JsonObject ?: continue
                    val name = function["name"]?.jsonPrimitive?.contentOrNull ?: continue
                    val id = objectValue["id"]?.jsonPrimitive?.contentOrNull
                        ?: "ollama_${calls.size}"
                    calls.add(
                        DirectToolCall(
                            id = id,
                            name = name,
                            arguments = ollamaArguments(function["arguments"]),
                        ),
                    )
                }
                if (root["done"]?.jsonPrimitive?.contentOrNull?.toBoolean() == true) {
                    done = true
                    break
                }
            }
            if (!done) {
                emit(ToolRoundEvent.Interrupted("Ollama ended before the final done frame."))
            } else {
                if (calls.isNotEmpty()) emit(ToolRoundEvent.ToolCalls(calls))
                emit(ToolRoundEvent.Completed)
            }
        }
    } catch (error: CancellationException) {
        throw error
    } catch (error: IOException) {
        if (job.isCancelled) throw CancellationException("The request was cancelled.")
        throw NuiError.Network("Ollama could not be reached.")
    } finally {
        cancellation.dispose()
    }
}.flowOn(Dispatchers.IO)

private class Accumulator {
    var id: String = ""
    var name: String = ""
    val arguments = StringBuilder()
}

private fun parseCalls(accums: Map<Int, Accumulator>): List<DirectToolCall> =
    accums.entries.sortedBy { it.key }.mapNotNull { (index, value) ->
        if (value.name.isEmpty()) return@mapNotNull null
        val raw = value.arguments.toString()
        val args = if (raw.isBlank()) {
            JsonObject(emptyMap())
        } else {
            runCatching { Json.parseToJsonElement(raw) }
                .getOrElse { JsonPrimitive(raw) }
        }
        DirectToolCall(
            id = value.id.ifEmpty { "call_$index" },
            name = value.name,
            arguments = args,
        )
    }

private fun encodeOpenAIMessage(message: DirectToolMessage): JsonObject {
    if (message.role == "assistant" && message.toolCalls.isNotEmpty()) {
        return buildJsonObject {
            put("role", "assistant")
            put("content", message.content)
            put(
                "tool_calls",
                JsonArray(
                    message.toolCalls.map { call ->
                        buildJsonObject {
                            put("id", call.id)
                            put("type", "function")
                            put(
                                "function",
                                buildJsonObject {
                                    put("name", call.name)
                                    put("arguments", call.arguments.toString())
                                },
                            )
                        }
                    },
                ),
            )
        }
    }
    if (message.role == "tool") {
        return buildJsonObject {
            put("role", "tool")
            put("tool_call_id", message.toolCallId ?: "")
            put("content", message.content)
        }
    }
    return buildJsonObject {
        put("role", message.role)
        put(
            "content",
            com.morphdev.OpenNativeUI.core.backends.openAIContent(
                message.content,
                message.imageDataUrls,
            ),
        )
    }
}

private fun encodeOllamaMessage(message: DirectToolMessage): JsonObject {
    if (message.role == "assistant" && message.toolCalls.isNotEmpty()) {
        return buildJsonObject {
            put("role", "assistant")
            put("content", message.content)
            put(
                "tool_calls",
                JsonArray(
                    message.toolCalls.map { call ->
                        buildJsonObject {
                            put("id", call.id)
                            put(
                                "function",
                                buildJsonObject {
                                    put("name", call.name)
                                    put("arguments", call.arguments)
                                },
                            )
                        }
                    },
                ),
            )
        }
    }
    if (message.role == "tool") {
        return buildJsonObject {
            put("role", "tool")
            put("tool_name", message.toolName ?: message.toolCallId ?: "")
            put("content", message.content)
        }
    }
    return buildJsonObject {
        put("role", message.role)
        put("content", message.content)
        if (message.imageDataUrls.isNotEmpty()) {
            putJsonArray("images") {
                message.imageDataUrls.forEach {
                    add(JsonPrimitive(com.morphdev.OpenNativeUI.core.backends.dataUrlBase64(it)))
                }
            }
        }
    }
}

private fun ollamaArguments(value: JsonElement?): JsonElement = when (value) {
    null -> JsonObject(emptyMap())
    is JsonObject -> value
    else -> {
        val text = value.jsonPrimitive.contentOrNull
        if (text == null) {
            JsonPrimitive("")
        } else {
            runCatching { Json.parseToJsonElement(text) }
                .getOrElse { JsonPrimitive(text) }
        }
    }
}

private val JSON_MEDIA = "application/json".toMediaType()
