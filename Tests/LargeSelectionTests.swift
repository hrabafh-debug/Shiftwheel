import Foundation
import Testing
@testable import Shiftwheel

struct LargeSelectionTests {
    private func makeFiles(_ count: Int) throws -> (URL, [URL]) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("sw-large-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let exts = ["jpg", "png", "mp4", "pdf", "txt"]
        let urls = try (0..<count).map { index -> URL in
            let url = folder.appendingPathComponent("soubor \(index).\(exts[index % exts.count])")
            try Data().write(to: url)
            return url
        }
        return (folder, urls)
    }

    @Test func sampledKindsStayFastForHugeSelections() throws {
        let (folder, urls) = try makeFiles(5000)
        defer { try? FileManager.default.removeItem(at: folder) }

        let start = ContinuousClock.now
        let pages = WheelCatalog.pages(for: urls, availability: .current())
        let elapsed = ContinuousClock.now - start
        #expect(!pages.isEmpty)
        #expect(elapsed < .milliseconds(50), "opening the wheel for 5000 files took \(elapsed)")
    }

    @Test func perExtensionClassificationMatchesPerFile() throws {
        let (folder, urls) = try makeFiles(200)
        defer { try? FileManager.default.removeItem(at: folder) }
        let plain = urls.map(FileKind.init(url:))
        #expect(FileKind.kinds(for: urls) == plain)
    }

    @Test func foldersAndExtensionlessItemsAreNotShared() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("sw-large-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var urls = try (0..<FileKind.perExtensionThreshold + 10).map { index -> URL in
            let url = folder.appendingPathComponent("a\(index).jpg")
            try Data().write(to: url)
            return url
        }
        let directory = folder.appendingPathComponent("slozka.jpg", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        urls.append(directory)
        let kinds = FileKind.kinds(for: urls)
        #expect(kinds.last == .folder)
    }
}
