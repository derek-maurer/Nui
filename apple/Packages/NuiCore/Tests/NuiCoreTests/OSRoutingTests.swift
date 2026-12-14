@testable import NuiCore
import XCTest

final class OSRoutingTests: XCTestCase {
    func testChatAndNewChatRoutes() {
        XCTAssertEqual(
            NuiDeepLink.parse(URL(string: "nui://chat/abc-123")!),
            .chat(id: "abc-123")
        )
        XCTAssertEqual(
            NuiDeepLink.parse(URL(string: "nui://new-chat?prompt=Hello%20there")!),
            .newChat(prompt: "Hello there")
        )
        XCTAssertNil(NuiDeepLink.parse(URL(string: "nui://chat/")!))
        XCTAssertNil(NuiDeepLink.parse(URL(string: "nui://chat/a/b")!))
        XCTAssertNil(NuiDeepLink.parse(URL(string: "nui://chat/a?x=1")!))
        XCTAssertNil(NuiDeepLink.parse(URL(string: "https://chat/a")!))
        XCTAssertNil(NuiDeepLink.parse(URL(string: "nui://unknown")!))
        XCTAssertNil(NuiDeepLink.parse(URL(string: "nui://chat/a#fragment")!))
    }

    func testShareMcpAndHermesRoutes() {
        XCTAssertEqual(
            NuiDeepLink.parse(URL(string: "nui://share?session=s1")!),
            .share(session: "s1")
        )
        XCTAssertEqual(
            NuiDeepLink.parse(URL(string: "nui://share")!),
            .share(session: nil)
        )
        XCTAssertEqual(
            NuiDeepLink.parse(URL(string: "nui://voice")!),
            .voice
        )
        XCTAssertEqual(
            NuiDeepLink.parse(URL(string: "nui://open")!),
            .open
        )
        XCTAssertNil(NuiDeepLink.parse(URL(string: "nui://open/path")!))
        XCTAssertEqual(
            NuiDeepLink.parse(URL(string: "nui://mcp-auth?code=x")!),
            .mcpAuth
        )
        XCTAssertEqual(
            NuiDeepLink.parse(URL(string: "nui://hermes-auth")!),
            .hermesAuth
        )
    }

    func testURLBuildersRoundTrip() throws {
        let chat = try XCTUnwrap(NuiDeepLink.chatURL(id: "abc-123"))
        XCTAssertEqual(NuiDeepLink.parse(chat), .chat(id: "abc-123"))
        let newChat = try XCTUnwrap(NuiDeepLink.newChatURL(prompt: "Hello"))
        XCTAssertEqual(NuiDeepLink.parse(newChat), .newChat(prompt: "Hello"))
        let share = try XCTUnwrap(NuiDeepLink.shareURL(session: "s1"))
        XCTAssertEqual(NuiDeepLink.parse(share), .share(session: "s1"))
        let voice = try XCTUnwrap(NuiDeepLink.voiceURL())
        XCTAssertEqual(NuiDeepLink.parse(voice), .voice)
    }

    func testShareInboxBoundsAndDrain() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let inbox = ShareInbox(directory: directory)
        let payload = try await inbox.store(
            text: "Shared text",
            urls: ["https://example.test"],
            attachments: [
                SharedAttachment(name: "a.txt", mimeType: "text/plain", data: Data("hi".utf8)),
            ]
        )
        let drained = try await inbox.drain()
        XCTAssertEqual(drained, [payload])
        let secondDrain = try await inbox.drain()
        XCTAssertTrue(secondDrain.isEmpty)

        let oversized = SharedAttachment(
            name: "big.bin",
            mimeType: "application/octet-stream",
            data: Data(count: ShareInbox.maxAttachmentBytes + 1)
        )
        await XCTAssertThrowsErrorAsync {
            _ = try await inbox.store(text: nil, urls: [], attachments: [oversized])
        }
    }

    func testShareImportPolicy() {
        XCTAssertTrue(ShareImportPolicy.canImport(identifier: "public.image"))
        XCTAssertTrue(ShareImportPolicy.canImport(identifier: "public.movie"))
        XCTAssertTrue(ShareImportPolicy.canImport(identifier: "com.adobe.pdf"))
        XCTAssertTrue(ShareImportPolicy.canImport(identifier: "public.data"))
        XCTAssertFalse(ShareImportPolicy.canImport(identifier: "public.folder"))

        XCTAssertThrowsError(
            try ShareImportPolicy.validate(
                attachmentCount: 11,
                totalBytes: 0
            )
        )
        XCTAssertThrowsError(
            try ShareImportPolicy.validate(
                attachmentCount: 1,
                totalBytes: ShareImportPolicy.maxTotalBytes + 1
            )
        )
        XCTAssertNoThrow(
            try ShareImportPolicy.validate(attachmentCount: 10, totalBytes: 1_000)
        )
    }

    func testShareInboxExpiry() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let inbox = ShareInbox(directory: directory)
        _ = try await inbox.store(
            text: "old",
            urls: [],
            attachments: [],
            now: Date(timeIntervalSince1970: 1_000)
        )
        try await inbox.purgeExpired(now: Date(timeIntervalSince1970: 1_000 + ShareInbox.ttl + 1))
        let drained = try await inbox.drain(now: Date(timeIntervalSince1970: 2_000))
        XCTAssertTrue(drained.isEmpty)
    }
}

private func XCTAssertThrowsErrorAsync(
    _ block: () async throws -> Void,
    file: StaticString = #filePath,
    line: UInt = #line
) async {
    do {
        try await block()
        XCTFail("Expected an error", file: file, line: line)
    } catch {
        // expected
    }
}
