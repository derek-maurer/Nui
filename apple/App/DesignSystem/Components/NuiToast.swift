import Observation
import SwiftUI

struct NuiToast: Identifiable, Equatable {
    let id = UUID()
    let message: String
}

/// App-wide toast presenter. Any view can call `NuiToastCenter.shared.show(_:)`
/// without owning presentation state; the root overlay observes the singleton.
@MainActor
@Observable
final class NuiToastCenter {
    static let shared = NuiToastCenter()
    static let copiedMessage = "Copied to clipboard"

    private(set) var toast: NuiToast?
    private var dismissTask: Task<Void, Never>?

    func show(_ message: String) {
        dismissTask?.cancel()
        withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
            toast = NuiToast(message: message)
        }
        dismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                self?.toast = nil
            }
        }
    }
}

struct NuiToastHost: View {
    var body: some View {
        let center = NuiToastCenter.shared
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            if let toast = center.toast {
                Text(toast.message)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Color.black.opacity(0.82), in: Capsule())
                    .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
                    .padding(.horizontal, NuiSpacing.lg)
                    .padding(.bottom, 24)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .id(toast.id)
                    .accessibilityIdentifier("toast.message")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
        .animation(.spring(response: 0.28, dampingFraction: 0.88), value: center.toast)
    }
}
