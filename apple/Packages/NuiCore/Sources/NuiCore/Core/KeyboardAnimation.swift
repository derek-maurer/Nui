import Foundation

/// Motion for content that follows the software keyboard.
///
/// The keyboard does not animate with one of UIKit's public timing curves: it
/// uses the private spring curve (raw value 7) and reports that spring's settle
/// duration in the notification. Replaying the spring keeps a composer on the
/// same frames as the keys, where an ease-out of the same duration starts too
/// slowly and trails the keys for the rest of the transition.
public enum KeyboardAnimation {
    /// A critically damped spring settles in roughly this multiple of its
    /// response. UIKit's keyboard curve measures 0.3833 s for a 0.25 s
    /// response, so a notification duration converts by dividing by this.
    public static let settleDurationPerResponse = 1.5334

    /// The spring response that settles in `duration` seconds, as reported by
    /// the keyboard notification's animation duration.
    public static func springResponse(keyboardDuration duration: Double) -> Double {
        guard duration > 0 else { return 0 }
        return duration / settleDurationPerResponse
    }

    /// How far a critically damped spring has travelled `elapsed` seconds after
    /// it started, from 0 to 1. Exposed so the keyboard's measured curve can be
    /// regression-tested against the model the app replays.
    public static func progress(elapsed: Double, response: Double) -> Double {
        guard response > 0, elapsed > 0 else { return 0 }
        let omega = 2 * Double.pi / response
        let phase = omega * elapsed
        return 1 - (1 + phase) * exp(-phase)
    }
}
