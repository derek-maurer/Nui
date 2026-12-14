import XCTest
@testable import NuiCore

final class CitationTests: XCTestCase {
    func testFlattensMetadataAndFallsBackToBundleURLs() {
        let sources: JSONValue = .array([
            .object([
                "document": .array([.string("First doc"), .string("Second doc")]),
                "metadata": .array([
                    .object([
                        "source": .string("https://www.swift.org/blog/"),
                        "title": .string("Swift.org — Blog")
                    ]),
                    .object([
                        "source": .string("https://developer.apple.com/documentation/swiftui"),
                        "name": .string("SwiftUI")
                    ])
                ])
            ]),
            .object([
                "document": .array([.string("Fallback doc")]),
                "source": .object([
                    "urls": .array([.string("https://developer.apple.com/documentation/swiftui")])
                ])
            ]),
            .object([
                "metadata": .array([
                    .object(["title": .string("No URL here")])
                ])
            ])
        ])

        let citations = CitationParser.flatten(sources)

        XCTAssertEqual(citations.count, 3)
        XCTAssertEqual(citations[0].title, "Swift.org — Blog")
        XCTAssertEqual(citations[0].domain, "swift.org")
        XCTAssertEqual(citations[1].title, "SwiftUI")
        XCTAssertEqual(citations[1].url, "https://developer.apple.com/documentation/swiftui")
        XCTAssertEqual(citations[1].domain, "developer.apple.com")
        XCTAssertEqual(citations[2].url, "https://developer.apple.com/documentation/swiftui")
        XCTAssertEqual(citations[2].title, "Fallback doc")
    }

    func testDropsEntriesWithoutURLsAndHandlesMissingSources() {
        XCTAssertTrue(CitationParser.flatten(nil).isEmpty)
        XCTAssertTrue(CitationParser.flatten(.object([:])).isEmpty)
        XCTAssertTrue(
            CitationParser.flatten(
                .array([.object(["document": .array([.string("Only a doc")])])])
            ).isEmpty
        )
    }

    func testFaviconURLUsesTheDomain() {
        let url = CitationParser.faviconURL(for: "https://www.example.com/a/b?c=d")
        XCTAssertEqual(
            url?.absoluteString,
            "https://www.google.com/s2/favicons?domain=example.com&sz=64"
        )
    }
}
