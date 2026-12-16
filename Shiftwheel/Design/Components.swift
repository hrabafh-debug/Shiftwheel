import SwiftUI

/// Large orange pill button used for primary actions.
struct PrimaryPillButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Theme.onAccent)
            .padding(.horizontal, 28)
            .padding(.vertical, 12)
            .background(
                Capsule(style: .continuous)
                    .fill(configuration.isPressed ? Theme.accentPressed : Theme.accent)
            )
            .shadow(color: Theme.accent.opacity(0.35), radius: configuration.isPressed ? 4 : 10, y: 4)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(isEnabled ? 1 : 0.45)
            .animation(.spring(duration: 0.18, bounce: 0.3), value: configuration.isPressed)
    }
}

/// Quiet text button for secondary actions on dark surfaces.
struct QuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Theme.secondaryText.opacity(configuration.isPressed ? 0.6 : 1))
            .contentShape(Rectangle())
    }
}

/// A rendered keyboard key.
struct KeyCap: View {
    let label: String
    var isLight = false

    init(_ label: String, isLight: Bool = false) {
        self.label = label
        self.isLight = isLight
    }

    var body: some View {
        Text(label)
            .font(.system(size: 13, weight: .semibold, design: .rounded))
            .foregroundStyle(isLight ? Color(hex: 0x1C1C1E) : .white)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .frame(minWidth: 26)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.black.opacity(isLight ? 0.18 : 0.55))
                    .offset(y: 2)
            )
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color(hex: isLight ? 0xFFFFFF : 0x3A3A40))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(isLight ? Color.black.opacity(0.12) : Color.white.opacity(0.14), lineWidth: 1)
            )
            .accessibilityLabel("Klávesa \(label)")
    }
}

/// Page indicator; the current page is a wider accent capsule.
struct PageDots: View {
    let count: Int
    let current: Int
    var accent = Theme.accent
    var inactive = Color.white.opacity(0.22)

    var body: some View {
        HStack(spacing: 7) {
            ForEach(0..<count, id: \.self) { index in
                Capsule(style: .continuous)
                    .fill(index == current ? accent : inactive)
                    .frame(width: index == current ? 18 : 7, height: 7)
            }
        }
        .animation(.spring(duration: 0.3, bounce: 0.25), value: current)
        .accessibilityElement()
        .accessibilityLabel("Strana \(current + 1) z \(count)")
    }
}
