import Foundation

public struct SharedAttachment: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var mimeType: String
    public var data: Data
    public var width: Int?
    public var height: Int?

    public init(
        id: String = UUID().uuidString.lowercased(),
        name: String,
        mimeType: String,
        data: Data,
        width: Int? = nil,
        height: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.mimeType = mimeType
        self.data = data
        self.width = width
        self.height = height
    }
}

public struct SharedPayload: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var text: String?
    public var urls: [String]
    public var attachments: [SharedAttachment]
    public var createdAt: Int64

    public init(
        id: String = UUID().uuidString.lowercased(),
        text: String? = nil,
        urls: [String] = [],
        attachments: [SharedAttachment] = [],
        createdAt: Int64 = 0
    ) {
        self.id = id
        self.text = text
        self.urls = urls
        self.attachments = attachments
        self.createdAt = createdAt
    }
}

/// Bounded, profile-independent inbox for share-extension payloads. Files are
/// capped so a hostile or accidental share cannot exhaust App Group storage.
public enum NuiAppGroup {
    public static let identifier = "group.com.morphdev.OpenNativeUI"

    public static var containerURL: URL? {
        FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: identifier
        )
    }
}

public actor ShareInbox {
    public static let maxTextCharacters = 100_000
    public static let maxURLs = 20
    public static let maxAttachmentCount = 10
    public static let maxAttachmentBytes = 25 * 1_024 * 1_024
    public static let maxTotalAttachmentBytes = 50 * 1_024 * 1_024
    public static let ttl: TimeInterval = 300

    private let directory: URL
    private let fileManager: FileManager

    public init(
        directory: URL? = nil,
        fileManager: FileManager = .default
    ) {
        if let directory {
            self.directory = directory
        } else if let group = NuiAppGroup.containerURL {
            self.directory = group.appendingPathComponent("NuiShareInbox", isDirectory: true)
        } else {
            let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.directory = base.appendingPathComponent("NuiShareInbox", isDirectory: true)
        }
        self.fileManager = fileManager
    }

    public func store(
        text: String?,
        urls: [String],
        attachments: [SharedAttachment],
        now: Date = Date()
    ) throws -> SharedPayload {
        let trimmedText = text?.trimmingCharacters(in: .whitespacesAndNewlines)
        let boundedText = trimmedText.flatMap { value in
            value.isEmpty ? nil : String(value.prefix(Self.maxTextCharacters))
        }
        let boundedURLs = Array(urls.prefix(Self.maxURLs).compactMap { url -> String? in
            guard url.utf8.count <= 4_096 else { return nil }
            return url
        })
        let boundedAttachments = Array(attachments.prefix(Self.maxAttachmentCount))
        var totalBytes = 0
        for attachment in boundedAttachments {
            guard attachment.data.count <= Self.maxAttachmentBytes else {
                throw NuiError.invalidConfiguration("A shared attachment exceeds 25 MB.")
            }
            totalBytes += attachment.data.count
            guard totalBytes <= Self.maxTotalAttachmentBytes else {
                throw NuiError.invalidConfiguration("Shared attachments exceed 50 MB.")
            }
        }
        let payload = SharedPayload(
            id: UUID().uuidString.lowercased(),
            text: boundedText,
            urls: boundedURLs,
            attachments: boundedAttachments,
            createdAt: Int64(now.timeIntervalSince1970 * 1000)
        )
        try ensureDirectory()
        let data = try JSONEncoder.nui.encode(payload)
        try data.write(
            to: directory.appendingPathComponent("\(payload.id).json"),
            options: .atomic
        )
        return payload
    }

    public func drain(session: String? = nil, now: Date = Date()) throws -> [SharedPayload] {
        _ = session
        try purgeExpired(now: now)
        let files = try payloadFiles()
        var payloads: [SharedPayload] = []
        for file in files {
            let data = try Data(contentsOf: file)
            if let payload = try? JSONDecoder.nui.decode(SharedPayload.self, from: data) {
                payloads.append(payload)
            }
            try? fileManager.removeItem(at: file)
        }
        return payloads.sorted { $0.createdAt < $1.createdAt }
    }

    public func purgeExpired(now: Date = Date()) throws {
        guard fileManager.fileExists(atPath: directory.path) else { return }
        let cutoff = Int64((now.timeIntervalSince1970 - Self.ttl) * 1000)
        for file in try payloadFiles() {
            guard let data = try? Data(contentsOf: file),
                  let payload = try? JSONDecoder.nui.decode(SharedPayload.self, from: data)
            else {
                try? fileManager.removeItem(at: file)
                continue
            }
            if payload.createdAt < cutoff {
                try? fileManager.removeItem(at: file)
            }
        }
    }

    public func clear() {
        try? fileManager.removeItem(at: directory)
    }

    private func ensureDirectory() throws {
        try fileManager.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
    }

    private func payloadFiles() throws -> [URL] {
        guard fileManager.fileExists(atPath: directory.path) else { return [] }
        return try fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        ).filter { $0.pathExtension == "json" }
    }
}
