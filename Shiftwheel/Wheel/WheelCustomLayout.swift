import Foundation

/// One petal of a wheel the user put together: what it does (`Operation.id`, `FileAction` raw value,
/// `WheelAction.copyPathID` or `.moreID`) and optionally their own label.
struct WheelPetal: Codable, Equatable, Sendable, Identifiable {
    static let maxLabelLength = 24

    var id: String
    /// Empty = the built-in label.
    var label = ""

    init(id: String, label: String = "") {
        self.id = id
        self.label = label
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        label = container.lenient(.label, "")
    }
}

/// One page of a custom wheel. Petal 0 is at 12 o'clock, the rest follow clockwise.
struct WheelCustomPage: Codable, Equatable, Sendable {
    static let maxPetals = 12
    static let maxTitleLength = 24

    var title: String
    var petals: [WheelPetal]

    init(title: String, petals: [WheelPetal] = []) {
        self.title = title
        self.petals = petals
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        title = container.lenient(.title, "")
        petals = container.lenient(.petals, [])
    }

    func sanitized() -> WheelCustomPage {
        var seen = Set<String>()
        let unique = petals.filter { !$0.id.isEmpty && seen.insert($0.id).inserted }.prefix(Self.maxPetals)
        return WheelCustomPage(
            title: String(title.prefix(Self.maxTitleLength)),
            petals: unique.map { WheelPetal(id: $0.id, label: String($0.label.prefix(WheelPetal.maxLabelLength))) }
        )
    }
}

/// Everything the user can put on a petal, grouped for the menus of the editor.
struct WheelPetalGroup: Identifiable, Sendable {
    let title: String
    let entries: [WheelConfigEntry]
    var id: String { title }
}

enum WheelPetalCatalog {
    static let moreEntry = WheelConfigEntry(
        id: WheelAction.moreID, label: "DALŠÍ…", hint: "Vše, co na kolečku není", symbol: "ellipsis"
    )

    /// Operations by id, including the presets inside groups (Komprese → Malý soubor).
    static let operations: [String: any Operation] = {
        var result: [String: any Operation] = [:]
        for operation in OperationCatalog.all {
            result[operation.id] = operation
            for child in (operation as? OperationGroup)?.children ?? [] { result[child.id] = child }
        }
        return result
    }()

    /// Icon of the group a preset belongs to.
    private static let groupSymbols: [String: String] = {
        var result: [String: String] = [:]
        for case let group as OperationGroup in OperationCatalog.all {
            for child in group.children { result[child.id] = group.symbol }
        }
        return result
    }()

    static func entry(for operation: any Operation) -> WheelConfigEntry {
        WheelConfigEntry(
            id: operation.id, label: label(for: operation), hint: operation.hint,
            symbol: operation.symbol ?? groupSymbols[operation.id]
        )
    }

    /// Presets share the label of their group („KOMPRESE“); on a petal of its own each needs to say which one it is.
    static func label(for operation: any Operation) -> String {
        let specific: String? = switch operation {
        case let compress as CompressOperation: compress.preset.label
        case let resize as ResizeOperation: resize.preset.label
        case let crop as CropOperation: "OŘEZ \(crop.aspect.label)"
        case is CropEditorOperation: "OŘEZ RUČNĚ"
        case let orient as OrientOperation: orient.orientation.label
        case let speed as SpeedOperation: speed.preset.label
        case is ReadTextOperation: "TEXT (OCR)"
        case is ReadQROperation: "ČÍST QR"
        default: nil
        }
        return specific?.uppercased(with: Locale(identifier: "cs_CZ")) ?? operation.label
    }

    static func entry(id: String) -> WheelConfigEntry? {
        if id == WheelAction.moreID { return moreEntry }
        if let operation = operations[id] { return entry(for: operation) }
        return WheelConfigurationCatalog.actionEntries.first { $0.id == id }
    }

    static func groups(for category: WheelFileCategory) -> [WheelPetalGroup] {
        let tools = WheelConfigurationCatalog.entries(category: category, page: .tools)
        var groups = [
            WheelPetalGroup(title: "Převést na", entries: WheelConfigurationCatalog.entries(category: category, page: .convert)),
            WheelPetalGroup(title: "Nástroje", entries: tools),
        ]
        let selections = WheelConfigurationCatalog.sampleSelections(for: category)
        for tool in tools {
            guard let group = operations[tool.id] as? OperationGroup else { continue }
            let presets = group.children.filter { child in
                selections.contains { child.offer(for: $0, availability: WheelConfigurationCatalog.fullAvailability) != .unavailable }
            }
            groups.append(WheelPetalGroup(title: "Rovnou: \(group.label.lowercased(with: Locale(identifier: "cs_CZ")))", entries: presets.map(entry(for:))))
        }
        groups.append(WheelPetalGroup(title: "Akce", entries: WheelConfigurationCatalog.actionEntries + [moreEntry]))
        return groups.filter { !$0.entries.isEmpty }
    }

    /// What the editor starts from: the built-in pages (with the order and hidden petals of an older layout).
    static func defaultPages(for category: WheelFileCategory, configuration: WheelConfiguration) -> [WheelCustomPage] {
        PageKind.allCases.compactMap { page in
            let ids = WheelConfigurationCatalog.entries(category: category, page: page).map(\.id)
            let visible = configuration.merged(defaultIDs: ids, category: category, page: page).filter { !$0.hidden }.map(\.id)
            guard !visible.isEmpty else { return nil }
            let limit = OperationCatalog.maxSegments
            let placed = visible.count > limit ? Array(visible.prefix(limit - 1)) + [WheelAction.moreID] : visible
            return WheelCustomPage(title: page.title, petals: placed.map { WheelPetal(id: $0) })
        }
    }

    static func previewItems(_ page: WheelCustomPage) -> [WheelDisplayItem] {
        page.petals.map { petal in
            let entry = entry(id: petal.id)
            return WheelDisplayItem(petal.label.isEmpty ? entry?.label ?? "?" : petal.label, symbol: entry?.symbol, id: petal.id, isCustomLabel: !petal.label.isEmpty)
        }
    }
}

extension WheelCatalog {
    /// Stored index offset that tells custom pages from the built-in ones in `lastUsedPage`.
    static let customPageIDBase = 100

    /// The wheel the user put together for one file type. A petal that does not apply to the dragged files keeps
    /// its place greyed out, so everything is always where the user put it – or is left out, when they prefer that.
    static func customPages(
        _ pages: [WheelCustomPage], kinds: [FileKind], availability: ToolAvailability, hidesUnavailable: Bool
    ) -> [WheelPage] {
        let placed = Set(pages.flatMap { $0.petals.map(\.id) })
        let leftover = PageKind.allCases
            .flatMap { OperationCatalog.offers(for: kinds, page: $0, availability: availability) }
            .filter { !placed.contains($0.operation.id) }

        return pages.enumerated().compactMap { index, page in
            let segments = page.petals.compactMap { petal -> WheelSegment? in
                guard let segment = segment(petal, kinds: kinds, availability: availability, leftover: leftover) else { return nil }
                return hidesUnavailable && !segment.isEnabled ? nil : segment
            }
            guard segments.contains(where: \.isEnabled) else { return nil }
            return WheelPage(
                kind: PageKind(rawValue: index) ?? .actions, segments: segments,
                customTitle: page.title.isEmpty ? "Stránka \(index + 1)" : page.title,
                persistentID: customPageIDBase + index
            )
        }
    }

    private static func segment(
        _ petal: WheelPetal, kinds: [FileKind], availability: ToolAvailability, leftover: [OfferedOperation]
    ) -> WheelSegment? {
        guard let entry = WheelPetalCatalog.entry(id: petal.id) else { return nil }
        let label = petal.label.isEmpty ? entry.label : petal.label

        func make(_ action: WheelAction, enabled: Bool = true, hint: String? = nil) -> WheelSegment {
            WheelSegment(
                item: WheelDisplayItem(label, symbol: entry.symbol, id: petal.id, isEnabled: enabled, isCustomLabel: !petal.label.isEmpty),
                action: action, hint: hint ?? entry.hint
            )
        }

        if petal.id == WheelAction.moreID {
            return make(.more(leftover), enabled: !leftover.isEmpty, hint: leftover.isEmpty ? "Nic dalšího" : "Další možnosti…")
        }
        guard let operation = WheelPetalCatalog.operations[petal.id] else {
            return make(action(forActionID: petal.id))
        }
        switch operation.offer(for: kinds, availability: availability) {
        case .enabled:
            let children = (operation as? OperationGroup)?.offeredChildren(for: kinds, availability: availability) ?? []
            return make(children.isEmpty ? .run(operation) : .more(children))
        case .disabled(let reason):
            return make(.run(operation), enabled: false, hint: reason)
        case .unavailable:
            return make(.run(operation), enabled: false, hint: "Tady nejde použít")
        }
    }
}
