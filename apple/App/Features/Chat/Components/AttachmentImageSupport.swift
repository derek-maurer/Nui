import SwiftUI

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Shared decoding helpers for attachment previews. Local attachments carry
/// their bytes directly; server-side image attachments are downloaded through
/// `AppModel` because the file endpoint requires the account's bearer token.
enum AttachmentImageSupport {
    #if canImport(UIKit)
    typealias PlatformImage = UIImage
    #elseif canImport(AppKit)
    typealias PlatformImage = NSImage
    #endif

    static func decode(_ data: Data) -> PlatformImage? {
        guard !data.isEmpty else { return nil }
        #if canImport(UIKit)
        return UIImage(data: data)
        #elseif canImport(AppKit)
        return NSImage(data: data)
        #else
        return nil
        #endif
    }

    static func decodeDataURL(_ value: String?) -> Data? {
        guard let value,
              value.hasPrefix("data:"),
              let comma = value.firstIndex(of: ",")
        else { return nil }
        guard value[value.startIndex..<comma].contains(";base64") else { return nil }
        return Data(
            base64Encoded: String(value[value.index(after: comma)...]),
            options: .ignoreUnknownCharacters
        )
    }
}

struct PlatformAttachmentImage: View {
    let image: AttachmentImageSupport.PlatformImage

    var body: some View {
        #if canImport(UIKit)
        Image(uiImage: image)
            .resizable()
        #elseif canImport(AppKit)
        Image(nsImage: image)
            .resizable()
        #else
        EmptyView()
        #endif
    }
}
