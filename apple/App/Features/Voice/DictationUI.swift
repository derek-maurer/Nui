import NuiCore
import SwiftUI

/// Shared coordinate space for the composer mic and the hold bar's action
/// buttons so dragging from the mic can resolve to either button.
enum DictationCoordinateSpace {
    static let name = "nuiDictationOverlay"
    static let holdActions = "nuiHoldActions"
}

struct DictationBlinkingCaret: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dim = false

    var body: some View {
        Capsule()
            .fill(NuiColors.accent)
            .frame(width: 2, height: 20)
            .opacity(dim ? 0.2 : 1)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.55).repeatForever(autoreverses: true)) {
                    dim = true
                }
            }
            .accessibilityHidden(true)
    }
}
