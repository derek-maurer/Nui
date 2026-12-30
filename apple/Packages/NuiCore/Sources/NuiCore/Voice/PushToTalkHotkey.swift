import Foundation

/// Modifier flags for matching global hold-to-talk shortcuts. Kept separate
/// from AppKit's `NSEvent.ModifierFlags` so the matching rules stay testable.
public struct HotkeyModifierSet: OptionSet, Sendable, Hashable {
    public let rawValue: UInt
    public init(rawValue: UInt) { self.rawValue = rawValue }

    public static let control = HotkeyModifierSet(rawValue: 1 << 0)
    public static let shift = HotkeyModifierSet(rawValue: 1 << 1)
    public static let option = HotkeyModifierSet(rawValue: 1 << 2)
    public static let command = HotkeyModifierSet(rawValue: 1 << 3)
}

/// The configurable macOS hold-to-talk hotkeys. The unshifted variants are for
/// "Push to talk"; the shifted variants are for "Push to talk & speak".
///
/// Hold hotkeys are tracked from key-down / key-up / flags-changed events
/// (unlike the toggle Quick Chat hotkey, which only needs a pressed event).
public enum PushToTalkHotkey: String, CaseIterable, Identifiable, Sendable {
    case controlSpace
    case shiftControlSpace
    case rightOption
    case shiftRightOption

    /// Virtual key codes shared with AppKit / Carbon (US layout independent).
    public static let spaceKeyCode: UInt16 = 49
    public static let rightOptionKeyCode: UInt16 = 61

    public static let talkOptions: [PushToTalkHotkey] = [.controlSpace, .rightOption]
    public static let speakOptions: [PushToTalkHotkey] = [.shiftControlSpace, .shiftRightOption]

    public var id: String { rawValue }

    /// Right Option is a modifier-only shortcut, resolved from flags-changed
    /// events rather than a chord's key-down.
    public var isModifierOnly: Bool {
        self == .rightOption || self == .shiftRightOption
    }

    public var requiresShift: Bool {
        self == .shiftControlSpace || self == .shiftRightOption
    }

    public var title: String {
        switch self {
        case .controlSpace: "Control-Space"
        case .shiftControlSpace: "Shift-Control-Space"
        case .rightOption: "Right Option"
        case .shiftRightOption: "Shift-Right Option"
        }
    }

    /// Keycap labels shown in Settings and in the listening overlay.
    public var keycaps: [String] {
        switch self {
        case .controlSpace: ["⌃", "Space"]
        case .shiftControlSpace: ["⇧", "⌃", "Space"]
        case .rightOption: ["Right ⌥"]
        case .shiftRightOption: ["⇧", "Right ⌥"]
        }
    }

    /// Whether a key-down should start this chord shortcut. Only the
    /// Space-based presets are chord shortcuts; Right Option is resolved from
    /// modifier state via `heldModifierHotkey`.
    public func matchesKeyDown(
        keyCode: UInt16,
        modifiers: HotkeyModifierSet,
        isRepeat: Bool
    ) -> Bool {
        guard !isModifierOnly, !isRepeat, keyCode == Self.spaceKeyCode else {
            return false
        }
        var expected: HotkeyModifierSet = [.control]
        if requiresShift { expected.insert(.shift) }
        return modifiers == expected
    }

    public func matchesKeyUp(keyCode: UInt16) -> Bool {
        !isModifierOnly && keyCode == Self.spaceKeyCode
    }

    /// The modifier-only shortcut currently held, given Right Option's state
    /// and whether Shift is down. Returns nil when neither is held.
    public static func heldModifierHotkey(
        rightOptionDown: Bool,
        shiftDown: Bool
    ) -> PushToTalkHotkey? {
        guard rightOptionDown else { return nil }
        return shiftDown ? .shiftRightOption : .rightOption
    }
}
