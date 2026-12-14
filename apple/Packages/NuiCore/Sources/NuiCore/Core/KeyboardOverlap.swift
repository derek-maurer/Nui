import CoreGraphics
import Foundation

/// Geometry for keeping composer-style content above the software keyboard.
public enum KeyboardOverlap {
    /// The inset a composer needs for a keyboard notification, or `nil` when
    /// the notification does not describe this app's keyboard.
    ///
    /// Multitasking sends keyboard notifications to every visible app. A
    /// keyboard that belongs to another app is already on screen where that app
    /// put it, and its frame is not this window's to follow, so callers should
    /// leave their layout untouched. A teardown frame from that keyboard still
    /// returns zero so a stale inset cannot outlive it.
    public static func composerInset(
        keyboardFrame: CGRect,
        windowBounds: CGRect,
        safeAreaBottom: CGFloat,
        isLocal: Bool
    ) -> CGFloat? {
        let height = dockedHeight(
            keyboardFrame: keyboardFrame,
            windowBounds: windowBounds,
            safeAreaBottom: safeAreaBottom
        )
        guard isLocal || height == 0 else { return nil }
        return height
    }

    /// The part of a window's bottom edge that a docked keyboard covers.
    ///
    /// Keyboard notifications report their frame in screen coordinates, and in
    /// Split View they can also arrive for a keyboard that belongs to the other
    /// app, for a floating or split keyboard, or as a zero-sized teardown
    /// frame. Only a keyboard docked to this window's bottom edge should move
    /// content, so everything else returns zero.
    ///
    /// - Parameters:
    ///   - keyboardFrame: The keyboard's frame in the window's coordinate space.
    ///   - windowBounds: The window's bounds in the same coordinate space.
    ///   - safeAreaBottom: The window's bottom safe-area inset. The caller
    ///     already lays content out above that inset, so it is not counted twice.
    public static func dockedHeight(
        keyboardFrame: CGRect,
        windowBounds: CGRect,
        safeAreaBottom: CGFloat
    ) -> CGFloat {
        guard keyboardFrame.width > 0,
              keyboardFrame.height > 0,
              // A frame anchored to the window's top is not a keyboard;
              // stale Split View frames can arrive in that shape.
              keyboardFrame.minY > 0,
              // A floating or split keyboard covers no bottom edge.
              keyboardFrame.maxY >= windowBounds.maxY - 1,
              // A frame as tall as the window is stale or belongs elsewhere.
              keyboardFrame.height < windowBounds.height - 1
        else { return 0 }

        let overlap = windowBounds.maxY - keyboardFrame.minY - safeAreaBottom
        let available = windowBounds.height - safeAreaBottom
        return min(max(0, overlap), max(0, available))
    }
}
