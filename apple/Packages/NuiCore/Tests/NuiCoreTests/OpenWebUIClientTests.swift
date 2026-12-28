import Foundation
@testable import NuiCore
import XCTest

@MainActor
final class OpenWebUIClientTests: XCTestCase {
    override func tearDown() {
        MockURLProtocol.handler = nil
        super.tearDown()
    }

    func testSignInDecodesIdentityAndSendsCredentials() async throws {
        MockURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.path, "/api/v1/auths/signin")
            XCTAssertEqual(request.httpMethod, "POST")
            let body = try XCTUnwrap(requestBody(request))
            let json = try XCTUnwrap(
                JSONSerialization.jsonObject(with: body) as? [String: String]
            )
            XCTAssertEqual(json["email"], "user@example.test")
            XCTAssertEqual(json["password"], "secret")
            return (
                response(request, status: 200),
                Data(
                    """
                    {
                      "token": "token-1",
                      "id": "user-1",
                      "email": "user@example.test",
                      "name": "Alex",
                      "role": "user",
                      "profile_image_url": "/avatar.png"
                    }
                    """.utf8
                )
            )
        }

        let result = try await OpenWebUIClient.signIn(
            baseURL: "https://example.test",
            email: "user@example.test",
            password: "secret",
            session: testSession()
        )

        XCTAssertEqual(result.token, "token-1")
        XCTAssertEqual(result.user.id, "user-1")
        XCTAssertEqual(result.user.profileImageURL, "/avatar.png")
    }

    func testListConversationsUsesBearerAndDecodesDefaults() async throws {
        MockURLProtocol.handler = { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer token-1")
            XCTAssertEqual(request.url?.path, "/api/v1/chats")
            XCTAssertEqual(request.url?.query, "page=1&include_folders=true")
            return (
                response(request, status: 200),
                Data(
                    """
                    [
                      {"id":"chat-1","title":"Stored chat","updated_at":1767225600},
                      {"id":"chat-2","title":"Pinned","pinned":true,"archived":false}
                    ]
                    """.utf8
                )
            )
        }

        let client = try OpenWebUIClient(
            baseURL: "https://example.test",
            token: "token-1",
            session: testSession()
        )
        let conversations = try await client.listConversations()

        XCTAssertEqual(conversations.count, 2)
        XCTAssertEqual(conversations[0].title, "Stored chat")
        XCTAssertFalse(conversations[0].pinned)
        XCTAssertTrue(conversations[1].pinned)
    }

    func testListConversationsRequestsPageParameter() async throws {
        MockURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.path, "/api/v1/chats")
            XCTAssertEqual(request.url?.query, "page=3&include_folders=true")
            return (
                response(request, status: 200),
                Data("[]".utf8)
            )
        }

        let client = try OpenWebUIClient(
            baseURL: "https://example.test",
            token: "token-1",
            session: testSession()
        )
        let conversations = try await client.listConversations(page: 3)
        XCTAssertTrue(conversations.isEmpty)
    }

    func testLoadChatFollowsCurrentBranchAndPreservesRawFields() async throws {
        MockURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.path, "/api/v1/chats/chat-1")
            return (
                response(request, status: 200),
                Data(
                    """
                    {
                      "id": "chat-1",
                      "title": "Branch chat",
                      "chat": {
                        "models": ["nui-model"],
                        "future_field": {"keep": true},
                        "history": {
                          "currentId": "assistant-active",
                          "messages": {
                            "user-1": {
                              "id": "user-1",
                              "parentId": null,
                              "role": "user",
                              "content": "Hello",
                              "timestamp": 1767225600,
                              "new_server_field": 9007199254740993
                            },
                            "assistant-active": {
                              "id": "assistant-active",
                              "parentId": "user-1",
                              "role": "assistant",
                              "content": "Active answer",
                              "model": "nui-model",
                              "done": true,
                              "timestamp": 1767225601
                            },
                            "assistant-stale": {
                              "id": "assistant-stale",
                              "parentId": "user-1",
                              "role": "assistant",
                              "content": "Other branch",
                              "timestamp": 1767225602
                            }
                          }
                        }
                      }
                    }
                    """.utf8
                )
            )
        }

        let client = try OpenWebUIClient(
            baseURL: "https://example.test",
            token: "token-1",
            session: testSession()
        )
        let chat = try await client.loadChat(id: "chat-1")

        XCTAssertEqual(chat.title, "Branch chat")
        XCTAssertEqual(chat.messages.map(\.id), ["user-1", "assistant-active"])
        XCTAssertEqual(chat.messages[1].content, "Active answer")
        XCTAssertEqual(
            chat.messages[0].raw["new_server_field"]?.intValue,
            9_007_199_254_740_993
        )
    }

    func testLoadChatRestoresReasoningFromOutputItems() async throws {
        MockURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.path, "/api/v1/chats/chat-1")
            return (
                response(request, status: 200),
                Data(
                    """
                    {
                      "id": "chat-1",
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
                    """.utf8
                )
            )
        }

        let client = try OpenWebUIClient(
            baseURL: "https://example.test",
            token: "token-1",
            session: testSession()
        )
        let chat = try await client.loadChat(id: "chat-1")

        XCTAssertEqual(chat.messages.count, 1)
        XCTAssertEqual(chat.messages[0].content, "Here is one.")
        XCTAssertEqual(chat.messages[0].reasoning, "The user wants a joke.")
    }

    func testListsModelsAndFiltersBatchEntries() async throws {
        MockURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.path, "/api/models")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer token-1")
            return (
                response(request, status: 200),
                Data(
                    """
                    {"data":[
                      {"id":"nui-model","name":"Nui Model","owned_by":"local"},
                      {"id":"embed:batch","owned_by":"local"}
                    ]}
                    """.utf8
                )
            )
        }
        let client = try OpenWebUIClient(
            baseURL: "https://example.test",
            token: "token-1",
            session: testSession()
        )

        let models = try await client.listModels()
        XCTAssertEqual(models.map(\.id), ["nui-model"])
        XCTAssertEqual(models[0].name, "Nui Model")
    }

    func testStreamsSSEAndPreservesUnknownChatFieldsWhenSaving() async throws {
        MockURLProtocol.handler = { request in
            if request.url?.path == "/api/chat/completions" {
                let body = try XCTUnwrap(requestBody(request))
                let json = try XCTUnwrap(
                    JSONSerialization.jsonObject(with: body) as? [String: Any]
                )
                XCTAssertEqual(json["model"] as? String, "nui-model")
                XCTAssertEqual(json["stream"] as? Bool, true)
                return (
                    response(request, status: 200),
                    Data(
                        """
                        data: {"choices":[{"delta":{"reasoning_content":"Consider "}}]}

                        data: {"choices":[{"delta":{"content":"Hel"}}]}

                        data: {"choices":[{"delta":{"content":"lo"}}]}

                        data: [DONE]

                        """.utf8
                    )
                )
            }

            if request.url?.path == "/api/v1/chats/chat-1" {
                let body = try XCTUnwrap(requestBody(request))
                let json = try XCTUnwrap(
                    JSONSerialization.jsonObject(with: body) as? [String: Any]
                )
                let chat = try XCTUnwrap(json["chat"] as? [String: Any])
                let history = try XCTUnwrap(chat["history"] as? [String: Any])
                let messages = try XCTUnwrap(history["messages"] as? [String: Any])
                let user = try XCTUnwrap(messages["user-1"] as? [String: Any])
                let assistant = try XCTUnwrap(messages["assistant-1"] as? [String: Any])
                XCTAssertEqual(user["childrenIds"] as? [String], ["assistant-1"])
                XCTAssertEqual(assistant["parentId"] as? String, "user-1")
                XCTAssertEqual(chat["system"] as? String, "Preserve me")
                XCTAssertEqual(chat["unknown_flag"] as? Bool, true)
                return (response(request, status: 200), Data(#"{"id":"saved"}"#.utf8))
            }

            XCTFail("Unexpected request: \(request.url?.absoluteString ?? "nil")")
            return (response(request, status: 500), Data())
        }

        let client = try OpenWebUIClient(
            baseURL: "https://example.test",
            token: "token-1",
            session: testSession()
        )
        let user = ChatMessage(
            id: "user-1",
            role: "user",
            content: "Hello",
            parentID: nil,
            timestamp: 1_767_225_600,
            model: nil,
            done: true,
            raw: [:]
        )
        var events: [ChatStreamEvent] = []
        for try await event in client.streamChat(model: "nui-model", messages: [user]) {
            events.append(event)
        }
        XCTAssertEqual(
            events,
            [.reasoning("Consider "), .text("Hel"), .text("lo"), .done]
        )

        let assistant = ChatMessage(
            id: "assistant-1",
            role: "assistant",
            content: "Hello",
            parentID: "user-1",
            timestamp: 1_767_225_601,
            model: "nui-model",
            done: true,
            raw: [:]
        )
        let savedID = try await client.saveChat(
            conversationID: "chat-1",
            title: "Hello",
            model: "nui-model",
            messages: [user, assistant],
            rawChat: ["system": .string("Preserve me"), "unknown_flag": .bool(true)]
        )
        // Open WebUI may assign its own chat ID; the server identity wins.
        XCTAssertEqual(savedID, "saved")
    }

    func testSaveChatWritesVoiceMetaAndLoadChatPreservesIt() async throws {
        let bodies = PathBox()
        MockURLProtocol.handler = { request in
            if request.url?.path == "/api/v1/chats/new" {
                let body = try XCTUnwrap(requestBody(request))
                bodies.values.append(String(decoding: body, as: UTF8.self))
                return (response(request, status: 200), Data(#"{"id":"chat-1"}"#.utf8))
            }
            if request.url?.path == "/api/v1/chats/chat-1" {
                return (
                    response(request, status: 200),
                    Data(
                        """
                        {
                          "id": "chat-1",
                          "title": "Voice",
                          "chat": {
                            "history": {
                              "currentId": "m1",
                              "messages": {
                                "m1": {
                                  "id": "m1",
                                  "role": "user",
                                  "content": "Hello",
                                  "meta": {
                                    "custom": {"keep": true},
                                    "voice": {
                                      "call_id": "call-1",
                                      "input_item_id": "input-1",
                                      "model": "model-1",
                                      "voice": true
                                    }
                                  }
                                }
                              }
                            }
                          }
                        }
                        """.utf8
                    )
                )
            }
            XCTFail("Unexpected request: \(request.url?.absoluteString ?? "nil")")
            return (response(request, status: 500), Data())
        }
        let client = try OpenWebUIClient(
            baseURL: "https://example.test",
            token: "token-1",
            session: testSession()
        )
        let meta = VoiceMetadata.merge(
            ["custom": .object(["keep": .bool(true)])],
            patch: VoiceMetadata.user(
                callID: "call-1",
                inputItemID: "input-1",
                model: "model-1"
            )
        )
        let saved = try await client.saveChat(
            conversationID: nil,
            title: "Voice",
            model: "model-1",
            messages: [
                ChatMessage(
                    id: "m1",
                    role: "user",
                    content: "Hello",
                    parentID: nil,
                    timestamp: 1_700_000_000,
                    model: nil,
                    done: true,
                    raw: ["meta": .object(meta)]
                ),
            ]
        )
        XCTAssertEqual(saved, "chat-1")
        let savedBody = try XCTUnwrap(bodies.values.last)
        XCTAssertTrue(savedBody.contains("\"meta\""))
        XCTAssertTrue(savedBody.contains("\"call_id\":\"call-1\""))
        XCTAssertTrue(savedBody.contains("\"input_item_id\":\"input-1\""))
        XCTAssertTrue(savedBody.contains("\"custom\""))

        let loaded = try await client.loadChat(id: "chat-1")
        let loadedMeta = try XCTUnwrap(loaded.messages.first?.raw["meta"]?.objectValue)
        XCTAssertEqual(VoiceMetadata.callID(loadedMeta), "call-1")
        XCTAssertEqual(loadedMeta["custom"]?["keep"]?.boolValue, true)
    }

    func testUploadsMultipartAndWaitsForProcessing() async throws {
        MockURLProtocol.handler = { request in
            if request.url?.path == "/api/v1/files" || request.url?.path == "/api/v1/files/" {
                XCTAssertEqual(request.httpMethod, "POST")
                XCTAssertTrue(
                    request.value(forHTTPHeaderField: "Content-Type")?
                        .hasPrefix("multipart/form-data; boundary=") == true
                )
                let body = try XCTUnwrap(requestBody(request))
                let text = String(decoding: body, as: UTF8.self)
                XCTAssertTrue(text.contains("filename=\"note.txt\""))
                XCTAssertTrue(text.contains("native attachment"))
                return (response(request, status: 200), Data(#"{"id":"file-1"}"#.utf8))
            }
            if request.url?.path == "/api/v1/files/file-1/process/status" {
                return (response(request, status: 200), Data(#"{"status":"completed"}"#.utf8))
            }
            XCTFail("Unexpected request: \(request.url?.absoluteString ?? "nil")")
            return (response(request, status: 500), Data())
        }
        let client = try OpenWebUIClient(
            baseURL: "https://example.test",
            token: "token-1",
            session: testSession()
        )
        let attachment = ChatAttachment(
            name: "note.txt",
            mimeType: "text/plain",
            data: Data("native attachment".utf8)
        )
        let id = try await client.uploadFile(attachment)
        XCTAssertEqual(id, "file-1")
        try await client.waitForFileProcessing(id: id)
    }

    func testDownloadFileUsesBearerAndReturnsRawBytes() async throws {
        MockURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.path, "/api/v1/files/file-1/content")
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer token-1")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "*/*")
            return (response(request, status: 200), Data([0x89, 0x50, 0x4E, 0x47]))
        }
        let client = try OpenWebUIClient(
            baseURL: "https://example.test",
            token: "token-1",
            session: testSession()
        )
        let data = try await client.downloadFile(id: "file-1")
        XCTAssertEqual(data, Data([0x89, 0x50, 0x4E, 0x47]))
    }

    func testExportConversationReturnsFullPrettyPrintedDocument() async throws {
        MockURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.path, "/api/v1/chats/chat-1")
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer token-1")
            return (
                response(request, status: 200),
                Data(
                    """
                    {"chat":{"id":"chat-1","title":"Title","history":{"messages":{}}},"unknown_field":true}
                    """.utf8
                )
            )
        }
        let client = try OpenWebUIClient(
            baseURL: "https://example.test",
            token: "token-1",
            session: testSession()
        )
        let data = try await client.exportConversation(id: "chat-1")
        let text = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(text.contains("\n"), "Export should be pretty-printed")
        let root = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        XCTAssertEqual(root["unknown_field"] as? Bool, true)
        let chat = try XCTUnwrap(root["chat"] as? [String: Any])
        XCTAssertEqual(chat["title"] as? String, "Title")
    }

    func testStopAndToolResolutionUseAuthoritativeEndpoints() async throws {
        let paths = PathBox()
        MockURLProtocol.handler = { request in
            paths.values.append(request.url?.path ?? "")
            let body = requestBody(request) ?? Data()
            if request.url?.path == "/api/v1/chats/chat-1/messages/assistant-1/resolve" {
                let json = try XCTUnwrap(
                    JSONSerialization.jsonObject(with: body) as? [String: Any]
                )
                XCTAssertEqual(json["call_id"] as? String, "call-1")
                XCTAssertEqual(json["action"] as? String, "approve")
            }
            if request.url?.path == "/api/v1/chats/chat-1/messages/assistant-2/resolve" {
                let json = try XCTUnwrap(
                    JSONSerialization.jsonObject(with: body) as? [String: Any]
                )
                XCTAssertEqual(json["call_id"] as? String, "ask-1")
                XCTAssertEqual(json["action"] as? String, "answer")
                XCTAssertNotNil(json["answers"])
            }
            return (response(request, status: 200), Data("{}".utf8))
        }
        let client = try OpenWebUIClient(
            baseURL: "https://example.test",
            token: "token-1",
            session: testSession()
        )

        try await client.stopChatTask(chatID: "chat-1")
        try await client.resolveToolCall(
            chatID: "chat-1",
            messageID: "assistant-1",
            callID: "call-1",
            approve: true
        )
        try await client.resolveAskUser(
            chatID: "chat-1",
            messageID: "assistant-2",
            callID: "ask-1",
            answers: .object(["q1": .string("A")]),
            cancelled: false
        )

        XCTAssertEqual(
            paths.values,
            [
                "/api/tasks/chat/chat-1/stop",
                "/api/v1/chats/chat-1/messages/assistant-1/resolve",
                "/api/v1/chats/chat-1/messages/assistant-2/resolve",
            ]
        )
    }

    func testUnauthorizedResponseBecomesAuthenticationRejection() async throws {
        MockURLProtocol.handler = { request in
            (
                response(request, status: 401),
                Data(#"{"detail":"Invalid token"}"#.utf8)
            )
        }
        let client = try OpenWebUIClient(
            baseURL: "https://example.test",
            token: "bad-token",
            session: testSession()
        )

        do {
            _ = try await client.validateSession()
            XCTFail("Expected authentication rejection")
        } catch let error as NuiError {
            XCTAssertTrue(error.isAuthenticationRejection)
            XCTAssertEqual(error.userMessage, "Invalid token")
        }
    }

    func testExpiredAccessTokenRefreshesBeforeRequest() async throws {
        let paths = PathBox()
        let refreshed = CredentialsBox()
        let future = Int64(Date().timeIntervalSince1970) + 900
        MockURLProtocol.handler = { request in
            let path = request.url?.path ?? ""
            paths.values.append(path)
            switch path {
            case "/api/v1/auths/sessions/refresh":
                let body = try XCTUnwrap(requestBody(request))
                let json = try XCTUnwrap(
                    JSONSerialization.jsonObject(with: body) as? [String: Any]
                )
                XCTAssertEqual(json["refresh_token"] as? String, "refresh-1")
                return (
                    response(request, status: 200),
                    Data(
                        """
                        {
                          "session_id": "session-1",
                          "token": "token-2",
                          "token_type": "Bearer",
                          "expires_at": \(future),
                          "refresh_token": "refresh-2",
                          "refresh_expires_at": \(future + 3600)
                        }
                        """.utf8
                    )
                )
            case "/api/v1/chats":
                XCTAssertEqual(
                    request.value(forHTTPHeaderField: "Authorization"),
                    "Bearer token-2"
                )
                return (response(request, status: 200), Data("[]".utf8))
            default:
                XCTFail("Unexpected path \(path)")
                return (response(request, status: 500), Data())
            }
        }
        let client = try OpenWebUIClient(
            baseURL: "https://example.test",
            token: "token-1",
            refreshToken: "refresh-1",
            expiresAt: Int64(Date().timeIntervalSince1970) - 60,
            session: testSession(),
            onSessionRefreshed: { credentials in
                refreshed.values.append(credentials)
            }
        )

        let conversations = try await client.listConversations()

        XCTAssertTrue(conversations.isEmpty)
        XCTAssertEqual(paths.values, ["/api/v1/auths/sessions/refresh", "/api/v1/chats"])
        XCTAssertEqual(refreshed.values.last?.token, "token-2")
        XCTAssertEqual(refreshed.values.last?.refreshToken, "refresh-2")
        XCTAssertEqual(refreshed.values.last?.sessionID, "session-1")
        let currentToken = await Task { client.token }.value
        XCTAssertEqual(currentToken, "token-2")
    }

    func testUnauthorizedRequestRefreshesAndRetriesOnce() async throws {
        let paths = PathBox()
        let future = Int64(Date().timeIntervalSince1970) + 900
        MockURLProtocol.handler = { request in
            let path = request.url?.path ?? ""
            paths.values.append(path)
            if path == "/api/v1/auths" || path == "/api/v1/auths/" {
                let auth = request.value(forHTTPHeaderField: "Authorization")
                if auth == "Bearer token-1" {
                    return (
                        response(request, status: 401),
                        Data(#"{"detail":"Invalid token"}"#.utf8)
                    )
                }
                XCTAssertEqual(auth, "Bearer token-2")
                return (
                    response(request, status: 200),
                    Data(
                        """
                        {"id":"user-1","email":"user@example.test","name":"Alex","role":"user"}
                        """.utf8
                    )
                )
            }
            if path == "/api/v1/auths/sessions/refresh" {
                return (
                    response(request, status: 200),
                    Data(
                        """
                        {"session_id":"session-1","token":"token-2","expires_at":\(future),"refresh_token":"refresh-2"}
                        """.utf8
                    )
                )
            }
            XCTFail("Unexpected path \(path)")
            return (response(request, status: 500), Data())
        }
        let client = try OpenWebUIClient(
            baseURL: "https://example.test",
            token: "token-1",
            refreshToken: "refresh-1",
            expiresAt: future,
            session: testSession()
        )

        let user = try await client.validateSession()

        XCTAssertEqual(user.id, "user-1")
        XCTAssertEqual(
            paths.values,
            ["/api/v1/auths", "/api/v1/auths/sessions/refresh", "/api/v1/auths"]
        )
    }

    func testRefreshRetriesReuseRequestIDAfterTransientFailure() async throws {
        let requestIDs = StringListBox()
        let attempts = CounterBox()
        let future = Int64(Date().timeIntervalSince1970) + 900
        MockURLProtocol.handler = { request in
            let path = request.url?.path ?? ""
            if path == "/api/v1/auths/sessions/refresh" {
                let body = try XCTUnwrap(requestBody(request))
                let json = try XCTUnwrap(
                    JSONSerialization.jsonObject(with: body) as? [String: Any]
                )
                requestIDs.append(try XCTUnwrap(json["request_id"] as? String))
                if attempts.increment() == 1 {
                    return (response(request, status: 503), Data(#"{"detail":"Unavailable"}"#.utf8))
                }
                return (
                    response(request, status: 200),
                    Data(
                        """
                        {"session_id":"session-1","token":"token-2","expires_at":\(future),"refresh_token":"refresh-2"}
                        """.utf8
                    )
                )
            }
            if path == "/api/v1/chats" {
                XCTAssertEqual(
                    request.value(forHTTPHeaderField: "Authorization"),
                    "Bearer token-2"
                )
                return (response(request, status: 200), Data("[]".utf8))
            }
            XCTFail("Unexpected path \(path)")
            return (response(request, status: 500), Data())
        }
        let client = try OpenWebUIClient(
            baseURL: "https://example.test",
            token: "token-1",
            refreshToken: "refresh-1",
            expiresAt: Int64(Date().timeIntervalSince1970) - 60,
            session: testSession()
        )

        do {
            _ = try await client.listConversations()
            XCTFail("Expected transient refresh failure")
        } catch let error as NuiError {
            XCTAssertFalse(error.isAuthenticationRejection)
            XCTAssertEqual(error, .remote("Unavailable", code: 503))
        }

        let restarted = try OpenWebUIClient(
            baseURL: "https://example.test",
            token: "token-1",
            refreshToken: "refresh-1",
            expiresAt: Int64(Date().timeIntervalSince1970) - 60,
            session: testSession()
        )
        _ = try await restarted.listConversations()
        XCTAssertEqual(requestIDs.values.count, 2)
        XCTAssertEqual(requestIDs.values[0], requestIDs.values[1])
    }

    func testNativeSessionUpgradeEligibilityRequiresSessionJWT() {
        func jwt(_ payload: String) -> String {
            let encoded = Data(payload.utf8).base64EncodedString()
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
            return "e30.\(encoded).sig"
        }
        XCTAssertTrue(
            OpenWebUISessionToken.canUpgradeToNativeSession(
                jwt(#"{"id":"user-1","sid":"session-1","typ":"session"}"#)
            )
        )
        XCTAssertFalse(OpenWebUISessionToken.canUpgradeToNativeSession("sk-api-key"))
        XCTAssertFalse(
            OpenWebUISessionToken.canUpgradeToNativeSession(jwt(#"{"id":"user-1"}"#))
        )
        XCTAssertFalse(OpenWebUISessionToken.canUpgradeToNativeSession("opaque-token"))
    }

    func testTransientRefreshFailureIsNotAuthenticationRejection() async throws {
        let future = Int64(Date().timeIntervalSince1970) + 900
        MockURLProtocol.handler = { request in
            let path = request.url?.path ?? ""
            switch path {
            case "/api/v1/auths", "/api/v1/auths/":
                return (response(request, status: 401), Data(#"{"detail":"Invalid token"}"#.utf8))
            case "/api/v1/auths/sessions/refresh":
                return (response(request, status: 503), Data(#"{"detail":"Unavailable"}"#.utf8))
            default:
                XCTFail("Unexpected path \(path)")
                return (response(request, status: 500), Data())
            }
        }
        let client = try OpenWebUIClient(
            baseURL: "https://example.test",
            token: "token-1",
            refreshToken: "refresh-1",
            expiresAt: future,
            session: testSession()
        )

        do {
            _ = try await client.validateSession()
            XCTFail("Expected transient refresh failure")
        } catch let error as NuiError {
            XCTAssertFalse(error.isAuthenticationRejection)
            XCTAssertEqual(error, .remote("Unavailable", code: 503))
        }
    }

    func testCreateNativeSessionExchangesBootstrapToken() async throws {
        let future = Int64(Date().timeIntervalSince1970) + 900
        MockURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.path, "/api/v1/auths/sessions")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer bootstrap")
            let body = try XCTUnwrap(requestBody(request))
            let json = try XCTUnwrap(
                JSONSerialization.jsonObject(with: body) as? [String: Any]
            )
            XCTAssertEqual(json["name"] as? String, "Nui on iOS")
            return (
                response(request, status: 200),
                Data(
                    """
                    {"session_id":"session-1","token":"token-2","expires_at":\(future),"refresh_token":"refresh-2"}
                    """.utf8
                )
            )
        }
        let client = try OpenWebUIClient(
            baseURL: "https://example.test",
            token: "bootstrap",
            session: testSession()
        )

        let session = try await client.createNativeSession(name: "Nui on iOS")

        XCTAssertEqual(session.token, "token-2")
        XCTAssertEqual(session.refreshToken, "refresh-2")
        XCTAssertEqual(session.sessionID, "session-1")
        XCTAssertEqual(session.expiresAt, future)
    }
}

private final class CredentialsBox: @unchecked Sendable {
    var values: [OpenWebUISessionCredentials] = []
}

private final class StringListBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String] = []

    var values: [String] {
        lock.withLock { storage }
    }

    func append(_ value: String) {
        lock.withLock { storage.append(value) }
    }
}

private final class CounterBox: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func increment() -> Int {
        lock.withLock {
            count += 1
            return count
        }
    }
}

private func requestBody(_ request: URLRequest) -> Data? {
    if let body = request.httpBody { return body }
    guard let stream = request.httpBodyStream else { return nil }
    stream.open()
    defer { stream.close() }

    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 4_096)
    while stream.hasBytesAvailable {
        let count = stream.read(&buffer, maxLength: buffer.count)
        if count <= 0 { break }
        data.append(buffer, count: count)
    }
    return data
}

private func response(_ request: URLRequest, status: Int) -> HTTPURLResponse {
    HTTPURLResponse(
        url: request.url!,
        statusCode: status,
        httpVersion: "HTTP/1.1",
        headerFields: ["Content-Type": "application/json"]
    )!
}

private func testSession() -> URLSession {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [MockURLProtocol.self]
    configuration.httpCookieStorage = nil
    configuration.urlCache = nil
    return URLSession(configuration: configuration)
}

private final class PathBox: @unchecked Sendable {
    var values: [String] = []
}

private final class MockURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: (@Sendable (URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
