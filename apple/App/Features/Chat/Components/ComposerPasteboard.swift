import Foundation
import NuiCore
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Reads files and images from the system clipboard so the composer can turn a
/// Paste command into attachments. Plain text and web URLs report no
/// attachments and keep the text field's normal paste behavior.
@MainActor
enum ComposerPasteboard {
    struct ReadResult {
        var attachments: [ChatAttachment] = []
        var error: String?
    }

    static func hasAttachments() -> Bool {
        #if os(iOS)
        return iosHasAttachments()
        #elseif os(macOS)
        return macHasAttachments()
        #endif
    }

    static func readAttachments() -> ReadResult {
        #if os(iOS)
        return iosReadAttachments()
        #elseif os(macOS)
        return macReadAttachments()
        #endif
    }

    private static func append(
        url: URL,
        to result: inout ReadResult
    ) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }
        do {
            result.attachments.append(try AttachmentProcessor.fromURL(url))
        } catch {
            record(error, in: &result)
        }
    }

    private static func append(
        data: Data,
        name: String,
        mimeType: String,
        to result: inout ReadResult
    ) {
        do {
            result.attachments.append(
                try AttachmentProcessor.fromData(
                    data,
                    name: name,
                    mimeType: mimeType
                )
            )
        } catch {
            record(error, in: &result)
        }
    }

    private static func record(_ error: Error, in result: inout ReadResult) {
        guard result.error == nil else { return }
        result.error = (error as? NuiError)?.userMessage
            ?? "The pasted attachment could not be read."
    }

    #if os(iOS)
    private static func iosHasAttachments() -> Bool {
        let pasteboard = UIPasteboard.general
        return pasteboard.hasImages
            || pasteboard.contains(
                pasteboardTypes: [
                    UTType.fileURL.identifier,
                    UTType.pdf.identifier,
                ]
            )
    }

    private static func iosReadAttachments() -> ReadResult {
        var result = ReadResult()
        let pasteboard = UIPasteboard.general

        let fileURLs = (pasteboard.urls ?? []).filter(\.isFileURL)
        if !fileURLs.isEmpty {
            for url in fileURLs {
                append(url: url, to: &result)
            }
            return result
        }

        if let pdf = pasteboard.data(forPasteboardType: UTType.pdf.identifier) {
            append(
                data: pdf,
                name: "Pasted Document.pdf",
                mimeType: UTType.pdf.preferredMIMEType ?? "application/pdf",
                to: &result
            )
            return result
        }

        if let images = pasteboard.images, !images.isEmpty {
            for image in images {
                guard let data = image.pngData() else {
                    record(
                        NuiError.decoding("The pasted image could not be read."),
                        in: &result
                    )
                    continue
                }
                append(
                    data: data,
                    name: "Pasted Image.png",
                    mimeType: "image/png",
                    to: &result
                )
            }
            return result
        }

        for type in [UTType.png, .jpeg, .tiff, .heic] {
            guard let data = pasteboard.data(forPasteboardType: type.identifier)
            else { continue }
            let extensionName = type.preferredFilenameExtension ?? "png"
            append(
                data: data,
                name: "Pasted Image.\(extensionName)",
                mimeType: type.preferredMIMEType ?? "image/png",
                to: &result
            )
            break
        }
        return result
    }
    #elseif os(macOS)
    private static func macHasAttachments() -> Bool {
        let pasteboard = NSPasteboard.general
        if pasteboard.canReadObject(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) {
            return true
        }
        return pasteboard.availableType(from: [.png, .tiff, .pdf]) != nil
    }

    private static func macReadAttachments() -> ReadResult {
        var result = ReadResult()
        let pasteboard = NSPasteboard.general

        if let urls = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL], !urls.isEmpty {
            for url in urls {
                append(url: url, to: &result)
            }
            return result
        }

        for item in pasteboard.pasteboardItems ?? [] {
            if let pdf = item.data(forType: .pdf) {
                append(
                    data: pdf,
                    name: "Pasted Document.pdf",
                    mimeType: "application/pdf",
                    to: &result
                )
                continue
            }
            if let png = item.data(forType: .png) {
                append(
                    data: png,
                    name: "Pasted Image.png",
                    mimeType: "image/png",
                    to: &result
                )
                continue
            }
            if let tiff = item.data(forType: .tiff) {
                guard let representation = NSBitmapImageRep(data: tiff),
                      let png = representation.representation(
                          using: .png,
                          properties: [:]
                      )
                else {
                    record(
                        NuiError.decoding("The pasted image could not be read."),
                        in: &result
                    )
                    continue
                }
                append(
                    data: png,
                    name: "Pasted Image.png",
                    mimeType: "image/png",
                    to: &result
                )
            }
        }
        return result
    }
    #endif
}
