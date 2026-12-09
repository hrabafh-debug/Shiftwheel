import CoreGraphics
import PDFKit
import Testing
@testable import Shiftwheel

private func makeFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("sw-arch-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

private func makeContext(tools: ToolLocator = ToolLocator()) -> JobContext {
    JobContext(
        resolver: OutputFolderResolver { _ in nil }, tools: tools,
        imageOptions: .init(), mediaOptions: .init(), reportProgress: { _ in }
    )
}

private func listing(_ folder: URL) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)).sorted()
}

@discardableResult
private func write(_ text: String, to url: URL) throws -> URL {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: url)
    return url
}

private func read(_ url: URL) throws -> String { try String(contentsOf: url, encoding: .utf8) }

/// Pages of solid colour: page 1 red, the others blue.
private func makePDF(pages: Int, in folder: URL, name: String = "dokument.pdf") throws -> URL {
    let url = folder.appendingPathComponent(name)
    var box = CGRect(x: 0, y: 0, width: 200, height: 100)
    let pdf = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
    for index in 0..<pages {
        pdf.beginPage(mediaBox: &box)
        pdf.setFillColor(CGColor(red: index == 0 ? 1 : 0, green: 0, blue: index == 0 ? 0 : 1, alpha: 1))
        pdf.fill(box)
        pdf.endPage()
    }
    pdf.closePDF()
    return url
}

private func firstPixel(of url: URL) throws -> [UInt8] {
    let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
    let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    let context = try #require(CGContext(
        data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    let data = try #require(context.data).assumingMemoryBound(to: UInt8.self)
    return [data[0], data[1], data[2]]
}

// MARK: - PDF

struct PDFConversionTests {
    @Test func singlePagePDFBecomesOneImageNextToIt() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let pdf = try makePDF(pages: 1, in: folder)
        let outputs = try await ConvertImageOperation(format: .png).perform(inputs: [pdf], context: makeContext())
        #expect(outputs.map(\.lastPathComponent) == ["dokument.png"])
        #expect(try listing(folder) == ["dokument.pdf", "dokument.png"])
        let pixel = try firstPixel(of: outputs[0])
        #expect(pixel[0] > 200 && pixel[2] < 60)
    }

    @Test func multiPagePDFGoesToAFolderWithOneImagePerPage() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let pdf = try makePDF(pages: 3, in: folder)
        let progress = LockedDoubles()
        let context = JobContext(
            resolver: OutputFolderResolver { _ in nil }, tools: ToolLocator(),
            imageOptions: .init(), mediaOptions: .init(), reportProgress: { progress.add($0) }
        )
        let outputs = try await ConvertImageOperation(format: .jpeg).perform(inputs: [pdf], context: context)
        #expect(outputs.map(\.lastPathComponent) == ["dokument"])
        #expect(try listing(outputs[0]) == ["dokument 01.jpg", "dokument 02.jpg", "dokument 03.jpg"])
        #expect(try listing(folder) == ["dokument", "dokument.pdf"])
        let first = try firstPixel(of: outputs[0].appendingPathComponent("dokument 01.jpg"))
        let second = try firstPixel(of: outputs[0].appendingPathComponent("dokument 02.jpg"))
        #expect(first[0] > 200 && first[2] < 80)
        #expect(second[2] > 200 && second[0] < 80)
        #expect(progress.all.last == 1 && progress.all == progress.all.sorted())
    }

    @Test func pageFolderNeverClobbersAnExistingOne() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let pdf = try makePDF(pages: 2, in: folder)
        try write("moje", to: folder.appendingPathComponent("dokument/poznamka.txt"))
        let outputs = try await ConvertImageOperation(format: .png).perform(inputs: [pdf], context: makeContext())
        #expect(outputs.map(\.lastPathComponent) == ["dokument 2"])
        #expect(try read(folder.appendingPathComponent("dokument/poznamka.txt")) == "moje")
    }

    @Test func iconFormatsKeepUsingTheFirstPageOnly() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let pdf = try makePDF(pages: 3, in: folder)
        let outputs = try await ConvertImageOperation(format: .ico).perform(inputs: [pdf], context: makeContext())
        #expect(outputs.map(\.lastPathComponent) == ["dokument.ico"])
    }

    @Test func corruptPDFLeavesNothingBehind() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let broken = try write("%PDF-1.4 rozbité", to: folder.appendingPathComponent("rozbite.pdf"))
        await #expect(throws: JobError.corrupt) {
            try await ConvertImageOperation(format: .png).perform(inputs: [broken], context: makeContext())
        }
        #expect(try listing(folder) == ["rozbite.pdf"])
    }

    @Test func pdfTextIsExtractedToTxt() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let html = try write("<html><head><meta charset=\"utf-8\"></head><body><h1>Smlouva</h1><p>Příliš žluťoučký kůň</p></body></html>",
                             to: folder.appendingPathComponent("smlouva.html"))
        let destination = try OutputNamer.claim(for: html, extension: "pdf", in: folder)
        try await DocumentEngine.convert(html, from: .html, to: .pdf, destination: destination, tools: ToolLocator(searchDirectories: []))
        PartialOutputs.shared.complete(destination)

        let outputs = try await ConvertPDFToTextOperation().perform(inputs: [destination], context: makeContext())
        #expect(outputs.map(\.lastPathComponent) == ["smlouva.txt"])
        let text = try read(outputs[0])
        #expect(text.contains("Smlouva") && text.contains("Příliš žluťoučký kůň"))
    }

    @Test func pdfWithoutTextLayerSaysSo() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let scan = try makePDF(pages: 2, in: folder, name: "sken.pdf")
        await #expect(throws: JobError.noText) {
            try await ConvertPDFToTextOperation().perform(inputs: [scan], context: makeContext())
        }
        #expect(try listing(folder) == ["sken.pdf"])
    }

    @Test func pdfOperationOffers() {
        let none = ToolAvailability(tools: [])
        #expect(ConvertPDFToTextOperation().offer(for: [.pdf], availability: none) == .enabled)
        #expect(ConvertPDFToTextOperation().offer(for: [.pdf, .pdf], availability: none) == .enabled)
        #expect(ConvertPDFToTextOperation().offer(for: [.pdf, .image(.png)], availability: none) == .unavailable)
        #expect(ConvertPDFToTextOperation().offer(for: [.image(.png)], availability: none) == .unavailable)
    }
}

private final class LockedDoubles: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Double] = []
    func add(_ value: Double) { lock.withLock { values.append(value) } }
    var all: [Double] { lock.withLock { values } }
}

// MARK: - Archive formats and offers

struct ArchiveFormatTests {
    @Test(arguments: [
        ("a.zip", ArchiveFormat.zip), ("A.ZIP", .zip), ("a.tar", .tar), ("a.tar.gz", .tarGz), ("a.tgz", .tarGz),
        ("a.tar.bz2", .tarBz2), ("a.tbz2", .tarBz2), ("a.tar.xz", .tarXz), ("a.txz", .tarXz), ("a.txt.gz", .gz),
        ("a.7z", .sevenZip), ("a.rar", .rar),
    ])
    func recognisedByName(name: String, expected: ArchiveFormat) {
        #expect(ArchiveFormat(fileName: name) == expected)
    }

    @Test func notArchives() {
        #expect(ArchiveFormat(fileName: "a.txt") == nil)
        #expect(ArchiveFormat(fileName: ".zip") == nil)
        #expect(ArchiveFormat(fileName: "zip") == nil)
    }

    @Test func fileKindUsesTheWholeNameForTarGz() {
        func kind(_ name: String) -> FileKind {
            let ext = (name as NSString).pathExtension
            return FileKind.detect(contentType: nil, isDirectory: false, isPackage: false, fileExtension: ext, fileName: name)
        }
        #expect(kind("zaloha.tar.gz") == .archive(.tarGz))
        #expect(kind("zaloha.zip") == .archive(.zip))
        #expect(kind("zaloha.rar") == .archive(.rar))
        #expect(kind("zaloha.txt.gz") == .archive(.gz))
        // Office files are zips inside but stay documents.
        #expect(kind("zprava.docx") == .document(.docx))
    }

    @Test func extractedFolderNameDropsTheWholeArchiveSuffix() {
        let url = URL(fileURLWithPath: "/tmp/moje.data.tar.gz")
        #expect(ArchiveFormat.tarGz.namingURL(for: url).deletingPathExtension().lastPathComponent == "moje.data")
        let tgz = URL(fileURLWithPath: "/tmp/zaloha.tgz")
        #expect(ArchiveFormat.tarGz.namingURL(for: tgz).deletingPathExtension().lastPathComponent == "zaloha")
        let zip = URL(fileURLWithPath: "/tmp/moje.zprava.zip")
        #expect(ArchiveFormat.zip.namingURL(for: zip).deletingPathExtension().lastPathComponent == "moje.zprava")
    }

    @Test func targets() {
        #expect(ArchiveTarget.allCases.map(\.label) == ["ZIP", "TAR.GZ", "TAR", "GZ"])
        #expect(ArchiveTarget.tarGz.fileExtension == "tar.gz")
    }

    @Test func uniqueEntryNames() {
        #expect(ArchiveEngine.uniqueEntryNames(for: ["a.txt", "b.txt", "a.txt", "a.txt"]) == ["a.txt", "b.txt", "a 2.txt", "a 3.txt"])
        #expect(ArchiveEngine.uniqueEntryNames(for: ["Složka", "složka"]) == ["Složka", "složka 2"])
        #expect(ArchiveEngine.uniqueEntryNames(for: ["x", "x"]) == ["x", "x 2"])
    }

    @Test func unsafeEntries() {
        #expect(ArchiveEngine.isUnsafe("../evil.txt"))
        #expect(ArchiveEngine.isUnsafe("a/../../evil.txt"))
        #expect(ArchiveEngine.isUnsafe("/etc/passwd"))
        #expect(!ArchiveEngine.isUnsafe("a/b..c/d.txt"))
        #expect(!ArchiveEngine.isUnsafe("slozka/soubor.txt"))
    }

    @Test func tarArguments() {
        let dest = URL(fileURLWithPath: "/tmp/out.zip")
        let dir = URL(fileURLWithPath: "/tmp/src", isDirectory: true)
        #expect(ArchiveEngine.tarArguments(target: .zip, destination: dest, directory: dir, names: ["a", "-b"])
                == ["-c", "-H", "--no-mac-metadata", "-f", "/tmp/out.zip", "--format", "zip", "-C", dir.path(percentEncoded: false), "a", "./-b"])
        #expect(ArchiveEngine.tarArguments(target: .tarGz, destination: dest, directory: dir, names: ["a"]).contains("-z"))
        let plain = ArchiveEngine.tarArguments(target: .tar, destination: dest, directory: dir, names: ["a"])
        #expect(!plain.contains("-z") && !plain.contains("--format"))
    }
}

struct ArchiveOfferTests {
    private let none = ToolAvailability(tools: [])

    private func labels(_ kinds: [FileKind]) -> [String] {
        OperationCatalog.offers(for: kinds, page: .convert, availability: none).map(\.operation.label)
    }

    @Test func foldersCanBePackedButNotGzipped() {
        #expect(labels([.folder]) == ["ZIP", "TAR.GZ", "TAR"])
    }

    @Test func otherFilesAlsoGetGzip() {
        #expect(labels([.other]) == ["ZIP", "TAR.GZ", "TAR", "GZ"])
    }

    @Test func documentsListConversionsBeforePacking() {
        let result = labels([.document(.txt)])
        #expect(result.suffix(4) == ["ZIP", "TAR.GZ", "TAR", "GZ"])
        #expect(result.first == "PDF")
    }

    @Test func selectionsAreCombinedIntoOneArchive() {
        #expect(labels([.image(.png), .image(.jpeg)]).suffix(3) == ["ZIP", "TAR.GZ", "TAR"])
        #expect(labels([.folder, .other]) == ["ZIP", "TAR.GZ", "TAR"])
        let operations = OperationCatalog.offers(for: [.folder, .folder], page: .convert, availability: none).map(\.operation)
        #expect(operations.allSatisfy { $0.isCombining })
    }

    @Test func archivesOfferOnlyExtracting() {
        #expect(labels([.archive(.zip)]) == ["ROZBALIT"])
        #expect(labels([.archive(.tarGz), .archive(.rar)]) == ["ROZBALIT", "ZIP", "TAR.GZ", "TAR"])
        #expect(!labels([.archive(.zip), .other]).contains("ROZBALIT"))
    }

    @Test func singleImagesAndMediaDoNotGetPackingPetals() {
        for kind in [FileKind.image(.png), .pdf, .video(.mp4), .audio(.mp3), .rawImage, .svg] {
            #expect(!labels([kind]).contains("ZIP"), "\(kind)")
        }
    }
}

// MARK: - Archive engine on real archives

struct ArchiveEngineTests {
    private func makeTree(in folder: URL) throws -> URL {
        let tree = folder.appendingPathComponent("Projekt")
        try write("ahoj", to: tree.appendingPathComponent("příliš.txt"))
        try write("vnořený", to: tree.appendingPathComponent("Složka/dolů.txt"))
        return tree
    }

    @Test func folderToZipAndBackKeepsEverythingAndOriginals() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let tree = try makeTree(in: folder)

        let zip = try await CreateArchiveOperation(target: .zip, combine: false).perform(inputs: [tree], context: makeContext())
        #expect(zip.map(\.lastPathComponent) == ["Projekt.zip"])
        #expect(try listing(folder) == ["Projekt", "Projekt.zip"])

        // Extracting next to it must not touch the original folder: „Projekt 2“.
        let unpacked = try await ExtractArchiveOperation().perform(inputs: [zip[0]], context: makeContext())
        #expect(unpacked.map(\.lastPathComponent) == ["Projekt 2"])
        #expect(try read(unpacked[0].appendingPathComponent("příliš.txt")) == "ahoj")
        #expect(try read(unpacked[0].appendingPathComponent("Složka/dolů.txt")) == "vnořený")
        #expect(try listing(tree) == ["Složka", "příliš.txt"].sorted())
        #expect(try listing(unpacked[0]) == ["Složka", "příliš.txt"].sorted())
    }

    @Test func singleRootFolderIsNotNestedTwice() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let tree = try makeTree(in: folder)
        let zip = try await CreateArchiveOperation(target: .zip, combine: false).perform(inputs: [tree], context: makeContext())
        let renamed = folder.appendingPathComponent("balik.zip")
        try FileManager.default.moveItem(at: zip[0], to: renamed)
        let unpacked = try await ExtractArchiveOperation().perform(inputs: [renamed], context: makeContext())
        #expect(unpacked.map(\.lastPathComponent) == ["balik"])
        // „Projekt/…“ inside the zip became the contents of „balik“, not „balik/Projekt/…“.
        #expect(try listing(unpacked[0]) == ["Složka", "příliš.txt"].sorted())
    }

    @Test func archiveWithSeveralRootsKeepsThemInsideTheNewFolder() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let a = try write("A", to: folder.appendingPathComponent("a.txt"))
        let b = try write("B", to: folder.appendingPathComponent("b.txt"))
        let zip = try await CreateArchiveOperation(target: .zip, combine: true).perform(inputs: [a, b], context: makeContext())
        #expect(zip.map(\.lastPathComponent) == ["Archiv.zip"])
        let unpacked = try await ExtractArchiveOperation().perform(inputs: [zip[0]], context: makeContext())
        #expect(unpacked.map(\.lastPathComponent) == ["Archiv"])
        #expect(try listing(unpacked[0]) == ["a.txt", "b.txt"])
        // A second archive is numbered, the first stays.
        let again = try await CreateArchiveOperation(target: .zip, combine: true).perform(inputs: [a, b], context: makeContext())
        #expect(again.map(\.lastPathComponent) == ["Archiv 2.zip"])
    }

    @Test func sameNamedFilesFromDifferentFoldersAreBothKept() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let one = try write("první", to: folder.appendingPathComponent("x/poznamka.txt"))
        let two = try write("druhý", to: folder.appendingPathComponent("y/poznamka.txt"))
        let tar = try await CreateArchiveOperation(target: .tarGz, combine: true).perform(inputs: [one, two], context: makeContext())
        #expect(tar.map(\.lastPathComponent) == ["Archiv.tar.gz"])
        let unpacked = try await ExtractArchiveOperation().perform(inputs: [tar[0]], context: makeContext())
        #expect(unpacked.map(\.lastPathComponent) == ["Archiv"])
        #expect(try listing(unpacked[0]) == ["poznamka 2.txt", "poznamka.txt"])
        #expect(try read(unpacked[0].appendingPathComponent("poznamka.txt")) == "první")
        #expect(try read(unpacked[0].appendingPathComponent("poznamka 2.txt")) == "druhý")
    }

    @Test func tarAndTarGzRoundTripAndTarGzNaming() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let tree = try makeTree(in: folder)
        for target in [ArchiveTarget.tar, .tarGz] {
            let archive = try await CreateArchiveOperation(target: target, combine: false).perform(inputs: [tree], context: makeContext())
            #expect(archive[0].lastPathComponent == "Projekt.\(target.fileExtension)")
            let unpacked = try await ExtractArchiveOperation().perform(inputs: [archive[0]], context: makeContext())
            #expect(try read(unpacked[0].appendingPathComponent("Složka/dolů.txt")) == "vnořený", "\(target)")
            #expect(unpacked[0].lastPathComponent.hasPrefix("Projekt "), "\(target): \(unpacked[0].lastPathComponent)")
        }
    }

    @Test func gzipSingleFileRoundTrip() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = try write("Příliš žluťoučký kůň\n", to: folder.appendingPathComponent("zprava.txt"))
        let gz = try await CreateArchiveOperation(target: .gz, combine: false).perform(inputs: [file], context: makeContext())
        #expect(gz.map(\.lastPathComponent) == ["zprava.txt.gz"])
        let restored = try await ExtractArchiveOperation().perform(inputs: [gz[0]], context: makeContext())
        // „zprava.txt“ exists, so the result gets the next free name – the original is untouched.
        #expect(restored.map(\.lastPathComponent) == ["zprava 2.txt"])
        #expect(try read(file) == "Příliš žluťoučký kůň\n")
        #expect(try read(restored[0]) == "Příliš žluťoučký kůň\n")
        #expect(try listing(folder) == ["zprava 2.txt", "zprava.txt", "zprava.txt.gz"])
    }

    @Test func gzipRefusesFolders() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let tree = try makeTree(in: folder)
        await #expect(throws: JobError.notAFile) {
            try await CreateArchiveOperation(target: .gz, combine: false).perform(inputs: [tree], context: makeContext())
        }
        #expect(try listing(folder) == ["Projekt"])
    }

    @Test func tarEntriesWithDotDotAreRejectedAndNothingEscapes() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let inner = folder.appendingPathComponent("vnitrek", isDirectory: true)
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        let evil = inner.appendingPathComponent("zlo.tar")
        try tarData(entry: "../utek.txt", content: "zlo").write(to: evil)
        await #expect(throws: JobError.unsafeArchive) {
            try await ExtractArchiveOperation().perform(inputs: [evil], context: makeContext())
        }
        #expect(try listing(inner) == ["zlo.tar"])
        #expect(try listing(folder) == ["vnitrek"])
    }

    @Test func corruptArchiveIsReportedAndCleanedUp() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let broken = try write("tohle není zip", to: folder.appendingPathComponent("rozbite.zip"))
        await #expect(throws: JobError.cannotExtract) {
            try await ExtractArchiveOperation().perform(inputs: [broken], context: makeContext())
        }
        #expect(try listing(folder) == ["rozbite.zip"])
        let brokenGz = try write("tohle není gzip", to: folder.appendingPathComponent("rozbite.txt.gz"))
        await #expect(throws: JobError.cannotExtract) {
            try await ExtractArchiveOperation().perform(inputs: [brokenGz], context: makeContext())
        }
        #expect(try listing(folder) == ["rozbite.txt.gz", "rozbite.zip"])
    }

    @Test func emptySevenZipIsRecognisedByLibarchive() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        // The 32-byte empty 7z archive (signature header only).
        var bytes: [UInt8] = [0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C, 0x00, 0x04, 0x8D, 0x9B, 0xD5, 0x0F]
        bytes += [UInt8](repeating: 0, count: 20)
        let archive = folder.appendingPathComponent("prazdny.7z")
        try Data(bytes).write(to: archive)
        let unpacked = try await ExtractArchiveOperation().perform(inputs: [archive], context: makeContext())
        #expect(unpacked.map(\.lastPathComponent) == ["prazdny"])
        #expect(try listing(unpacked[0]).isEmpty)
    }

    @Test func cancellingStopsPackingAndRemovesTheArchive() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let tree = folder.appendingPathComponent("Velke")
        for index in 0..<20 { try write(String(repeating: "x", count: 100_000), to: tree.appendingPathComponent("f\(index).txt")) }
        let task = Task {
            try await CreateArchiveOperation(target: .zip, combine: false).perform(inputs: [tree], context: makeContext())
        }
        task.cancel()
        let result = await task.result
        // Either it was cancelled in time, or it finished before the cancel landed – never a half-written archive.
        switch result {
        case .success(let outputs): #expect(outputs.count == 1)
        case .failure: #expect(try listing(folder) == ["Velke"])
        }
    }

    /// A minimal tar with one regular file entry whose name is chosen freely (bsdtar itself would never create „../“).
    private func tarData(entry: String, content: String) -> Data {
        var header = [UInt8](repeating: 0, count: 512)
        func put(_ text: String, at offset: Int) { for (index, byte) in text.utf8.enumerated() { header[offset + index] = byte } }
        put(entry, at: 0)
        put("0000644", at: 100)
        put("0000000", at: 108)
        put("0000000", at: 116)
        let size = String(content.utf8.count, radix: 8)
        put(String(repeating: "0", count: 11 - size.count) + size, at: 124)
        put("00000000000", at: 136)
        put("        ", at: 148)
        put("0", at: 156)
        put("ustar", at: 257)
        put("00", at: 263)
        let checksum = String(header.reduce(0) { $0 + Int($1) }, radix: 8)
        put(String(repeating: "0", count: 6 - checksum.count) + checksum, at: 148)
        header[154] = 0
        header[155] = 0x20
        var data = Data(header)
        var body = [UInt8](repeating: 0, count: 512)
        for (index, byte) in content.utf8.enumerated() { body[index] = byte }
        data.append(contentsOf: body)
        data.append(contentsOf: [UInt8](repeating: 0, count: 1024))
        return data
    }
}
