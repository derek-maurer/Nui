import SwiftUI

enum NuiTypography {
    static func display(_ size: CGFloat) -> Font {
        .custom("Georgia", size: size, relativeTo: .largeTitle)
    }

    static let title = Font.system(size: 28, weight: .semibold, design: .rounded)
    static let heading = Font.system(size: 20, weight: .semibold)
    static let body = Font.system(.body, design: .default)
    static let callout = Font.system(.callout, design: .default)
    static let caption = Font.system(.caption, design: .default)
    static let mono = Font.system(.body, design: .monospaced)
}

/// The user's stored chat text multiplier and the labels offered in Settings.
///
/// The default is 1.15 on every platform. The Mac offers two larger steps
/// above it because the base 13 pt body leaves more room to grow.
enum NuiChatTextScale {
    static let storageKey = "nui.chatTextScale"

    struct Option: Identifiable {
        let label: String
        let value: Double

        var id: Double { value }
    }

    static var defaultValue: Double {
        1.15
    }

    static var options: [Option] {
        #if os(macOS)
        [
            Option(label: "Small", value: 1.0),
            Option(label: "Medium", value: 1.15),
            Option(label: "Large", value: 1.3),
            Option(label: "Extra Large", value: 1.45),
            Option(label: "Huge", value: 1.6),
        ]
        #else
        [
            Option(label: "Small", value: 1.0),
            Option(label: "Default", value: 1.15),
            Option(label: "Large", value: 1.3),
            Option(label: "Extra Large", value: 1.45),
        ]
        #endif
    }

    /// Snap a value written by the old shared 0.9/1.0/1.15/1.3 ladder onto the
    /// current platform's options, so an existing install never lands on a
    /// picker value that no longer exists.
    static func normalized(_ value: Double) -> Double {
        if options.contains(where: { abs($0.value - value) < 0.001 }) {
            return value
        }
        switch value {
        case ..<1.08:
            return options[0].value
        case 1.08..<1.37:
            return options[1].value
        default:
            return options[options.count - 1].value
        }
    }
}

/// Chat prose fonts. iOS keeps the system text styles so the Dynamic Type
/// environment applied in `RootView` scales them; macOS does not scale system
/// text with Dynamic Type, so the point size is multiplied explicitly.
enum NuiChatTypography {
    static func body(_ scale: CGFloat) -> Font {
        #if os(macOS)
        .system(size: 13 * scale)
        #else
        .body
        #endif
    }

    static func callout(_ scale: CGFloat) -> Font {
        #if os(macOS)
        .system(size: 12 * scale)
        #else
        .callout
        #endif
    }

    static func caption(_ scale: CGFloat) -> Font {
        #if os(macOS)
        .system(size: 10 * scale)
        #else
        .caption
        #endif
    }

    static func mono(_ scale: CGFloat) -> Font {
        #if os(macOS)
        .system(size: 13 * scale, design: .monospaced)
        #else
        .system(.body, design: .monospaced)
        #endif
    }

    static func heading(_ level: Int, scale: CGFloat) -> Font {
        let spec = headingSpec(level)
        return .system(
            size: spec.size * scale,
            weight: spec.weight,
            design: spec.design
        )
    }

    /// Point size for prose that must be handed to AppKit/UIKit, such as the
    /// citation text view. Matches the Dynamic Type steps used on iOS.
    static func bodyPointSize(_ scale: CGFloat) -> CGFloat {
        #if os(macOS)
        13 * scale
        #else
        switch scale {
        case ..<1.08: 17
        case 1.08..<1.22: 19
        case 1.22..<1.37: 21
        default: 23
        }
        #endif
    }

    static func headingPointSize(_ level: Int, scale: CGFloat) -> CGFloat {
        headingSpec(level).size * scale
    }

    private static func headingSpec(
        _ level: Int
    ) -> (size: CGFloat, weight: Font.Weight, design: Font.Design) {
        switch level {
        case 1: (28, .bold, .rounded)
        case 2: (23, .bold, .rounded)
        case 3: (20, .semibold, .default)
        default: (17, .semibold, .default)
        }
    }
}

private struct NuiChatTextScaleKey: EnvironmentKey {
    static let defaultValue: CGFloat = 1
}

extension EnvironmentValues {
    var nuiChatTextScale: CGFloat {
        get { self[NuiChatTextScaleKey.self] }
        set { self[NuiChatTextScaleKey.self] = newValue }
    }
}

enum NuiSpacing {
    static let xxs: CGFloat = 4
    static let xs: CGFloat = 8
    static let sm: CGFloat = 12
    static let md: CGFloat = 16
    static let lg: CGFloat = 24
    static let xl: CGFloat = 32
    static let xxl: CGFloat = 48
}

enum NuiRadius {
    static let sm: CGFloat = 10
    static let md: CGFloat = 14
    static let lg: CGFloat = 20
    static let xl: CGFloat = 26
    static let pill: CGFloat = 999
}
