import SwiftUI

/// Self-running demo of the wheel: the highlight walks around the petals, then the page flips (Q/E).
struct WheelDemoView: View {
    private static let tick: TimeInterval = 0.7
    private static let ticksPerPage = 8

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var appearance = WheelAppearance()

    var body: some View {
        TimelineView(.periodic(from: .now, by: Self.tick)) { context in
            let counter = Int(context.date.timeIntervalSinceReferenceDate / Self.tick)
            let pages = WheelDemoData.pages
            let pageIndex = reduceMotion ? 0 : (counter / Self.ticksPerPage) % pages.count
            let page = pages[pageIndex]
            let highlight = reduceMotion ? 0 : (counter % Self.ticksPerPage) % page.items.count

            VStack(spacing: 22) {
                WheelDiscView(
                    items: page.items, highlightedIndex: highlight, centerText: "2,4 MB", pageID: pageIndex,
                    appearance: appearance, page: PageKind(rawValue: pageIndex)
                )

                PageHint(
                    title: page.title, pageIndex: pageIndex, pageCount: pages.count,
                    palette: appearance.palette(for: PageKind(rawValue: pageIndex), systemIsDark: true)
                )
            }
            .animation(.spring(duration: 0.4, bounce: 0.2), value: pageIndex)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Ukázka kolečka Shiftwheel")
    }
}

/// "Q ‹ Převést › E" hint with page dots, shown under the wheel.
struct PageHint: View {
    let title: String
    let pageIndex: Int
    let pageCount: Int
    var palette = WheelPalette.dark

    var body: some View {
        let secondary = Color(hex: palette.textHex, opacity: palette.secondaryTextOpacity)
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                KeyCap("Q", isLight: !palette.isDark)
                Text("‹").foregroundStyle(secondary)
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(hex: palette.textHex))
                    .frame(minWidth: 70)
                    .contentTransition(.opacity)
                Text("›").foregroundStyle(secondary)
                KeyCap("E", isLight: !palette.isDark)
            }
            PageDots(
                count: pageCount, current: pageIndex,
                accent: Color(hex: palette.accentHex), inactive: Color(hex: palette.textHex, opacity: 0.22)
            )
            .scaleEffect(0.8)
        }
        .environment(\.colorScheme, palette.isDark ? .dark : .light)
    }
}

/// Rounded plate behind the page hint, in the wheel's theme.
struct PageHintBackground: View {
    let palette: WheelPalette

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        ZStack {
            if palette.usesBlur {
                VisualEffectBlur(material: .hudWindow, blending: .behindWindow).clipShape(shape)
            }
            shape.fill(Color(hex: palette.discHex, opacity: palette.hintPlateOpacity))
        }
        .overlay(shape.strokeBorder(Color(hex: palette.lineHex, opacity: palette.lineOpacity), lineWidth: 1))
    }
}
