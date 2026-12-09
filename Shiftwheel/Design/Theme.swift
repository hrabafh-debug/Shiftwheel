import SwiftUI

/// Shiftwheel visual tokens. The wheel is always a dark HUD regardless of system appearance.
enum Theme {
    static let accent = Color(hex: 0xF5893A)
    static let accentPressed = Color(hex: 0xDD7429)

    static let disc = Color(hex: 0x141416)
    static let segment = Color(hex: 0x2B2B30)
    static let segmentEdge = Color.white.opacity(0.07)

    static let windowBackground = Color(hex: 0x1A1A1D)
    static let hairline = Color.white.opacity(0.08)
    static let secondaryText = Color.white.opacity(0.62)
    static let tertiaryText = Color.white.opacity(0.38)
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
