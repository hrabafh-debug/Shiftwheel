import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import Shiftwheel

struct WheelPagerTests {
    @Test func nextWrapsAround() {
        var pager = WheelPager(pageCount: 3)
        pager.next()
        pager.next()
        #expect(pager.index == 2)
        pager.next()
        #expect(pager.index == 0)
        #expect(pager.lastStep == 1)
    }

    @Test func previousWrapsAround() {
        var pager = WheelPager(pageCount: 3)
        pager.previous()
        #expect(pager.index == 2)
        #expect(pager.lastStep == -1)
    }

    @Test func rapidSwitchingStaysConsistent() {
        var pager = WheelPager(pageCount: 3)
        for _ in 0..<10 { pager.next() }
        #expect(pager.index == 1)
        for _ in 0..<7 { pager.previous() }
        #expect(pager.index == 0)
        for _ in 0..<5 {
            pager.next()
            pager.previous()
        }
        #expect(pager.index == 0)
    }

    @Test(arguments: [(4, 1), (-1, 2), (3, 0), (-7, 2)])
    func initialIndexIsWrapped(index: Int, expected: Int) {
        #expect(WheelPager(pageCount: 3, index: index).index == expected)
    }

    @Test func singlePageNeverMoves() {
        var pager = WheelPager(pageCount: 1)
        pager.next()
        pager.previous()
        #expect(pager.index == 0)
    }

    @Test func openingPageFollowsSetting() {
        #expect(WheelPager.openingIndex(for: .convert, lastUsed: 2, pageCount: 3) == 0)
        #expect(WheelPager.openingIndex(for: .lastUsed, lastUsed: 2, pageCount: 3) == 2)
        #expect(WheelPager.openingIndex(for: .lastUsed, lastUsed: nil, pageCount: 3) == 0)
        #expect(WheelPager.openingIndex(for: .lastUsed, lastUsed: 7, pageCount: 3) == 0)
    }
}

struct WheelKeyTests {
    @Test func mapsPhysicalKeys() {
        #expect(WheelKey(keyCode: 12) == .previousPage)
        #expect(WheelKey(keyCode: 14) == .nextPage)
        #expect(WheelKey(keyCode: 53) == .cancel)
        #expect(WheelKey(keyCode: 0) == nil)
        #expect(WheelKey(keyCode: 56) == nil)
    }
}

struct WheelPanelGeometryTests {
    private let visible = CGRect(x: 0, y: 70, width: 1512, height: 875)

    private func discCenter(of frame: CGRect, _ geometry: WheelPanelGeometry) -> CGPoint {
        CGPoint(x: frame.minX + geometry.discCenterInView.x, y: frame.minY + geometry.discCenterInView.y)
    }

    @Test func centredOnCursorWhenThereIsRoom() {
        let geometry = WheelPanelGeometry(scale: 1)
        let cursor = CGPoint(x: 700, y: 500)
        let frame = geometry.frame(centeredOn: cursor, within: visible)
        #expect(discCenter(of: frame, geometry) == cursor)
        #expect(visible.contains(frame))
    }

    @Test(arguments: [
        CGPoint(x: 0, y: 70), CGPoint(x: 1512, y: 945), CGPoint(x: 0, y: 945), CGPoint(x: 1512, y: 70),
        CGPoint(x: 3, y: 500), CGPoint(x: 1510, y: 500), CGPoint(x: 700, y: 72), CGPoint(x: 700, y: 944),
    ])
    func staysInsideVisibleFrameNearEdgesAndCorners(cursor: CGPoint) {
        for scale in [0.8, 1.0, 1.4] {
            let frame = WheelPanelGeometry(scale: scale).frame(centeredOn: cursor, within: visible)
            #expect(visible.contains(frame))
        }
    }

    @Test func shiftsOnlyAlongTheBlockedAxis() {
        let geometry = WheelPanelGeometry(scale: 1)
        let frame = geometry.frame(centeredOn: CGPoint(x: 5, y: 500), within: visible)
        #expect(frame.minX == visible.minX)
        #expect(discCenter(of: frame, geometry).y == 500)
    }

    @Test func secondaryScreenWithNegativeOrigin() {
        let left = CGRect(x: -1920, y: 120, width: 1920, height: 1050)
        let geometry = WheelPanelGeometry(scale: 1.2)
        let frame = geometry.frame(centeredOn: CGPoint(x: -1915, y: 1165), within: left)
        #expect(left.contains(frame))
        let centred = geometry.frame(centeredOn: CGPoint(x: -960, y: 600), within: left)
        #expect(discCenter(of: centred, geometry) == CGPoint(x: -960, y: 600))
    }

    @Test func tooSmallScreenPinsTopLeft() {
        let tiny = CGRect(x: 0, y: 0, width: 200, height: 200)
        let frame = WheelPanelGeometry(scale: 1).frame(centeredOn: CGPoint(x: 100, y: 100), within: tiny)
        #expect(frame.minX == tiny.minX)
        #expect(frame.maxY == tiny.maxY)
    }

    @Test func panelFitsDiscAndHint() {
        let small = WheelPanelGeometry(scale: 0.8)
        let large = WheelPanelGeometry(scale: 1.4)
        #expect(small.size.width >= WheelPanelGeometry.minimumWidth)
        #expect(large.size.width >= large.discDiameter + 2 * WheelPanelGeometry.margin)
        #expect(large.hintCenterFromTop.y + WheelPanelGeometry.hintHeight / 2 <= large.size.height)
    }

    @Test func viewPointMapsToWheelSegments() {
        let geometry = WheelPanelGeometry(scale: 1)
        let layout = WheelLayout.standard(segmentCount: 6)
        let center = geometry.discCenterInView
        // AppKit y grows upwards: a point above the centre is segment 0 (12 o'clock).
        let above = CGPoint(x: center.x, y: center.y + 80)
        #expect(layout.segmentIndex(at: geometry.discOffset(ofViewPoint: above)) == 0)
        let below = CGPoint(x: center.x, y: center.y - 80)
        #expect(layout.segmentIndex(at: geometry.discOffset(ofViewPoint: below)) == 3)
        #expect(layout.segmentIndex(at: geometry.discOffset(ofViewPoint: center)) == nil)
    }
}

@MainActor
struct DragPasteboardClassifierTests {
    private func withPasteboard(_ body: (NSPasteboard) throws -> Void) rethrows {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        try body(pasteboard)
    }

    private func makeTemporaryFile(named name: String) throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(name)
        try Data("test".utf8).write(to: url)
        return url
    }

    @Test func emptyPasteboardIsNothing() {
        withPasteboard { pasteboard in
            pasteboard.clearContents()
            #expect(DragPasteboardClassifier.classify(pasteboard) == .nothing)
        }
    }

    @Test func textIsNotAFileDrag() {
        withPasteboard { pasteboard in
            pasteboard.clearContents()
            pasteboard.setString("Ahoj světe", forType: .string)
            #expect(DragPasteboardClassifier.classify(pasteboard) == .other)
        }
    }

    @Test func existingFilesAndFoldersAreFileDrags() throws {
        let file = try makeTemporaryFile(named: "Můj soubor.txt")
        let folder = file.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: folder) }
        withPasteboard { pasteboard in
            pasteboard.clearContents()
            pasteboard.writeObjects([file as NSURL, folder as NSURL])
            let content = DragPasteboardClassifier.classify(pasteboard)
            guard case .files(let urls) = content else {
                Issue.record("Expected files, got \(content)")
                return
            }
            #expect(urls.map(\.lastPathComponent) == [file.lastPathComponent, folder.lastPathComponent])
        }
    }

    @Test func missingFileIsNotAFileDrag() {
        withPasteboard { pasteboard in
            pasteboard.clearContents()
            let missing = URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)/x.png")
            pasteboard.writeObjects([missing as NSURL])
            #expect(DragPasteboardClassifier.classify(pasteboard) == .other)
        }
    }

    @Test func browserImageWithWebURLIsNotAFileDrag() throws {
        let file = try makeTemporaryFile(named: "image.png")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        withPasteboard { pasteboard in
            pasteboard.clearContents()
            let item = NSPasteboardItem()
            item.setString(file.absoluteString, forType: .fileURL)
            item.setString("https://example.com/image.png", forType: .URL)
            pasteboard.writeObjects([item])
            #expect(DragPasteboardClassifier.classify(pasteboard) == .other)
        }
    }
}

@MainActor
struct WheelActionTests {
    @Test func copyPathTextHandlesSpacesDiacriticsAndFolders() {
        let file = URL(fileURLWithPath: "/tmp/Můj soubor.txt")
        let folder = URL(fileURLWithPath: "/tmp/Složka", isDirectory: true)
        #expect(CopyPathAction.text(for: [file]) == "/tmp/Můj soubor.txt")
        #expect(CopyPathAction.text(for: [file, folder]) == "/tmp/Můj soubor.txt\n/tmp/Složka")
    }

    @Test func copyPathWritesToPasteboard() {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let url = URL(fileURLWithPath: "/tmp/a b.png")
        #expect(CopyPathAction.perform(urls: [url], pasteboard: pasteboard))
        #expect(pasteboard.string(forType: .string) == "/tmp/a b.png")
        #expect(!CopyPathAction.perform(urls: [], pasteboard: pasteboard))
    }

    @Test(arguments: [(1, "1 soubor"), (2, "2 soubory"), (4, "4 soubory"), (5, "5 souborů"), (12, "12 souborů")])
    func czechCountPlural(count: Int, expected: String) {
        #expect(DragSummary.countText(count) == expected)
    }

    @Test func summaryForFolderAndManyItems() {
        let folder = FileManager.default.temporaryDirectory
        #expect(DragSummary.text(for: [folder]) == "Složka")
        #expect(DragSummary.text(for: [folder, folder, folder]) == "3 soubory")
    }

    @Test func catalogHasThreePagesAndCopyPathOnAkce() throws {
        let pages = WheelCatalog.placeholderPages
        #expect(pages.map(\.title) == ["Převést", "Nástroje", "Akce"])
        let copyPath = pages.flatMap(\.segments).filter { $0.action == .copyPath }
        #expect(copyPath.count == 1)
        let akce = try #require(pages.last)
        #expect(akce.segments.contains { $0.action == .copyPath })
    }
}
