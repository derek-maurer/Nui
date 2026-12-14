import Foundation
@testable import NuiCore
import XCTest

final class NuiToolStatusTextTests: XCTestCase {
    func testHumanizesKnownToolNames() {
        XCTAssertEqual(
            NuiToolStatusText.friendly(
                "Exploring search_web, get_current_timestamp"
            ),
            "Exploring web search, current time"
        )
        XCTAssertEqual(
            NuiToolStatusText.friendly("Searched search_web"),
            "Searched web search"
        )
    }

    func testStripsMCPHashPrefix() {
        XCTAssertEqual(
            NuiToolStatusText.friendly("Running mcp_1a2b3c4d_read_file"),
            "Running read file"
        )
        XCTAssertEqual(
            NuiToolStatusText.friendly("Ran mcp_deadbeef_generate_image"),
            "Ran image generation"
        )
    }

    func testHumanizesUnknownSnakeCaseTools() {
        XCTAssertEqual(
            NuiToolStatusText.friendly("Exploring my_custom_tool"),
            "Exploring my custom tool"
        )
    }

    func testLeavesPlainSentencesAlone() {
        XCTAssertEqual(
            NuiToolStatusText.friendly("Searched 3 sites"),
            "Searched 3 sites"
        )
        XCTAssertEqual(
            NuiToolStatusText.friendly("Search failed — no results returned"),
            "Search failed — no results returned"
        )
    }

    func testProgressLabelsDescribeWebSearchAndFetch() {
        XCTAssertEqual(
            NuiToolStatusText.progressLabel(for: "search_web", done: false),
            "Searching the web"
        )
        XCTAssertEqual(
            NuiToolStatusText.progressLabel(for: "search_web", done: true),
            "Searched the web"
        )
        XCTAssertEqual(
            NuiToolStatusText.progressLabel(for: "fetch_url", done: false),
            "Reading the web page"
        )
        XCTAssertEqual(
            NuiToolStatusText.progressLabel(for: "fetch_url", done: true),
            "Read the web page"
        )
        XCTAssertEqual(
            NuiToolStatusText.progressLabel(for: "mcp_1a2b3c4d_read_file", done: true),
            "Read a file"
        )
        XCTAssertEqual(
            NuiToolStatusText.progressLabel(for: "my_custom_tool", done: false),
            "Running my custom tool"
        )
        XCTAssertEqual(
            NuiToolStatusText.progressLabel(for: "builtin.fetch_url", done: false),
            "Reading the web page"
        )
    }

    func testFriendlyTextIsIdempotent() {
        let once = NuiToolStatusText.friendly(
            "Exploring search_web, get_current_timestamp"
        )
        XCTAssertEqual(NuiToolStatusText.friendly(once), once)
    }
}
