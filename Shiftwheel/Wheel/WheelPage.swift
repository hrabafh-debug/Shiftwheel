import Foundation

/// What dropping on a segment does. Phase 2 has a single real action; the rest are placeholders.
enum WheelAction: String, Sendable {
    case placeholder
    case copyPath = "copy-path"
}

struct WheelSegment: Identifiable, Sendable {
    let item: WheelDisplayItem
    let action: WheelAction
    /// Shown in the centre pill while the segment is highlighted.
    let hint: String

    var id: String { item.id }
}

struct WheelPage: Sendable {
    let title: String
    let segments: [WheelSegment]

    var items: [WheelDisplayItem] { segments.map(\.item) }

    static let empty = WheelPage(title: "", segments: [])
}

enum WheelCatalog {
    /// Převést / Nástroje / Akce built from the demo data; „CESTA“ on Akce copies the dropped paths.
    static let placeholderPages: [WheelPage] = WheelDemoData.pages.enumerated().map { pageIndex, page in
        WheelPage(title: page.title, segments: page.items.map { item in
            let action = WheelAction(rawValue: item.id) ?? .placeholder
            return WheelSegment(item: item, action: action, hint: hint(for: item, action: action, isConvertPage: pageIndex == 0))
        })
    }

    private static func hint(for item: WheelDisplayItem, action: WheelAction, isConvertPage: Bool) -> String {
        switch action {
        case .copyPath: "Kopírovat cestu"
        case .placeholder: isConvertPage ? "→ \(item.label)" : item.label.capitalized(with: Locale(identifier: "cs"))
        }
    }
}

/// Page switching with wrap-around: Q = previous, E = next.
struct WheelPager: Equatable, Sendable {
    let pageCount: Int
    private(set) var index: Int
    /// +1 after `next()`, -1 after `previous()`; drives the direction of the page animation.
    private(set) var lastStep = 0

    init(pageCount: Int, index: Int = 0) {
        self.pageCount = max(pageCount, 1)
        self.index = Self.wrap(index, count: self.pageCount)
    }

    mutating func next() { step(1) }
    mutating func previous() { step(-1) }

    private mutating func step(_ delta: Int) {
        index = Self.wrap(index + delta, count: pageCount)
        lastStep = delta
    }

    private static func wrap(_ index: Int, count: Int) -> Int {
        ((index % count) + count) % count
    }

    static func openingIndex(for setting: OpeningPage, lastUsed: Int?, pageCount: Int) -> Int {
        switch setting {
        case .convert:
            return 0
        case .lastUsed:
            guard let lastUsed, (0..<pageCount).contains(lastUsed) else { return 0 }
            return lastUsed
        }
    }
}
