import CoreGraphics
import Foundation
import ImageIO
import NuiCore
import UniformTypeIdentifiers

enum AttachmentProcessor {
    static let maxBytes = 25 * 1_024 * 1_024
    static let maxImageEdge = 1_568

    static func fromURL(_ url: URL) throws -> ChatAttachment {
        let data = try Data(contentsOf: url, options: [.mappedIfSafe])
        guard data.count <= maxBytes else {
            throw NuiError.invalidConfiguration("Attachments must be 25 MB or smaller.")
        }
        let values = try? url.resourceValues(forKeys: [.contentTypeKey])
        let mime = values?.contentType?.preferredMIMEType
            ?? UTType(filenameExtension: url.pathExtension)?.preferredMIMEType
            ?? "application/octet-stream"
        return try fromData(data, name: url.lastPathComponent, mimeType: mime)
    }

    static func fromData(_ data: Data, name: String, mimeType: String) throws -> ChatAttachment {
        guard data.count <= maxBytes else {
            throw NuiError.invalidConfiguration("Attachments must be 25 MB or smaller.")
        }
        if mimeType.lowercased().hasPrefix("image/") {
            return try image(data, name: name, mimeType: mimeType)
        }
        return ChatAttachment(name: name, mimeType: mimeType, data: data)
    }

    private static func image(_ data: Data, name: String, mimeType: String) throws -> ChatAttachment {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            throw NuiError.decoding("The image could not be read.")
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxImageEdge,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(
            source,
            CGImageSourceGetCount(source) > 1 ? 1 : 0,
            options as CFDictionary
        ) else {
            throw NuiError.decoding("The image could not be prepared.")
        }

        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            throw NuiError.decoding("The image could not be encoded.")
        }
        CGImageDestinationAddImage(
            destination,
            image,
            [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary
        )
        guard CGImageDestinationFinalize(destination) else {
            throw NuiError.decoding("The image could not be encoded.")
        }

        let jpeg = output as Data
        let dataURL = "data:image/jpeg;base64,\(jpeg.base64EncodedString())"
        let outputName = (name as NSString).deletingPathExtension + ".jpg"
        return ChatAttachment(
            name: outputName,
            mimeType: "image/jpeg",
            data: jpeg,
            dataURL: dataURL,
            width: image.width,
            height: image.height
        )
    }
}
