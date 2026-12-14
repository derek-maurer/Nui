import ImageIO
import UIKit
import UniformTypeIdentifiers
import NuiCore

final class ShareViewController: UIViewController {
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let statusLabel = UILabel()
    private let cancelButton = UIButton(type: .system)
    private var started = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground

        spinner.startAnimating()
        spinner.translatesAutoresizingMaskIntoConstraints = false

        statusLabel.text = "Preparing your share…"
        statusLabel.numberOfLines = 0
        statusLabel.textAlignment = .center
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        cancelButton.setTitle("Cancel", for: .normal)
        cancelButton.addTarget(self, action: #selector(cancel), for: .touchUpInside)
        cancelButton.translatesAutoresizingMaskIntoConstraints = false

        let stack = UIStackView(arrangedSubviews: [spinner, statusLabel, cancelButton])
        stack.axis = .vertical
        stack.spacing = 14
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24),
        ])
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !started else { return }
        started = true
        Task { await importAndOpen() }
    }

    @objc private func cancel() {
        extensionContext?.cancelRequest(
            withError: NSError(domain: "NuiShare", code: 1)
        )
    }

    @MainActor
    private func importAndOpen() async {
        guard let group = NuiAppGroup.containerURL else {
            await showError("Nui's shared container is unavailable.")
            return
        }
        do {
            let imported = try await importItems()
            guard imported.text != nil || !imported.urls.isEmpty || !imported.attachments.isEmpty else {
                await showError("Nothing could be imported.")
                return
            }
            let inbox = ShareInbox(directory: group.appendingPathComponent("NuiShareInbox", isDirectory: true))
            let payload = try await inbox.store(
                text: imported.text,
                urls: imported.urls,
                attachments: imported.attachments
            )
            guard let url = NuiDeepLink.shareURL(session: payload.id) else {
                await showError("The Nui share link is invalid.")
                return
            }
            statusLabel.text = "Opening Nui…"
            cancelButton.isHidden = true
            if await openContainingApp(url) {
                // Give the system a beat to activate Nui before tearing the
                // extension down; completing the request immediately can cancel
                // the handoff on some iOS versions.
                try? await Task.sleep(for: .milliseconds(500))
                extensionContext?.completeRequest(returningItems: nil)
            } else {
                await showError("Nui could not be opened.")
            }
        } catch {
            await showError(
                (error as? NuiError)?.userMessage
                    ?? "The share could not be imported."
            )
        }
    }

    /// Share extensions are not allowed to open their containing app through
    /// `NSExtensionContext.open` on iOS, and since iOS 18 that call reports
    /// failure without doing anything. Reaching the host application through
    /// the responder chain uses public UIKit API and is the handoff path used
    /// by the other Nui clients. Keep the extension-context call as a fallback
    /// for older systems.
    @MainActor
    private func openContainingApp(_ url: URL) async -> Bool {
        if #available(iOS 18.0, *),
           let application = responderChainApplication() {
            let opened = await withCheckedContinuation { continuation in
                application.open(url, options: [:]) { success in
                    continuation.resume(returning: success)
                }
            }
            if opened { return true }
        }
        guard let context = extensionContext else { return false }
        return await withCheckedContinuation { continuation in
            context.open(url) { success in
                continuation.resume(returning: success)
            }
        }
    }

    private func responderChainApplication() -> UIApplication? {
        sequence(first: self as UIResponder, next: \.next)
            .first { $0 is UIApplication } as? UIApplication
    }

    private struct Imported {
        var text: String?
        var urls: [String] = []
        var attachments: [SharedAttachment] = []
    }

    private func importItems() async throws -> Imported {
        var result = Imported()
        var totalBytes = 0
        let items = extensionContext?.inputItems
            .compactMap { $0 as? NSExtensionItem }
            .flatMap { $0.attachments ?? [] } ?? []

        for provider in items {
            if result.attachments.count >= ShareInbox.maxAttachmentCount { break }
            if result.urls.count >= ShareInbox.maxURLs { break }

            // Prefer a concrete image or file representation. A file URL also
            // conforms to `public.url`, but it belongs in the composer as an
            // attachment rather than as a plain link.
            if let imageType = imageType(provider),
               let data = try? await loadImageData(provider, imageType.identifier) {
                totalBytes = try appendAttachment(
                    name: provider.suggestedName,
                    fallbackName: "Shared image",
                    type: imageType,
                    data: data,
                    totalBytes: totalBytes,
                    to: &result
                )
                continue
            }
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
               let fileURL = try? await loadFileURL(provider, UTType.fileURL.identifier) {
                if let data = try? readFile(at: fileURL) {
                    let type = UTType(filenameExtension: fileURL.pathExtension)
                        ?? attachmentType(provider)
                    totalBytes = try appendAttachment(
                        name: provider.suggestedName ?? fileURL.lastPathComponent,
                        fallbackName: "Shared file",
                        type: type,
                        data: data,
                        totalBytes: totalBytes,
                        to: &result
                    )
                }
                continue
            }
            if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                if let value = try? await loadURLString(provider, UTType.url.identifier) {
                    result.urls.append(value)
                }
                continue
            }
            if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                if let value = try? await loadText(provider, UTType.plainText.identifier) {
                    let bounded = String(value.prefix(ShareInbox.maxTextCharacters))
                    result.text = [result.text, bounded].compactMap { $0 }.joined(separator: "\n")
                }
                continue
            }

            let type = attachmentType(provider)
            guard let type else { continue }
            guard let data = try? await loadData(provider, type.identifier) else { continue }
            totalBytes = try appendAttachment(
                name: provider.suggestedName,
                fallbackName: "Shared item",
                type: type,
                data: data,
                totalBytes: totalBytes,
                to: &result
            )
        }
        return result
    }

    @discardableResult
    private func appendAttachment(
        name: String?,
        fallbackName: String,
        type: UTType?,
        data: Data,
        totalBytes: Int,
        to result: inout Imported
    ) throws -> Int {
        guard data.count <= ShareInbox.maxAttachmentBytes else {
            throw NuiError.invalidConfiguration("A shared item exceeds 25 MB.")
        }
        let updatedTotal = totalBytes + data.count
        guard updatedTotal <= ShareInbox.maxTotalAttachmentBytes else {
            throw NuiError.invalidConfiguration("Shared items exceed 50 MB.")
        }
        try ShareImportPolicy.validate(
            attachmentCount: result.attachments.count + 1,
            totalBytes: updatedTotal
        )
        result.attachments.append(
            SharedAttachment(
                name: attachmentName(name, fallback: fallbackName, type: type),
                mimeType: mimeType(for: data, type: type),
                data: data
            )
        )
        return updatedTotal
    }

    private func attachmentName(_ name: String?, fallback: String, type: UTType?) -> String {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var resolved = trimmed.isEmpty ? fallback : trimmed
        if (resolved as NSString).pathExtension.isEmpty,
           let fileExtension = type?.preferredFilenameExtension {
            resolved += ".\(fileExtension)"
        }
        return resolved
    }

    private func mimeType(for data: Data, type: UTType?) -> String {
        if let type, let mime = type.preferredMIMEType {
            return mime
        }
        if let type, type.conforms(to: .image),
           let source = CGImageSourceCreateWithData(data as CFData, nil),
           let identifier = CGImageSourceGetType(source) as String?,
           let imageType = UTType(identifier),
           let mime = imageType.preferredMIMEType {
            return mime
        }
        return type?.preferredMIMEType ?? "application/octet-stream"
    }

    private func imageType(_ provider: NSItemProvider) -> UTType? {
        let types = provider.registeredTypeIdentifiers.compactMap(UTType.init)
        return types.first { $0.conforms(to: .image) && $0.preferredMIMEType != nil }
            ?? types.first { $0.conforms(to: .image) }
    }

    private func attachmentType(_ provider: NSItemProvider) -> UTType? {
        for identifier in provider.registeredTypeIdentifiers
        where ShareImportPolicy.canImport(identifier: identifier) {
            return UTType(identifier)
        }
        return nil
    }

    private func loadText(_ provider: NSItemProvider, _ identifier: String) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            provider.loadItem(forTypeIdentifier: identifier, options: nil) { item, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let value = item as? String {
                    continuation.resume(returning: value)
                } else if let value = item as? NSString {
                    continuation.resume(returning: value as String)
                } else {
                    continuation.resume(throwing: NuiError.decoding("The shared text was empty."))
                }
            }
        }
    }

    private func loadURLString(_ provider: NSItemProvider, _ identifier: String) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            provider.loadItem(forTypeIdentifier: identifier, options: nil) { item, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let value = item as? URL {
                    continuation.resume(returning: value.absoluteString)
                } else if let value = item as? NSURL {
                    continuation.resume(returning: value.absoluteString ?? "")
                } else {
                    continuation.resume(throwing: NuiError.decoding("The shared URL was empty."))
                }
            }
        }
    }

    private func loadFileURL(_ provider: NSItemProvider, _ identifier: String) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            provider.loadItem(forTypeIdentifier: identifier, options: nil) { item, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let value = item as? URL {
                    continuation.resume(returning: value)
                } else if let value = item as? NSURL {
                    continuation.resume(returning: value as URL)
                } else {
                    continuation.resume(throwing: NuiError.decoding("The shared file was empty."))
                }
            }
        }
    }

    private func readFile(at url: URL) throws -> Data {
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing { url.stopAccessingSecurityScopedResource() }
        }
        return try Data(contentsOf: url)
    }

    private func loadImageData(_ provider: NSItemProvider, _ identifier: String) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            provider.loadDataRepresentation(forTypeIdentifier: identifier) { data, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let data {
                    continuation.resume(returning: data)
                } else {
                    continuation.resume(throwing: NuiError.decoding("The shared image was empty."))
                }
            }
        }
    }

    private func loadData(_ provider: NSItemProvider, _ identifier: String) async throws -> Data {
        if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
            return try await loadImageData(provider, identifier)
        }
        return try await withCheckedThrowingContinuation { continuation in
            provider.loadFileRepresentation(forTypeIdentifier: identifier) { url, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                guard let url else {
                    continuation.resume(throwing: NuiError.decoding("The shared file was empty."))
                    return
                }
                do {
                    let data = try Data(contentsOf: url)
                    continuation.resume(returning: data)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    @MainActor
    private func showError(_ message: String) {
        spinner.stopAnimating()
        statusLabel.text = message
        cancelButton.setTitle("Close", for: .normal)
        cancelButton.isHidden = false
    }
}
