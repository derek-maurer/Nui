import NuiCore
import SwiftUI

/// Native rich-media cards under an assistant reply: direct images open in
/// the app's browser, YouTube links show a thumbnail with a play button.
struct ChatMediaPreviews: View {
    let previews: [ChatMediaPreview]
    @Environment(\.openBrowser) private var openBrowser

    var body: some View {
        VStack(alignment: .leading, spacing: NuiSpacing.xs) {
            ForEach(previews) { preview in
                switch preview.kind {
                case .image:
                    imageCard(preview)
                case .youTube:
                    youTubeCard(preview)
                }
            }
        }
        .padding(.top, NuiSpacing.xxs)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func imageCard(_ preview: ChatMediaPreview) -> some View {
        Button {
            openBrowser(preview.url)
        } label: {
            ZStack {
                NuiColors.surfaceMuted
                AsyncImage(url: preview.imageURL) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFit()
                    case .failure:
                        unavailableImage
                    default:
                        ProgressView()
                            .controlSize(.small)
                            .tint(NuiColors.textMuted)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .frame(minHeight: 140, maxHeight: 340)
            .clipShape(
                RoundedRectangle(
                    cornerRadius: NuiRadius.md,
                    style: .continuous
                )
            )
            .overlay {
                RoundedRectangle(
                    cornerRadius: NuiRadius.md,
                    style: .continuous
                )
                .stroke(NuiColors.border, lineWidth: 1)
            }
            .contentShape(
                RoundedRectangle(
                    cornerRadius: NuiRadius.md,
                    style: .continuous
                )
            )
        }
        .buttonStyle(.plain)
        .frame(maxWidth: 560, alignment: .leading)
        .accessibilityLabel(imageAccessibilityLabel(preview))
        .accessibilityIdentifier("chat.media.image")
    }

    private func youTubeCard(_ preview: ChatMediaPreview) -> some View {
        Button {
            openBrowser(preview.url)
        } label: {
            Color.clear
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay {
                    AsyncImage(url: preview.imageURL) { phase in
                        switch phase {
                        case .success(let image):
                            image
                                .resizable()
                                .scaledToFill()
                        case .failure:
                            youTubePlaceholder
                        default:
                            ProgressView()
                                .tint(.white)
                        }
                    }
                }
                .clipped()
                .overlay {
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.45),
                            .init(color: .black.opacity(0.72), location: 1),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
                .overlay {
                    playBadge
                }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(preview.title ?? "YouTube video")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                        Text("YouTube")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.82))
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)
                    .padding(.trailing, 64)
                }
                .clipShape(
                    RoundedRectangle(
                        cornerRadius: NuiRadius.md,
                        style: .continuous
                    )
                )
                .overlay {
                    RoundedRectangle(
                        cornerRadius: NuiRadius.md,
                        style: .continuous
                    )
                    .stroke(NuiColors.border, lineWidth: 1)
                }
                .contentShape(
                    RoundedRectangle(
                        cornerRadius: NuiRadius.md,
                        style: .continuous
                    )
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            "Play \(preview.title ?? "YouTube video")"
        )
        .accessibilityIdentifier("chat.media.youTube")
    }

    private var playBadge: some View {
        ZStack {
            Circle()
                .fill(.white.opacity(0.94))
            Image(systemName: "play.fill")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.black)
                .offset(x: 1.5)
        }
        .frame(width: 54, height: 54)
        .shadow(color: .black.opacity(0.28), radius: 10, y: 3)
        .accessibilityHidden(true)
    }

    private var unavailableImage: some View {
        VStack(spacing: 8) {
            Image(systemName: "photo")
                .font(.system(size: 22, weight: .light))
            Text("Image unavailable")
                .font(.system(size: 12))
        }
        .foregroundStyle(NuiColors.textMuted)
        .frame(maxWidth: .infinity, minHeight: 120)
    }

    private var youTubePlaceholder: some View {
        ZStack {
            Color.black.opacity(0.35)
            Image(systemName: "play.rectangle")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.white.opacity(0.8))
        }
    }

    private func imageAccessibilityLabel(
        _ preview: ChatMediaPreview
    ) -> String {
        if let title = preview.title, !title.isEmpty {
            return "Image: \(title)"
        }
        return "Open image"
    }
}
