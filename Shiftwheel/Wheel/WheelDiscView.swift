import SwiftUI

struct WheelDisplayItem: Identifiable, Hashable, Sendable {
    let id: String
    let label: String
    let symbol: String?

    init(_ label: String, symbol: String? = nil) {
        self.id = label
        self.label = label
        self.symbol = symbol
    }
}

/// Renders the dark disc with its petal segments and the centre pill. Pure view – no interaction.
struct WheelDiscView: View {
    let items: [WheelDisplayItem]
    let highlightedIndex: Int?
    let centerText: String
    var scale: CGFloat = 1

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let layout = WheelLayout.standard(segmentCount: max(items.count, 1), scale: scale)
        let size = layout.discRadius * 2

        ZStack {
            Circle()
                .fill(Theme.disc)
                .overlay(Circle().strokeBorder(Theme.hairline, lineWidth: 1))
                .shadow(color: .black.opacity(0.45), radius: 18 * scale, y: 8 * scale)

            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                segment(item, index: index, layout: layout)
            }

            centerPill(layout: layout)
        }
        .frame(width: size, height: size)
        .environment(\.colorScheme, .dark)
    }

    private func segment(_ item: WheelDisplayItem, index: Int, layout: WheelLayout) -> some View {
        let range = layout.degreesRange(of: index)
        let isHighlighted = index == highlightedIndex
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
            .foregroundStyle(isHighlighted ? Color.white : Color.white.opacity(0.86))
            .offset(x: offset.dx, y: offset.dy)
        }
        .scaleEffect(isHighlighted && !reduceMotion ? 1.045 : 1)
        .animation(.spring(duration: 0.22, bounce: 0.3), value: isHighlighted)
        .accessibilityElement()
        .accessibilityLabel(item.label)
        .accessibilityAddTraits(isHighlighted ? .isSelected : [])
    }

    private func centerPill(layout: WheelLayout) -> some View {
        ZStack {
            Circle()
                .strokeBorder(Theme.hairline, lineWidth: 1)
                .frame(width: (layout.innerRadius - 6 * scale) * 2, height: (layout.innerRadius - 6 * scale) * 2)
            Text(centerText)
                .font(.system(size: 12 * scale, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.horizontal, 9 * scale)
                .padding(.vertical, 5 * scale)
                .background(Capsule(style: .continuous).fill(Color.white.opacity(0.09)))
        }
    }
}
