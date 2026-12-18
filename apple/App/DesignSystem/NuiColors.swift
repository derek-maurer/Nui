import SwiftUI

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

enum NuiColors {
    static let background = adaptive(light: 0xF5F4EF, dark: 0x1A1918)
    static let surface = adaptive(light: 0xFFFFFF, dark: 0x262523)
    static let surfaceMuted = adaptive(light: 0xECEBE5, dark: 0x302F2C)
    static let surfaceStrong = adaptive(light: 0xE0DED6, dark: 0x3B3936)
    static let text = adaptive(light: 0x1F1E1C, dark: 0xF5F4EF)
    static let textMuted = adaptive(light: 0x6B6A63, dark: 0xB3B0A7)
    static let textFaint = adaptive(light: 0x9A988F, dark: 0x807D74)
    static let border = adaptive(light: 0x14000000, dark: 0x14FFFFFF)
    static let borderStrong = adaptive(light: 0x24000000, dark: 0x29FFFFFF)
    /// Behind the phone drawer: ChatGPT-style flat sheet, darker/lighter than the
    /// page card that slides over it.
    static let drawerBackground = adaptive(light: 0xF7F6F1, dark: 0x000000)
    static let accent = Color(hex: 0x43CDBC)
    static let accentSoft = Color(hex: 0x43CDBC).opacity(0.16)
    static let accentText = adaptive(light: 0x0F766E, dark: 0x43CDBC)
    static let onAccent = Color.white
    static let danger = Color(hex: 0xEF4444)
    /// RN's muted voice-pill gradient: the page background mixed toward the
    /// muted text color, instead of a bright surface card.
    static let voicePillMutedLeading = adaptive(light: 0xD7D6D0, dark: 0x3C3A37)
    static let voicePillMutedCenter = adaptive(light: 0xCCCBC5, dark: 0x484643)
    static let voicePillMutedTrailing = adaptive(light: 0xD9D8D3, dark: 0x393735)
    /// Dark LED field behind the voice dock's dot-matrix scope.
    static let voiceFieldBackground = adaptive(light: 0xECEBE5, dark: 0x151514)
    static let voiceFieldBorder = adaptive(light: 0x24000000, dark: 0x24FFFFFF)
    static let rowBackground = adaptive(light: 0xF5F5F5, dark: 0x262626)
    static let actionBackground = adaptive(light: 0x1F1E1C, dark: 0xF5F4EF)
    static let actionIcon = adaptive(light: 0xF5F4EF, dark: 0x1A1918)

    #if os(macOS)
    /// Neutral desktop chrome for the macOS shell. The sidebar mirrors the
    /// Gemini Mac app: a cool gray column over a darker content well.
    static let macWindowBackground = adaptive(light: 0xFFFFFF, dark: 0x161618)
    static let macSidebarBackground = adaptive(light: 0xF7F7F8, dark: 0x1C1C1E)
    static let macSidebarText = adaptive(light: 0x1D1D1F, dark: 0xEBEBED)
    static let macSidebarTextMuted = adaptive(light: 0x6E6E73, dark: 0x9A9AA0)
    static let macSidebarTextFaint = adaptive(light: 0x8E8E93, dark: 0x6F6F76)
    static let macSidebarFill = adaptive(light: 0xE9E9EB, dark: 0x2C2C2E)
    static let macSidebarFillHover = adaptive(light: 0xE0E0E3, dark: 0x363638)
    static let macSidebarField = adaptive(light: 0xEDEDEF, dark: 0x262628)
    static let macSidebarSelection = adaptive(light: 0x11000000, dark: 0x14FFFFFF)
    static let macSidebarHover = adaptive(light: 0x0A000000, dark: 0x0DFFFFFF)
    #endif

    /// Base window fill. iOS keeps the warm product background; macOS uses the
    /// neutral desktop well behind the chat detail.
    static var windowBackground: Color {
        #if os(macOS)
        macWindowBackground
        #else
        background
        #endif
    }

    private static func adaptive(light: UInt32, dark: UInt32) -> Color {
        #if canImport(UIKit)
        return Color(
            uiColor: UIColor { traits in
                UIColor(hex: traits.userInterfaceStyle == .dark ? dark : light)
            }
        )
        #elseif canImport(AppKit)
        return Color(
            nsColor: NSColor(name: nil) { appearance in
                let match = appearance.bestMatch(from: [.darkAqua, .aqua])
                return NSColor(hex: match == .darkAqua ? dark : light)
            }
        )
        #else
        return Color(hex: dark)
        #endif
    }
}

private extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        let hasAlpha = hex > 0x00FF_FFFF
        let alpha = hasAlpha ? Double((hex >> 24) & 0xFF) / 255 : 1
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: alpha * opacity
        )
    }
}

#if canImport(UIKit)
private extension UIColor {
    convenience init(hex: UInt32) {
        let hasAlpha = hex > 0x00FF_FFFF
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: hasAlpha ? CGFloat((hex >> 24) & 0xFF) / 255 : 1
        )
    }
}
#elseif canImport(AppKit)
private extension NSColor {
    convenience init(hex: UInt32) {
        let hasAlpha = hex > 0x00FF_FFFF
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: hasAlpha ? CGFloat((hex >> 24) & 0xFF) / 255 : 1
        )
    }
}
#endif
