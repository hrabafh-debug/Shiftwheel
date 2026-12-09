import SwiftUI

struct WheelDisplayItem: Identifiable, Hashable, Sendable {
    let id: String
    let label: String
    let symbol: String?
    /// False for a greyed-out petal (e.g. a missing external tool): it cannot be dropped on.
    let isEnabled: Bool

    init(_ label: String, symbol: String? = nil, id: String? = nil, isEnabled: Bool = true) {
        self.id = id ?? label
        self.label = label
        self.symbol = symbol
        self.isEnabled = isEnabled
    }
}

/// Renders the dark disc with its petal segments and the centre pill. Pure view – no interaction.
struct WheelDiscView: View {
    let items: [WheelDisplayItem]
    let highlightedIndex: Int?
    let centerText: String
    var scale: CGFloat = 1
    /// Identity of the page; changing it swaps the petal ring with a turn transition.
    var pageID: Int = 0
    /// +1 when moving to the next page (E), -1 for the previous one (Q).
    var pageDirection: Int = 1
    /// False while hidden; switching to true unfolds the petals one after another (15 ms apart).
    var isRevealed: Bool = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let petalStagger: Double = 0.015

    var body: some View {
        let layout = WheelLayout.standard(segmentCount: max(items.count, 1), scale: scale)
        let size = layout.discRadius * 2

        ZStack {
            Circle()
                .fill(Theme.disc)
                .overlay(Circle().strokeBorder(Theme.hairline, lineWidth: 1))
                .shadow(color: .black.opacity(0.45), radius: 18 * scale, y: 8 * scale)

            ZStack {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    segment(item, index: index, layout: layout)
                }
            }
            .frame(width: size, height: size)
            .id(pageID)
            .transition(ringTransition)

            centerPill(layout: layout)
        }
        .frame(width: size, height: size)
        .environment(\.colorScheme, .dark)
    }

    /// The incoming ring turns in from the side of travel; the outgoing one fades out slightly enlarged.
    private var ringTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        let turn = pageDirection >= 0 ? -34.0 : 34.0
        return .asymmetric(
            insertion: .modifier(active: RingTurn(degrees: turn, scale: 0.92, opacity: 0), identity: .identity),
            removal: .modifier(active: RingTurn(degrees: 0, scale: 1.06, opacity: 0), identity: .identity)
        )
    }

    private func segment(_ item: WheelDisplayItem, index: Int, layout: WheelLayout) -> some View {
        let range = layout.degreesRange(of: index)
        let isHighlighted = index == highlightedIndex && item.isEnabled
        let isShown = isRevealed || reduceMotion
        let shape = WheelSegmentShape(
            startDegrees: range.lowerBound,
            endDegrees: range.upperBound,
            innerRadius: layout.innerRadius,
            outerRadius: layout.outerRadius,
            gap: layout.gap,
            cornerRadius: layout.cornerRadius
        )
        let offset = layout.labelOffset(of: index)

        return ZStack {
            shape.fill(isHighlighted ? Theme.accent : Theme.segment)
            shape.stroke(isHighlighted ? Color.white.opacity(0.25) : Theme.segmentEdge, lineWidth: 1)

            VStack(spacing: 3 * scale) {
                if let symbol = item.symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 14 * scale, weight: .semibold))
                }
                Text(item.label)
                    .font(.system(size: 10 * scale, weight: .bold))
                    .tracking(0.5 * scale)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: 56 * scale)
            }
            .foregroundStyle(isHighlighted ? Color.white : Color.white.opacity(item.isEnabled ? 0.86 : 0.32))
            .offset(x: offset.dx, y: offset.dy)
        }
        .scaleEffect(isHighlighted && !reduceMotion ? 1.045 : 1)
        .animation(.spring(duration: 0.22, bounce: 0.3), value: isHighlighted)
        .scaleEffect(isShown ? 1 : 0.6)
        .opacity(isShown ? 1 : 0)
        .animation(revealAnimation(index: index), value: isRevealed)
        .accessibilityElement()
        .accessibilityLabel(item.label)
        .accessibilityAddTraits(isHighlighted ? .isSelected : [])
        .accessibilityHint(item.isEnabled ? "" : "Nedostupné")
    }

    private func revealAnimation(index: Int) -> Animation {
        isRevealed
            ? .spring(duration: 0.28, bounce: 0.25).delay(Double(index) * Self.petalStagger)
            : .easeOut(duration: 0.08)
    }

    private func centerPill(layout: WheelLayout) -> some View {
        let ringDiameter = (layout.innerRadius - 6 * scale) * 2
        return ZStack {
            Circle()
                .strokeBorder(Theme.hairline, lineWidth: 1)
                .frame(width: ringDiameter, height: ringDiameter)
            Text(centerText)
                .font(.system(size: 12 * scale, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: ringDiameter - 22 * scale)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 9 * scale)
                .padding(.vertical, 5 * scale)
                .background(
                    RoundedRectangle(cornerRadius: 11 * scale, style: .continuous)
                        .fill(Color.white.opacity(0.09))
                )
        }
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
