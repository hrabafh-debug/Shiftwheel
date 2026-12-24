import Foundation
import Testing
@testable import Shiftwheel

struct WheelCustomLayoutTests {
    private let everything = WheelConfigurationCatalog.fullAvailability
    private let image = FileKind.image(.png)

    private func configuration(_ pages: [WheelCustomPage], hides: Bool = false) -> WheelConfiguration {
        var configuration = WheelConfiguration()
        configuration.setCustomPages(pages, for: .image)
        configuration.hidesUnavailable = hides
        return configuration
    }

    private func pages(_ configuration: WheelConfiguration, kinds: [FileKind]) -> [WheelPage] {
        WheelCatalog.pages(forKinds: kinds, availability: everything, configuration: configuration)
    }

    /// Two convert petals, one of which is the dragged file's own format.
    private func convertIDs() -> [String] {
        WheelConfigurationCatalog.entries(category: .image, page: .convert).map(\.id)
    }

    @Test func petalsStayExactlyWhereTheUserPutThem() throws {
        let ids = try #require(Optional(convertIDs())).reversed().prefix(5) + ["trash", WheelAction.copyPathID]
        let known = ids.filter { WheelPetalCatalog.entry(id: $0) != nil }
        let result = pages(configuration([WheelCustomPage(title: "Moje", petals: known.map { WheelPetal(id: $0) })]), kinds: [image])
        #expect(result.count == 1)
        #expect(result.first?.title == "Moje")
        #expect(result.first?.items.map(\.id) == Array(known))
    }

    @Test func petalThatDoesNotApplyIsGreyedOrLeftOut() {
        let ids = convertIDs()
        let page = [WheelCustomPage(title: "A", petals: ids.prefix(12).map { WheelPetal(id: $0) })]
        let grey = pages(configuration(page), kinds: [image])
        #expect(grey.first?.items.count == min(ids.count, 12))
        let enabled = grey.first?.segments.filter(\.isEnabled).count ?? 0
        let hidden = pages(configuration(page, hides: true), kinds: [image])
        #expect(hidden.first?.items.count == enabled)
        #expect(hidden.first?.segments.allSatisfy(\.isEnabled) == true)
    }

    @Test func hidingWorksOnTheBuiltInWheelToo() {
        let nothingInstalled = ToolAvailability(tools: [])
        var configuration = WheelConfiguration()
        func disabled() -> Int {
            WheelCatalog.pages(forKinds: [image], availability: nothingInstalled, configuration: configuration)
                .flatMap(\.segments).filter { !$0.isEnabled }.count
        }
        #expect(disabled() > 0)
        configuration.hidesUnavailable = true
        #expect(disabled() == 0)
    }

    @Test func ownLabelIsShown() throws {
        let id = try #require(convertIDs().first)
        let result = pages(configuration([WheelCustomPage(title: "", petals: [WheelPetal(id: id, label: "Pro web"), WheelPetal(id: WheelAction.moreID)])]), kinds: [.image(.tiff)])
        #expect(result.first?.items.first?.label == "Pro web")
        #expect(result.first?.title == "Stránka 1")
    }

    @Test func morePetalHoldsWhatIsNotOnTheWheel() throws {
        let id = try #require(convertIDs().first)
        let result = pages(configuration([WheelCustomPage(title: "A", petals: [WheelPetal(id: id), WheelPetal(id: WheelAction.moreID)])]), kinds: [image])
        guard case .more(let rest)? = result.first?.segments.last?.action else {
            Issue.record("the last petal should open the rest")
            return
        }
        #expect(rest.count > 3)
        #expect(!rest.contains { $0.operation.id == id })
    }

    @Test func mixedSelectionAndBrokenWheelFallBackToTheBuiltInOne() {
        let custom = configuration([WheelCustomPage(title: "Moje", petals: [WheelPetal(id: "neexistuje")])])
        #expect(pages(custom, kinds: [image]).contains { $0.customTitle == nil && !$0.segments.isEmpty })
        let named = configuration([WheelCustomPage(title: "Moje", petals: [WheelPetal(id: WheelAction.copyPathID)])])
        #expect(!pages(named, kinds: [image, .document(.docx)]).contains { $0.customTitle != nil })
    }

    @Test func roundTripAndSanitize() throws {
        let long = String(repeating: "x", count: 60)
        let many = (0..<30).map { WheelPetal(id: "id\($0)", label: long) } + [WheelPetal(id: "id1")]
        let original = configuration((0..<9).map { _ in WheelCustomPage(title: long, petals: many) }).sanitized()
        let saved = try #require(original.customPages(for: .image))
        #expect(saved.count == WheelConfiguration.maxPages)
        #expect(saved.allSatisfy { $0.petals.count == 12 && $0.title.count == 24 && $0.petals.allSatisfy { $0.label.count == 24 } })
        let decoded = try JSONDecoder().decode(WheelConfiguration.self, from: JSONEncoder().encode(original))
        #expect(decoded == original)
    }

    @Test(arguments: WheelFileCategory.allCases)
    func editorStartsFromTheBuiltInWheel(category: WheelFileCategory) {
        let pages = WheelPetalCatalog.defaultPages(for: category, configuration: WheelConfiguration())
        #expect(!pages.isEmpty)
        for petal in pages.flatMap(\.petals) { #expect(WheelPetalCatalog.entry(id: petal.id) != nil, "\(petal.id)") }
        for group in WheelPetalCatalog.groups(for: category) {
            for entry in group.entries { #expect(!entry.label.isEmpty && WheelPetalCatalog.entry(id: entry.id) != nil) }
        }
    }
}
