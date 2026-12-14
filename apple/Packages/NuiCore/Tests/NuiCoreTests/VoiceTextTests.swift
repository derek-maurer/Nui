import Foundation
@testable import NuiCore
import XCTest

final class VoiceTextTests: XCTestCase {
    func testSanitizerRemovesCodeLinksCitationsMarkdownAndHTML() {
        let input = """
        **Bold** answer with `inline` and [link](https://example.test/x) and a citation [1].
        ```swift
        let secret = 42
        ```
        <b>HTML</b> and ![image](https://example.test/i.png) and https://example.test/raw
        # Heading
        """
        let output = VoiceTextSanitizer.sanitize(input)
        XCTAssertFalse(output.contains("```"))
        XCTAssertFalse(output.contains("let secret"))
        XCTAssertFalse(output.contains("https://"))
        XCTAssertFalse(output.contains("<b>"))
        XCTAssertFalse(output.contains("[1]"))
        XCTAssertFalse(output.contains("#"))
        XCTAssertFalse(output.contains("**"))
        XCTAssertTrue(output.contains("Bold"))
        XCTAssertTrue(output.contains("link"))
        XCTAssertTrue(output.contains("Heading"))
        XCTAssertFalse(output.contains("  "))
    }

    func testChunkerPreservesTextOrderAndBounds() {
        let sentence = "This is a sentence that should stay in order. "
        let text = String(repeating: sentence, count: 80)
        let chunks = VoiceTextChunker.chunks(text, maxCharacters: 120)
        XCTAssertFalse(chunks.isEmpty)
        XCTAssertTrue(chunks.allSatisfy { $0.count <= 120 })
        XCTAssertEqual(chunks.joined(), text)
    }

    func testStreamingDrainEmitsSentencesAndFlush() {
        var buffer = "First sentence. Second sentence is still growing"
        var chunks = VoiceTextChunker.drain(buffer: &buffer, flush: false)
        XCTAssertEqual(chunks, ["First sentence."])
        XCTAssertTrue(buffer.contains("Second"))

        chunks = VoiceTextChunker.drain(buffer: &buffer, flush: true)
        XCTAssertEqual(chunks, [" Second sentence is still growing"])
        XCTAssertTrue(buffer.isEmpty)
    }

    func testStreamingDrainForcesMaxChunks() {
        var buffer = String(repeating: "a", count: 2_100)
        let chunks = VoiceTextChunker.drain(buffer: &buffer, flush: false)
        XCTAssertEqual(chunks.count, 2)
        XCTAssertTrue(chunks.allSatisfy { $0.count == 1_000 })
        XCTAssertEqual(buffer.count, 100)
    }
}
