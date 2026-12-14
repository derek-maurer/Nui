import Foundation
@testable import NuiCore
import XCTest

final class GatewayPendingMetadataTests: XCTestCase {
    private func approval(_ id: String, createdAt: Int64, choices: [String] = []) -> JSONValue {
        .object([
            "pending_approval": .object([
                "id": .string(id),
                "session_id": .string("s1"),
                "prompt": .string("Run \(id)?"),
                "choices": .array(choices.map { .string($0) }),
                "createdAtMs": .number(Decimal(createdAt)),
                "expiresAt": .number(Decimal(createdAt + 86_400_000)),
            ]),
        ])
    }

    private func clarify(_ id: String, createdAt: Int64) -> JSONValue {
        .object([
            "pending_clarify": .object([
                "id": .string(id),
                "session_id": .string("s1"),
                "question": .string("Clarify \(id)"),
                "createdAtMs": .number(Decimal(createdAt)),
                "expiresAt": .number(Decimal(createdAt + 86_400_000)),
            ]),
        ])
    }

    func testRoutesCapAt256AndValidateProfiles() {
        var metadata = GatewayPendingMetadata()
        for index in 0..<300 {
            XCTAssertTrue(
                metadata.upsertRoute(
                    storedID: "stored-\(index)",
                    runtimeID: "runtime-\(index)",
                    profile: "default",
                    nowMs: Int64(index)
                )
            )
        }
        XCTAssertEqual(metadata.routes.count, 256)
        XCTAssertEqual(metadata.runtimeID(forStored: "stored-299"), "runtime-299")
        XCTAssertNil(metadata.runtimeID(forStored: "stored-0"))

        XCTAssertFalse(
            metadata.upsertRoute(
                storedID: "bad",
                runtimeID: "runtime",
                profile: "bad profile!",
                nowMs: 1
            )
        )
        XCTAssertFalse(
            metadata.upsertRoute(
                storedID: "bad",
                runtimeID: "runtime",
                profile: String(repeating: "a", count: 65),
                nowMs: 1
            )
        )
    }

    func testPendingCapAndTTL() {
        var metadata = GatewayPendingMetadata()
        for index in 0..<70 {
            metadata.applyResume(approval("d\(index)", createdAt: Int64(index)), profile: nil, nowMs: Int64(index))
        }
        metadata.prune(nowMs: 100)
        XCTAssertEqual(metadata.pending.count, 64)
        XCTAssertFalse(metadata.pending.contains { $0.id == "d0" })
        XCTAssertTrue(metadata.pending.contains { $0.id == "d69" })

        var expiring = GatewayPendingMetadata()
        expiring.applyResume(approval("old", createdAt: 0), profile: nil, nowMs: 0)
        expiring.prune(nowMs: GatewayPendingMetadata.ttlMs + 1)
        XCTAssertTrue(expiring.pending.isEmpty)
    }

    func testExplicitNullClearsOnlyThatKindAndOmittedClearsNothing() {
        var metadata = GatewayPendingMetadata()
        metadata.applyResume(approval("a1", createdAt: 1), profile: nil, nowMs: 1)
        metadata.applyResume(clarify("c1", createdAt: 2), profile: nil, nowMs: 2)
        XCTAssertEqual(metadata.pending.count, 2)

        metadata.applyResume(.object([:]), profile: nil, nowMs: 3)
        XCTAssertEqual(metadata.pending.count, 2)

        metadata.applyResume(
            .object(["pending_approval": .null]),
            profile: nil,
            nowMs: 4
        )
        XCTAssertEqual(metadata.pending.map(\.kind), [.clarify])

        metadata.applyResume(
            .object(["pending_clarify": .null]),
            profile: nil,
            nowMs: 5
        )
        XCTAssertTrue(metadata.pending.isEmpty)
    }

    func testChoicesCapAndResolve() {
        var metadata = GatewayPendingMetadata()
        let choices = (0..<70).map { "choice-\($0)" }
        metadata.applyResume(approval("a1", createdAt: 1, choices: choices), profile: nil, nowMs: 1)
        XCTAssertEqual(metadata.pending.first?.choices.count, GatewayPendingMetadata.choiceLimit)

        metadata.applyResume(clarify("c1", createdAt: 2), profile: nil, nowMs: 2)
        metadata.resolve(id: "a1", sessionID: "s1")
        XCTAssertEqual(metadata.pending.map(\.id), ["c1"])
        metadata.resolveAll(kind: .clarify, sessionID: "s1")
        XCTAssertTrue(metadata.pending.isEmpty)
    }

    func testJSONRoundTrip() throws {
        var metadata = GatewayPendingMetadata()
        metadata.upsertRoute(storedID: "stored", runtimeID: "runtime", profile: "p", nowMs: 5)
        metadata.applyResume(approval("a1", createdAt: 1), profile: "p", nowMs: 1)
        let decoded = GatewayPendingMetadata.decode(try metadata.jsonData())
        XCTAssertEqual(decoded, metadata)
    }
}
