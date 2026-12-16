import Foundation
import SwiftUI

/// Raw colour values behind `Theme`, kept separately so contrast can be checked in tests.
enum ThemeHex {
    static let accent: UInt32 = 0xF5893A
    static let accentPressed: UInt32 = 0xDD7429
    static let disc: UInt32 = 0x141416
    static let windowBackground: UInt32 = 0x1A1A1D
    /// Text on orange surfaces: white on the accent would only reach ~2.4:1.
    static let onAccent: UInt32 = 0x1A0F05
    static let secondaryTextOpacity = 0.62
    static let tertiaryTextOpacity = 0.55
}

/// WCAG 2.x contrast maths.
enum Contrast {
    static func luminance(hex: UInt32) -> Double {
        func channel(_ shift: UInt32) -> Double {
            let value = Double((hex >> shift) & 0xFF) / 255
            return value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
    }

    static func ratio(_ a: UInt32, _ b: UInt32) -> Double {
        let (la, lb) = (luminance(hex: a), luminance(hex: b))
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// Foreground `hex` drawn with `opacity` over an opaque `background`, as the resulting opaque colour.
    static func blend(_ hex: UInt32, opacity: Double, over background: UInt32) -> UInt32 {
        func mix(_ shift: UInt32) -> UInt32 {
            let f = Double((hex >> shift) & 0xFF), b = Double((background >> shift) & 0xFF)
            return UInt32((f * opacity + b * (1 - opacity)).rounded()) << shift
        }
        return mix(16) | mix(8) | mix(0)
    }

    /// Black or white, whichever reads better on `background`. One of them always reaches at least √21 ≈ 4.58 : 1,
    /// so text on any accent colour – including a custom one – passes WCAG AA.
    static func readableText(on background: UInt32) -> UInt32 {
        ratio(0x000000, background) >= ratio(0xFFFFFF, background) ? 0x000000 : 0xFFFFFF
    }
}

/// Shiftwheel visual tokens. The wheel is always a dark HUD regardless of system appearance.
enum Theme {
    static let accent = Color(hex: ThemeHex.accent)
    static let accentPressed = Color(hex: ThemeHex.accentPressed)
    static let onAccent = Color(hex: ThemeHex.onAccent)

    static let disc = Color(hex: ThemeHex.disc)
    static let segment = Color(hex: 0x2B2B30)
    static let segmentEdge = Color.white.opacity(0.07)

    static let windowBackground = Color(hex: ThemeHex.windowBackground)
    static let hairline = Color.white.opacity(0.08)
    static let secondaryText = Color.white.opacity(ThemeHex.secondaryTextOpacity)
    static let tertiaryText = Color.white.opacity(ThemeHex.tertiaryTextOpacity)
    static let success = Color(hex: 0x4CD47A)
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity
        )
    }
}
