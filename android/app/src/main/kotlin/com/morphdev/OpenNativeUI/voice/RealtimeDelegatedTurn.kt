package com.morphdev.OpenNativeUI.voice

import com.morphdev.OpenNativeUI.core.backends.openwebui.ChatMessage
import com.morphdev.OpenNativeUI.core.backends.openwebui.OpenWebUIClient
import com.morphdev.OpenNativeUI.core.backends.openwebui.SocketTurnEvent
import com.morphdev.OpenNativeUI.core.backends.openwebui.answerSocketAskUser
import com.morphdev.OpenNativeUI.core.backends.openwebui.resolveAskUser
import com.morphdev.OpenNativeUI.core.backends.openwebui.resolveToolCall
import com.morphdev.OpenNativeUI.core.backends.openwebui.startSocketTurn
import com.morphdev.OpenNativeUI.core.realtime.DelegatedTurnAccumulator
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.onEach
import kotlinx.coroutines.flow.takeWhile
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import java.util.UUID

/** One live delegated chat turn plus the calls needed to resolve its decisions. */
class RealtimeTurnHandle(
    val events: Flow<SocketTurnEvent>,
    val answerAskUser: suspend (Int, JsonElement) -> Unit,
    val resolveAskUser: suspend (String, String, JsonElement, Boolean) -> Unit,
    val resolveApproval: suspend (String, Boolean) -> Unit,
    val close: () -> Unit,
)

fun interface RealtimeTurnTransport {
    suspend fun start(
        userMessage: ChatMessage,
        model: String,
        assistantId: String,
    ): RealtimeTurnHandle
}

/** Socket.IO transport for a delegated turn, using the normal Open WebUI chat path. */
class SocketRealtimeTurnTransport(
    private val client: OpenWebUIClient,
    private val conversation: RealtimeConversation,
    private val messagesProvider: () -> List<ChatMessage>,
) : RealtimeTurnTransport {
    override suspend fun start(
        userMessage: ChatMessage,
        model: String,
        assistantId: String,
    ): RealtimeTurnHandle {
        val chatId = conversation.id
            ?: throw IllegalStateException("The voice chat has not been saved yet.")
        val turn = client.startSocketTurn(
            chatId = chatId,
            assistantId = assistantId,
            parentId = userMessage.parentId,
            userMessage = userMessage,
            model = model,
            messages = messagesProvider(),
            features = mapOf("voice" to true),
        )
        return RealtimeTurnHandle(
            events = turn.events,
            answerAskUser = { acknowledgementId, answers ->
                client.answerSocketAskUser(turn.socket, acknowledgementId, answers)
            },
            resolveAskUser = { messageId, callId, answers, cancelled ->
                client.resolveAskUser(chatId, messageId, callId, answers, cancelled)
            },
            resolveApproval = { callId, approve ->
                client.resolveToolCall(chatId, assistantId, callId, approve)
            },
            close = { turn.socket.close() },
        )
    }
}

/** Runs the delegated chat turn and persists its assistant result. */
fun interface RealtimeAssistantTurn {
    suspend fun run(
        userMessage: ChatMessage,
        model: String,
        callId: String,
        inputItemId: String?,
        sink: RealtimeChatSink,
    ): Boolean
}

/**
 * Submits the voice user message through the normal Open WebUI Socket.IO turn
 * with `features.voice=true`, surfaces AskUser/approval events to the call UI,
 * resolves them on the same socket, accumulates the streamed answer, and persists
 * it before reporting a result back to the Realtime bridge.
 */
class SocketRealtimeAssistantTurn(
    private val transport: RealtimeTurnTransport,
    private val decisions: RealtimeDecisionHost? = null,
    private val newAssistantId: () -> String = { UUID.randomUUID().toString().lowercase() },
) : RealtimeAssistantTurn {
    override suspend fun run(
        userMessage: ChatMessage,
        model: String,
        callId: String,
        inputItemId: String?,
        sink: RealtimeChatSink,
    ): Boolean {
        val assistantId = newAssistantId()
        val handle = try {
            transport.start(userMessage, model, assistantId)
        } catch (failure: CancellationException) {
            throw failure
        } catch (failure: Exception) {
            sink.delegatedAnswer(
                callId = callId,
                inputItemId = inputItemId,
                status = "failed",
                answer = failure.message ?: "The chat turn failed.",
                model = model,
            )
            return true
        }
        val accumulator = DelegatedTurnAccumulator()
        try {
            handle.events
                .onEach { event ->
                    when (event) {
                        is SocketTurnEvent.AskUser -> {
                            val acknowledgement = event.prompt.acknowledgementId
                            val messageId = event.prompt.messageId
                            val callId = event.prompt.callId
                            if (acknowledgement == null && (messageId == null || callId == null)) {
                                accumulator.apply(
                                    SocketTurnEvent.Error(
                                        "The server asked for input without a way to answer it.",
                                    ),
                                )
                                return@onEach
                            }
                            val answers = decisions?.askUser(event.prompt)
                                ?: JsonObject(emptyMap())
                            if (acknowledgement != null) {
                                handle.answerAskUser(acknowledgement, answers)
                            } else {
                                handle.resolveAskUser(
                                    messageId!!,
                                    callId!!,
                                    answers,
                                    false,
                                )
                            }
                        }
                        is SocketTurnEvent.Approval -> {
                            val approve = decisions?.approval(event.approval) ?: false
                            handle.resolveApproval(event.approval.callId, approve)
                        }
                        else -> accumulator.apply(event)
                    }
                }
                .takeWhile { event ->
                    when (event) {
                        SocketTurnEvent.Completed,
                        SocketTurnEvent.Cancelled,
                        is SocketTurnEvent.Error -> false
                        else -> true
                    }
                }
                .collect {}
        } catch (failure: CancellationException) {
            throw failure
        } catch (failure: Exception) {
            accumulator.apply(
                SocketTurnEvent.Error(failure.message ?: "The chat turn failed."),
            )
        } finally {
            runCatching { handle.close() }
        }
        sink.delegatedAnswer(
            callId = callId,
            inputItemId = inputItemId,
            status = accumulator.status(),
            answer = accumulator.answer(),
            model = model,
        )
        return true
    }
}
