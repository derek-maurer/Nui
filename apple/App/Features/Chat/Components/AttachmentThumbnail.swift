import NuiCore
import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Small image thumbnail for composer attachment chips. Falls back to a
/// document/photo symbol while the image is loading or when it is not an image.
struct AttachmentThumbnail: View {
    let attachment: ChatAttachment
    var size: CGFloat = 22
    var cornerRadius: CGFloat = 5

    @State private var image: Image?

    var body: some View {
        Group {
            if let image {
                image
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(
                        RoundedRectangle(
                            cornerRadius: cornerRadius,
                            style: .continuous
                        )
                    )
            } else {
                Image(systemName: attachment.isImage ? "photo" : "doc")
                    .font(.system(size: size * 0.62))
                    .foregroundStyle(NuiColors.textMuted)
                    .frame(width: size, height: size)
            }
        }
        .task(id: attachment.id) {
            guard attachment.isImage else {
                image = nil
                return
            }
            #if os(iOS)
            guard let decoded = UIImage(data: attachment.data) else {
                image = nil
                return
            }
            image = Image(uiImage: decoded)
            #elseif os(macOS)
            guard let decoded = NSImage(data: attachment.data) else {
                image = nil
                return
            }
            image = Image(nsImage: decoded)
            #endif
        }
    }
}
