import XCTest
@testable import NuiCore

final class ServerConfigurationTests: XCTestCase {
    func testWebSearchRequiresFeatureAndPermission() {
        let enabled = ServerConfiguration(raw: .object([
            "features": .object(["enable_web_search": .bool(true)])
        ]))
        XCTAssertTrue(enabled.webSearchAvailable)

        let disabled = ServerConfiguration(raw: .object([
            "features": .object(["enable_web_search": .bool(false)])
        ]))
        XCTAssertFalse(disabled.webSearchAvailable)

        let denied = ServerConfiguration(raw: .object([
            "features": .object(["enable_web_search": .bool(true)]),
            "permissions": .object([
                "features": .object(["web_search": .bool(false)])
            ])
        ]))
        XCTAssertFalse(denied.webSearchAvailable)
    }
}
