package com.morphdev.nui.core.backends.openwebui

import com.morphdev.nui.core.NuiError
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.transform
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.RequestBody.Companion.toRequestBody
import java.util.UUID

data class SocketAskUserOption(
    val label: String,
    val description: String = "",
)

data class SocketAskUserQuestion(
    val id: String,
    val header: String = "",
    val question: String = "",
    val options: List<SocketAskUserOption> = emptyList(),
)

data class SocketAskUser(
    val questions: List<SocketAskUserQuestion>,
    val allowOther: Boolean = true,
    val acknowledgementId: Int? = null,
    val messageId: String? = null,
    val callId: String? = null,
)

data class SocketToolApproval(
    val callId: String,
    val name: String,
    val arguments: String,
)

data class SocketStatus(
    val action: String? = null,
    val description: String = "",
    val done: Boolean = false,
    val error: Boolean = false,
    val hidden: Boolean = false,
    val query: String? = null,
    val queries: List<String> = emptyList(),
    val urls: List<String> = emptyList(),
    val itemCount: Int? = null,
    val count: Int? = null,
)

internal fun parseSocketStatus(inner: JsonObject): SocketStatus = SocketStatus(
    action = inner["action"]?.jsonPrimitive?.contentOrNull,
    description = inner["description"]?.jsonPrimitive?.contentOrNull.orEmpty(),
    done = inner["done"]?.jsonPrimitive?.booleanOrNull ?: false,
    error = inner["error"]?.jsonPrimitive?.booleanOrNull ?: false,
    hidden = inner["hidden"]?.jsonPrimitive?.booleanOrNull ?: false,
    query = inner["query"]?.jsonPrimitive?.contentOrNull,
    queries = (inner["queries"] as? JsonArray)
        ?.mapNotNull { it.jsonPrimitive.contentOrNull } ?: emptyList(),
    urls = (inner["urls"] as? JsonArray)
        ?.mapNotNull { it.jsonPrimitive.contentOrNull } ?: emptyList(),
    itemCount = (inner["items"] as? JsonArray)?.size,
    count = inner["count"]?.jsonPrimitive?.intOrNull,
)

/** Message-meta key carrying the assistant turn's status rows across reloads. */
internal const val NuiStatusHistoryKey = "nuiStatusHistory"

internal fun parseStatusHistory(raw: JsonObject?): List<SocketStatus> {
    val meta = raw?.get("meta") as? JsonObject
    val rows = (meta?.get(NuiStatusHistoryKey) as? JsonArray)
        ?: (raw?.get("statusHistory") as? JsonArray)
        ?: (raw?.get("status_history") as? JsonArray)
        ?: return emptyList()
    return rows.mapNotNull { row ->
        val objectValue = row as? JsonObject ?: return@mapNotNull null
        val text = objectValue["description"]?.jsonPrimitive?.contentOrNull
            ?: objectValue["text"]?.jsonPrimitive?.contentOrNull
            ?: return@mapNotNull null
        SocketStatus(
            action = objectValue["action"]?.jsonPrimitive?.contentOrNull,
            description = text,
            done = objectValue["done"]?.jsonPrimitive?.booleanOrNull ?: true,
            error = objectValue["error"]?.jsonPrimitive?.booleanOrNull ?: false,
            hidden = objectValue["hidden"]?.jsonPrimitive?.booleanOrNull ?: false,
        )
    }
}

private fun statusHistoryJson(history: List<SocketStatus>): JsonArray = buildJsonArray {
    history.forEach { status ->
        add(
            buildJsonObject {
                put("action", status.action)
                put("description", status.description)
                put("done", status.done)
                put("error", status.error)
                put("hidden", status.hidden)
            },
        )
    }
}

/**
 * Serializes AskUser selections into the acknowledgement payload: one option or
 * free-text answer per question, or an empty object when cancelled.
 */
fun buildAskUserAnswers(
    prompt: SocketAskUser,
    selections: Map<String, SocketAskUserOption>,
    others: Map<String, String> = emptyMap(),
    cancelled: Boolean = false,
): JsonObject {
    if (cancelled) return JsonObject(emptyMap())
    return buildJsonObject {
        prompt.questions.forEach { question ->
            val selected = selections[question.id]
            val other = others[question.id]?.trim().orEmpty()
            if (selected != null) {
                put(
                    question.id,
                    buildJsonObject {
                        put("type", "option")
                        put("option_index", question.options.indexOf(selected))
                        put("label", selected.label)
                        put("description", selected.description)
                    },
                )
            } else if (other.isNotEmpty()) {
                put(
                    question.id,
                    buildJsonObject {
                        put("type", "other")
                        put("text", other)
                    },
                )
            }
        }
    }
}

sealed interface SocketTurnEvent {
    data class Replace(val content: String) : SocketTurnEvent
    data class Text(val delta: String) : SocketTurnEvent
    data class Reasoning(val delta: String) : SocketTurnEvent
    data class Sources(val payload: JsonElement) : SocketTurnEvent
    data class Status(val status: SocketStatus) : SocketTurnEvent
    data class AskUser(val prompt: SocketAskUser) : SocketTurnEvent
    data class Approval(val approval: SocketToolApproval) : SocketTurnEvent
    data object Completed : SocketTurnEvent
    data object Cancelled : SocketTurnEvent
    data class Error(val message: String) : SocketTurnEvent
}

data class SocketTurn(
    val socket: SocketIOClient,
    val events: Flow<SocketTurnEvent>,
)

suspend fun OpenWebUIClient.startSocketTurn(
    chatId: String,
    assistantId: String,
    parentId: String?,
    userMessage: ChatMessage,
    model: String,
    messages: List<ChatMessage>,
    features: Map<String, Boolean> = emptyMap(),
    toolIds: List<String> = emptyList(),
    params: JsonObject = buildJsonObject { },
): SocketTurn {
    val bearer = ensureFreshToken()
    val socket = socketFactory(baseUrl, bearer, headers)
    try {
        socket.connect()
    } catch (error: Throwable) {
        socket.close()
        throw error
    }
    val sessionId = socket.sessionId?.takeIf { it.isNotEmpty() }
    if (sessionId == null) {
        socket.close()
        throw NuiError.Decoding("The Socket.IO session identifier is missing.")
    }

    val now = System.currentTimeMillis() / 1_000
    val body = buildJsonObject {
        put("model", model)
        put("stream", true)
        put("chat_id", chatId)
        put("id", assistantId)
        put("session_id", sessionId)
        if (parentId != null) put("parent_id", parentId) else put("parent_id", JsonNull)
        putJsonArray("messages") {
            messages.forEach { message ->
                add(
                    buildJsonObject {
                        put("role", message.role)
                        put(
                            "content",
                            com.morphdev.nui.core.backends.openAIContent(
                                message.content,
                                message.imageDataUrls,
                            ),
                        )
                    },
                )
            }
        }
        if (features.isNotEmpty()) {
            put(
                "features",
                buildJsonObject {
                    features.forEach { (key, value) -> put(key, value) }
                },
            )
        }
        if (toolIds.isNotEmpty()) {
            putJsonArray("tool_ids") { toolIds.forEach { add(JsonPrimitive(it)) } }
        }
        if (params.isNotEmpty()) {
            put("params", params)
        }
        if (userMessage.files.isNotEmpty()) {
            putJsonArray("files") {
                userMessage.files.forEach { serverId ->
                    add(
                        buildJsonObject {
                            put("type", "file")
                            put("id", serverId)
                        },
                    )
                }
            }
        }
        put(
            "user_message",
            buildJsonObject {
                put("id", userMessage.id)
                if (userMessage.parentId != null) {
                    put("parentId", userMessage.parentId)
                } else {
                    put("parentId", JsonNull)
                }
                putJsonArray("childrenIds") {}
                put("role", "user")
                put("content", userMessage.content)
                put(
                    "timestamp",
                    userMessage.timestamp.takeIf { it > 0 } ?: now,
                )
                putJsonArray("models") { add(JsonPrimitive(model)) }
            },
        )
    }

    try {
        executeJson(
            request("/api/chat/completions")
                .post(body.toString().toRequestBody("application/json".toMediaType()))
                .build(),
        )
    } catch (error: Throwable) {
        socket.close()
        throw error
    }

    val reducer = SocketTurnReducer()
    val events = socket.events.transform { event ->
        if (event !is SocketIOEvent.Event) return@transform
        val payload = event.payload as? JsonObject ?: return@transform
        val eventChatId = payload["chat_id"]?.jsonPrimitive?.contentOrNull
        if (eventChatId != null && eventChatId != chatId) return@transform
        val eventMessageId = payload["message_id"]?.jsonPrimitive?.contentOrNull
        if (eventMessageId != null && eventMessageId != assistantId) return@transform
        reducer.reduce(payload, event.acknowledgementId).forEach { emit(it) }
    }
    return SocketTurn(socket, events)
}

suspend fun OpenWebUIClient.stopChatTask(chatId: String) {
    executeJson(
        request("/api/tasks/chat/${encodePathSegment(chatId)}/stop")
            .post("{}".toRequestBody("application/json".toMediaType()))
            .build(),
    )
}

suspend fun OpenWebUIClient.saveChat(
    conversationId: String?,
    title: String,
    model: String,
    messages: List<ChatMessage>,
): String {
    val id = conversationId ?: UUID.randomUUID().toString().lowercase()
    val now = System.currentTimeMillis() / 1_000
    val entries = mutableListOf<JsonObject>()
    val history = linkedMapOf<String, JsonElement>()
    var previousId: String? = null
    var lastUserId: String? = null

    for (message in messages) {
        val derivedParent = if (message.role == "assistant") {
            lastUserId ?: previousId
        } else {
            previousId
        }
        val parent = message.parentId ?: derivedParent
        val entry = buildJsonObject {
            put("id", message.id)
            if (parent != null) put("parentId", parent) else put("parentId", JsonNull)
            putJsonArray("childrenIds") {}
            put("role", message.role)
            put("content", message.content)
            put(
                "timestamp",
                message.timestamp.takeIf { it > 0 } ?: now,
            )
            if (message.role == "user") {
                putJsonArray("models") { add(JsonPrimitive(model)) }
                if (message.files.isNotEmpty()) {
                    putJsonArray("files") {
                        message.files.forEach { serverId ->
                            add(
                                buildJsonObject {
                                    put("type", "file")
                                    put("id", serverId)
                                },
                            )
                        }
                    }
                }
            }
            val meta = message.meta?.toMutableMap() ?: mutableMapOf()
            if (message.statusHistory.isNotEmpty()) {
                meta[NuiStatusHistoryKey] = statusHistoryJson(message.statusHistory)
            }
            if (meta.isNotEmpty()) put("meta", JsonObject(meta))
            if (message.role == "assistant") {
                put("model", message.model ?: model)
                put("modelName", message.model ?: model)
                put("modelIdx", 0)
                put("done", true)
                message.reasoning?.takeIf { it.isNotBlank() }?.let {
                    put("reasoning", it)
                }
                message.sources?.let { put("sources", it) }
            }
        }
        entries.add(entry)
        history[message.id] = entry
        previousId = message.id
        if (message.role == "user") lastUserId = message.id
    }

    val withChildren = entries.map { entry ->
        val entryId = entry["id"]?.jsonPrimitive?.contentOrNull ?: return@map entry
        val parentId = entry["parentId"]?.jsonPrimitive?.contentOrNull
        if (parentId == null) return@map entry
        val parent = history[parentId] as? JsonObject ?: return@map entry
        val children = (parent["childrenIds"] as? JsonArray)?.toMutableList()
            ?: mutableListOf()
        children.add(JsonPrimitive(entryId))
        history[parentId] = buildJsonObject {
            parent.forEach { (key, value) -> put(key, value) }
            put("childrenIds", JsonArray(children))
        }
        entry
    }
    withChildren.forEach { entry ->
        val entryId = entry["id"]?.jsonPrimitive?.contentOrNull ?: return@forEach
        history[entryId] = entry
    }

    val chat = buildJsonObject {
        put("id", id)
        put("title", title)
        putJsonArray("models") { add(JsonPrimitive(model)) }
        put(
            "history",
            buildJsonObject {
                put("messages", JsonObject(history))
                put("currentId", entries.lastOrNull()?.get("id") ?: JsonNull)
            },
        )
        put("messages", JsonArray(entries))
        put("params", buildJsonObject {})
        putJsonArray("tags") {}
        put("timestamp", now)
    }
    val payload = buildJsonObject { put("chat", chat) }
    val path = if (conversationId == null) {
        "/api/v1/chats/new"
    } else {
        "/api/v1/chats/${encodePathSegment(id)}"
    }
    val response = executeJson(
        request(path)
            .post(payload.toString().toRequestBody("application/json".toMediaType()))
            .build(),
    )
    // Open WebUI may assign its own chat ID; always return the server identity.
    return response["id"]?.jsonPrimitive?.contentOrNull
        ?: (response["chat"] as? JsonObject)?.get("id")?.jsonPrimitive?.contentOrNull
        ?: id
}

suspend fun OpenWebUIClient.loadChat(chatId: String): ChatSnapshot {
    val root = executeJson(
        request("/api/v1/chats/${encodePathSegment(chatId)}").get().build(),
    )
    // 0.13 wraps the detail in `chat`; older builds return it at the top level.
    val chat = (root["chat"] as? JsonObject) ?: root
    val history = chat["history"] as? JsonObject
    val rawMessages = history?.get("messages") as? JsonObject
    val currentId = history?.get("currentId")?.jsonPrimitive?.contentOrNull

    val messages = mutableListOf<ChatMessage>()
    if (rawMessages != null) {
        // Walk the current branch from `currentId` back through parent links so
        // regenerated/edited siblings do not leak into the transcript.
        val seen = mutableSetOf<String>()
        var cursor = currentId
        while (cursor != null) {
            val raw = rawMessages[cursor] as? JsonObject ?: break
            if (!seen.add(cursor)) {
                throw NuiError.Decoding("The conversation history contains a cycle.")
            }
            messages.add(mapMessage(cursor, raw, messages.size.toLong()))
            cursor = raw["parentId"]?.jsonPrimitive?.contentOrNull
                ?: raw["parent_id"]?.jsonPrimitive?.contentOrNull
        }
        messages.reverse()
        if (messages.isEmpty()) {
            messages.addAll(
                rawMessages.entries.mapNotNull { (id, element) ->
                    (element as? JsonObject)?.let { mapMessage(id, it, 0) }
                }.sortedBy { it.timestamp },
            )
        }
    } else {
        val rows = (root["messages"] as? JsonArray)
            ?: (chat["messages"] as? JsonArray)
            ?: JsonArray(emptyList())
        rows.forEachIndexed { index, element ->
            (element as? JsonObject)?.let { messages.add(mapMessage("$index", it, index.toLong())) }
        }
    }

    return ChatSnapshot(
        conversationId = root["id"]?.jsonPrimitive?.contentOrNull ?: chatId,
        title = root["title"]?.jsonPrimitive?.contentOrNull
            ?: chat["title"]?.jsonPrimitive?.contentOrNull
            ?: "Chat",
        models = (chat["models"] as? JsonArray)?.mapNotNull {
            it.jsonPrimitive.contentOrNull
        } ?: emptyList(),
        messages = messages,
    )
}

private fun mapMessage(id: String, raw: JsonObject, fallbackTimestamp: Long): ChatMessage {
    val errorMessage = (raw["error"] as? JsonPrimitive)?.contentOrNull
        ?: ((raw["error"] as? JsonObject)?.get("content") as? JsonPrimitive)?.contentOrNull
    val attachments = (raw["files"] as? JsonArray)?.mapNotNull { file ->
        val objectValue = file as? JsonObject ?: return@mapNotNull null
        val fileId = objectValue["id"]?.jsonPrimitive?.contentOrNull ?: return@mapNotNull null
        MessageAttachment(
            id = fileId,
            name = objectValue["name"]?.jsonPrimitive?.contentOrNull
                ?: objectValue["filename"]?.jsonPrimitive?.contentOrNull
                ?: fileId,
            mimeType = objectValue["content_type"]?.jsonPrimitive?.contentOrNull
                ?: objectValue["mimeType"]?.jsonPrimitive?.contentOrNull
                ?: "application/octet-stream",
            url = objectValue["url"]?.jsonPrimitive?.contentOrNull,
            type = objectValue["type"]?.jsonPrimitive?.contentOrNull,
        )
    } ?: emptyList()
    return ChatMessage(
        id = id,
        role = raw["role"]?.jsonPrimitive?.contentOrNull ?: "assistant",
        content = extractContent(raw),
        parentId = raw["parentId"]?.jsonPrimitive?.contentOrNull
            ?: raw["parent_id"]?.jsonPrimitive?.contentOrNull,
        timestamp = raw["timestamp"]?.jsonPrimitive?.contentOrNull
            ?.toLongOrNull() ?: fallbackTimestamp,
        model = raw["model"]?.jsonPrimitive?.contentOrNull,
        reasoning = extractReasoning(raw),
        done = if (errorMessage != null) {
            true
        } else {
            raw["done"]?.jsonPrimitive?.contentOrNull?.toBoolean() ?: true
        },
        files = attachments.map { it.id },
        attachmentNames = attachments.map { it.name },
        attachments = attachments,
        meta = raw["meta"] as? JsonObject,
        sources = raw["sources"],
        statusHistory = parseStatusHistory(raw),
    )
}

private fun extractContent(raw: JsonObject): String {
    (raw["content"] as? JsonPrimitive)?.contentOrNull?.let { return it }
    val output = raw["output"] as? JsonArray ?: return ""
    return output.mapNotNull { item ->
        val objectValue = item as? JsonObject ?: return@mapNotNull null
        if (objectValue["type"]?.jsonPrimitive?.contentOrNull != "message") {
            return@mapNotNull null
        }
        (objectValue["content"] as? JsonArray)
            ?.mapNotNull { part ->
                ((part as? JsonObject)?.get("text") as? JsonPrimitive)?.contentOrNull
            }
            ?.joinToString("")
    }.joinToString("")
}

/**
 * Open WebUI persists reasoning either as a top-level string (older builds and
 * our own `saveChat` payload) or as an `output` item of type `reasoning` in the
 * current output-items shape. Without the latter, reopening a chat drops its
 * reasoning block.
 */
private fun extractReasoning(raw: JsonObject): String? {
    (raw["reasoning"] as? JsonPrimitive)?.contentOrNull
        ?.takeIf { it.isNotBlank() }
        ?.let { return it }
    (raw["reasoning_content"] as? JsonPrimitive)?.contentOrNull
        ?.takeIf { it.isNotBlank() }
        ?.let { return it }

    val output = raw["output"] as? JsonArray ?: return null
    val content = output.mapNotNull { item ->
        val objectValue = item as? JsonObject ?: return@mapNotNull null
        if (objectValue["type"]?.jsonPrimitive?.contentOrNull != "reasoning") {
            return@mapNotNull null
        }
        when (val value = objectValue["content"]) {
            is JsonPrimitive -> value.contentOrNull
            is JsonArray -> value.mapNotNull { part ->
                ((part as? JsonObject)?.get("text") as? JsonPrimitive)?.contentOrNull
            }.joinToString("")
            else -> null
        }
    }.joinToString("")
    if (content.isNotBlank()) return content

    val summary = output.mapNotNull { item ->
        val objectValue = item as? JsonObject ?: return@mapNotNull null
        if (objectValue["type"]?.jsonPrimitive?.contentOrNull != "reasoning") {
            return@mapNotNull null
        }
        (objectValue["summary"] as? JsonArray)
            ?.mapNotNull { part ->
                ((part as? JsonObject)?.get("text") as? JsonPrimitive)?.contentOrNull
            }
            ?.joinToString("")
    }.joinToString("")
    return summary.ifBlank { null }
}

suspend fun OpenWebUIClient.listConversations(page: Int = 1): List<ConversationSummary> {
    // Open WebUI pages the chat list 60 at a time; `limit`/`skip` are ignored.
    val safePage = page.coerceAtLeast(1)
    val root = executeJsonElement(
        request("/api/v1/chats/?page=$safePage&include_folders=true").get().build(),
    )
    val rows = when (root) {
        is JsonArray -> root
        is JsonObject -> root["data"]?.jsonArray ?: JsonArray(emptyList())
        else -> JsonArray(emptyList())
    }
    return rows.mapNotNull { element ->
        val objectValue = element as? JsonObject ?: return@mapNotNull null
        val id = objectValue["id"]?.jsonPrimitive?.contentOrNull ?: return@mapNotNull null
        ConversationSummary(
            id = id,
            title = objectValue["title"]?.jsonPrimitive?.contentOrNull ?: "Chat",
            updatedAt = objectValue["updated_at"]?.jsonPrimitive?.contentOrNull
                ?.toLongOrNull() ?: 0,
            createdAt = objectValue["created_at"]?.jsonPrimitive?.contentOrNull
                ?.toLongOrNull() ?: 0,
            pinned = objectValue["pinned"]?.jsonPrimitive?.contentOrNull?.toBoolean() ?: false,
            archived = objectValue["archived"]?.jsonPrimitive?.contentOrNull?.toBoolean() ?: false,
            folderId = objectValue["folder_id"]?.jsonPrimitive?.contentOrNull,
            lastReadAt = objectValue["last_read_at"]?.jsonPrimitive?.contentOrNull
                ?.toLongOrNull(),
            active = objectValue["active"]?.jsonPrimitive?.contentOrNull?.toBoolean()
                ?: false,
        )
    }
}

suspend fun OpenWebUIClient.listArchivedConversations(): List<ConversationSummary> {
    val root = executeJsonElement(request("/api/v1/chats/archived").get().build())
    val rows = when (root) {
        is JsonArray -> root
        is JsonObject -> root["data"]?.jsonArray ?: JsonArray(emptyList())
        else -> JsonArray(emptyList())
    }
    return rows.mapNotNull { element ->
        val objectValue = element as? JsonObject ?: return@mapNotNull null
        val id = objectValue["id"]?.jsonPrimitive?.contentOrNull ?: return@mapNotNull null
        ConversationSummary(
            id = id,
            title = objectValue["title"]?.jsonPrimitive?.contentOrNull ?: "Chat",
            updatedAt = objectValue["updated_at"]?.jsonPrimitive?.contentOrNull
                ?.toLongOrNull() ?: 0,
            createdAt = objectValue["created_at"]?.jsonPrimitive?.contentOrNull
                ?.toLongOrNull() ?: 0,
            pinned = objectValue["pinned"]?.jsonPrimitive?.contentOrNull?.toBoolean() ?: false,
            archived = true,
            folderId = objectValue["folder_id"]?.jsonPrimitive?.contentOrNull,
            lastReadAt = objectValue["last_read_at"]?.jsonPrimitive?.contentOrNull
                ?.toLongOrNull(),
            active = objectValue["active"]?.jsonPrimitive?.contentOrNull?.toBoolean()
                ?: false,
        )
    }
}

internal data class SocketTurnReduction(
    val events: List<SocketTurnEvent>,
    val sawToolCall: Boolean,
)

/**
 * Reduces socket frames for one turn. Stateful because a provider
 * `finish_reason` is only terminal while no tool call has run: Open WebUI
 * pauses a tool turn after the provider finishes, runs the tool, and streams
 * the continuation on the same socket.
 */
class SocketTurnReducer {
    var sawToolCall: Boolean = false
        private set
    private val toolProgress = SocketToolProgress()

    fun reduce(
        objectValue: JsonObject,
        acknowledgementId: Int? = null,
    ): List<SocketTurnEvent> {
        val reduction = reduceSocketEventFrame(objectValue, acknowledgementId, sawToolCall)
        sawToolCall = reduction.sawToolCall
        // Native function-calling turns stream the call itself but no `status`
        // event. Derive a live row so the transcript says what the model is
        // doing while the tool runs.
        return toolProgress.events(objectValue) + reduction.events
    }
}

/**
 * Tracks native function calls across socket frames. A call starts when its
 * name appears (Responses output item, OpenAI `tool_calls` delta, or a
 * `chat:completion` output snapshot) and finishes when Open WebUI appends the
 * matching `function_call_output`.
 */
private class SocketToolProgress {
    private val names = mutableMapOf<String, String>()
    private val started = mutableSetOf<String>()
    private val finished = mutableSetOf<String>()
    private var activeCallId: String? = null
    private var providerSearchDone: Boolean? = null

    fun events(objectValue: JsonObject): List<SocketTurnEvent> {
        val data = objectValue["data"] as? JsonObject ?: objectValue
        val type = data["type"]?.jsonPrimitive?.contentOrNull ?: return emptyList()
        val inner = data["data"] as? JsonObject ?: data
        val events = mutableListOf<SocketTurnEvent>()

        if (type == "response:completion") {
            val innerType = inner["type"]?.jsonPrimitive?.contentOrNull.orEmpty()
            if (innerType == "response.output_item.added" ||
                innerType == "response.output_item.done"
            ) {
                (inner["item"] as? JsonObject)?.let { handleItem(it, events) }
            }
            if (innerType.startsWith("response.web_search_call")) {
                val done = innerType.endsWith(".completed")
                if (providerSearchDone != done) {
                    providerSearchDone = done
                    events.add(
                        SocketTurnEvent.Status(
                            SocketStatus(
                                action = "web_search",
                                description = if (done) "Searched the web" else "Searching the web",
                                done = done,
                            ),
                        ),
                    )
                }
            }
        } else if (type == "chat:completion") {
            (inner["output"] as? JsonArray)?.forEach { item ->
                (item as? JsonObject)?.let { handleItem(it, events) }
            }
            (inner["choices"] as? JsonArray)?.forEach { choice ->
                val calls = ((choice as? JsonObject)?.get("delta") as? JsonObject)
                    ?.get("tool_calls") as? JsonArray
                calls?.forEach { call ->
                    (call as? JsonObject)?.let { handleToolCallDelta(it, events) }
                }
            }
            (inner["tool_calls"] as? JsonArray)?.forEach { call ->
                (call as? JsonObject)?.let { handleToolCallDelta(it, events) }
            }
        }
        return events
    }

    private fun handleToolCallDelta(
        objectValue: JsonObject,
        events: MutableList<SocketTurnEvent>,
    ) {
        val function = objectValue["function"] as? JsonObject
        val name = function?.get("name")?.jsonPrimitive?.contentOrNull
            ?: objectValue["name"]?.jsonPrimitive?.contentOrNull
        val callId = objectValue["id"]?.jsonPrimitive?.contentOrNull
            ?: objectValue["call_id"]?.jsonPrimitive?.contentOrNull
        if (name.isNullOrEmpty() || callId.isNullOrEmpty()) return
        start(callId, name, events)
    }

    private fun handleItem(
        item: JsonObject,
        events: MutableList<SocketTurnEvent>,
    ) {
        when (item["type"]?.jsonPrimitive?.contentOrNull) {
            "function_call" -> {
                val name = item["name"]?.jsonPrimitive?.contentOrNull
                    ?: ((item["function"] as? JsonObject)
                        ?.get("name")?.jsonPrimitive?.contentOrNull)
                val callId = item["call_id"]?.jsonPrimitive?.contentOrNull
                    ?: item["id"]?.jsonPrimitive?.contentOrNull
                if (callId.isNullOrEmpty()) return
                if (!name.isNullOrEmpty()) names[callId] = name
                if (item["status"]?.jsonPrimitive?.contentOrNull == "failed" &&
                    !finished.contains(callId)
                ) {
                    finish(callId, name.orEmpty(), error = true, events)
                    return
                }
                if (!name.isNullOrEmpty()) start(callId, name, events)
            }

            "function_call_output" -> {
                val callId = item["call_id"]?.jsonPrimitive?.contentOrNull
                    ?: item["id"]?.jsonPrimitive?.contentOrNull
                if (callId.isNullOrEmpty() || finished.contains(callId)) return
                finish(
                    callId,
                    names[callId].orEmpty(),
                    error = item["status"]?.jsonPrimitive?.contentOrNull == "failed",
                    events,
                )
            }

            "web_search_call" -> {
                val done = item["status"]?.jsonPrimitive?.contentOrNull == "completed"
                if (providerSearchDone == done) return
                providerSearchDone = done
                events.add(
                    SocketTurnEvent.Status(
                        SocketStatus(
                            action = "web_search",
                            description = if (done) "Searched the web" else "Searching the web",
                            done = done,
                        ),
                    ),
                )
            }
        }
    }

    private fun start(
        callId: String,
        name: String,
        events: MutableList<SocketTurnEvent>,
    ) {
        if (started.contains(callId) ||
            finished.contains(callId) ||
            name.equals("ask_user", ignoreCase = true)
        ) {
            return
        }
        started.add(callId)
        names[callId] = name
        activeCallId = callId
        events.add(
            SocketTurnEvent.Status(
                SocketStatus(
                    action = toolProgressAction(name),
                    description = toolProgressLabel(name, done = false),
                    done = false,
                ),
            ),
        )
    }

    private fun finish(
        callId: String,
        name: String,
        error: Boolean,
        events: MutableList<SocketTurnEvent>,
    ) {
        finished.add(callId)
        if (activeCallId != callId) return
        activeCallId = null
        if (name.isEmpty()) return
        events.add(
            SocketTurnEvent.Status(
                SocketStatus(
                    action = toolProgressAction(name),
                    description = toolProgressLabel(name, done = true),
                    done = true,
                    error = error,
                ),
            ),
        )
    }
}

/**
 * Projects a Socket.IO event payload into chat events. Only the completion
 * subset needed by the Android chat path is handled; decision cards come in a
 * later slice.
 *
 * [sawToolCall] must carry the reducer's state across frames: a provider
 * `finish_reason` is only terminal while no tool call has run, because Open
 * WebUI pauses a tool turn, runs the tool, and re-streams the continuation on
 * the same socket.
 */
fun reduceSocketEvent(
    objectValue: JsonObject,
    acknowledgementId: Int? = null,
    sawToolCall: Boolean = false,
): List<SocketTurnEvent> = reduceSocketEventFrame(objectValue, acknowledgementId, sawToolCall).events

internal fun reduceSocketEventFrame(
    objectValue: JsonObject,
    acknowledgementId: Int? = null,
    sawToolCall: Boolean = false,
): SocketTurnReduction {
    val data = objectValue["data"] as? JsonObject ?: objectValue
    val type = data["type"]?.jsonPrimitive?.contentOrNull
    val inner = data["data"] as? JsonObject ?: data
    val events = mutableListOf<SocketTurnEvent>()
    val innerType = inner["type"]?.jsonPrimitive?.contentOrNull
    val toolCallSeen = sawToolCall || detectsSocketToolCall(type, inner)

    if (type == "request:user_input") {
        parseAskUser(
            inner,
            acknowledgementId,
            messageId = objectValue["message_id"]?.jsonPrimitive?.contentOrNull,
        )?.let {
            events.add(SocketTurnEvent.AskUser(it))
        }
        return SocketTurnReduction(events, true)
    }

    when (type) {
        "response:completion" -> {
            if (innerType == "response.output_text.delta") {
                inner["delta"]?.jsonPrimitive?.contentOrNull
                    ?.takeIf { it.isNotEmpty() }
                    ?.let { events.add(SocketTurnEvent.Text(it)) }
            }
            if (innerType == "response.reasoning_text.delta") {
                inner["delta"]?.jsonPrimitive?.contentOrNull
                    ?.takeIf { it.isNotEmpty() }
                    ?.let { events.add(SocketTurnEvent.Reasoning(it)) }
            }
        }

        "chat:completion" -> {
            inner["sources"]?.let { events.add(SocketTurnEvent.Sources(it)) }
            if (innerType == "response.output_text.delta") {
                inner["delta"]?.jsonPrimitive?.contentOrNull
                    ?.takeIf { it.isNotEmpty() }
                    ?.let { events.add(SocketTurnEvent.Text(it)) }
            }
            inner["content"]?.jsonPrimitive?.contentOrNull
                ?.let { events.add(SocketTurnEvent.Replace(it)) }
            (inner["output"] as? JsonArray)?.let { output ->
                events.addAll(
                    parseOutputPrompts(
                        output,
                        messageId = objectValue["message_id"]?.jsonPrimitive?.contentOrNull,
                    ),
                )
            }
            val choice = (inner["choices"] as? JsonArray)?.firstOrNull() as? JsonObject
            if (choice != null) {
                val delta = choice["delta"] as? JsonObject
                delta?.get("reasoning_content")?.jsonPrimitive?.contentOrNull
                    ?.takeIf { it.isNotEmpty() }
                    ?.let { events.add(SocketTurnEvent.Reasoning(it)) }
                delta?.get("reasoning")?.jsonPrimitive?.contentOrNull
                    ?.takeIf { it.isNotEmpty() }
                    ?.let { events.add(SocketTurnEvent.Reasoning(it)) }
                delta?.get("thinking")?.jsonPrimitive?.contentOrNull
                    ?.takeIf { it.isNotEmpty() }
                    ?.let { events.add(SocketTurnEvent.Reasoning(it)) }
                delta?.get("content")?.jsonPrimitive?.contentOrNull
                    ?.takeIf { it.isNotEmpty() }
                    ?.let { events.add(SocketTurnEvent.Text(it)) }
                // A provider finish_reason is never the end of an Open WebUI
                // socket turn: Ollama/native tool loops can hide the tool-call
                // iteration and continue on this socket after the provider
                // finishes. Only Open WebUI's done frame is terminal.
            }
            if ((inner["done"]?.jsonPrimitive?.contentOrNull?.toBoolean() == true
                    || data["done"]?.jsonPrimitive?.contentOrNull?.toBoolean() == true)
                && events.none { it is SocketTurnEvent.Completed }
            ) {
                events.add(SocketTurnEvent.Completed)
            }
        }

        "status" -> events.add(
            SocketTurnEvent.Status(parseSocketStatus(inner)),
        )

        "chat:message:error" -> {
            val message = (inner["error"] as? JsonObject)
                ?.get("content")?.jsonPrimitive?.contentOrNull
                ?: inner["error"]?.jsonPrimitive?.contentOrNull
                ?: "The server could not generate a response."
            events.add(SocketTurnEvent.Error(message))
        }

        "chat:tasks:cancel" -> events.add(SocketTurnEvent.Cancelled)
    }

    if (data["done"]?.jsonPrimitive?.contentOrNull?.toBoolean() == true
        && events.none { it is SocketTurnEvent.Completed }
    ) {
        events.add(SocketTurnEvent.Completed)
    }
    return SocketTurnReduction(events, toolCallSeen)
}

/** Tool calls arrive as output items, Responses item events, or raw deltas. */
private fun detectsSocketToolCall(type: String?, inner: JsonObject): Boolean {
    if (type == "request:user_input" || type == "confirmation" || type == "input") return true
    val innerType = inner["type"]?.jsonPrimitive?.contentOrNull
    if (innerType != null && innerType.startsWith("response.function_call")) return true
    if (innerType == "response.output_item.added" || innerType == "response.output_item.done") {
        val itemType = (inner["item"] as? JsonObject)
            ?.get("type")?.jsonPrimitive?.contentOrNull
        if (itemType == "function_call" || itemType == "function_call_output") return true
    }
    (inner["tool_calls"] as? JsonArray)?.takeIf { it.isNotEmpty() }?.let { return true }
    (inner["output"] as? JsonArray)?.forEach { item ->
        val itemType = (item as? JsonObject)?.get("type")?.jsonPrimitive?.contentOrNull
        if (itemType == "function_call" || itemType == "function_call_output") return true
    }
    (inner["choices"] as? JsonArray)?.forEach { item ->
        val choice = item as? JsonObject ?: return@forEach
        val deltaCalls = (choice["delta"] as? JsonObject)?.get("tool_calls") as? JsonArray
        if (deltaCalls != null && deltaCalls.isNotEmpty()) return true
        val messageCalls = (choice["message"] as? JsonObject)?.get("tool_calls") as? JsonArray
        if (messageCalls != null && messageCalls.isNotEmpty()) return true
    }
    return false
}

private fun parseAskUser(
    inner: JsonObject,
    acknowledgementId: Int?,
    messageId: String? = null,
    callId: String? = null,
): SocketAskUser? {
    val rows = inner["questions"] as? JsonArray ?: return null
    val questions = rows.mapNotNull { row ->
        val objectValue = row as? JsonObject ?: return@mapNotNull null
        val id = objectValue["id"]?.jsonPrimitive?.contentOrNull ?: return@mapNotNull null
        val options = (objectValue["options"] as? JsonArray)?.mapNotNull { option ->
            val optionObject = option as? JsonObject ?: return@mapNotNull null
            val label = optionObject["label"]?.jsonPrimitive?.contentOrNull
                ?: return@mapNotNull null
            SocketAskUserOption(
                label = label,
                description = optionObject["description"]?.jsonPrimitive?.contentOrNull.orEmpty(),
            )
        } ?: emptyList()
        SocketAskUserQuestion(
            id = id,
            header = objectValue["header"]?.jsonPrimitive?.contentOrNull.orEmpty(),
            question = objectValue["question"]?.jsonPrimitive?.contentOrNull.orEmpty(),
            options = options,
        )
    }
    if (questions.isEmpty()) return null
    return SocketAskUser(
        questions = questions,
        allowOther = inner["allow_other"]?.jsonPrimitive?.contentOrNull?.toBoolean() ?: true,
        acknowledgementId = acknowledgementId,
        messageId = messageId,
        callId = callId,
    )
}

private fun parseOutputPrompts(
    output: JsonArray,
    messageId: String?,
): List<SocketTurnEvent> {
    val events = mutableListOf<SocketTurnEvent>()
    for (item in output) {
        val objectValue = item as? JsonObject ?: continue
        if (objectValue["type"]?.jsonPrimitive?.contentOrNull != "function_call") continue
        val status = objectValue["status"]?.jsonPrimitive?.contentOrNull
        if (status != "pending" && status != "requires_action") continue
        val name = objectValue["name"]?.jsonPrimitive?.contentOrNull.orEmpty()
        val callId = objectValue["call_id"]?.jsonPrimitive?.contentOrNull
            ?: objectValue["id"]?.jsonPrimitive?.contentOrNull
            ?: ""
        val arguments = objectValue["arguments"]?.jsonPrimitive?.contentOrNull ?: "{}"
        if (name == "ask_user") {
            val parsed = runCatching {
                Json.parseToJsonElement(arguments).jsonObject
            }.getOrNull()
            if (parsed != null) {
                parseAskUser(parsed, null, messageId = messageId, callId = callId)?.let {
                    events.add(SocketTurnEvent.AskUser(it))
                }
                continue
            }
        }
        if (name.isNotEmpty()) {
            events.add(
                SocketTurnEvent.Approval(
                    SocketToolApproval(callId = callId, name = name, arguments = arguments),
                ),
            )
        }
    }
    return events
}

