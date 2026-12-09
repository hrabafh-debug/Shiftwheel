import SwiftUI

/// Self-running demo of the wheel: the highlight walks around the petals, then the page flips (Q/E).
struct WheelDemoView: View {
    private static let tick: TimeInterval = 0.7
    private static let ticksPerPage = 8

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.periodic(from: .now, by: Self.tick)) { context in
            let counter = Int(context.date.timeIntervalSinceReferenceDate / Self.tick)
            let pages = WheelDemoData.pages
            let pageIndex = reduceMotion ? 0 : (counter / Self.ticksPerPage) % pages.count
            let page = pages[pageIndex]
            let highlight = reduceMotion ? 0 : (counter % Self.ticksPerPage) % page.items.count

            VStack(spacing: 22) {
                WheelDiscView(items: page.items, highlightedIndex: highlight, centerText: "2,4 MB")
                    .id(pageIndex)
                    .transition(reduceMotion ? .opacity : .asymmetric(
                        insertion: .scale(scale: 0.9).combined(with: .opacity),
                        removal: .scale(scale: 1.05).combined(with: .opacity)
                    ))

                PageHint(title: page.title, pageIndex: pageIndex, pageCount: pages.count)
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

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                KeyCap("Q")
                Text("‹").foregroundStyle(Theme.tertiaryText)
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(minWidth: 70)
                    .contentTransition(.opacity)
                Text("›").foregroundStyle(Theme.tertiaryText)
                KeyCap("E")
            }
            PageDots(count: pageCount, current: pageIndex)
                .scaleEffect(0.8)
        }
    }
}
