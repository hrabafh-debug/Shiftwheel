import AppKit
import SwiftUI

struct WheelDisplayItem: Identifiable, Hashable, Sendable {
    let id: String
    let label: String
    let symbol: String?
    /// False for a greyed-out petal (e.g. a missing external tool): it cannot be dropped on.
    let isEnabled: Bool
    /// The user's own label, shown exactly as they typed it.
    let isCustomLabel: Bool

    init(_ label: String, symbol: String? = nil, id: String? = nil, isEnabled: Bool = true, isCustomLabel: Bool = false) {
        self.id = id ?? label
        self.label = label
        self.symbol = symbol
        self.isEnabled = isEnabled
        self.isCustomLabel = isCustomLabel
    }
}

/// Renders the disc with its petal segments and the centre pill, styled by `WheelAppearance`. Pure view – no interaction.
struct WheelDiscView: View {
    let items: [WheelDisplayItem]
    let highlightedIndex: Int?
    /// nil leaves the centre empty.
    let centerText: String?
    var scale: CGFloat = 1
    /// Identity of the page; changing it swaps the petal ring with a turn transition.
    var pageID: Int = 0
    /// +1 when moving to the next page (E), -1 for the previous one (Q).
    var pageDirection: Int = 1
    /// False while hidden; switching to true unfolds the petals one after another (15 ms apart).
    var isRevealed: Bool = true
    var appearance = WheelAppearance()
    /// Page shown, for per-page accent colours (nil = the main accent).
    var page: PageKind?
    /// The wheel panel blurs what is behind the window; a preview inside a window blurs its own backdrop.
    var blursBehindWindow = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var systemScheme

    private static let petalStagger: Double = 0.015

    private var palette: WheelPalette {
        appearance.palette(for: page, systemIsDark: systemScheme == .dark)
    }

    private var motion: WheelMotionLevel {
        appearance.motion.effective(reduceMotion: reduceMotion)
    }

    var body: some View {
        let layout = appearance.layout(segmentCount: max(items.count, 1), scale: scale)
        let size = layout.discRadius * 2
        let palette = self.palette

        ZStack {
            disc(palette: palette)

            ZStack {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    segment(item, index: index, layout: layout, palette: palette)
                }
            }
            .frame(width: size, height: size)
            .id(pageID)
            .transition(ringTransition)

            if let centerText {
                centerPill(centerText, layout: layout, palette: palette)
            }
        }
        .frame(width: size, height: size)
        .environment(\.colorScheme, palette.isDark ? .dark : .light)
    }

    private func disc(palette: WheelPalette) -> some View {
        ZStack {
            if palette.usesBlur {
                VisualEffectBlur(material: .hudWindow, blending: blursBehindWindow ? .behindWindow : .withinWindow)
                    .clipShape(Circle())
            }
            Circle().fill(Color(hex: palette.discHex, opacity: palette.discOpacity))
        }
        .overlay(Circle().strokeBorder(Color(hex: palette.lineHex, opacity: palette.lineOpacity), lineWidth: 1))
        .compositingGroup()
        .shadow(color: .black.opacity(palette.shadowOpacity), radius: 18 * scale, y: 8 * scale)
    }

    /// The incoming ring turns in from the side of travel; the outgoing one fades out slightly enlarged.
    private var ringTransition: AnyTransition {
        switch motion {
        case .off: return .identity
        case .reduced: return .opacity
        case .normal, .fast:
            let turn = pageDirection >= 0 ? -34.0 : 34.0
            return .asymmetric(
                insertion: .modifier(active: RingTurn(degrees: turn, scale: 0.92, opacity: 0), identity: .identity),
                removal: .modifier(active: RingTurn(degrees: 0, scale: 1.06, opacity: 0), identity: .identity)
            )
        }
    }

    private func segment(_ item: WheelDisplayItem, index: Int, layout: WheelLayout, palette: WheelPalette) -> some View {
        let isHighlighted = index == highlightedIndex && item.isEnabled
        let isShown = isRevealed || !motion.allowsMovement
        let shape = WheelPetalShape(layout: layout, index: index, style: appearance.shape)
        let offset = layout.labelOffset(of: index)
        let hasSymbol = item.symbol != nil
        let fontScale = CGFloat(appearance.fontScale)
        let labelWidth = appearance.shape == .bubble ? min(56 * scale, layout.bubbleRadius * 1.7) : 56 * scale
        let textColor: Color = isHighlighted
            ? Color(hex: palette.onAccentHex)
            : Color(hex: palette.textHex, opacity: item.isEnabled ? palette.textOpacity : palette.disabledTextOpacity)

        return ZStack {
            shape.fill(isHighlighted
                ? Color(hex: palette.accentHex)
                : Color(hex: palette.segmentHex, opacity: palette.segmentOpacity))
            shape.stroke(isHighlighted
                ? Color(hex: palette.onAccentHex, opacity: 0.2)
                : Color(hex: palette.lineHex, opacity: palette.edgeOpacity), lineWidth: 1)

            VStack(spacing: 3 * scale) {
                if appearance.content.showsSymbol(hasSymbol: hasSymbol), let symbol = item.symbol {
                    let iconOnly = !appearance.content.showsText(hasSymbol: hasSymbol)
                    Image(systemName: symbol)
                        .font(.system(size: (iconOnly ? 18 : 14) * scale * fontScale, weight: .semibold))
                }
                if appearance.content.showsText(hasSymbol: hasSymbol) {
                    Text(item.isCustomLabel ? item.label : appearance.displayLabel(item.label, hasSymbol: hasSymbol))
                        .font(.system(size: 10 * scale * fontScale, weight: .bold))
                        .tracking((appearance.uppercaseLabels ? 0.5 : 0.1) * scale)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .frame(maxWidth: labelWidth)
                }
            }
            .foregroundStyle(textColor)
            .shadow(color: haloColor(palette, isHighlighted: isHighlighted), radius: 1.5 * scale)
            .shadow(color: haloColor(palette, isHighlighted: isHighlighted), radius: 3 * scale)
            .offset(x: offset.dx, y: offset.dy)
        }
        .scaleEffect(isHighlighted && motion.allowsMovement ? 1.045 : 1)
        .animation(motion.animation(duration: 0.22, bounce: 0.3), value: isHighlighted)
        .scaleEffect(isShown ? 1 : 0.6)
        .opacity(isShown ? 1 : 0)
        .animation(revealAnimation(index: index), value: isRevealed)
        .accessibilityElement()
        .accessibilityLabel(item.label)
        .accessibilityAddTraits(isHighlighted ? .isSelected : [])
        .accessibilityHint(item.isEnabled ? "" : "Nedostupné")
    }

    /// See-through petals no longer guarantee contrast, so their text gets a dark (or light) halo.
    private func haloColor(_ palette: WheelPalette, isHighlighted: Bool) -> Color {
        guard !isHighlighted, palette.needsTextHalo else { return .clear }
        return Color(hex: palette.isDark ? 0x000000 : 0xFFFFFF, opacity: 0.9)
    }

    private func revealAnimation(index: Int) -> Animation? {
        guard motion.allowsMovement else { return nil }
        return isRevealed
            ? .spring(duration: 0.28 * motion.timeFactor, bounce: 0.25)
                .delay(Double(index) * Self.petalStagger * motion.timeFactor)
            : .easeOut(duration: 0.08)
    }

    private func centerPill(_ text: String, layout: WheelLayout, palette: WheelPalette) -> some View {
        let ringDiameter = (layout.innerRadius - 6 * scale) * 2
        return ZStack {
            Circle()
                .strokeBorder(Color(hex: palette.lineHex, opacity: palette.lineOpacity), lineWidth: 1)
                .frame(width: ringDiameter, height: ringDiameter)
            Text(text)
                .font(.system(size: 12 * scale * CGFloat(appearance.fontScale), weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Color(hex: palette.textHex))
                .shadow(color: haloColor(palette, isHighlighted: false), radius: 2 * scale)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: ringDiameter - 22 * scale)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 9 * scale)
                .padding(.vertical, 5 * scale)
                .background(
                    RoundedRectangle(cornerRadius: 11 * scale, style: .continuous)
                        .fill(Color(hex: palette.segmentHex, opacity: palette.segmentOpacity))
                )
        }
    }
}

extension SwiftUIAnimationSpec {
    var animation: Animation {
        switch self {
        case .spring(let duration, let bounce): .spring(duration: duration, bounce: bounce)
        case .easeOut(let duration): .easeOut(duration: duration)
        }
    }
}

extension WheelMotionLevel {
    /// SwiftUI animation for a spring of `duration`, scaled to the level (nil = instant).
    func animation(duration: Double, bounce: Double = 0) -> Animation? {
        spring(duration: duration, bounce: bounce)?.animation
    }
}

/// `NSVisualEffectView` for the „Sklo“ theme.
struct VisualEffectBlur: NSViewRepresentable {
    var material: NSVisualEffectView.Material
    var blending: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.state = .active
        update(view)
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        update(view)
    }

    private func update(_ view: NSVisualEffectView) {
        view.material = material
        view.blendingMode = blending
    }
}

/// Rotation + scale + fade used by the page-switch transition.
private struct RingTurn: ViewModifier {
    let degrees: Double
    let scale: CGFloat
    let opacity: Double

    static let identity = RingTurn(degrees: 0, scale: 1, opacity: 1)

    func body(content: Content) -> some View {
        content
            .rotationEffect(.degrees(degrees))
            .scaleEffect(scale)
            .opacity(opacity)
    }
}
