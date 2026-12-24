import Foundation

/// What dropping on a segment does.
enum WheelAction: Sendable, Equatable {
    /// Demo petals (onboarding, tests) that do nothing – a drop is rejected.
    case placeholder
    case copyPath
    /// A petal of the „Akce“ page (AirDrop, pin, copy / move to…, Terminal).
    case file(FileAction)
    case run(any Operation)
    /// „Další…“: the remaining operations in a pop-up menu.
    case more([OfferedOperation])

    static let copyPathID = "copy-path"
    static let moreID = "more"

    static func == (lhs: WheelAction, rhs: WheelAction) -> Bool {
        switch (lhs, rhs) {
        case (.placeholder, .placeholder), (.copyPath, .copyPath): true
        case let (.file(a), .file(b)): a == b
        case let (.run(a), .run(b)): a.id == b.id
        case let (.more(a), .more(b)): a.map(\.operation.id) == b.map(\.operation.id)
        default: false
        }
    }
}

struct WheelSegment: Identifiable, Sendable {
    let item: WheelDisplayItem
    let action: WheelAction
    /// Shown in the centre pill while the segment is highlighted (for a greyed-out segment: why it is unavailable).
    let hint: String

    var id: String { item.id }
    var isEnabled: Bool { item.isEnabled }
}

struct WheelPage: Sendable {
    let kind: PageKind
    let segments: [WheelSegment]
    /// Name of a page the user made; the built-in pages are named after their kind.
    var customTitle: String?
    /// What `lastUsedPage` stores.
    var persistentID: Int

    init(kind: PageKind, segments: [WheelSegment], customTitle: String? = nil, persistentID: Int? = nil) {
        self.kind = kind
        self.segments = segments
        self.customTitle = customTitle
        self.persistentID = persistentID ?? kind.rawValue
    }

    var title: String { customTitle ?? kind.title }
    var items: [WheelDisplayItem] { segments.map(\.item) }

    static let empty = WheelPage(kind: .actions, segments: [])
}

enum WheelCatalog {
    /// Static pages from the demo data (onboarding preview, tests). Convert and Tools only show petals that do
    /// nothing; every petal of „Akce“ is real and works for any file or folder.
    static let placeholderPages: [WheelPage] = WheelDemoData.pages.enumerated().map { pageIndex, page in
        let kind = PageKind(rawValue: pageIndex) ?? .actions
        return WheelPage(kind: kind, segments: page.items.map { item in
            let action = kind == .actions ? action(forActionID: item.id) : .placeholder
            return WheelSegment(item: item, action: action, hint: hint(for: item, action: action, isConvertPage: kind == .convert))
        })
    }

    static func action(forActionID id: String) -> WheelAction {
        if id == WheelAction.copyPathID { return .copyPath }
        return FileAction(rawValue: id).map(WheelAction.file) ?? .placeholder
    }

    /// Pages for a real drag: „Převést“ only when something can be converted, Nástroje and Akce always.
    /// `configuration` (Nastavení → Kolečka) reorders and hides petals; it never leaves the wheel without a page.
    static func pages(
        for urls: [URL], availability: ToolAvailability, configuration: WheelConfiguration = WheelConfiguration()
    ) -> [WheelPage] {
        pages(forKinds: FileKind.kinds(for: urls), availability: availability, configuration: configuration)
    }

    static func pages(
        forKinds kinds: [FileKind], availability: ToolAvailability, configuration: WheelConfiguration = WheelConfiguration()
    ) -> [WheelPage] {
        let configured = buildPages(forKinds: kinds, availability: availability, configuration: configuration)
        // Hiding every petal of every page would leave nothing to drop on – fall back to the defaults then.
        if configured.isEmpty, configuration.isCustomized {
            return buildPages(forKinds: kinds, availability: availability, configuration: WheelConfiguration())
        }
        return configured
    }

    private static func buildPages(
        forKinds kinds: [FileKind], availability: ToolAvailability, configuration: WheelConfiguration
    ) -> [WheelPage] {
        let categories = WheelFileCategory.categories(for: kinds)
        // A mixed selection has no wheel of its own – it gets the built-in one.
        if categories.count == 1, let own = configuration.customPages(for: categories[0]) {
            return customPages(own, kinds: kinds, availability: availability, hidesUnavailable: configuration.hidesUnavailable)
        }
        func offers(for page: PageKind) -> [OfferedOperation] {
            configuration.arranged(
                OperationCatalog.offers(for: kinds, page: page, availability: availability)
                    .filter { $0.isEnabled || !configuration.hidesUnavailable },
                id: { $0.operation.id }, page: page, categories: categories
            )
        }

        var pages: [WheelPage] = []
        let convert = offers(for: .convert)
        if !convert.isEmpty {
            pages.append(WheelPage(kind: .convert, segments: segments(for: convert)))
        }
        // „Nástroje“ is left out, like „Převést“, when no tool applies to the selection (an archive, a folder…).
        let tools = offers(for: .tools)
        if !tools.isEmpty {
            pages.append(WheelPage(kind: .tools, segments: segments(for: tools)))
        }
        let actions = configuration.arranged(
            placeholderPages.filter { $0.kind == .actions }.flatMap(\.segments),
            id: { $0.item.id }, page: .actions, categories: categories
        )
        if !actions.isEmpty {
            pages.append(WheelPage(kind: .actions, segments: actions))
        }
        return pages
    }

    static func segments(for offers: [OfferedOperation]) -> [WheelSegment] {
        let (visible, overflow) = OperationCatalog.split(offers)
        var segments = visible.map { offered -> WheelSegment in
            let operation = offered.operation
            let item = WheelDisplayItem(operation.label, symbol: operation.symbol, id: operation.id, isEnabled: offered.isEnabled)
            // A group opens its presets as a menu after the drop.
            let action: WheelAction = offered.children.isEmpty ? .run(operation) : .more(offered.children)
            return WheelSegment(item: item, action: action, hint: offered.disabledHint ?? operation.hint)
        }
        if !overflow.isEmpty {
            let item = WheelDisplayItem("DALŠÍ…", symbol: "ellipsis", id: WheelAction.moreID)
            segments.append(WheelSegment(item: item, action: .more(overflow), hint: "Další možnosti…"))
        }
        return segments
    }

    private static func hint(for item: WheelDisplayItem, action: WheelAction, isConvertPage: Bool) -> String {
        switch action {
        case .copyPath: "Kopírovat cestu"
        case .file(let fileAction): fileAction.hint
        default: isConvertPage ? "→ \(item.label)" : item.label.capitalized(with: Locale(identifier: "cs"))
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
