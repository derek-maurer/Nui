import NuiCore
import SwiftUI

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Full-screen attachment viewer used by the transcript. Native attachments
/// render from their persisted bytes; server-side files fall back to the
/// authenticated file URL. Documents can be shared/downloaded instead of only
/// showing a paperclip label.
struct AttachmentViewerView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let attachment: ChatAttachment
    let remoteURL: URL?

    @State private var fileURL: URL?
    @State private var remoteImageData: Data?
    @State private var loadFailed = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if attachment.isImage {
                    imageView
                } else {
                    documentView
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(20)
            .background(NuiColors.background)
            .navigationTitle(attachment.name)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    if let fileURL {
                        ShareLink(item: fileURL) {
                            Image(systemName: "square.and.arrow.up")
                        }
                        .accessibilityLabel("Share attachment")
                    } else if let remoteURL {
                        Link(destination: remoteURL) {
                            Image(systemName: "arrow.down.circle")
                        }
                        .accessibilityLabel("Open attachment")
                    }
                }
            }
            .task { await prepare() }
            #if os(macOS)
            .frame(minWidth: 560, minHeight: 520)
            #endif
        }
    }

    @ViewBuilder
    private var imageView: some View {
        #if canImport(UIKit)
        if let data = imageData, let image = UIImage(data: data) {
            ZoomableImage(image: image, accessibilityLabel: attachment.name)
        } else {
            remoteOrUnavailable
        }
        #elseif canImport(AppKit)
        if let data = imageData, let image = NSImage(data: data) {
            ZoomableImage(image: image, accessibilityLabel: attachment.name)
        } else {
            remoteOrUnavailable
        }
        #else
        remoteOrUnavailable
        #endif
    }

    @ViewBuilder
    private var remoteOrUnavailable: some View {
        if let remoteURL {
            AsyncImage(url: remoteURL) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFit()
                case .failure:
                    unavailable
                default:
                    ProgressView()
                }
            }
        } else {
            unavailable
        }
    }

    private var documentView: some View {
        VStack(spacing: 14) {
            Image(systemName: "doc.fill")
                .font(.system(size: 52, weight: .light))
                .foregroundStyle(NuiColors.accentText)
            Text(attachment.name)
                .font(NuiTypography.heading)
                .multilineTextAlignment(.center)
            Text(detailLine)
                .font(NuiTypography.caption)
                .foregroundStyle(NuiColors.textMuted)
            if let fileURL {
                ShareLink(item: fileURL) {
                    Label("Share / Save", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(NuiPrimaryButtonStyle())
            } else if let remoteURL {
                Link(destination: remoteURL) {
                    Label("Open File", systemImage: "arrow.down.circle")
                }
                .buttonStyle(NuiPrimaryButtonStyle())
            } else {
                Text("This attachment has no downloadable data.")
                    .font(NuiTypography.caption)
                    .foregroundStyle(NuiColors.textFaint)
            }
        }
    }

    private var unavailable: some View {
        VStack(spacing: 10) {
            Image(systemName: "photo")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(NuiColors.textFaint)
            Text(loadFailed ? "The attachment could not be loaded." : "No preview available.")
                .font(NuiTypography.caption)
                .foregroundStyle(NuiColors.textMuted)
        }
    }

    private var imageData: Data? {
        if !attachment.data.isEmpty { return attachment.data }
        if let remoteImageData { return remoteImageData }
        return AttachmentImageSupport.decodeDataURL(attachment.dataURL)
    }

    private var detailLine: String {
        let size = ByteCountFormatter.string(
            fromByteCount: Int64(attachment.size),
            countStyle: .file
        )
        return "\(attachment.mimeType) · \(size)"
    }

    private func prepare() async {
        prepareFile()
        guard attachment.isImage, imageData == nil else { return }
        if let data = await model.attachmentImageData(for: attachment) {
            remoteImageData = data
        } else if remoteURL != nil {
            loadFailed = true
        }
    }

    private func prepareFile() {
        guard !attachment.isImage, !attachment.data.isEmpty else { return }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("NuiAttachments", isDirectory: true)
        try? FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        let safeName = attachment.name.isEmpty ? "attachment" : attachment.name
        let url = directory.appendingPathComponent(safeName)
        do {
            try attachment.data.write(to: url, options: .atomic)
            fileURL = url
        } catch {
            loadFailed = true
        }
    }
}

#if canImport(UIKit)
/// Sheet-sized zoom surface for a decoded attachment image. `UIScrollView`
/// supplies native pinch, pan, rubber-banding, and double-tap zoom; only the
/// fitted image (rather than the whole viewport) is zoomable content, so
/// panning cannot drift into empty letterbox space.
private struct ZoomableImage: UIViewRepresentable {
    let image: UIImage
    let accessibilityLabel: String

    func makeUIView(context: Context) -> ZoomingImageScrollView {
        let view = ZoomingImageScrollView()
        view.configure(image: image, accessibilityLabel: accessibilityLabel)
        return view
    }

    func updateUIView(_ view: ZoomingImageScrollView, context: Context) {
        view.configure(image: image, accessibilityLabel: accessibilityLabel)
    }
}

private final class ZoomingImageScrollView: UIScrollView, UIScrollViewDelegate {
    private let imageView = ZoomableImageView()
    private var lastBoundsSize: CGSize = .zero

    private static let maximumZoomScale: CGFloat = 5
    private static let doubleTapZoomScale: CGFloat = 2.5

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        minimumZoomScale = 1
        maximumZoomScale = Self.maximumZoomScale
        bouncesZoom = true
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        decelerationRate = .fast
        backgroundColor = .clear
        contentInsetAdjustmentBehavior = .never
        imageView.contentMode = .scaleAspectFit
        imageView.onAccessibilityActivate = { [weak self] in
            self?.toggleZoom(at: nil)
        }
        addSubview(imageView)
        let doubleTap = UITapGestureRecognizer(
            target: self,
            action: #selector(toggleZoom(_:))
        )
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(image: UIImage, accessibilityLabel: String) {
        if imageView.image !== image {
            imageView.image = image
            lastBoundsSize = .zero
            setNeedsLayout()
        }
        imageView.isAccessibilityElement = true
        imageView.accessibilityLabel = accessibilityLabel
        imageView.accessibilityIdentifier = "attachment.image"
        imageView.accessibilityTraits = .image
        updateZoomAccessibility()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        if bounds.size != lastBoundsSize {
            lastBoundsSize = bounds.size
            zoomScale = minimumZoomScale
            fitImage()
        }
        centerImage()
    }

    private func fitImage() {
        guard let image = imageView.image else { return }
        let natural = image.size
        guard natural.width > 0, natural.height > 0 else { return }
        let factor = min(bounds.width / natural.width, bounds.height / natural.height)
        let fitted = CGSize(
            width: natural.width * factor,
            height: natural.height * factor
        )
        imageView.frame = CGRect(origin: .zero, size: fitted)
        contentSize = fitted
    }

    private func centerImage() {
        let scaled = CGSize(
            width: imageView.bounds.width * zoomScale,
            height: imageView.bounds.height * zoomScale
        )
        let horizontal = max(0, (bounds.width - scaled.width) / 2)
        let vertical = max(0, (bounds.height - scaled.height) / 2)
        let insets = UIEdgeInsets(
            top: vertical,
            left: horizontal,
            bottom: vertical,
            right: horizontal
        )
        if contentInset != insets {
            contentInset = insets
        }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        imageView
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        centerImage()
        updateZoomAccessibility()
    }

    private func updateZoomAccessibility() {
        let zoomedIn = zoomScale > minimumZoomScale + 0.01
        imageView.accessibilityValue = zoomedIn
            ? "\(Int((zoomScale * 100).rounded())) percent"
            : "Fit to screen"
        imageView.accessibilityHint = zoomedIn
            ? "Double-tap to zoom out"
            : "Double-tap to zoom in"
    }

    @objc private func toggleZoom(_ recognizer: UITapGestureRecognizer) {
        toggleZoom(at: recognizer.location(in: imageView))
    }

    private func toggleZoom(at point: CGPoint?) {
        guard imageView.image != nil else { return }
        if zoomScale > minimumZoomScale + 0.01 {
            setZoomScale(minimumZoomScale, animated: true)
            return
        }
        guard imageView.bounds.width > 0, imageView.bounds.height > 0 else { return }
        let zoomedSize = CGSize(
            width: imageView.bounds.width / Self.doubleTapZoomScale,
            height: imageView.bounds.height / Self.doubleTapZoomScale
        )
        let center = point ?? CGPoint(
            x: imageView.bounds.midX,
            y: imageView.bounds.midY
        )
        let rect = CGRect(
            x: center.x - zoomedSize.width / 2,
            y: center.y - zoomedSize.height / 2,
            width: zoomedSize.width,
            height: zoomedSize.height
        )
        zoom(to: rect, animated: true)
    }
}

/// UIImageView that lets VoiceOver's activate gesture toggle the zoom, so the
/// accessibility hint isn't promising an action that does nothing.
private final class ZoomableImageView: UIImageView {
    var onAccessibilityActivate: (() -> Void)?

    override func accessibilityActivate() -> Bool {
        guard let onAccessibilityActivate else {
            return super.accessibilityActivate()
        }
        onAccessibilityActivate()
        return true
    }
}
#elseif canImport(AppKit)
/// Trackpad magnification and drag-to-pan for the macOS viewer. The fitted
/// image scales around its center and its offset is clamped to the visible
/// frame, so it cannot be dragged off into empty space.
private struct ZoomableImage: View {
    let image: NSImage
    let accessibilityLabel: String

    @State private var scale: CGFloat = 1
    @State private var gestureScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var gestureOffset: CGSize = .zero

    private static let maximumScale: CGFloat = 5
    private static let doubleTapScale: CGFloat = 2.5

    var body: some View {
        GeometryReader { geometry in
            let fitted = fittedSize(in: geometry.size)
            Image(nsImage: image)
                .resizable()
                .scaledToFit()
                .scaleEffect(scale * gestureScale)
                .offset(
                    x: offset.width + gestureOffset.width,
                    y: offset.height + gestureOffset.height
                )
                .frame(width: geometry.size.width, height: geometry.size.height)
                .clipped()
                .contentShape(Rectangle())
                .gesture(magnification(fitted: fitted, viewport: geometry.size))
                .simultaneousGesture(pan(fitted: fitted, viewport: geometry.size))
                .onTapGesture(count: 2) { toggleZoom() }
                .accessibilityElement()
                .accessibilityIdentifier("attachment.image")
                .accessibilityLabel(accessibilityLabel)
                .accessibilityValue(scale > 1.01 ? "Zoomed in" : "Fit to screen")
                .accessibilityHint("Pinch or double-click to zoom")
                .onChange(of: geometry.size) { _, _ in resetZoom() }
        }
    }

    private func fittedSize(in viewport: CGSize) -> CGSize {
        let natural = image.size
        guard natural.width > 0, natural.height > 0 else { return viewport }
        let factor = min(viewport.width / natural.width, viewport.height / natural.height)
        return CGSize(width: natural.width * factor, height: natural.height * factor)
    }

    private func clampedOffset(
        _ proposed: CGSize,
        fitted: CGSize,
        viewport: CGSize,
        scale: CGFloat
    ) -> CGSize {
        let maxX = max(0, (fitted.width * scale - viewport.width) / 2)
        let maxY = max(0, (fitted.height * scale - viewport.height) / 2)
        return CGSize(
            width: min(max(proposed.width, -maxX), maxX),
            height: min(max(proposed.height, -maxY), maxY)
        )
    }

    private func magnification(fitted: CGSize, viewport: CGSize) -> some Gesture {
        MagnifyGesture()
            .onChanged { value in
                let proposed = min(
                    max(scale * value.magnification, 1),
                    Self.maximumScale
                )
                gestureScale = proposed / scale
                gestureOffset = clampedOffset(
                    offset,
                    fitted: fitted,
                    viewport: viewport,
                    scale: proposed
                )
            }
            .onEnded { _ in
                scale = min(max(scale * gestureScale, 1), Self.maximumScale)
                gestureScale = 1
                offset = clampedOffset(
                    gestureOffset,
                    fitted: fitted,
                    viewport: viewport,
                    scale: scale
                )
                gestureOffset = .zero
            }
    }

    private func pan(fitted: CGSize, viewport: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                guard scale > 1.01 else { return }
                gestureOffset = clampedOffset(
                    CGSize(
                        width: offset.width + value.translation.width,
                        height: offset.height + value.translation.height
                    ),
                    fitted: fitted,
                    viewport: viewport,
                    scale: scale * gestureScale
                )
            }
            .onEnded { _ in
                guard scale > 1.01 else { return }
                offset = gestureOffset
                gestureOffset = .zero
            }
    }

    private func toggleZoom() {
        withAnimation(.easeOut(duration: 0.2)) {
            scale = scale > 1.01 ? 1 : Self.doubleTapScale
            offset = .zero
            gestureScale = 1
            gestureOffset = .zero
        }
    }

    private func resetZoom() {
        scale = 1
        gestureScale = 1
        offset = .zero
        gestureOffset = .zero
    }
}
#endif
