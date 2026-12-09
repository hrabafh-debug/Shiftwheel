import Observation
import SwiftUI

/// Live state of the wheel panel, driven by `WheelController`.
@MainActor
@Observable
final class WheelModel {
    let pages: [WheelPage]
    var pageIndex = 0
    var pageDirection = 1
    var highlightedIndex: Int?
    var isPresented = false
    var scale: CGFloat = 1
    var summary = ""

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

    var centerText: String {
        highlightedSegment?.hint ?? summary
    }
}

/// Root view of the wheel panel: the disc centred on the cursor and the page hint below it.
struct WheelView: View {
    let model: WheelModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let geometry = WheelPanelGeometry(scale: model.scale)
        let size = geometry.size
        let page = model.currentPage

        ZStack {
            WheelDiscView(
                items: page.items,
                highlightedIndex: model.highlightedIndex,
                centerText: model.centerText,
                scale: model.scale,
                pageID: model.pageIndex,
                pageDirection: model.pageDirection,
                isRevealed: model.isPresented
            )
            .position(geometry.discCenterFromTop)

            PageHint(title: page.title, pageIndex: model.pageIndex, pageCount: model.pages.count)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(Theme.disc.opacity(0.94))
                        .overlay(
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .strokeBorder(Theme.hairline, lineWidth: 1)
                        )
                )
                .environment(\.colorScheme, .dark)
                .position(geometry.hintCenterFromTop)
        }
        .frame(width: size.width, height: size.height)
        .scaleEffect(
            model.isPresented || reduceMotion ? 1 : 0.85,
            anchor: UnitPoint(x: 0.5, y: geometry.discCenterFromTop.y / size.height)
        )
        .opacity(model.isPresented ? 1 : 0)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Kolečko Shiftwheel")
    }
}
