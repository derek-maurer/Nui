import XCTest
@testable import NuiCore

final class DictationPolishTests: XCTestCase {
    func testDropsFillersAndRepeats() {
        XCTAssertEqual(
            DictationPolish.apply("um so I think, uh, the the meeting is at 3"),
            "So I think, the meeting is at 3."
        )
    }

    func testCapitalisesSentencesAndEndsThem() {
        XCTAssertEqual(
            DictationPolish.apply("hello there. how are you"),
            "Hello there. How are you."
        )
    }

    func testKeepsExistingPunctuationAndFixesSpacing() {
        XCTAssertEqual(
            DictationPolish.apply("Wait , what ?"),
            "Wait, what?"
        )
        XCTAssertEqual(
            DictationPolish.apply("i'm ready!"),
            "I'm ready!"
        )
    }

    func testEmptyTranscriptStaysEmpty() {
        XCTAssertEqual(DictationPolish.apply("   "), "")
        XCTAssertEqual(DictationPolish.apply("um uh"), "")
    }
}
