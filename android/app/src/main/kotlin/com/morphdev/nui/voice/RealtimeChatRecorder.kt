package com.morphdev.nui.voice

import com.morphdev.nui.core.backends.openwebui.ChatMessage
import com.morphdev.nui.core.realtime.VoiceMetadata
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import java.util.UUID

/** Persists a whole chat snapshot, returning the conversation ID. */
fun interface RealtimeChatSaver {
    suspend fun save(
        conversationId: String?,
        title: String,
        model: String,
        messages: List<ChatMessage>,
    ): String
}

/** Mutable handle for the conversation a Realtime call belongs to. */
class RealtimeConversation(var id: String?)

/**
 * Realtime chat mutations required by the voice contract. Implementations must
 * be safe to call from the controller's scope and must not throw for best-effort
 * speech persistence.
 */
interface RealtimeChatSink {
    suspend fun userTranscript(
        text: String,
        callId: String?,
        inputItemId: String?,
        model: String?,
    ): ChatMessage?

    suspend fun delegatedAnswer(
        callId: String,
        inputItemId: String?,
        status: String,
        answer: String,
        model: String?,
    )

    suspend fun speech(
        callId: String?,
        model: String?,
        speechByItem: Map<String, String>,
    )

    suspend fun markSuperseded(callId: String?, model: String?)
}

/**
 * Applies voice mutations to the local message list and persists them through
 * the normal Open WebUI chat save, bounded so a slow refresh cannot block a call.
 */
class RealtimeChatRecorder(
    private val saver: RealtimeChatSaver,
    private val messagesProvider: () -> List<ChatMessage>,
    private val applyMessages: (List<ChatMessage>) -> Unit,
    private val conversation: RealtimeConversation,
    private val title: String,
    private val model: String,
    private val saveTimeoutMillis: Long = 8_000,
    private val clock: () -> Long = { System.currentTimeMillis() / 1_000 },
    private val onUserMessage: (ChatMessage) -> Unit = {},
) : RealtimeChatSink {

    override suspend fun userTranscript(
        text: String,
        callId: String?,
        inputItemId: String?,
        model: String?,
    ): ChatMessage? {
        if (text.isBlank()) return null
        val message = ChatMessage(
            role = "user",
            content = text,
            parentId = messagesProvider().lastOrNull()?.id,
            timestamp = clock(),
            meta = VoiceMetadata.merge(
                null,
                VoiceMetadata.user(callId, inputItemId, model ?: this.model),
            ),
        )
        append(message)
        onUserMessage(message)
        return message
    }

    override suspend fun delegatedAnswer(
        callId: String,
        inputItemId: String?,
        status: String,
        answer: String,
        model: String?,
    ) {
        append(
            ChatMessage(
                role = "assistant",
                content = answer,
                parentId = messagesProvider().lastOrNull()?.id,
                timestamp = clock(),
                model = model ?: this.model,
                meta = VoiceMetadata.merge(
                    null,
                    VoiceMetadata.assistant(
                        callId = callId,
                        inputItemId = inputItemId,
                        model = model ?: this.model,
                        status = status,
                    ),
                ),
            ),
        )
    }

    override suspend fun speech(
        callId: String?,
        model: String?,
        speechByItem: Map<String, String>,
    ) {
        if (speechByItem.isEmpty()) return
        val current = messagesProvider()
        val target = current.indexOfLast { message ->
            message.role == "assistant" &&
                (VoiceMetadata.callId(message.meta) == callId || callId == null)
        }.takeIf { it >= 0 } ?: current.indexOfLast { it.role == "assistant" }
        if (target < 0) return
        val message = current[target]
        var meta: JsonObject = VoiceMetadata.merge(
            message.meta,
            VoiceMetadata.assistant(
                callId = callId ?: VoiceMetadata.callId(message.meta),
                inputItemId = null,
                model = model ?: this.model,
                status = "speech",
            ),
        )
        speechByItem.forEach { (itemId, text) ->
            meta = VoiceMetadata.withSpeech(meta, itemId, text)
        }
        val updated = current.toMutableList().also {
            it[target] = message.copy(meta = meta)
        }
        applyMessages(updated)
        saveBounded(updated)
    }

    override suspend fun markSuperseded(callId: String?, model: String?) {
        val current = messagesProvider()
        val target = current.indexOfLast { message ->
            message.role == "assistant" &&
                (callId == null || VoiceMetadata.callId(message.meta) == callId)
        }
        if (target < 0) return
        val message = current[target]
        val meta = VoiceMetadata.merge(
            message.meta,
            buildJsonObject { put("superseded", JsonPrimitive(true)) },
        )
        val updated = current.toMutableList().also {
            it[target] = message.copy(meta = meta)
        }
        applyMessages(updated)
        saveBounded(updated)
    }

    private suspend fun append(message: ChatMessage) {
        val updated = messagesProvider() + message
        applyMessages(updated)
        saveBounded(updated)
    }

    private suspend fun saveBounded(messages: List<ChatMessage>) {
        val saved = runCatching {
            withTimeoutOrNull(saveTimeoutMillis) {
                saver.save(conversation.id, title, model, messages)
            }
        }.getOrNull() ?: return
        conversation.id = saved
    }

    companion object {
        fun messageId(): String = UUID.randomUUID().toString().lowercase()
    }
}
