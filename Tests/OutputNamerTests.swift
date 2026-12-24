import Foundation
import Testing
@testable import Shiftwheel

struct OutputNamerTests {
    private func name(_ input: String, ext: String = "webp", taken: Set<String> = []) -> String {
        let folder = URL(fileURLWithPath: "/tmp/x", isDirectory: true)
        let url = OutputNamer.destination(for: folder.appendingPathComponent(input), extension: ext) { taken.contains($0.lastPathComponent) }
        return url.lastPathComponent
    }

    @Test func replacesExtensionNextToOriginal() {
        #expect(name("foto.png") == "foto.webp")
        let url = OutputNamer.destination(for: URL(fileURLWithPath: "/a/b/foto.png"), extension: "jpg") { _ in false }
        #expect(url.path == "/a/b/foto.jpg")
    }

    @Test func collisionsGetNumbers() {
        #expect(name("foto.png", taken: ["foto.webp"]) == "foto 2.webp")
        #expect(name("foto.png", taken: ["foto.webp", "foto 2.webp"]) == "foto 3.webp")
        // A gap is filled first.
        #expect(name("foto.png", taken: ["foto.webp", "foto 3.webp"]) == "foto 2.webp")
    }

    @Test func sameFormatDoesNotOverwriteOriginal() {
        #expect(name("foto.png", ext: "png", taken: ["foto.png"]) == "foto 2.png")
    }

    @Test func keepsDiacriticsAndSpaces() {
        #expect(name("Žluťoučký kůň (1).PNG") == "Žluťoučký kůň (1).webp")
        #expect(name("Žluťoučký kůň.png", taken: ["Žluťoučký kůň.webp"]) == "Žluťoučký kůň 2.webp")
    }

    @Test func fileWithoutExtension() {
        #expect(name("README") == "README.webp")
    }

    @Test func hiddenFilesStayHidden() {
        #expect(name(".hidden.png") == ".hidden.webp")
        #expect(name(".gitignore") == ".gitignore.webp")
    }

    @Test func multipleDotsOnlyReplaceLastExtension() {
        #expect(name("my.photo.v2.png") == "my.photo.v2.webp")
        #expect(name("archive.tar.gz", ext: "zip") == "archive.tar.zip")
    }

    @Test func extensionIsLowercased() {
        #expect(OutputNamer.candidateName(stem: "a", extension: "JPG", attempt: 1) == "a.jpg")
    }

    @Test func longNamesAreShortenedToLegalLength() {
        let stem = String(repeating: "ž", count: 200)
        for attempt in [1, 2, 12] {
            let candidate = OutputNamer.candidateName(stem: stem, extension: "webp", attempt: attempt)
            #expect(candidate.utf8.count <= OutputNamer.maxNameBytes)
            #expect(candidate.hasSuffix(".webp"))
        }
    }

    // MARK: - claim (touches the disk)

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("sw-namer-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test func claimCreatesFilesWithoutCollisions() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("foto.png")

        let first = try OutputNamer.claim(for: input, extension: "webp")
        let second = try OutputNamer.claim(for: input, extension: "webp")
        #expect(first.lastPathComponent == "foto.webp")
        #expect(second.lastPathComponent == "foto 2.webp")
        #expect(FileManager.default.fileExists(atPath: first.path))
        PartialOutputs.shared.complete(first)
        PartialOutputs.shared.discard(second)
        #expect(!FileManager.default.fileExists(atPath: second.path))
        #expect(FileManager.default.fileExists(atPath: first.path))
    }

    @Test func claimNeverTouchesExistingFiles() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let existing = folder.appendingPathComponent("foto.webp")
        try Data("original".utf8).write(to: existing)

        let claimed = try OutputNamer.claim(for: folder.appendingPathComponent("foto.png"), extension: "webp")
        #expect(claimed.lastPathComponent == "foto 2.webp")
        #expect(try Data(contentsOf: existing) == Data("original".utf8))
        PartialOutputs.shared.discard(claimed)
    }

    @Test func claimInReadOnlyFolderThrows() throws {
        let folder = try temporaryFolder()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
            try? FileManager.default.removeItem(at: folder)
        }
        #expect(throws: JobError.cannotWrite) {
            try OutputNamer.claim(for: folder.appendingPathComponent("foto.png"), extension: "webp")
        }
    }

    @Test func resolverAsksWhereToSaveWhenFolderIsReadOnly() async throws {
        let readOnly = try temporaryFolder()
        let elsewhere = try temporaryFolder()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: readOnly.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: readOnly.path)
            try? FileManager.default.removeItem(at: readOnly)
            try? FileManager.default.removeItem(at: elsewhere)
        }
        let resolver = OutputFolderResolver { _ in elsewhere }
        let first = try await resolver.claim(for: readOnly.appendingPathComponent("a.png"), extension: "jpg")
        let second = try await resolver.claim(for: readOnly.appendingPathComponent("b.png"), extension: "jpg")
        #expect(first.deletingLastPathComponent().standardizedFileURL == elsewhere.standardizedFileURL)
        #expect(second.deletingLastPathComponent().standardizedFileURL == elsewhere.standardizedFileURL)
        PartialOutputs.shared.discard(first)
        PartialOutputs.shared.discard(second)
    }

    @Test func resolverReportsCancellationWhenUserDeclines() async throws {
        let readOnly = try temporaryFolder()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: readOnly.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: readOnly.path)
            try? FileManager.default.removeItem(at: readOnly)
        }
        let resolver = OutputFolderResolver { _ in nil }
        await #expect(throws: JobError.cancelled) {
            try await resolver.claim(for: readOnly.appendingPathComponent("a.png"), extension: "jpg")
        }
    }

    @Test(arguments: [
        ("0x0.jpg.webp", "0x0"), ("foto.JPEG.png", "foto"), ("zápis.md.html", "zápis"), ("klip.mov.mp4", "klip"),
        ("verze 1.2.png", "verze 1.2"), ("smlouva.final.docx", "smlouva.final"), (".jpg.png", ".jpg"), ("foto.png", "foto"),
    ])
    func leftOverExtensionIsDropped(name: String, stem: String) {
        #expect(OutputNamer.outputStem(for: URL(fileURLWithPath: "/tmp/\(name)")) == stem)
    }
}
