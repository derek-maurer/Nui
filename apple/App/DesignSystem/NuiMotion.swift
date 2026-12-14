import NuiCore
import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

/// Motion the system owns. Views that follow the keyboard must replay the
/// keyboard's own animation, otherwise they drift out of step with the keys.
enum NuiMotion {
    #if os(iOS)
    /// The animation the system is using for this keyboard change.
    ///
    /// The keyboard animates with UIKit's private spring curve (raw value 7)
    /// and reports the spring's settle duration. SwiftUI has no curve that
    /// matches it, so the duration is converted back into the spring's response
    /// and replayed as a critically damped spring.
    static func keyboard(from notification: Notification) -> Animation {
        let duration = notification.userInfo?[
            UIResponder.keyboardAnimationDurationUserInfoKey
        ] as? Double ?? 0.25
        guard let rawCurve = notification.userInfo?[
            UIResponder.keyboardAnimationCurveUserInfoKey
        ] as? UInt,
        let curve = UIView.AnimationCurve(rawValue: Int(rawCurve))
        else {
            return keyboardSpring(duration: duration)
        }
        switch curve {
        case .easeInOut:
            return .easeInOut(duration: duration)
        case .easeIn:
            return .easeIn(duration: duration)
        case .easeOut:
            return .easeOut(duration: duration)
        case .linear:
            return .linear(duration: duration)
        default:
            // The private keyboard spring. UIKit does not expose its damping,
            // but it measures as critically damped.
            return keyboardSpring(duration: duration)
        }
    }
    #endif

    /// A critically damped spring that settles in `duration` seconds.
    static func keyboardSpring(duration: Double) -> Animation {
        let response = KeyboardAnimation.springResponse(
            keyboardDuration: duration
        )
        // Teardown notifications can report a zero duration. A zero response
        // is an infinite spring, which poisons layout with NaN instead of
        // moving anything, so land immediately.
        guard response > 0 else { return .linear(duration: 0) }
        return .spring(response: response, dampingFraction: 1)
    }
}
