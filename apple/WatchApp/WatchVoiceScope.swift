import SwiftUI

/// A small dot-matrix field for the watch. The Metal scope renderer is
/// unavailable on watchOS, so this uses the same Canvas fallback shape as the
/// iOS dictation bar.
struct WatchVoiceScope: View {
    var level: Double
    var color: Color
    var isActive: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !isActive)) { timeline in
            Canvas { context, size in
                let clamped = Double(max(0, min(1, level)))
                let time = timeline.date.timeIntervalSinceReferenceDate
                let pitch: CGFloat = size.height >= 56 ? 4 : 3
                let columns = max(1, Int(size.width / pitch))
                let rows = max(1, Int(size.height / pitch))
                let originX = (size.width - CGFloat(columns) * pitch) / 2
                let originY = (size.height - CGFloat(rows) * pitch) / 2
                for column in 0..<columns {
                    let x = Double(column) / Double(max(1, columns - 1))
                    let envelope = pow(sin(Double.pi * x), 0.8) * (0.14 + 0.86 * clamped)
                    let wave = sin(x * 9 + time * 2.6) * envelope
                    let harmonic = sin(x * 15 - time * 1.9) * envelope * 0.42
                    let y = CGFloat(Double(rows - 1) / 2 - (wave + harmonic) * Double(rows) * 0.36)
                    for row in 0..<rows {
                        let distance = abs(CGFloat(row) - y)
                        let intensity = max(0, 1 - distance / 2.4)
                        guard intensity > 0.03 else { continue }
                        let radius = pitch * (0.17 + 0.22 * intensity)
                        let rect = CGRect(
                            x: originX + CGFloat(column) * pitch + pitch / 2 - radius,
                            y: originY + CGFloat(row) * pitch + pitch / 2 - radius,
                            width: radius * 2,
                            height: radius * 2
                        )
                        context.fill(
                            Path(ellipseIn: rect),
                            with: .color(color.opacity(Double(intensity)))
                        )
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
