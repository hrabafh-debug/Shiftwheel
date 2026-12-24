import Foundation

/// The file types the wheel layout is customised for. A drag of several types uses `categories(for:)`.
enum WheelFileCategory: String, Codable, CaseIterable, Sendable, Identifiable {
    case image, video, audio, pdf, document, archive, folder, other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .image: "Obrázky"
        case .video: "Video"
        case .audio: "Zvuk"
        case .pdf: "PDF"
        case .document: "Dokumenty a tabulky"
        case .archive: "Archivy"
        case .folder: "Složky"
        case .other: "Ostatní soubory"
        }
    }

    var symbol: String {
        switch self {
        case .image: "photo"
        case .video: "film"
        case .audio: "waveform"
        case .pdf: "doc.richtext"
        case .document: "doc.text"
        case .archive: "archivebox"
        case .folder: "folder"
        case .other: "questionmark.square.dashed"
        }
    }

    init(kind: FileKind) {
        switch kind {
        case .image, .rawImage, .svg: self = .image
        case .pdf: self = .pdf
        case .video: self = .video
        case .audio: self = .audio
        case .document: self = .document
        case .archive: self = .archive
        case .folder: self = .folder
        case .other: self = .other
        }
    }

    /// The categories of a selection, each once, in the order of the first file of that category.
    static func categories(for kinds: [FileKind]) -> [WheelFileCategory] {
        var seen = Set<WheelFileCategory>()
        return kinds.map(WheelFileCategory.init(kind:)).filter { seen.insert($0).inserted }
    }
}

extension PageKind {
    /// Stable key in the stored layout.
    var configKey: String {
        switch self {
        case .convert: "convert"
        case .tools: "tools"
        case .actions: "actions"
        }
    }
}

/// One petal in a stored layout: its id (`Operation.id`, `FileAction` raw value) and whether it is hidden.
struct WheelSlot: Codable, Equatable, Sendable, Identifiable {
    var id: String
    var hidden = false

    init(id: String, hidden: Bool = false) {
        self.id = id
        self.hidden = hidden
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        hidden = container.lenient(.hidden, false)
    }
}

/// Which petals the wheel shows and where, for each file type. `custom` holds wheels put together in the editor and
/// wins; `layouts` is the older format (order and hidden petals of the built-in pages), still honoured until the
/// type is edited. Only differences from the built-in order are stored: a category / page without an entry uses the defaults, and petals that are not mentioned
/// (new in a later version) keep their default place after the listed ones.
struct WheelConfiguration: Codable, Equatable, Sendable {
    /// category → page → petals in the user's order.
    private(set) var layouts: [String: [String: [WheelSlot]]] = [:]
    /// category → pages of the user's own wheel.
    private(set) var custom: [String: [WheelCustomPage]] = [:]
    /// Leave out petals that do not apply to the dragged file instead of greying them out in their place.
    var hidesUnavailable = false

    static let maxPages = 6

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        layouts = container.lenient(.layouts, [:])
        custom = container.lenient(.custom, [:])
        hidesUnavailable = container.lenient(.hidesUnavailable, false)
    }

    // MARK: Custom wheels

    func customPages(for category: WheelFileCategory) -> [WheelCustomPage]? { custom[category.rawValue] }

    func isCustomized(category: WheelFileCategory) -> Bool {
        custom[category.rawValue] != nil || layouts[category.rawValue] != nil
    }

    mutating func setCustomPages(_ pages: [WheelCustomPage], for category: WheelFileCategory) {
        custom[category.rawValue] = Array(pages.prefix(Self.maxPages))
    }

    // MARK: Reading

    func slots(category: WheelFileCategory, page: PageKind) -> [WheelSlot] {
        layouts[category.rawValue]?[page.configKey] ?? []
    }

    func isCustomized(category: WheelFileCategory, page: PageKind) -> Bool {
        !slots(category: category, page: page).isEmpty
    }

    var isCustomized: Bool { !layouts.isEmpty || !custom.isEmpty }

    /// The stored layout reconciled with the petals that exist now (`defaultIDs`, in default order): unknown ids
    /// are dropped, petals missing from the layout are appended. Used by the settings list.
    func merged(defaultIDs: [String], category: WheelFileCategory, page: PageKind) -> [WheelSlot] {
        let known = Set(defaultIDs)
        var seen = Set<String>()
        var result = slots(category: category, page: page).filter { known.contains($0.id) && seen.insert($0.id).inserted }
        result += defaultIDs.filter { seen.insert($0).inserted }.map { WheelSlot(id: $0) }
        return result
    }

    /// Orders `items` and drops the hidden ones. With several categories (a mixed selection) a petal is hidden when
    /// any of them hides it, and the order is the one of the first category that has a custom layout.
    func arranged<T>(_ items: [T], id: (T) -> String, page: PageKind, categories: [WheelFileCategory]) -> [T] {
        let layouts = categories.map { slots(category: $0, page: page) }.filter { !$0.isEmpty }
        guard let order = layouts.first else { return items }
        let hidden = Set(layouts.flatMap { $0.filter(\.hidden).map(\.id) })
        let position = Dictionary(order.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        return items.enumerated()
            .filter { !hidden.contains(id($0.element)) }
            .sorted { lhs, rhs in
                let left = position[id(lhs.element)] ?? Int.max
                let right = position[id(rhs.element)] ?? Int.max
                return left == right ? lhs.offset < rhs.offset : left < right
            }
            .map(\.element)
    }

    // MARK: Editing

    /// Stores a layout; one identical to the default (`defaultIDs`, nothing hidden) is not kept at all.
    mutating func setSlots(_ slots: [WheelSlot], category: WheelFileCategory, page: PageKind, defaultIDs: [String]) {
        let isDefault = slots.map(\.id) == defaultIDs && !slots.contains(where: \.hidden)
        if slots.isEmpty || isDefault {
            reset(category: category, page: page)
            return
        }
        layouts[category.rawValue, default: [:]][page.configKey] = slots
    }

    mutating func reset(category: WheelFileCategory, page: PageKind) {
        layouts[category.rawValue]?[page.configKey] = nil
        if layouts[category.rawValue]?.isEmpty == true { layouts[category.rawValue] = nil }
    }

    mutating func reset(category: WheelFileCategory) {
        layouts[category.rawValue] = nil
        custom[category.rawValue] = nil
    }

    mutating func resetAll() {
        layouts = [:]
        custom = [:]
    }

    func sanitized() -> WheelConfiguration {
        var copy = WheelConfiguration()
        copy.hidesUnavailable = hidesUnavailable
        copy.custom = custom.mapValues { pages in pages.prefix(Self.maxPages).map { $0.sanitized() } }.filter { !$0.value.isEmpty }
        for (category, pages) in layouts {
            for (page, slots) in pages {
                var seen = Set<String>()
                let clean = slots.filter { !$0.id.isEmpty && seen.insert($0.id).inserted }
                if !clean.isEmpty { copy.layouts[category, default: [:]][page] = clean }
            }
        }
        return copy
    }
}

// MARK: - What the settings list offers

/// One petal the settings list can move or hide.
struct WheelConfigEntry: Identifiable, Equatable, Sendable {
    let id: String
    let label: String
    let hint: String
    let symbol: String?
}

enum WheelConfigurationCatalog {
    /// Everything installed and writable – the settings list shows all petals, even those a missing tool would grey out.
    static let fullAvailability = ToolAvailability(
        tools: Set(ExternalTool.allCases),
        imageIOWritableTypes: Set(ImageFormat.allCases.compactMap { $0.utType?.identifier })
    )

    /// Representative selections of a category: every format of it, plus two files at once (combining operations).
    static func sampleSelections(for category: WheelFileCategory) -> [[FileKind]] {
        let kinds: [FileKind]
        switch category {
        case .image:
            kinds = ImageFormat.allCases.map { .image($0) } + [.image(nil), .rawImage, .svg]
        case .pdf: kinds = [.pdf]
        case .video: kinds = MediaFormat.allCases.filter(\.isVideo).map { .video($0) } + [.video(nil)]
        case .audio: kinds = MediaFormat.allCases.filter(\.isAudio).map { .audio($0) } + [.audio(nil)]
        case .document: kinds = DocumentFormat.allCases.map { .document($0) }
        case .archive: kinds = ArchiveFormat.allCases.map { .archive($0) }
        case .folder: kinds = [.folder]
        case .other: kinds = [.other]
        }
        var selections = kinds.map { [$0] }
        if let first = kinds.first { selections.append([first, first]) }
        return selections
    }

    /// Every petal that can appear on `page` for `category`, in the default order.
    static func entries(category: WheelFileCategory, page: PageKind) -> [WheelConfigEntry] {
        if page == .actions { return actionEntries }
        var offered = Set<String>()
        for selection in sampleSelections(for: category) {
            for offer in OperationCatalog.offers(for: selection, page: page, availability: fullAvailability) {
                offered.insert(offer.operation.id)
            }
        }
        return OperationCatalog.all.compactMap { operation in
            guard operation.page == page, offered.contains(operation.id) else { return nil }
            return WheelConfigEntry(id: operation.id, label: operation.label, hint: operation.hint, symbol: operation.symbol)
        }
    }

    static var actionEntries: [WheelConfigEntry] {
        WheelCatalog.placeholderPages.first { $0.kind == .actions }?.segments.map {
            WheelConfigEntry(id: $0.item.id, label: $0.item.label, hint: $0.hint, symbol: $0.item.symbol)
        } ?? []
    }

    /// The petals as the wheel shows them: hidden ones left out, at most 8 with „DALŠÍ…“ for the rest.
    static func previewItems(entries: [WheelConfigEntry], slots: [WheelSlot]) -> [WheelDisplayItem] {
        let hidden = Set(slots.filter(\.hidden).map(\.id))
        let byID = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let visible = slots.compactMap { hidden.contains($0.id) ? nil : byID[$0.id] }
        let items = visible.map { WheelDisplayItem($0.label, symbol: $0.symbol, id: $0.id) }
        guard items.count > OperationCatalog.maxSegments else { return items }
        return Array(items.prefix(OperationCatalog.maxSegments - 1))
            + [WheelDisplayItem("DALŠÍ…", symbol: "ellipsis", id: WheelAction.moreID)]
    }
}
