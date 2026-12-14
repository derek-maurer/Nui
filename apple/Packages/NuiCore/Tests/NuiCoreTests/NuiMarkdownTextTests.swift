import XCTest
@testable import NuiCore

final class NuiMarkdownTextTests: XCTestCase {
    func testInsertsBreakBeforeHeadingGluedToSentence() {
        XCTAssertEqual(
            NuiMarkdownText.normalizingBlockBreaks(
                "I’ll take a look at that post.## What the post says"
            ),
            "I’ll take a look at that post.\n\n## What the post says"
        )
    }

    func testInsertsBreakBeforeOtherBlockMarkers() {
        XCTAssertEqual(
            NuiMarkdownText.normalizingBlockBreaks("The result:> quoted"),
            "The result:\n\n> quoted"
        )
        XCTAssertEqual(
            NuiMarkdownText.normalizingBlockBreaks("Done.```swift"),
            "Done.\n\n```swift"
        )
        XCTAssertEqual(
            NuiMarkdownText.normalizingBlockBreaks("Steps:- first"),
            "Steps:\n\n- first"
        )
    }

    func testLeavesCanonicalAndInlineContentUnchanged() {
        let canonical = "I’ll take a look at that post.\n\n## What the post says"
        XCTAssertEqual(
            NuiMarkdownText.normalizingBlockBreaks(canonical),
            canonical
        )
        XCTAssertEqual(
            NuiMarkdownText.normalizingBlockBreaks("C# is a language. Version 1.2."),
            "C# is a language. Version 1.2."
        )
    }

    func testLeavesFencedCodeBlocksUntouched() {
        let source = """
        Intro.## Not code
        ```swift
        let example = "done.## still code"
        ```
        Outro.## Heading
        """
        let expected = """
        Intro.
        
        ## Not code
        ```swift
        let example = "done.## still code"
        ```
        Outro.
        
        ## Heading
        """
        XCTAssertEqual(
            NuiMarkdownText.normalizingBlockBreaks(source),
            expected
        )
    }
}
