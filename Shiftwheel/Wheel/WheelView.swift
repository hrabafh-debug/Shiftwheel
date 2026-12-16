import Observation
import SwiftUI

/// Live state of the wheel panel, driven by `WheelController`.
@MainActor
@Observable
final class WheelModel {
    var pages: [WheelPage]
    var pageIndex = 0
    var pageDirection = 1
    var highlightedIndex: Int?
    var isPresented = false
    var scale: CGFloat = 1
    var summary = ""
    /// „3 soubory“ – for the „Počet souborů“ centre option.
    var countSummary = ""
    var appearance = WheelAppearance()

    init(pages: [WheelPage]) {
        self.pages = pages
    }

    var currentPage: WheelPage {
        pages.indices.contains(pageIndex) ? pages[pageIndex] : .empty
    }

    var highlightedSegment: WheelSegment? {
        guard let highlightedIndex, currentPage.segments.indices.contains(highlightedIndex) else { return nil }
        return currentPage.segments[highlightedIndex]
    }

    var centerText: String? {
        appearance.center.text(hint: highlightedSegment?.hint, summary: summary, count: countSummary)
    }
}

/// Root view of the wheel panel: the disc centred on the cursor and the page hint below it.
struct WheelView: View {
    let model: WheelModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var systemScheme

    var body: some View {
        let geometry = WheelPanelGeometry(scale: model.scale)
        let size = geometry.size
        let page = model.currentPage
        let palette = model.appearance.palette(for: page.kind, systemIsDark: systemScheme == .dark)
        let motion = model.appearance.motion.effective(reduceMotion: reduceMotion)

        ZStack {
            WheelDiscView(
                items: page.items,
                highlightedIndex: model.highlightedIndex,
                centerText: model.centerText,
                scale: model.scale,
                pageID: model.pageIndex,
                pageDirection: model.pageDirection,
                isRevealed: model.isPresented,
                appearance: model.appearance,
                page: page.kind
            )
            .position(geometry.discCenterFromTop)

            PageHint(title: page.title, pageIndex: model.pageIndex, pageCount: model.pages.count, palette: palette)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(PageHintBackground(palette: palette))
                .position(geometry.hintCenterFromTop)
        }
        .frame(width: size.width, height: size.height)
        .scaleEffect(
            model.isPresented || !motion.allowsMovement ? 1 : 0.85,
            anchor: UnitPoint(x: 0.5, y: geometry.discCenterFromTop.y / size.height)
        )
        .opacity(model.isPresented ? 1 : 0)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Kolečko Shiftwheel")
    }
}
