import Foundation
@testable import NuiCore
import XCTest

final class SocketIOCodecTests: XCTestCase {
    func testConnectAndEventEncoding() throws {
        XCTAssertEqual(
            try SocketIOCodec.connect(auth: ["token": .string("abc")]),
            #"40{"token":"abc"}"#
        )
        XCTAssertEqual(
            try SocketIOCodec.encodeEvent(
                "events",
                payload: .object(["chat_id": .string("chat-1")])
            ),
            #"42["events",{"chat_id":"chat-1"}]"#
        )
    }

    func testParsesEventsWithAndWithoutAcknowledgement() throws {
        let plain = try SocketIOCodec.parse(
            #"42["events",{"chat_id":"chat-1","data":{"type":"status"}}]"#
        )
        XCTAssertEqual(
            plain,
            .event(
                name: "events",
                payload: .object([
                    "chat_id": .string("chat-1"),
                    "data": .object(["type": .string("status")]),
                ]),
                acknowledgementID: nil
            )
        )

        let ackable = try SocketIOCodec.parse(
            #"427["events",{"data":{"type":"request:user_input"}}]"#
        )
        XCTAssertEqual(
            ackable,
            .event(
                name: "events",
                payload: .object([
                    "data": .object(["type": .string("request:user_input")]),
                ]),
                acknowledgementID: 7
            )
        )
    }

    func testParsesServerAcknowledgementAndEncodesClientAck() throws {
        XCTAssertEqual(
            try SocketIOCodec.parse(#"431{"status":true,"task_ids":["task-1"]}"#),
            .acknowledgement(
                id: 1,
                payload: .object([
                    "status": .bool(true),
                    "task_ids": .array([.string("task-1")]),
                ])
            )
        )
        XCTAssertEqual(
            try SocketIOCodec.encodeAck(
                id: 7,
                payload: .object(["status": .string("answered")])
            ),
            #"437{"status":"answered"}"#
        )
    }

    func testReducesChatCompletionDeltaReplaceAndTerminal() {
        let deltaObject: JSONObject = [
            "data": .object([
                "type": .string("response:completion"),
                "data": .object([
                    "type": .string("response.output_text.delta"),
                    "delta": .string("Hel"),
                ]),
            ]),
        ]
        let delta = OpenWebUIClient.reduceSocketEvent(
            object: deltaObject,
            ackID: nil,
            messageID: "assistant-1"
        )
        XCTAssertEqual(delta.events, [.text("Hel")])
        XCTAssertFalse(delta.terminal)

        let replaceObject: JSONObject = [
            "data": .object([
                "type": .string("chat:completion"),
                "data": .object([
                    "content": .string("Hello"),
                    "done": .bool(true),
                ]),
            ]),
        ]
        let replace = OpenWebUIClient.reduceSocketEvent(
            object: replaceObject,
            ackID: nil,
            messageID: "assistant-1"
        )
        XCTAssertEqual(replace.events, [.replace("Hello")])
        XCTAssertTrue(replace.terminal)
    }

    func testStatusFramePreservesActionDoneAndSearchCount() {
        let object: JSONObject = [
            "data": .object([
                "type": .string("status"),
                "data": .object([
                    "action": .string("web_search"),
                    "description": .string("Searched {{count}} sites"),
                    "done": .bool(true),
                    "urls": .array([
                        .string("https://example.com/a"),
                        .string("https://example.com/b"),
                    ]),
                    "count": .number(2),
                ]),
            ]),
        ]
        let result = OpenWebUIClient.reduceSocketEvent(
            object: object,
            ackID: nil,
            messageID: "assistant-1"
        )
        XCTAssertEqual(
            result.events,
            [
                .status(
                    SocketStatus(
                        action: "web_search",
                        description: "Searched {{count}} sites",
                        done: true,
                        urls: [
                            "https://example.com/a",
                            "https://example.com/b",
                        ],
                        count: 2
                    )
                ),
            ]
        )
        XCTAssertFalse(result.terminal)
    }

    func testCompletesWhenFinalFrameCarriesDoneAndOutputOnly() {
        // Open WebUI ends a turn with `{done: true, output: [...]}` and no
        // content; the reducer must still terminate instead of leaving the
        // client streaming forever.
        let object: JSONObject = [
            "data": .object([
                "type": .string("chat:completion"),
                "data": .object([
                    "done": .bool(true),
                    "output": .array([]),
                ]),
            ]),
        ]
        let result = OpenWebUIClient.reduceSocketEvent(
            object: object,
            ackID: nil,
            messageID: "assistant-1"
        )
        XCTAssertEqual(result.events, [.completed])
        XCTAssertTrue(result.terminal)
    }

    func testTerminatesSourcesFrameWhenDoneIsSet() {
        let object: JSONObject = [
            "data": .object([
                "type": .string("chat:completion"),
                "data": .object([
                    "done": .bool(true),
                    "sources": .array([]),
                ]),
            ]),
        ]
        let result = OpenWebUIClient.reduceSocketEvent(
            object: object,
            ackID: nil,
            messageID: "assistant-1"
        )
        XCTAssertEqual(result.events, [.sources(.array([]))])
        XCTAssertTrue(result.terminal)
    }

    func testProviderFinishReasonIsNotTerminalWithoutDoneFrame() {
        let object: JSONObject = [
            "data": .object([
                "type": .string("chat:completion"),
                "data": .object([
                    "choices": .array([
                        .object([
                            "delta": .object(["content": .string("Hello")]),
                            "finish_reason": .string("stop"),
                        ]),
                    ]),
                ]),
            ]),
        ]
        let result = OpenWebUIClient.reduceSocketEvent(
            object: object,
            ackID: nil,
            messageID: "assistant-1"
        )
        XCTAssertEqual(result.events, [.text("Hello")])
        XCTAssertFalse(result.terminal)

        let done: JSONObject = [
            "data": .object([
                "type": .string("chat:completion"),
                "data": .object(["done": .bool(true)]),
            ]),
        ]
        let completed = OpenWebUIClient.reduceSocketEvent(
            object: done,
            ackID: nil,
            messageID: "assistant-1"
        )
        XCTAssertEqual(completed.events, [.completed])
        XCTAssertTrue(completed.terminal)
    }

    func testToolTurnIgnoresProviderFinishReasonUntilDone() {
        // Web search runs as a native tool call. The provider's first
        // iteration stream carries the tool call and then its own
        // `finish_reason: "stop"`; Open WebUI pauses, runs the search, and
        // re-streams the answer on the same socket, ending with `done: true`.
        // The provider finish must not end the turn there.
        var reducer = SocketTurnReducer()
        let toolChunk: JSONObject = [
            "data": .object([
                "type": .string("chat:completion"),
                "data": .object([
                    "choices": .array([
                        .object([
                            "delta": .object([
                                "tool_calls": .array([
                                    .object([
                                        "id": .string("call-1"),
                                        "function": .object([
                                            "name": .string("search_web"),
                                            "arguments": .string(#"{"query":"AAPL price"}"#),
                                        ]),
                                    ]),
                                ]),
                            ]),
                            "finish_reason": .null,
                        ]),
                    ]),
                ]),
            ]),
        ]
        let first = reducer.reduce(
            object: toolChunk,
            ackID: nil,
            messageID: "assistant-1"
        )
        XCTAssertEqual(
            first.events,
            [
                .status(
                    SocketStatus(
                        action: "web_search",
                        description: "Searching the web",
                        done: false
                    )
                ),
            ]
        )
        XCTAssertFalse(first.terminal)
        XCTAssertTrue(reducer.sawToolCall)

        let providerFinish: JSONObject = [
            "data": .object([
                "type": .string("chat:completion"),
                "data": .object([
                    "choices": .array([
                        .object([
                            "delta": .object([:]),
                            "finish_reason": .string("stop"),
                        ]),
                    ]),
                ]),
            ]),
        ]
        let second = reducer.reduce(
            object: providerFinish,
            ackID: nil,
            messageID: "assistant-1"
        )
        XCTAssertEqual(second.events, [])
        XCTAssertFalse(second.terminal)

        let done: JSONObject = [
            "data": .object([
                "type": .string("chat:completion"),
                "data": .object([
                    "done": .bool(true),
                    "output": .array([]),
                ]),
            ]),
        ]
        let final = reducer.reduce(
            object: done,
            ackID: nil,
            messageID: "assistant-1"
        )
        XCTAssertEqual(final.events, [.completed])
        XCTAssertTrue(final.terminal)
    }

    func testDerivesLiveStatusFromFunctionCallOutputSnapshots() {
        var reducer = SocketTurnReducer()
        let call: JSONObject = [
            "data": .object([
                "type": .string("response:completion"),
                "data": .object([
                    "type": .string("response.output_item.added"),
                    "item": .object([
                        "type": .string("function_call"),
                        "id": .string("call-fetch"),
                        "call_id": .string("call-fetch"),
                        "name": .string("fetch_url"),
                        "arguments": .string(#"{"url":"https://x.com/ollama"}"#),
                        "status": .string("in_progress"),
                    ]),
                ]),
            ]),
        ]
        let started = reducer.reduce(
            object: call,
            ackID: nil,
            messageID: "assistant-1"
        )
        XCTAssertEqual(
            started.events,
            [
                .status(
                    SocketStatus(
                        action: "web_search",
                        description: "Reading the web page",
                        done: false
                    )
                ),
            ]
        )

        let completed: JSONObject = [
            "data": .object([
                "type": .string("chat:completion"),
                "data": .object([
                    "output": .array([
                        .object([
                            "type": .string("function_call"),
                            "id": .string("call-fetch"),
                            "call_id": .string("call-fetch"),
                            "name": .string("fetch_url"),
                            "arguments": .string("{}"),
                            "status": .string("completed"),
                        ]),
                        .object([
                            "type": .string("function_call_output"),
                            "id": .string("fco-1"),
                            "call_id": .string("call-fetch"),
                            "output": .array([]),
                            "status": .string("completed"),
                        ]),
                    ]),
                ]),
            ]),
        ]
        let finished = reducer.reduce(
            object: completed,
            ackID: nil,
            messageID: "assistant-1"
        )
        XCTAssertEqual(
            finished.events,
            [
                .status(
                    SocketStatus(
                        action: "web_search",
                        description: "Read the web page",
                        done: true
                    )
                ),
            ]
        )

        // Repeated output snapshots must not add duplicate rows.
        let repeated = reducer.reduce(
            object: completed,
            ackID: nil,
            messageID: "assistant-1"
        )
        XCTAssertEqual(repeated.events, [])
    }

    func testDerivesStatusFromResponsesWebSearchItem() {
        var reducer = SocketTurnReducer()
        let searching: JSONObject = [
            "data": .object([
                "type": .string("response:completion"),
                "data": .object([
                    "type": .string("response.web_search_call.in_progress"),
                ]),
            ]),
        ]
        XCTAssertEqual(
            reducer.reduce(object: searching, ackID: nil, messageID: "assistant-1").events,
            [
                .status(
                    SocketStatus(
                        action: "web_search",
                        description: "Searching the web",
                        done: false
                    )
                ),
            ]
        )

        let searched: JSONObject = [
            "data": .object([
                "type": .string("response:completion"),
                "data": .object([
                    "type": .string("response.web_search_call.completed"),
                ]),
            ]),
        ]
        XCTAssertEqual(
            reducer.reduce(object: searched, ackID: nil, messageID: "assistant-1").events,
            [
                .status(
                    SocketStatus(
                        action: "web_search",
                        description: "Searched the web",
                        done: true
                    )
                ),
            ]
        )
    }

    func testResponseOutputItemToolCallMarksTurnAsToolTurn() {
        var reducer = SocketTurnReducer()
        let item: JSONObject = [
            "data": .object([
                "type": .string("response:completion"),
                "data": .object([
                    "type": .string("response.output_item.added"),
                    "item": .object([
                        "type": .string("function_call"),
                        "name": .string("search_web"),
                        "call_id": .string("call-1"),
                    ]),
                ]),
            ]),
        ]
        _ = reducer.reduce(object: item, ackID: nil, messageID: "assistant-1")
        XCTAssertTrue(reducer.sawToolCall)
    }

    func testChoiceFinishReasonWithoutDoneKeepsTurnOpenForToolContinuation() {
        let object: JSONObject = [
            "data": .object([
                "type": .string("chat:completion"),
                "data": .object([
                    "choices": .array([
                        .object([
                            "delta": .object([:]),
                            "finish_reason": .string("stop"),
                        ]),
                    ]),
                ]),
            ]),
        ]
        let result = OpenWebUIClient.reduceSocketEvent(
            object: object,
            ackID: nil,
            messageID: "assistant-1"
        )
        XCTAssertEqual(result.events, [])
        XCTAssertFalse(result.terminal)
    }

    func testReducesLegacyAskUserWithAckID() {
        let options: [JSONValue] = [
            .object([
                "label": .string("A"),
                "description": .string("First"),
            ]),
            .object([
                "label": .string("B"),
                "description": .string("Second"),
            ]),
        ]
        let questions: [JSONValue] = [
            .object([
                "id": .string("q1"),
                "header": .string("Choice"),
                "question": .string("Pick one"),
                "options": .array(options),
            ]),
        ]
        let object: JSONObject = [
            "data": .object([
                "type": .string("request:user_input"),
                "data": .object([
                    "questions": .array(questions),
                    "allow_other": .bool(false),
                ]),
            ]),
        ]
        let result = OpenWebUIClient.reduceSocketEvent(
            object: object,
            ackID: 9,
            messageID: "assistant-1"
        )
        guard case .askUser(let prompt) = result.events.first else {
            return XCTFail("Expected ask_user event")
        }
        XCTAssertEqual(prompt.acknowledgementID, 9)
        XCTAssertEqual(prompt.questions.first?.id, "q1")
        XCTAssertEqual(prompt.questions.first?.options.map(\.label), ["A", "B"])
        XCTAssertFalse(prompt.allowOther)
    }

    func testReducesPendingOutputApproval() {
        let output: [JSONValue] = [
            .object([
                "type": .string("function_call"),
                "name": .string("execute"),
                "call_id": .string("call-1"),
                "status": .string("pending"),
                "arguments": .string(#"{"command":"pwd"}"#),
            ]),
        ]
        let object: JSONObject = [
            "data": .object([
                "type": .string("chat:completion"),
                "data": .object([
                    "output": .array(output),
                ]),
            ]),
        ]
        let result = OpenWebUIClient.reduceSocketEvent(
            object: object,
            ackID: nil,
            messageID: "assistant-1"
        )
        XCTAssertEqual(
            result.events,
            [
                .approval(
                    SocketToolApproval(
                        callID: "call-1",
                        name: "execute",
                        arguments: #"{"command":"pwd"}"#
                    )
                ),
            ]
        )
    }

    func testIgnoresEnginePingAndUnknownPackets() throws {
        XCTAssertNil(try SocketIOCodec.parse("2"))
        XCTAssertNil(try SocketIOCodec.parse("6"))
        XCTAssertEqual(try SocketIOCodec.parse("40"), .connected)
        XCTAssertEqual(
            try SocketIOCodec.parse("41"),
            .disconnected("Socket disconnected")
        )
    }
}
