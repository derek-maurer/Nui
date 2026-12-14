package com.morphdev.OpenNativeUI.contracts

import com.morphdev.OpenNativeUI.core.NuiError
import com.morphdev.OpenNativeUI.core.backends.openwebui.ChatMessage
import com.morphdev.OpenNativeUI.core.backends.openwebui.ChatStreamEvent
import com.morphdev.OpenNativeUI.core.backends.openwebui.ChatAttachment
import com.morphdev.OpenNativeUI.core.backends.openwebui.ChatMessage as NuiChatMessage
import com.morphdev.OpenNativeUI.core.backends.openwebui.OpenWebUIClient
import com.morphdev.OpenNativeUI.core.backends.openwebui.SocketIOClient
import com.morphdev.OpenNativeUI.core.backends.openwebui.SocketIOEvent
import com.morphdev.OpenNativeUI.core.backends.openwebui.NoteAutosave
import com.morphdev.OpenNativeUI.core.backends.openwebui.NoteDraft
import com.morphdev.OpenNativeUI.core.backends.openwebui.SocketAskUser
import com.morphdev.OpenNativeUI.core.backends.openwebui.SocketStatus
import com.morphdev.OpenNativeUI.core.backends.openwebui.SocketTurnEvent
import com.morphdev.OpenNativeUI.core.backends.openwebui.SocketTurnReducer
import com.morphdev.OpenNativeUI.core.backends.openwebui.answerSocketAskUser
import com.morphdev.OpenNativeUI.core.backends.openwebui.assignChat
import com.morphdev.OpenNativeUI.core.backends.openwebui.automationRuns
import com.morphdev.OpenNativeUI.core.backends.openwebui.createAutomation
import com.morphdev.OpenNativeUI.core.backends.openwebui.deleteAutomation
import com.morphdev.OpenNativeUI.core.backends.openwebui.listAutomations
import com.morphdev.OpenNativeUI.core.backends.openwebui.runAutomation
import com.morphdev.OpenNativeUI.core.backends.openwebui.toggleAutomation
import com.morphdev.OpenNativeUI.core.backends.openwebui.conversationsInFolder
import com.morphdev.OpenNativeUI.core.backends.openwebui.createFolder
import com.morphdev.OpenNativeUI.core.backends.openwebui.createNote
import com.morphdev.OpenNativeUI.core.backends.openwebui.deleteFolder
import com.morphdev.OpenNativeUI.core.backends.openwebui.listFolders
import com.morphdev.OpenNativeUI.core.backends.openwebui.renameFolder
import com.morphdev.OpenNativeUI.core.backends.openwebui.deleteNote
import com.morphdev.OpenNativeUI.core.backends.openwebui.listNotes
import com.morphdev.OpenNativeUI.core.backends.openwebui.listPinnedNotes
import com.morphdev.OpenNativeUI.core.backends.openwebui.note
import com.morphdev.OpenNativeUI.core.backends.openwebui.toggleNotePin
import com.morphdev.OpenNativeUI.core.backends.openwebui.updateNote
import com.morphdev.OpenNativeUI.core.backends.openwebui.deleteConversation
import com.morphdev.OpenNativeUI.core.backends.openwebui.renameConversation
import com.morphdev.OpenNativeUI.core.backends.openwebui.listConversations
import com.morphdev.OpenNativeUI.core.backends.openwebui.loadChat
import com.morphdev.OpenNativeUI.core.backends.openwebui.reduceSocketEvent
import com.morphdev.OpenNativeUI.core.backends.openwebui.resolveAskUser
import com.morphdev.OpenNativeUI.core.backends.openwebui.resolveToolCall
import com.morphdev.OpenNativeUI.core.backends.openwebui.saveChat
import com.morphdev.OpenNativeUI.core.backends.openwebui.startSocketTurn
import com.morphdev.OpenNativeUI.core.backends.openwebui.stopChatTask
import com.morphdev.OpenNativeUI.core.backends.openwebui.uploadFile
import com.morphdev.OpenNativeUI.core.backends.openwebui.waitForFileProcessing
import com.morphdev.OpenNativeUI.core.connections.AccountScope
import com.morphdev.OpenNativeUI.core.connections.ConnectionCredentials
import com.morphdev.OpenNativeUI.core.connections.ConnectionProfile
import com.morphdev.OpenNativeUI.core.connections.ConnectionRegistry
import com.morphdev.OpenNativeUI.core.connections.CredentialVault
import com.morphdev.OpenNativeUI.core.connections.InMemorySecretStore
import com.morphdev.OpenNativeUI.core.connections.ConnectionValidator
import com.sun.net.httpserver.HttpExchange
import com.sun.net.httpserver.HttpServer
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.flow.take
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.yield
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.contentOrNull
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.net.InetSocketAddress

class OpenWebUIContractTest {
    private lateinit var server: HttpServer
    private lateinit var client: OpenWebUIClient
    private var seenAuthorization: String? = null
    private var completionBody: String? = null
    private var savedChat: JsonObject? = null
    private var stopCount = 0
    private var fileUploadBody: String? = null
    private var resolveBody: String? = null
    private var renameBody: String? = null
    private var deleteCount = 0
    private var noteWriteBody: String? = null
    private var noteDeleteCount = 0
    private var folderWriteBody: String? = null
    private var folderDeleteCount = 0
    private var assignBody: String? = null
    private var automationBody: String? = null
    private var automationDeleteCount = 0

    @Before
    fun setUp() {
        server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        server.createContext("/") { exchange -> route(exchange) }
        server.start()
        client = OpenWebUIClient(
            baseUrl = "http://127.0.0.1:${server.address.port}",
        )
    }

    @After
    fun tearDown() {
        server.stop(0)
    }

    @Test
    fun signInModelsAndStreaming() = runBlocking {
        val result = client.signIn("native@example.test", "native-pass")
        assertEquals("token-1", result.token)
        assertEquals("user-1", result.user.id)
        assertEquals("Native Tester", result.user.name)

        val authed = OpenWebUIClient(
            baseUrl = "http://127.0.0.1:${server.address.port}",
            token = result.token,
        )
        val user = authed.validateSession()
        assertEquals("admin", user.role)

        val models = authed.listModels()
        assertEquals(listOf("model-1"), models.map { it.id })
        assertEquals("Model One", models.first().name)

        val events = authed.streamChat(
            "model-1",
            listOf(ChatMessage(role = "user", content = "Hello")),
        ).toList()

        assertEquals(
            listOf(
                ChatStreamEvent.Reasoning("Think"),
                ChatStreamEvent.Text("Hel"),
                ChatStreamEvent.Text("lo"),
                ChatStreamEvent.Done,
            ),
            events,
        )
        assertEquals("Bearer token-1", seenAuthorization)
    }

    @Test
    fun unauthorizedSignInMapsToAuthenticationError() = runBlocking {
        try {
            client.signIn("bad@example.test", "nope")
            throw AssertionError("Expected an authentication error.")
        } catch (error: NuiError.Unauthenticated) {
            assertTrue(error.message!!.contains("Invalid credentials"))
        }
    }

    @Test
    fun registryAndCredentialsRoundTripWithUnknownFields() {
        val vault = CredentialVault(InMemorySecretStore())
        val profile = ConnectionProfile(
            name = "Home",
            baseUrl = "https://webui.test",
        )
        val registry = ConnectionRegistry(
            connections = listOf(profile),
            activeConnectionId = profile.id,
            extra = JsonObject(mapOf("future" to JsonPrimitive("kept"))),
        )
        val saved = vault.saveRegistry(registry)
        assertEquals(1, saved.revision)

        val loaded = vault.loadRegistry()
        assertEquals("kept", loaded.extra["future"]?.toString()?.trim('"'))
        assertEquals("Home", loaded.activeProfile?.name)

        val scope = AccountScope(profile.id, "account-1")
        vault.saveCredentials(scope, ConnectionCredentials(token = "secret"))
        assertEquals("secret", vault.loadCredentials(scope)?.token)
        vault.deleteCredentials(scope)
        assertEquals(null, vault.loadCredentials(scope))
    }

    @Test
    fun validatorNormalizesAndRejectsUnsafeUrls() {
        assertEquals(
            "https://example.test/base",
            ConnectionValidator.normalizedBaseUrl("https://example.test/base///"),
        )
        assertRejected("ftp://example.test")
        assertRejected("https://user:pass@example.test")
        assertRejected("https://example.test?token=1")
        assertRejected("")
    }

    @Test
    fun socketTurnPostsSessionAndReducesEvents() = runBlocking {
        val fake = FakeSocketIOClient(sessionId = "sid-1")
        val client = OpenWebUIClient(
            baseUrl = "http://127.0.0.1:${server.address.port}",
            token = "token-1",
            socketFactory = { _, _, _ -> fake },
        )
        val user = NuiChatMessage(
            role = "user",
            content = "Hello",
            imageDataUrls = listOf("data:image/png;base64,AAAA"),
        )
        val turn = client.startSocketTurn(
            chatId = "chat-1",
            assistantId = "assistant-1",
            parentId = null,
            userMessage = user,
            model = "model-1",
            messages = listOf(user),
            features = mapOf("voice" to true),
        )
        assertEquals("sid-1", fake.sessionId)
        assertTrue(completionBody!!.contains("\"session_id\":\"sid-1\""))
        assertTrue(completionBody!!.contains("\"chat_id\":\"chat-1\""))
        assertTrue(completionBody!!.contains("\"id\":\"assistant-1\""))
        assertTrue(completionBody!!.contains("\"content\":\"Hello\""))
        assertTrue(completionBody!!.contains("\"type\":\"image_url\""))
        assertTrue(completionBody!!.contains("data:image/png;base64,AAAA"))
        assertTrue(completionBody!!.contains("\"features\":{\"voice\":true}"))

        val collected = mutableListOf<SocketTurnEvent>()
        val collector = launch {
            turn.events.take(5).toList(collected)
        }
        yield()
        fake.emit(
            SocketIOEvent.Event(
                "events",
                Json.parseToJsonElement(
                    """{"chat_id":"chat-1","message_id":"assistant-1","data":{"type":"response:completion","data":{"type":"response.output_text.delta","delta":"Hi"}}}""",
                ),
            ),
        )
        fake.emit(
            SocketIOEvent.Event(
                "events",
                Json.parseToJsonElement(
                    """{"chat_id":"chat-1","message_id":"assistant-1","data":{"type":"response:completion","data":{"type":"response.reasoning_text.delta","delta":"Think"}}}""",
                ),
            ),
        )
        fake.emit(
            SocketIOEvent.Event(
                "events",
                Json.parseToJsonElement(
                    """{"chat_id":"chat-1","message_id":"assistant-1","data":{"type":"status","data":{"action":"web_search","description":"Searched {{count}} sites","done":true,"count":2}}}""",
                ),
            ),
        )
        fake.emit(
            SocketIOEvent.Event(
                "events",
                Json.parseToJsonElement(
                    """{"chat_id":"chat-1","message_id":"assistant-1","data":{"type":"chat:completion","data":{"content":"Hi!","done":true}}}""",
                ),
            ),
        )
        collector.join()

        assertEquals(
            listOf(
                SocketTurnEvent.Text("Hi"),
                SocketTurnEvent.Reasoning("Think"),
                SocketTurnEvent.Status(
                    SocketStatus(
                        action = "web_search",
                        description = "Searched {{count}} sites",
                        done = true,
                        count = 2,
                    ),
                ),
                SocketTurnEvent.Replace("Hi!"),
                SocketTurnEvent.Completed,
            ),
            collected,
        )
        turn.socket.close()
    }

    @Test
    fun socketTurnFailsBeforeCompletionWhenConnectFails() = runBlocking {
        val fake = FakeSocketIOClient(sessionId = "sid", failConnect = true)
        val client = OpenWebUIClient(
            baseUrl = "http://127.0.0.1:${server.address.port}",
            token = "token-1",
            socketFactory = { _, _, _ -> fake },
        )
        val user = NuiChatMessage(role = "user", content = "Hello")
        try {
            client.startSocketTurn(
                chatId = "chat-1",
                assistantId = "assistant-1",
                parentId = null,
                userMessage = user,
                model = "model-1",
                messages = listOf(user),
            )
            throw AssertionError("Expected a connection failure.")
        } catch (_: NuiError.Network) {
            // expected
        }
        assertEquals(null, completionBody)
    }

    @Test
    fun saveLoadListAndStopUseOpenWebUIEndpoints() = runBlocking {
        val client = OpenWebUIClient(
            baseUrl = "http://127.0.0.1:${server.address.port}",
            token = "token-1",
        )
        val user = NuiChatMessage(role = "user", content = "Hello", files = listOf("file-1"))
        val assistant = NuiChatMessage(role = "assistant", content = "Hi!")
        val id = client.saveChat(
            conversationId = null,
            title = "Greeting",
            model = "model-1",
            messages = listOf(user, assistant),
        )
        assertTrue(savedChat!!.containsKey("history"))
        assertTrue(savedChat!!["messages"].toString().contains("\"files\""))
        assertTrue(savedChat!!["messages"].toString().contains("Greeting") || savedChat!!["title"].toString().contains("Greeting"))

        val loaded = client.loadChat("chat-1")
        assertEquals("Greeting", loaded.title)
        assertEquals(listOf("user", "assistant"), loaded.messages.map { it.role })
        assertEquals(listOf("file-1"), loaded.messages.first().files)

        val conversations = client.listConversations()
        assertEquals("chat-1", conversations.first().id)
        assertEquals("Saved chat", conversations.first().title)

        client.stopChatTask("chat-1")
        assertEquals(1, stopCount)
        assertTrue(id.isNotEmpty())
    }

    @Test
    fun loadChatRestoresReasoningFromOutputItems() = runBlocking {
        val loaded = client.loadChat("reasoning-chat")
        assertEquals(1, loaded.messages.size)
        assertEquals("Here is one.", loaded.messages[0].content)
        assertEquals("The user wants a joke.", loaded.messages[0].reasoning)
    }

    @Test
    fun saveChatPersistsStatusHistoryAndLoadRestoresIt() = runBlocking {
        val assistant = NuiChatMessage(
            role = "assistant",
            content = "Hi!",
            statusHistory = listOf(
                SocketStatus(
                    action = "web_search",
                    description = "Searched 2 sites",
                    done = true,
                    count = 2,
                ),
                SocketStatus(
                    action = "tool",
                    description = "Exploring search_web",
                    done = false,
                ),
            ),
        )
        client.saveChat(
            conversationId = null,
            title = "Status",
            model = "model-1",
            messages = listOf(assistant),
        )
        val rows = savedChat!!["history"]!!.jsonObject["messages"]!!.jsonObject[assistant.id]!!
            .jsonObject["meta"]!!.jsonObject["nuiStatusHistory"]!!.jsonArray
        assertEquals(2, rows.size)
        assertEquals(
            "Searched 2 sites",
            rows[0].jsonObject["description"]!!.jsonPrimitive.content,
        )

        val loaded = client.loadChat("status-chat")
        assertEquals(
            listOf(
                SocketStatus(
                    action = "web_search",
                    description = "Searched 2 sites",
                    done = true,
                ),
            ),
            loaded.messages.single().statusHistory,
        )
    }

    @Test
    fun loadChatMapsAttachmentNamesFromFiles() = runBlocking {
        val loaded = client.loadChat("attachment-chat")
        val user = loaded.messages.single()
        assertEquals("user", user.role)
        assertEquals(listOf("file-image-1", "file-log-1"), user.files)
        assertEquals(listOf("Screenshot.png", "log.txt"), user.attachmentNames)
        assertEquals(listOf("file-image-1", "file-log-1"), user.attachments.map { it.id })
        assertEquals(listOf("Screenshot.png", "log.txt"), user.attachments.map { it.name })
        assertTrue(user.attachments[0].isImage)
        assertFalse(user.attachments[1].isImage)
    }

    @Test
    fun automationsListCreateRunPauseDeleteAndHistory() = runBlocking {
        val client = OpenWebUIClient(
            baseUrl = "http://127.0.0.1:${server.address.port}",
            token = "token-1",
        )
        val list = client.listAutomations()
        assertEquals(listOf("a1"), list.items.map { it.id })
        assertEquals("Daily digest", list.items.first().name)
        assertTrue(list.items.first().isActive)

        val created = client.createAutomation(
            name = "Weekly",
            prompt = "Summarize",
            modelId = "model-1",
            rrule = "RRULE:FREQ=WEEKLY;BYDAY=MO",
        )
        assertEquals("a2", created.id)
        assertTrue(automationBody!!.contains("\"name\":\"Weekly\""))
        assertTrue(automationBody!!.contains("\"prompt\":\"Summarize\""))
        assertTrue(automationBody!!.contains("\"model_id\":\"model-1\""))
        assertTrue(automationBody!!.contains("\"is_active\":true"))

        val toggled = client.toggleAutomation("a1")
        assertFalse(toggled.isActive)

        val ran = client.runAutomation("a1")
        assertEquals("success", ran.lastRun?.status)

        val runs = client.automationRuns("a1")
        assertEquals(listOf("success"), runs.map { it.status })

        client.deleteAutomation("a1")
        assertEquals(1, automationDeleteCount)
    }

    @Test
    fun foldersListCreateRenameDeleteAndMembership() = runBlocking {
        val client = OpenWebUIClient(
            baseUrl = "http://127.0.0.1:${server.address.port}",
            token = "token-1",
        )
        val folders = client.listFolders()
        assertEquals(listOf("f1", "f2"), folders.map { it.id })
        assertEquals("Alpha", folders.first().name)

        val created = client.createFolder("Gamma")
        assertEquals("f3", created.id)
        assertTrue(folderWriteBody!!.contains("\"name\":\"Gamma\""))

        val renamed = client.renameFolder("f1", "Renamed")
        assertEquals("Renamed", renamed.name)
        assertTrue(folderWriteBody!!.contains("\"name\":\"Renamed\""))

        client.assignChat("chat-1", "f1")
        assertTrue(assignBody!!.contains("\"folder_id\":\"f1\""))
        client.assignChat("chat-1", null)
        assertTrue(assignBody!!.contains("\"folder_id\":null"))

        val members = client.conversationsInFolder("f1")
        assertEquals(listOf("chat-1"), members.map { it.id })
        assertEquals("f1", members.first().folderId)

        client.deleteFolder("f1")
        assertEquals(1, folderDeleteCount)
    }

    @Test
    fun notesListCreateUpdatePinDelete() = runBlocking {
        val client = OpenWebUIClient(
            baseUrl = "http://127.0.0.1:${server.address.port}",
            token = "token-1",
        )
        val notes = client.listNotes()
        assertEquals(listOf("n1", "n2"), notes.map { it.id })
        assertEquals("First note", notes.first().title)
        assertEquals("hello", notes.first().markdown)
        assertTrue(notes.first().isPinned)
        assertEquals(listOf("n1"), client.listPinnedNotes().map { it.id })

        val loaded = client.note("n1")
        assertEquals("First note", loaded.title)

        val created = client.createNote("New note", "**body**")
        assertEquals("n3", created.id)
        assertTrue(noteWriteBody!!.contains("\"title\":\"New note\""))
        assertTrue(noteWriteBody!!.contains("\"md\":\"**body**\""))

        val updated = client.updateNote("n1", "Renamed", "changed")
        assertTrue(noteWriteBody!!.contains("\"title\":\"Renamed\""))
        assertEquals("Renamed", updated.title)
        assertEquals("changed", updated.markdown)

        val pinned = client.toggleNotePin("n1")
        assertFalse(pinned.isPinned)

        client.deleteNote("n1")
        assertEquals(1, noteDeleteCount)
    }

    @Test
    fun noteAutosaveDebouncesToLatestDraft() = runTest {
        var saved: NoteDraft? = null
        val autosave = NoteAutosave(this, delayMillis = 600) { draft -> saved = draft }
        autosave.schedule(NoteDraft("n1", "one", "a"))
        advanceTimeBy(300)
        autosave.schedule(NoteDraft("n1", "two", "b"))
        advanceTimeBy(700)
        assertEquals("two", saved?.title)
        assertEquals("b", saved?.markdown)
    }

    @Test
    fun renameAndDeleteConversationUseChatEndpoint() = runBlocking {
        val client = OpenWebUIClient(
            baseUrl = "http://127.0.0.1:${server.address.port}",
            token = "token-1",
        )
        client.renameConversation("chat-1", "Renamed")
        assertTrue(renameBody!!.contains("\"chat\""))
        assertTrue(renameBody!!.contains("\"title\":\"Renamed\""))

        client.deleteConversation("chat-1")
        assertEquals(1, deleteCount)
    }

    @Test
    fun attachmentUploadProcessingAndSocketBody() = runBlocking {
        val attachment = ChatAttachment(
            name = "notes.txt",
            mimeType = "text/plain",
            bytes = "hello".toByteArray(),
        )
        val client = OpenWebUIClient(
            baseUrl = "http://127.0.0.1:${server.address.port}",
            token = "token-1",
            socketFactory = { _, _, _ -> FakeSocketIOClient(sessionId = "sid-1") },
        )
        val fileId = client.uploadFile(attachment)
        assertEquals("file-1", fileId)
        assertTrue(fileUploadBody!!.contains("notes.txt"))
        assertTrue(fileUploadBody!!.contains("hello"))
        client.waitForFileProcessing(fileId, pollDelayMillis = 1)

        val user = NuiChatMessage(role = "user", content = "", files = listOf(fileId))
        client.startSocketTurn(
            chatId = "chat-1",
            assistantId = "assistant-1",
            parentId = null,
            userMessage = user,
            model = "model-1",
            messages = listOf(user),
        )
        assertTrue(completionBody!!.contains("\"files\":[{\"type\":\"file\",\"id\":\"file-1\"}]"))
    }

    @Test
    fun askUserAndApprovalParsingAndResponses() = runBlocking {
        val askPayload = Json.parseToJsonElement(
            """{"chat_id":"chat-1","data":{"type":"request:user_input","data":{"questions":[{"id":"q1","question":"Choose","options":[{"label":"A"},{"label":"B","description":"second"}]}]}}}""",
        ).jsonObject
        val reduced = reduceSocketEvent(askPayload, acknowledgementId = 9)
        val ask = (reduced.single() as SocketTurnEvent.AskUser).prompt
        assertEquals("q1", ask.questions.first().id)
        assertEquals(listOf("A", "B"), ask.questions.first().options.map { it.label })
        assertEquals(9, ask.acknowledgementId)

        val fake = FakeSocketIOClient(sessionId = "sid")
        val client = OpenWebUIClient(
            baseUrl = "http://127.0.0.1:${server.address.port}",
            token = "token-1",
            socketFactory = { _, _, _ -> fake },
        )
        val answers = buildJsonObject {
            put("q1", buildJsonObject { put("type", "option"); put("label", "A") })
        }
        client.answerSocketAskUser(fake, 9, answers)
        assertEquals(9, fake.acknowledgements.single().first)
        assertTrue(fake.acknowledgements.single().second.toString().contains("\"status\":\"answered\""))
        assertTrue(fake.acknowledgements.single().second.toString().contains("\"label\":\"A\""))

        val approvalPayload = Json.parseToJsonElement(
            """{"chat_id":"chat-1","message_id":"assistant-1","data":{"type":"chat:completion","data":{"output":[{"type":"function_call","status":"pending","name":"danger","call_id":"call-1","arguments":"{}"}],"done":false}}}""",
        ).jsonObject
        val approval = (reduceSocketEvent(approvalPayload).single() as SocketTurnEvent.Approval).approval
        assertEquals("call-1", approval.callId)
        assertEquals("danger", approval.name)

        val finishPayload = Json.parseToJsonElement(
            """{"chat_id":"chat-1","message_id":"assistant-1","data":{"type":"chat:completion","data":{"choices":[{"delta":{"content":"Hi"},"finish_reason":"stop"}]}}}""",
        ).jsonObject
        assertEquals(
            listOf(SocketTurnEvent.Text("Hi"), SocketTurnEvent.Completed),
            reduceSocketEvent(finishPayload),
        )

        val finishOnlyPayload = Json.parseToJsonElement(
            """{"chat_id":"chat-1","message_id":"assistant-1","data":{"type":"chat:completion","data":{"choices":[{"delta":{},"finish_reason":"stop"}]}}}""",
        ).jsonObject
        assertEquals(
            listOf(SocketTurnEvent.Completed),
            reduceSocketEvent(finishOnlyPayload),
        )

        val outputAskPayload = Json.parseToJsonElement(
            """{"chat_id":"chat-1","message_id":"assistant-1","data":{"type":"chat:completion","data":{"output":[{"type":"function_call","status":"pending","name":"ask_user","call_id":"call-ask","arguments":"{\"questions\":[{\"id\":\"q1\",\"question\":\"Pick\",\"options\":[{\"label\":\"A\"}]}]}"}]}}}""",
        ).jsonObject
        val outputAsk = (reduceSocketEvent(outputAskPayload).single() as SocketTurnEvent.AskUser).prompt
        assertEquals("assistant-1", outputAsk.messageId)
        assertEquals("call-ask", outputAsk.callId)

        val askAnswers = buildJsonObject {
            put("q1", buildJsonObject { put("type", "option"); put("label", "A") })
        }
        client.resolveAskUser(
            chatId = "chat-1",
            messageId = "assistant-1",
            callId = "call-ask",
            answers = askAnswers,
            cancelled = false,
        )
        assertTrue(resolveBody!!.contains("\"call_id\":\"call-ask\""))
        assertTrue(resolveBody!!.contains("\"action\":\"answer\""))

        client.resolveToolCall("chat-1", "assistant-1", "call-1", approve = false)
        assertTrue(resolveBody!!.contains("\"call_id\":\"call-1\""))
        assertTrue(resolveBody!!.contains("\"action\":\"reject\""))
    }

    @Test
    fun toolTurnIgnoresProviderFinishReasonUntilDone() {
        // Web search runs as a native tool call. The provider's first
        // iteration ends with its own `finish_reason: "stop"`; Open WebUI
        // pauses, runs the search, and re-streams the answer on the same
        // socket, ending with `done: true`. The provider finish must not end
        // the turn and strand the client on an empty assistant row.
        val reducer = SocketTurnReducer()
        val toolChunk = Json.parseToJsonElement(
            """{"chat_id":"chat-1","message_id":"assistant-1","data":{"type":"chat:completion","data":{"choices":[{"delta":{"tool_calls":[{"id":"call-1","function":{"name":"search_web","arguments":"{\"query\":\"AAPL price\"}"}}]},"finish_reason":null}]}}}""",
        ).jsonObject
        assertEquals(
            listOf(
                SocketTurnEvent.Status(
                    SocketStatus(
                        action = "web_search",
                        description = "Searching the web",
                        done = false,
                    ),
                ),
            ),
            reducer.reduce(toolChunk),
        )
        assertTrue(reducer.sawToolCall)

        val providerFinish = Json.parseToJsonElement(
            """{"chat_id":"chat-1","message_id":"assistant-1","data":{"type":"chat:completion","data":{"choices":[{"delta":{},"finish_reason":"stop"}]}}}""",
        ).jsonObject
        assertEquals(emptyList<SocketTurnEvent>(), reducer.reduce(providerFinish))

        val done = Json.parseToJsonElement(
            """{"chat_id":"chat-1","message_id":"assistant-1","data":{"type":"chat:completion","data":{"done":true,"output":[]}}}""",
        ).jsonObject
        assertEquals(listOf(SocketTurnEvent.Completed), reducer.reduce(done))
    }

    @Test
    fun derivesLiveStatusFromFunctionCallOutputSnapshots() {
        val reducer = SocketTurnReducer()
        val call = Json.parseToJsonElement(
            """{"chat_id":"chat-1","message_id":"assistant-1","data":{"type":"response:completion","data":{"type":"response.output_item.added","item":{"type":"function_call","id":"call-fetch","call_id":"call-fetch","name":"fetch_url","arguments":"{}","status":"in_progress"}}}}""",
        ).jsonObject
        assertEquals(
            listOf(
                SocketTurnEvent.Status(
                    SocketStatus(
                        action = "web_search",
                        description = "Reading the web page",
                        done = false,
                    ),
                ),
            ),
            reducer.reduce(call),
        )

        val completed = Json.parseToJsonElement(
            """{"chat_id":"chat-1","message_id":"assistant-1","data":{"type":"chat:completion","data":{"output":[{"type":"function_call","id":"call-fetch","call_id":"call-fetch","name":"fetch_url","arguments":"{}","status":"completed"},{"type":"function_call_output","id":"fco-1","call_id":"call-fetch","output":[],"status":"completed"}]}}}""",
        ).jsonObject
        assertEquals(
            listOf(
                SocketTurnEvent.Status(
                    SocketStatus(
                        action = "web_search",
                        description = "Read the web page",
                        done = true,
                    ),
                ),
            ),
            reducer.reduce(completed),
        )
        assertEquals(emptyList<SocketTurnEvent>(), reducer.reduce(completed))
    }

    private fun assertRejected(url: String) {
        try {
            ConnectionValidator.normalizedBaseUrl(url)
            throw AssertionError("Expected rejection for $url")
        } catch (_: NuiError.InvalidConfiguration) {
            // expected
        }
    }

    private fun route(exchange: HttpExchange) {
        val response = exchange.responseBody
        when (exchange.requestURI.path) {
            "/api/v1/auths/signin" -> {
                val body = exchange.requestBody.readBytes().toString(Charsets.UTF_8)
                if (!body.contains("native@example.test")) {
                    val detail = """{"detail":"Invalid credentials"}"""
                    exchange.responseHeaders.add("Content-Type", "application/json")
                    exchange.sendResponseHeaders(401, detail.length.toLong())
                    response.write(detail.toByteArray())
                    exchange.close()
                    return
                }
                val json = """
                    {"id":"user-1","email":"native@example.test","name":"Native Tester",
                     "role":"admin","token":"token-1","future_field":{"kept":true}}
                """.trimIndent()
                exchange.responseHeaders.add("Content-Type", "application/json")
                exchange.sendResponseHeaders(200, json.length.toLong())
                response.write(json.toByteArray())
            }

            "/api/v1/auths/" -> {
                seenAuthorization = exchange.requestHeaders.getFirst("Authorization")
                if (seenAuthorization != "Bearer token-1") {
                    exchange.sendResponseHeaders(401, -1)
                    exchange.close()
                    return
                }
                val json = """{"id":"user-1","email":"native@example.test","name":"Native Tester","role":"admin"}"""
                exchange.responseHeaders.add("Content-Type", "application/json")
                exchange.sendResponseHeaders(200, json.length.toLong())
                response.write(json.toByteArray())
            }

            "/api/models" -> {
                if (exchange.requestHeaders.getFirst("Authorization") != "Bearer token-1") {
                    exchange.sendResponseHeaders(401, -1)
                    exchange.close()
                    return
                }
                val json = """
                    {"data":[
                      {"id":"model-1","name":"Model One","owned_by":"mock","unknown":1},
                      {"id":"model-2:batch","name":"Batch"}
                    ]}
                """.trimIndent()
                exchange.responseHeaders.add("Content-Type", "application/json")
                exchange.sendResponseHeaders(200, json.length.toLong())
                response.write(json.toByteArray())
            }

            "/api/chat/completions" -> {
                val body = exchange.requestBody.readBytes().toString(Charsets.UTF_8)
                if (body.contains("\"session_id\"")) {
                    completionBody = body
                    val json = """{"status":true}"""
                    exchange.responseHeaders.add("Content-Type", "application/json")
                    exchange.sendResponseHeaders(200, json.length.toLong())
                    response.write(json.toByteArray())
                    exchange.close()
                    return
                }
                assertTrue(body.contains("\"stream\":true"))
                exchange.responseHeaders.add("Content-Type", "text/event-stream")
                exchange.sendResponseHeaders(200, 0)
                response.write(
                    """
                    data: {"choices":[{"delta":{"reasoning_content":"Think"}}]}

                    data: {"choices":[{"delta":{"content":"Hel"}}]}

                    data: {"choices":[{"delta":{"content":"lo"}}]}

                    data: [DONE]

                    """.trimIndent().toByteArray(),
                )
            }

            "/api/v1/automations/list" -> {
                val json = """{"items":[{"id":"a1","name":"Daily digest","is_active":true,"updated_at":10,"data":{"prompt":"P","model_id":"model-1","rrule":"RRULE:FREQ=DAILY"}}],"total":1}"""
                exchange.responseHeaders.add("Content-Type", "application/json")
                exchange.sendResponseHeaders(200, json.length.toLong())
                response.write(json.toByteArray())
            }

            "/api/v1/automations/a1" -> {
                val json = """{"id":"a1","name":"Daily digest","is_active":true,"data":{"prompt":"P","model_id":"model-1","rrule":"RRULE:FREQ=DAILY"}}"""
                exchange.responseHeaders.add("Content-Type", "application/json")
                exchange.sendResponseHeaders(200, json.length.toLong())
                response.write(json.toByteArray())
            }

            "/api/v1/automations/create" -> {
                automationBody = exchange.requestBody.readBytes().toString(Charsets.UTF_8)
                val json = """{"id":"a2","name":"Weekly","is_active":true,"data":{"prompt":"Summarize","model_id":"model-1","rrule":"RRULE:FREQ=WEEKLY"}}"""
                exchange.responseHeaders.add("Content-Type", "application/json")
                exchange.sendResponseHeaders(200, json.length.toLong())
                response.write(json.toByteArray())
            }

            "/api/v1/automations/a1/toggle" -> {
                val json = """{"id":"a1","name":"Daily digest","is_active":false,"data":{"prompt":"P","model_id":"model-1","rrule":"RRULE:FREQ=DAILY"}}"""
                exchange.responseHeaders.add("Content-Type", "application/json")
                exchange.sendResponseHeaders(200, json.length.toLong())
                response.write(json.toByteArray())
            }

            "/api/v1/automations/a1/run" -> {
                val json = """{"id":"a1","name":"Daily digest","is_active":true,"data":{"prompt":"P","model_id":"model-1","rrule":"RRULE:FREQ=DAILY"},"last_run":{"id":"r1","automation_id":"a1","status":"success"}}"""
                exchange.responseHeaders.add("Content-Type", "application/json")
                exchange.sendResponseHeaders(200, json.length.toLong())
                response.write(json.toByteArray())
            }

            "/api/v1/automations/a1/runs" -> {
                val json = """[{"id":"r1","automation_id":"a1","status":"success","created_at":10}]"""
                exchange.responseHeaders.add("Content-Type", "application/json")
                exchange.sendResponseHeaders(200, json.length.toLong())
                response.write(json.toByteArray())
            }

            "/api/v1/automations/a1/delete" -> {
                automationDeleteCount += 1
                val json = """{"status":true}"""
                exchange.responseHeaders.add("Content-Type", "application/json")
                exchange.sendResponseHeaders(200, json.length.toLong())
                response.write(json.toByteArray())
            }

            "/api/v1/folders/" -> {
                if (exchange.requestMethod == "POST") {
                    folderWriteBody = exchange.requestBody.readBytes().toString(Charsets.UTF_8)
                    val json = """{"id":"f3","name":"Gamma"}"""
                    exchange.responseHeaders.add("Content-Type", "application/json")
                    exchange.sendResponseHeaders(200, json.length.toLong())
                    response.write(json.toByteArray())
                } else {
                    val json = """[{"id":"f1","name":"Alpha"},{"id":"f2","name":"Beta"}]"""
                    exchange.responseHeaders.add("Content-Type", "application/json")
                    exchange.sendResponseHeaders(200, json.length.toLong())
                    response.write(json.toByteArray())
                }
            }

            "/api/v1/folders/f1" -> {
                if (exchange.requestMethod == "DELETE") {
                    folderDeleteCount += 1
                }
                val json = """{"id":"f1","name":"Alpha"}"""
                exchange.responseHeaders.add("Content-Type", "application/json")
                exchange.sendResponseHeaders(200, json.length.toLong())
                response.write(json.toByteArray())
            }

            "/api/v1/folders/f1/update" -> {
                folderWriteBody = exchange.requestBody.readBytes().toString(Charsets.UTF_8)
                val body = Json.parseToJsonElement(folderWriteBody!!).jsonObject
                val name = body["name"]?.jsonPrimitive?.contentOrNull ?: "Renamed"
                val json = """{"id":"f1","name":"$name"}"""
                exchange.responseHeaders.add("Content-Type", "application/json")
                exchange.sendResponseHeaders(200, json.length.toLong())
                response.write(json.toByteArray())
            }

            "/api/v1/chats/chat-1/folder" -> {
                assignBody = exchange.requestBody.readBytes().toString(Charsets.UTF_8)
                val json = """{"status":true}"""
                exchange.responseHeaders.add("Content-Type", "application/json")
                exchange.sendResponseHeaders(200, json.length.toLong())
                response.write(json.toByteArray())
            }

            "/api/v1/chats/folder/f1" -> {
                val json = """[{"id":"chat-1","title":"Chat","folder_id":"f1","updated_at":10}]"""
                exchange.responseHeaders.add("Content-Type", "application/json")
                exchange.sendResponseHeaders(200, json.length.toLong())
                response.write(json.toByteArray())
            }

            "/api/v1/notes/" -> {
                val json = """[{"id":"n1","title":"First note","is_pinned":true,"updated_at":20,"data":{"content":{"md":"hello"}}},{"id":"n2","title":"Second","updated_at":10,"data":{"content":{"md":"world"}}}]"""
                exchange.responseHeaders.add("Content-Type", "application/json")
                exchange.sendResponseHeaders(200, json.length.toLong())
                response.write(json.toByteArray())
            }

            "/api/v1/notes/pinned" -> {
                val json = """[{"id":"n1","title":"First note","is_pinned":true,"data":{"content":{"md":"hello"}}}]"""
                exchange.responseHeaders.add("Content-Type", "application/json")
                exchange.sendResponseHeaders(200, json.length.toLong())
                response.write(json.toByteArray())
            }

            "/api/v1/notes/n1" -> {
                val json = """{"id":"n1","title":"First note","is_pinned":true,"data":{"content":{"md":"hello"}}}"""
                exchange.responseHeaders.add("Content-Type", "application/json")
                exchange.sendResponseHeaders(200, json.length.toLong())
                response.write(json.toByteArray())
            }

            "/api/v1/notes/create" -> {
                noteWriteBody = exchange.requestBody.readBytes().toString(Charsets.UTF_8)
                val json = """{"id":"n3","title":"New note","data":{"content":{"md":"**body**"}}}"""
                exchange.responseHeaders.add("Content-Type", "application/json")
                exchange.sendResponseHeaders(200, json.length.toLong())
                response.write(json.toByteArray())
            }

            "/api/v1/notes/n1/update" -> {
                noteWriteBody = exchange.requestBody.readBytes().toString(Charsets.UTF_8)
                val body = Json.parseToJsonElement(noteWriteBody!!).jsonObject
                val title = body["title"]?.jsonPrimitive?.contentOrNull ?: "Renamed"
                val md = body["data"]?.jsonObject?.get("content")?.jsonObject
                    ?.get("md")?.jsonPrimitive?.contentOrNull ?: "changed"
                val json = """{"id":"n1","title":"$title","data":{"content":{"md":"$md"}}}"""
                exchange.responseHeaders.add("Content-Type", "application/json")
                exchange.sendResponseHeaders(200, json.length.toLong())
                response.write(json.toByteArray())
            }

            "/api/v1/notes/n1/pin" -> {
                val json = """{"id":"n1","title":"First note","is_pinned":false,"data":{"content":{"md":"hello"}}}"""
                exchange.responseHeaders.add("Content-Type", "application/json")
                exchange.sendResponseHeaders(200, json.length.toLong())
                response.write(json.toByteArray())
            }

            "/api/v1/notes/n1/delete" -> {
                noteDeleteCount += 1
                val json = """{"status":true}"""
                exchange.responseHeaders.add("Content-Type", "application/json")
                exchange.sendResponseHeaders(200, json.length.toLong())
                response.write(json.toByteArray())
            }

            "/api/v1/chats/new" -> {
                val body = exchange.requestBody.readBytes().toString(Charsets.UTF_8)
                savedChat = Json.parseToJsonElement(body).jsonObject["chat"]?.jsonObject
                val json = """{"id":"chat-1"}"""
                exchange.responseHeaders.add("Content-Type", "application/json")
                exchange.sendResponseHeaders(200, json.length.toLong())
                response.write(json.toByteArray())
            }

            "/api/v1/chats/reasoning-chat" -> {
                val json = """
                    {
                      "id": "reasoning-chat",
                      "title": "Reasoning chat",
                      "chat": {
                        "history": {
                          "currentId": "assistant-1",
                          "messages": {
                            "assistant-1": {
                              "id": "assistant-1",
                              "role": "assistant",
                              "done": true,
                              "timestamp": 1767225601,
                              "output": [
                                {
                                  "type": "reasoning",
                                  "status": "completed",
                                  "content": [
                                    {"type": "output_text", "text": "The user wants a joke."}
                                  ]
                                },
                                {
                                  "type": "message",
                                  "content": [
                                    {"type": "output_text", "text": "Here is one."}
                                  ]
                                }
                              ]
                            }
                          }
                        }
                      }
                    }
                """.trimIndent()
                exchange.responseHeaders.add("Content-Type", "application/json")
                exchange.sendResponseHeaders(200, json.length.toLong())
                response.write(json.toByteArray())
            }

            "/api/v1/chats/status-chat" -> {
                val json = """
                    {
                      "id": "status-chat",
                      "title": "Status chat",
                      "chat": {
                        "history": {
                          "currentId": "assistant-1",
                          "messages": {
                            "assistant-1": {
                              "id": "assistant-1",
                              "role": "assistant",
                              "content": "Hi!",
                              "done": true,
                              "timestamp": 1767225601,
                              "meta": {
                                "nuiStatusHistory": [
                                  {
                                    "action": "web_search",
                                    "description": "Searched 2 sites",
                                    "done": true,
                                    "error": false,
                                    "hidden": false
                                  }
                                ]
                              }
                            }
                          }
                        }
                      }
                    }
                """.trimIndent()
                exchange.responseHeaders.add("Content-Type", "application/json")
                exchange.sendResponseHeaders(200, json.length.toLong())
                response.write(json.toByteArray())
            }

            "/api/v1/chats/attachment-chat" -> {
                val json = """
                    {
                      "id": "attachment-chat",
                      "title": "Attachment chat",
                      "chat": {
                        "history": {
                          "currentId": "user-1",
                          "messages": {
                            "user-1": {
                              "id": "user-1",
                              "role": "user",
                              "done": true,
                              "timestamp": 1767225601,
                              "content": "Here's the screenshot and the log.",
                              "files": [
                                {"type":"image","id":"file-image-1","name":"Screenshot.png","content_type":"image/png","url":"file-image-1"},
                                {"type":"file","id":"file-log-1","name":"log.txt","content_type":"text/plain","url":"file-log-1"}
                              ]
                            }
                          }
                        }
                      }
                    }
                """.trimIndent()
                exchange.responseHeaders.add("Content-Type", "application/json")
                exchange.sendResponseHeaders(200, json.length.toLong())
                response.write(json.toByteArray())
            }

            "/api/v1/chats/chat-1" -> {
                val json = when (exchange.requestMethod) {
                    "POST" -> {
                        renameBody = exchange.requestBody.readBytes().toString(Charsets.UTF_8)
                        """{"id":"chat-1"}"""
                    }
                    "DELETE" -> {
                        deleteCount += 1
                        """{"status":true}"""
                    }
                    else -> savedChat?.toString()
                        ?: """{"id":"chat-1","title":"Chat","models":["model-1"],"messages":[]}"""
                }
                exchange.responseHeaders.add("Content-Type", "application/json")
                exchange.sendResponseHeaders(200, json.length.toLong())
                response.write(json.toByteArray())
            }

            "/api/v1/chats/" -> {
                val json = """{"data":[{"id":"chat-1","title":"Saved chat","updated_at":10}]}"""
                exchange.responseHeaders.add("Content-Type", "application/json")
                exchange.sendResponseHeaders(200, json.length.toLong())
                response.write(json.toByteArray())
            }

            "/api/v1/files/" -> {
                fileUploadBody = exchange.requestBody.readBytes().toString(Charsets.UTF_8)
                val json = """{"id":"file-1"}"""
                exchange.responseHeaders.add("Content-Type", "application/json")
                exchange.sendResponseHeaders(200, json.length.toLong())
                response.write(json.toByteArray())
            }

            "/api/v1/files/file-1/process/status" -> {
                val json = """{"status":"completed"}"""
                exchange.responseHeaders.add("Content-Type", "application/json")
                exchange.sendResponseHeaders(200, json.length.toLong())
                response.write(json.toByteArray())
            }

            "/api/v1/chats/chat-1/messages/assistant-1/resolve" -> {
                resolveBody = exchange.requestBody.readBytes().toString(Charsets.UTF_8)
                val json = """{}"""
                exchange.responseHeaders.add("Content-Type", "application/json")
                exchange.sendResponseHeaders(200, json.length.toLong())
                response.write(json.toByteArray())
            }

            "/api/tasks/chat/chat-1/stop" -> {
                stopCount += 1
                val json = """{"status":true}"""
                exchange.responseHeaders.add("Content-Type", "application/json")
                exchange.sendResponseHeaders(200, json.length.toLong())
                response.write(json.toByteArray())
            }

            else -> exchange.sendResponseHeaders(404, -1)
        }
        exchange.close()
    }
}

private class FakeSocketIOClient(
    override val sessionId: String,
    private val failConnect: Boolean = false,
) : SocketIOClient {
    private val channel = Channel<SocketIOEvent>(Channel.UNLIMITED)
    override val events = channel.receiveAsFlow()
    private var closed = false

    override suspend fun connect() {
        if (failConnect) throw NuiError.Network("Socket connect failed.")
    }

    override suspend fun sendEvent(name: String, payload: kotlinx.serialization.json.JsonElement) = Unit

    val acknowledgements = mutableListOf<Pair<Int, kotlinx.serialization.json.JsonElement>>()

    override suspend fun acknowledge(id: Int, payload: kotlinx.serialization.json.JsonElement) {
        acknowledgements.add(id to payload)
    }

    override fun close() {
        closed = true
        channel.close()
    }

    fun emit(event: SocketIOEvent) {
        channel.trySend(event)
    }
}
