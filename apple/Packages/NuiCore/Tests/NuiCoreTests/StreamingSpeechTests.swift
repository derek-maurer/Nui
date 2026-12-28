import XCTest
@testable import NuiCore

final class StreamingSpeechTests: XCTestCase {
    // MARK: Chunker

    func testFirstSentenceEmitsAsSoonAsWhitespaceFollowsTerminator() {
        var pipeline = StreamingSpeechPipeline()
        XCTAssertEqual(pipeline.append("Streaming speech starts "), [])
        XCTAssertEqual(
            pipeline.append("early. As soon as"),
            ["Streaming speech starts early."]
        )
        XCTAssertEqual(
            pipeline.append(" the next sentence finishes here. More"),
            ["As soon as the next sentence finishes here."]
        )
        XCTAssertEqual(pipeline.finish(), ["More"])
    }

    func testFirstChunkClauseFallbackStartsSpeechEarly() {
        var pipeline = StreamingSpeechPipeline()
        let chunks = pipeline.append("One two three four five six seven eight, nine ten")
        XCTAssertEqual(chunks, ["One two three four five six seven eight,"])
    }

    func testFirstChunkWordCountFallbackForLongUnpunctuatedSentence() {
        var pipeline = StreamingSpeechPipeline()
        let text = "one two three four five six seven eight nine ten eleven twelve thirteen fourteen "
        let chunks = pipeline.append(text)
        XCTAssertEqual(
            chunks,
            ["one two three four five six seven eight nine ten eleven twelve thirteen fourteen"]
        )
    }

    func testLaterChunkWaitsForSentenceOrStreamingFlush() {
        var pipeline = StreamingSpeechPipeline()
        XCTAssertEqual(pipeline.append("First. "), ["First."])
        XCTAssertTrue(pipeline.append(String(repeating: "word ", count: 60)).isEmpty)
        let chunks = pipeline.append(String(repeating: "more ", count: 60))
        XCTAssertEqual(chunks.count, 1)
        XCTAssertGreaterThan(
            chunks[0].count,
            StreamingSpeechChunker.streamingFlushCharacters - 10
        )
    }

    func testNewlineIsASentenceBoundary() {
        var pipeline = StreamingSpeechPipeline()
        XCTAssertEqual(pipeline.append("First line\nSecond line\n"), ["First line", "Second line"])
    }

    // MARK: Streaming filter

    func testMarkdownLinksURLsAndInlineCodeAreSanitized() {
        var pipeline = StreamingSpeechPipeline()
        let chunks = pipeline.append(
            "**Bold** and `code here` plus [link](https://x.test) and ![img](https://x/y.png) [1] see https://example.test/a now. "
        )
        XCTAssertEqual(chunks.count, 1)
        let chunk = chunks[0]
        XCTAssertTrue(chunk.contains("Bold"))
        XCTAssertTrue(chunk.contains("code here"))
        XCTAssertTrue(chunk.contains("link"))
        XCTAssertTrue(chunk.contains("see"))
        XCTAssertFalse(chunk.contains("*"))
        XCTAssertFalse(chunk.contains("http"))
        XCTAssertFalse(chunk.contains("["))
        XCTAssertFalse(chunk.contains("`"))
    }

    func testFencedCodeBlocksAreSuppressedAcrossDeltas() {
        var pipeline = StreamingSpeechPipeline()
        var spoken: [String] = []
        spoken += pipeline.append("Intro.\n```")
        spoken += pipeline.append("swift\nlet secret = 42\n")
        spoken += pipeline.append("```\nOutro.")
        spoken += pipeline.finish()
        XCTAssertEqual(spoken, ["Intro.", "Outro."])
        XCTAssertFalse(spoken.joined(separator: " ").contains("secret"))
        XCTAssertFalse(spoken.joined(separator: " ").contains("swift"))
    }

    func testUnclosedInlineCodeIsDroppedOnFinish() {
        var pipeline = StreamingSpeechPipeline()
        XCTAssertEqual(pipeline.append("Use `let x"), [])
        XCTAssertEqual(pipeline.finish(), ["Use"])
    }

    func testReplaceExtensionSpeaksOnlyTheSuffix() {
        var pipeline = StreamingSpeechPipeline()
        XCTAssertEqual(pipeline.append("Hello"), [])
        XCTAssertEqual(pipeline.replace("Hello world."), [])
        XCTAssertEqual(pipeline.replace("Hello world."), [])
        XCTAssertEqual(pipeline.finish(), ["Hello world."])
    }

    func testReplaceDivergenceNeverRepeatsSpokenPrefix() {
        var pipeline = StreamingSpeechPipeline()
        XCTAssertEqual(pipeline.append("Hello world. "), ["Hello world."])
        XCTAssertEqual(pipeline.replace("Different text. "), [])
        XCTAssertEqual(pipeline.replace("Hello world. "), [])
        XCTAssertEqual(pipeline.append("Next. "), ["Next."])
    }

    // MARK: Gesture contract

    func testTapRequiresShortDurationAndSmallMovement() {
        XCTAssertTrue(DictationGesture.isTap(durationMilliseconds: 239, movement: 7.9))
        XCTAssertFalse(DictationGesture.isTap(durationMilliseconds: 240, movement: 0))
        XCTAssertFalse(DictationGesture.isTap(durationMilliseconds: 100, movement: 8))
    }

    func testGestureClassifiesSendAndSendAndSpeakCones() {
        XCTAssertEqual(
            DictationGesture.classify(dx: 0, dy: -80, previous: nil),
            .send
        )
        XCTAssertEqual(
            DictationGesture.classify(dx: -60, dy: -60, previous: nil),
            .sendAndSpeak
        )
        XCTAssertNil(DictationGesture.classify(dx: 80, dy: 0, previous: nil))
        XCTAssertNil(DictationGesture.classify(dx: 60, dy: -20, previous: nil))
        XCTAssertNil(
            DictationGesture.classify(dx: 0, dy: -53, previous: nil)
        )
    }

    func testFloatingButtonTargetsResolveAgainstOffsets() {
        XCTAssertEqual(
            DictationGesture.buttonTarget(dx: 0, dy: -182, previous: nil),
            .send
        )
        XCTAssertEqual(
            DictationGesture.buttonTarget(dx: 0, dy: -108, previous: nil),
            .sendAndSpeak
        )
        XCTAssertNil(DictationGesture.buttonTarget(dx: 0, dy: 0, previous: nil))
        // Hysteresis keeps the engaged button while the finger stays nearby.
        XCTAssertEqual(
            DictationGesture.buttonTarget(dx: 0, dy: -150, previous: .send),
            .send
        )
        XCTAssertNil(DictationGesture.buttonTarget(dx: 0, dy: -40, previous: nil))
    }

    func testGestureUsesHysteresisToKeepEngagedTarget() {
        XCTAssertNil(DictationGesture.classify(dx: 0, dy: -45, previous: nil))
        XCTAssertEqual(
            DictationGesture.classify(dx: 0, dy: -45, previous: .send),
            .send
        )
        XCTAssertNil(
            DictationGesture.classify(dx: 0, dy: -40, previous: .send)
        )
    }

    func testGestureConeBoundaryFallsToNearestTarget() {
        // -112° is closer to straight up (-90°) than up-left (-135°).
        let send = DictationGesture.classify(dx: -30, dy: -74.2, previous: nil)
        XCTAssertEqual(send, .send)
        // -113° is closer to up-left.
        let speak = DictationGesture.classify(dx: -31.3, dy: -73.6, previous: nil)
        XCTAssertEqual(speak, .sendAndSpeak)
    }
}
