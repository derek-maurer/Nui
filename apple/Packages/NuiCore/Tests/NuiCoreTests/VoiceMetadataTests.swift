import Foundation
@testable import NuiCore
import XCTest

final class VoiceMetadataTests: XCTestCase {
    func testUserAndAssistantVoiceMetadataHaveContractFields() throws {
        let userMeta = VoiceMetadata.merge(
            nil,
            patch: VoiceMetadata.user(
                callID: "call-1",
                inputItemID: "input-1",
                model: "model-1"
            )
        )
        let userVoice = try XCTUnwrap(VoiceMetadata.voiceObject(userMeta))
        XCTAssertEqual(userVoice["call_id"]?.stringValue, "call-1")
        XCTAssertEqual(userVoice["input_item_id"]?.stringValue, "input-1")
        XCTAssertEqual(userVoice["model"]?.stringValue, "model-1")
        XCTAssertEqual(userVoice["voice"]?.boolValue, true)
        XCTAssertNil(VoiceMetadata.callID(nil))

        let assistantMeta = VoiceMetadata.merge(
            nil,
            patch: VoiceMetadata.assistant(
                callID: "call-1",
                inputItemID: "input-1",
                model: "model-1",
                status: "completed",
                superseded: true
            )
        )
        let assistantVoice = try XCTUnwrap(VoiceMetadata.voiceObject(assistantMeta))
        XCTAssertEqual(assistantVoice["function"]?.stringValue, "generate_chat_completion")
        XCTAssertEqual(assistantVoice["task"]?.stringValue, "completed")
        XCTAssertTrue(VoiceMetadata.isSuperseded(assistantMeta))
    }

    func testSpeechMergeKeepsEarlierItemsAndUnknownMetadata() throws {
        let base: JSONObject = [
            "custom": .object(["keep": .number(1)]),
            VoiceMetadata.key: .object([
                "call_id": .string("call-1"),
                "unknown": .string("kept"),
            ]),
        ]
        let first = VoiceMetadata.withSpeech(base, itemID: "item-1", text: "Hello")
        let second = VoiceMetadata.withSpeech(first, itemID: "item-2", text: " there")
        XCTAssertEqual(VoiceMetadata.speechItemIDs(second).sorted(), ["item-1", "item-2"])
        XCTAssertEqual(VoiceMetadata.speechText(second, itemID: "item-1"), "Hello")
        XCTAssertEqual(VoiceMetadata.speechText(second, itemID: "item-2"), " there")
        XCTAssertEqual(VoiceMetadata.callID(second), "call-1")
        XCTAssertEqual(
            VoiceMetadata.voiceObject(second)?["unknown"]?.stringValue,
            "kept"
        )
        XCTAssertEqual(second["custom"]?["keep"]?.intValue, 1)
    }

    func testDelegatedTurnAccumulator() {
        var completed = DelegatedTurnAccumulator()
        completed.apply(.replace("Hel"))
        completed.apply(.text("lo"))
        completed.apply(.reasoningReplace("ignored"))
        completed.apply(.completed)
        XCTAssertEqual(completed.answer(), "Hello")
        XCTAssertEqual(completed.status(), "completed")

        var cancelled = DelegatedTurnAccumulator()
        cancelled.apply(.cancelled)
        XCTAssertEqual(cancelled.status(), "cancelled")
        XCTAssertEqual(
            cancelled.answer(),
            "The backend request was cancelled. Completed actions have not been undone."
        )

        var partial = DelegatedTurnAccumulator()
        partial.apply(.text("Partial answer"))
        partial.apply(.error("network"))
        XCTAssertEqual(partial.status(), "failed")
        XCTAssertEqual(partial.answer(), "Partial answer")

        var failed = DelegatedTurnAccumulator()
        failed.apply(.error("boom"))
        XCTAssertEqual(failed.answer(), "boom")
        XCTAssertEqual(failed.errorMessage, "boom")

        let empty = DelegatedTurnAccumulator()
        XCTAssertEqual(empty.status(), "failed")
        XCTAssertEqual(empty.answer(), "The chat turn failed.")
    }
}
