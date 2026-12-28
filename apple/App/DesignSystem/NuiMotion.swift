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

    /// Composer → dictation / voice mode morph ("Morphing Glass"). The card
    /// stays anchored while its contents fold and unfold on this gentle
    /// spring. Reduce Motion swaps the morph for a quick crossfade.
    static func composerMorph(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.42, dampingFraction: 0.82)
    }

    /// Press-and-hold dictation should engage immediately; use a snappier
    /// spring than the slower composer mode morph.
    static func composerHold(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeOut(duration: 0.08) : .spring(response: 0.14, dampingFraction: 0.88)
    }

    /// The dot field's horizontal bloom when the voice dock opens.
    static let voiceFieldBloom = Animation.spring(response: 0.42, dampingFraction: 0.8)

    /// The status pill's delayed settle above the dot field.
    static let voiceStatusSettle = Animation.spring(response: 0.34, dampingFraction: 0.86)
}
