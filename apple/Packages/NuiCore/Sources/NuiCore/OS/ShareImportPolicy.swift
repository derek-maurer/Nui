import Foundation
import UniformTypeIdentifiers

public enum ShareImportPolicy {
    public static let maxAttachmentCount = 10
    public static let maxAttachmentBytes = 25 * 1_024 * 1_024
    public static let maxTotalBytes = 50 * 1_024 * 1_024

    public static func canImport(identifier: String) -> Bool {
        guard let type = UTType(identifier) else { return false }
        return type.conforms(to: .image)
            || type.conforms(to: .movie)
            || type.conforms(to: .pdf)
            || type.conforms(to: .data)
    }

    public static func mimeType(identifier: String) -> String {
        UTType(identifier)?.preferredMIMEType ?? "application/octet-stream"
    }

    public static func validate(
        attachmentCount: Int,
        totalBytes: Int
    ) throws {
        guard attachmentCount <= maxAttachmentCount else {
            throw NuiError.invalidConfiguration("Share up to 10 attachments at a time.")
        }
        guard totalBytes <= maxTotalBytes else {
            throw NuiError.invalidConfiguration("Shared items exceed 50 MB.")
        }
    }
}
