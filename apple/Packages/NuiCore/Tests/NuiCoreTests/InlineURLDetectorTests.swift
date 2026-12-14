@testable import NuiCore
import XCTest

final class InlineURLDetectorTests: XCTestCase {
    private func links(in text: String) -> [String] {
        InlineURLDetector.matches(in: text).map { $0.url.absoluteString }
    }

    func testDetectsBareURLsInProse() {
        XCTAssertEqual(
            links(in: "Gemini for macOS: https://gemini.google/mac"),
            ["https://gemini.google/mac"]
        )
        XCTAssertEqual(
            links(in: "Help page: https://support.google.com/gemini/answer/17011627"),
            ["https://support.google.com/gemini/answer/17011627"]
        )
    }

    func testTrimsSentencePunctuation() {
        XCTAssertEqual(
            links(in: "Download it at https://example.com/app."),
            ["https://example.com/app"]
        )
        XCTAssertEqual(
            links(in: "Is it https://example.com/app? Yes."),
            ["https://example.com/app"]
        )
        XCTAssertEqual(
            links(in: "A list: https://example.com/a, https://example.com/b;"),
            ["https://example.com/a", "https://example.com/b"]
        )
    }

    func testKeepsBalancedBracketsAndTrimsUnbalancedOnes() {
        XCTAssertEqual(
            links(in: "See (https://example.com/wiki/Swift_(language))."),
            ["https://example.com/wiki/Swift_(language)"]
        )
        XCTAssertEqual(
            links(in: "(https://example.com/app)"),
            ["https://example.com/app"]
        )
        XCTAssertEqual(
            links(
                in: "(Also reachable via the general desktop page: https://gemini.google/desktop/)"
            ),
            ["https://gemini.google/desktop/"]
        )
    }

    func testAddsSchemeToWWWLinks() {
        XCTAssertEqual(
            links(in: "Visit www.example.com/app today."),
            ["https://www.example.com/app"]
        )
    }

    func testLeavesNonLinksAlone() {
        XCTAssertEqual(links(in: "No links here."), [])
        XCTAssertEqual(links(in: "https://"), [])
        XCTAssertEqual(links(in: "www."), [])
    }
}
