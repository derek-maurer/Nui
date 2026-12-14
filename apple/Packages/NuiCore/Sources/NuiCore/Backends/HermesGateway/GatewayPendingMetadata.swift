import Foundation

public enum GatewayPendingKind: String, Codable, Sendable, CaseIterable {
    case approval
    case clarify
}

public struct GatewaySessionRoute: Codable, Sendable, Equatable {
    public var storedID: String
    public var runtimeID: String
    public var profile: String?
    public var updatedAtMs: Int64

    public init(storedID: String, runtimeID: String, profile: String?, updatedAtMs: Int64) {
        self.storedID = storedID
        self.runtimeID = runtimeID
        self.profile = profile
        self.updatedAtMs = updatedAtMs
    }
}

public struct GatewayPendingRecord: Codable, Sendable, Equatable {
    public var sessionID: String
    public var runtimeID: String?
    public var id: String
    public var kind: GatewayPendingKind
    public var prompt: String
    public var choices: [String]
    public var profile: String?
    public var createdAtMs: Int64
    public var expiresAtMs: Int64

    public init(
        sessionID: String,
        runtimeID: String? = nil,
        id: String,
        kind: GatewayPendingKind,
        prompt: String,
        choices: [String] = [],
        profile: String? = nil,
        createdAtMs: Int64,
        expiresAtMs: Int64
    ) {
        self.sessionID = sessionID
        self.runtimeID = runtimeID
        self.id = id
        self.kind = kind
        self.prompt = prompt
        self.choices = choices
        self.profile = profile
        self.createdAtMs = createdAtMs
        self.expiresAtMs = expiresAtMs
    }
}

/// Hermes Gateway session-profile routes and pending-decision metadata with the
/// contract bounds: 256 routes, 64 pending records, 24-hour TTL, 64 choices.
public struct GatewayPendingMetadata: Codable, Sendable, Equatable {
    public static let routeLimit = 256
    public static let pendingLimit = 64
    public static let ttlMs: Int64 = 24 * 60 * 60 * 1_000
    public static let choiceLimit = 64

    public private(set) var routes: [GatewaySessionRoute]
    public private(set) var pending: [GatewayPendingRecord]

    public init(
        routes: [GatewaySessionRoute] = [],
        pending: [GatewayPendingRecord] = []
    ) {
        self.routes = routes
        self.pending = pending
    }

    public func jsonData() throws -> Data {
        try JSONEncoder.nui.encode(self)
    }

    public static func decode(_ data: Data) -> GatewayPendingMetadata {
        (try? JSONDecoder.nui.decode(GatewayPendingMetadata.self, from: data))
            ?? GatewayPendingMetadata()
    }

    public static func isValidProfile(_ profile: String) -> Bool {
        guard (1...64).contains(profile.count) else { return false }
        return profile.allSatisfy { character in
            character.isASCII &&
                (character.isLetter || character.isNumber ||
                    character == "_" || character == "." || character == "-")
        }
    }

    @discardableResult
    public mutating func upsertRoute(
        storedID: String,
        runtimeID: String,
        profile: String?,
        nowMs: Int64
    ) -> Bool {
        if let profile, !Self.isValidProfile(profile) { return false }
        routes.removeAll { $0.storedID == storedID }
        routes.append(
            GatewaySessionRoute(
                storedID: storedID,
                runtimeID: runtimeID,
                profile: profile,
                updatedAtMs: nowMs
            )
        )
        pruneRoutes()
        return true
    }

    public func runtimeID(forStored storedID: String) -> String? {
        routes.first { $0.storedID == storedID }?.runtimeID
    }

    /// Applies a resume payload. `pending_approval: null` clears only approvals,
    /// `pending_clarify: null` clears only clarifications, and omitted keys clear
    /// nothing. Non-null objects upsert that kind.
    public mutating func applyResume(
        _ root: JSONValue,
        profile: String?,
        sessionID: String? = nil,
        nowMs: Int64
    ) {
        guard let object = root.objectValue else { return }
        for (key, kind) in [("pending_approval", GatewayPendingKind.approval),
                            ("pending_clarify", .clarify)] {
            guard let value = object[key] else { continue }
            switch value {
            case .null:
                pending.removeAll { record in
                    record.kind == kind && (profile == nil || record.profile == profile)
                }
            case .object(let recordObject):
                guard let record = Self.decodePending(
                    recordObject,
                    kind: kind,
                    fallbackProfile: profile,
                    fallbackSessionID: sessionID,
                    nowMs: nowMs
                ) else { continue }
                pending.removeAll { $0.id == record.id }
                pending.append(record)
                prunePending(nowMs: nowMs)
            default:
                continue
            }
        }
    }

    public mutating func resolve(id: String, sessionID: String? = nil) {
        pending.removeAll {
            $0.id == id && (sessionID == nil || $0.sessionID == sessionID)
        }
    }

    public mutating func resolveAll(kind: GatewayPendingKind, sessionID: String) {
        pending.removeAll { $0.kind == kind && $0.sessionID == sessionID }
    }

    public mutating func prune(nowMs: Int64) {
        prunePending(nowMs: nowMs)
        pruneRoutes()
    }

    private mutating func prunePending(nowMs: Int64) {
        pending.removeAll { $0.expiresAtMs <= nowMs }
        pending.sort { $0.createdAtMs > $1.createdAtMs }
        if pending.count > Self.pendingLimit {
            pending.removeLast(pending.count - Self.pendingLimit)
        }
    }

    private mutating func pruneRoutes() {
        routes.sort { $0.updatedAtMs > $1.updatedAtMs }
        if routes.count > Self.routeLimit {
            routes.removeLast(routes.count - Self.routeLimit)
        }
    }

    private static func decodePending(
        _ object: JSONObject,
        kind: GatewayPendingKind,
        fallbackProfile: String?,
        fallbackSessionID: String?,
        nowMs: Int64
    ) -> GatewayPendingRecord? {
        guard let id = object["id"]?.stringValue
            ?? object["request_id"]?.stringValue
            ?? object["requestId"]?.stringValue
        else { return nil }
        let sessionID = object["sessionId"]?.stringValue
            ?? object["session_id"]?.stringValue
            ?? fallbackSessionID
            ?? ""
        let prompt = object["prompt"]?.stringValue
            ?? object["message"]?.stringValue
            ?? object["question"]?.stringValue
            ?? kind.rawValue
        let choices = (object["choices"]?.arrayValue?.compactMap(\.stringValue) ?? [])
            .prefix(Self.choiceLimit)
        let expires = object["expiresAt"]?.intValue
            ?? object["expiresAtMs"]?.intValue
            ?? (nowMs + Self.ttlMs)
        return GatewayPendingRecord(
            sessionID: sessionID,
            runtimeID: object["runtimeId"]?.stringValue
                ?? object["runtime_id"]?.stringValue,
            id: id,
            kind: kind,
            prompt: prompt,
            choices: Array(choices),
            profile: object["profile"]?.stringValue ?? fallbackProfile,
            createdAtMs: object["createdAtMs"]?.intValue ?? nowMs,
            expiresAtMs: expires
        )
    }
}
