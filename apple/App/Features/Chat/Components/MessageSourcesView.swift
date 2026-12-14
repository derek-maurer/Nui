import NuiCore
import SwiftUI

/// The "Sources" chip under an assistant message plus the sheet listing every
/// cited page. Mirrors the React Native `MessageSources` component.
struct MessageSourcesView: View {
    let sources: JSONValue?

    @Environment(\.openBrowser) private var openBrowser
    @State private var presented = false
    @State private var pendingURL: URL?

    private var citations: [Citation] {
        CitationParser.flatten(sources)
    }

    /// Distinct domains for the chip preview (three at most).
    private var preview: [Citation] {
        var seen = Set<String>()
        var result: [Citation] = []
        for citation in citations {
            if seen.contains(citation.domain) { continue }
            seen.insert(citation.domain)
            result.append(citation)
            if result.count == 3 { break }
        }
        return result
    }

    var body: some View {
        if !citations.isEmpty {
            Button {
                presented = true
            } label: {
                HStack(spacing: 8) {
                    Text("Sources")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(NuiColors.text)
                    HStack(spacing: -5) {
                        ForEach(Array(preview.enumerated()), id: \.offset) { _, citation in
                            favicon(citation, size: 18)
                                .background(NuiColors.background, in: Circle())
                        }
                    }
                    Text("\(citations.count)")
                        .font(.system(size: 12))
                        .foregroundStyle(NuiColors.textMuted)
                }
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(NuiColors.text.opacity(0.06), in: Capsule())
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, NuiSpacing.sm)
            .padding(.bottom, NuiSpacing.xs)
            .accessibilityLabel("View \(citations.count) sources")
            .sheet(isPresented: $presented) {
                sourcesSheet
            }
            .onChange(of: presented) {
                guard !presented, let url = pendingURL else { return }
                pendingURL = nil
                openBrowser(url)
            }
        }
    }

    private var sourcesSheet: some View {
        NavigationStack {
            List {
                ForEach(Array(citations.enumerated()), id: \.offset) { _, citation in
                    Button {
                        pendingURL = URL(string: citation.url)
                        presented = false
                    } label: {
                        HStack(spacing: 12) {
                            favicon(citation, size: 26)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(citation.title)
                                    .font(.system(size: 15))
                                    .foregroundStyle(NuiColors.text)
                                    .lineLimit(2)
                                Text(citation.domain)
                                    .font(.system(size: 12))
                                    .foregroundStyle(NuiColors.textMuted)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 8)
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(NuiColors.textFaint)
                        }
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .listStyle(.plain)
            .navigationTitle("Sources")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { presented = false }
                }
            }
        }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        #endif
    }

    @ViewBuilder
    private func favicon(_ citation: Citation, size: CGFloat) -> some View {
        AsyncImage(url: citation.faviconURL) { phase in
            switch phase {
            case .success(let image):
                image
                    .resizable()
                    .scaledToFill()
            default:
                ZStack {
                    Circle().fill(NuiColors.surfaceMuted)
                    Image(systemName: "globe")
                        .font(.system(size: size * 0.5))
                        .foregroundStyle(NuiColors.textMuted)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay {
            Circle().stroke(NuiColors.border, lineWidth: 0.5)
        }
        .accessibilityHidden(true)
    }
}
