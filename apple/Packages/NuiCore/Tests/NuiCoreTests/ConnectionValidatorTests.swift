@testable import NuiCore
import XCTest

final class ConnectionValidatorTests: XCTestCase {
    func testNormalizesRootAndTrailingSlash() throws {
        XCTAssertEqual(
            try ConnectionValidator.normalizedBaseURL("https://example.com/"),
            "https://example.com"
        )
        XCTAssertEqual(
            try ConnectionValidator.normalizedBaseURL("https://example.com/openwebui///"),
            "https://example.com/openwebui"
        )
    }

    func testRejectsCredentialSmugglingAndQuery() {
        XCTAssertThrowsError(
            try ConnectionValidator.normalizedBaseURL("https://user:pass@example.com")
        )
        XCTAssertThrowsError(
            try ConnectionValidator.normalizedBaseURL("https://example.com/?token=secret")
        )
        XCTAssertThrowsError(
            try ConnectionValidator.normalizedBaseURL("file:///tmp/server")
        )
    }

    func testHeaderNamesAreCaseInsensitivelyUnique() {
        XCTAssertThrowsError(
            try ConnectionValidator.validateHeaders([
                "X-Proxy": "one",
                "x-proxy": "two",
            ])
        )
        XCTAssertThrowsError(
            try ConnectionValidator.validateHeaders(["Host": "example.com"])
        )
        XCTAssertThrowsError(
            try ConnectionValidator.validateHeaders(["X-Test": "line\nbreak"])
        )
    }

    func testMTLSPairMustBeComplete() {
        let profile = ConnectionProfile(
            name: "Local",
            kind: .openWebUI,
            baseURL: "https://example.com",
            options: ConnectionOptions(mtlsCertificateChainPEM: "certificate")
        )
        XCTAssertThrowsError(try ConnectionValidator.validate(profile: profile))
    }

    func testProfileKindAndBaseURLAreImmutableInModel() {
        let profile = ConnectionProfile(
            name: "Work",
            kind: .openWebUI,
            baseURL: "https://example.com"
        )
        XCTAssertEqual(profile.kind, .openWebUI)
        XCTAssertEqual(profile.baseURL, "https://example.com")
    }

    func testAccountScopeStorageKey() {
        let scope = AccountScope(
            connectionID: ConnectionID("connection-a"),
            accountID: AccountID("account-b")
        )
        XCTAssertEqual(scope.storageKey, "connection-a.account-b")
    }
}
