import AppKit
import Foundation
import Testing
@testable import Shiftwheel

/// A scratch folder that is removed afterwards. Permissions are restored first so read-only tests can clean up.
private struct Sandbox {
    let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("shiftwheel-actions-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    func folder(_ name: String) throws -> URL {
        let url = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @discardableResult
    func file(_ name: String, in folder: URL? = nil, contents: String = "obsah") throws -> URL {
        let url = (folder ?? root).appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: url)
        return url
    }

    func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }

    func text(_ url: URL) throws -> String {
        String(decoding: try Data(contentsOf: url), as: UTF8.self)
    }

    func names(in folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)).sorted()
    }

    func cleanUp() {
        let fileManager = FileManager.default
        let enumerator = fileManager.enumerator(atPath: root.path(percentEncoded: false))
        while let relative = enumerator?.nextObject() as? String {
            let path = root.appendingPathComponent(relative).path(percentEncoded: false)
            try? fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
        }
        try? fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path(percentEncoded: false))
        try? fileManager.removeItem(at: root)
    }
}

/// Lets a `@Sendable` closure report back to the test.
private final class SendableFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false

    var value: Bool { lock.withLock { flag } }
    func set(_ newValue: Bool) { lock.withLock { flag = newValue } }
}

private final class SendableLines: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String] = []

    var lines: [String] { lock.withLock { stored } }
    func add(_ line: String) { lock.withLock { stored.append(line) } }
}

// MARK: - Naming

struct TransferNamingTests {
    @Test(arguments: [
        ("foto.jpg", false, "foto", "jpg"),
        ("IMG_0001.JPG", false, "IMG_0001", "JPG"),
        ("archiv.tar.gz", false, "archiv", "tar.gz"),
        ("Archiv.TAR.GZ", false, "Archiv", "TAR.GZ"),
        (".gitignore", false, ".gitignore", ""),
        ("README", false, "README", ""),
        ("Zpráva č. 5.docx", false, "Zpráva č. 5", "docx"),
        ("v1.2", true, "v1.2", ""),
        ("Fotky 2024", true, "Fotky 2024", ""),
        ("a. b", false, "a. b", ""),
    ])
    func splitsNames(name: String, isPlainFolder: Bool, stem: String, ext: String) {
        let parts = FileTransfer.nameParts(of: name, isPlainFolder: isPlainFolder)
        #expect(parts.stem == stem)
        #expect(parts.extension == ext)
    }

    @Test func collisionKeepsExtensionCaseAndNeverOverwrites() throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let folder = try sandbox.folder("cil")
        try sandbox.file("IMG.JPG", in: folder, contents: "stary")

        let first = try OutputNamer.claim(stem: "IMG", extension: "JPG", in: folder, keepsExtensionCase: true)
        let second = try OutputNamer.claim(stem: "IMG", extension: "JPG", in: folder, keepsExtensionCase: true)

        #expect(first.lastPathComponent == "IMG 2.JPG")
        #expect(second.lastPathComponent == "IMG 3.JPG")
        #expect(try sandbox.text(folder.appendingPathComponent("IMG.JPG")) == "stary")
        PartialOutputs.shared.discard(first)
        PartialOutputs.shared.discard(second)
    }

    @Test func conversionNamesStillLowercaseTheExtension() {
        #expect(OutputNamer.candidateName(stem: "foto", extension: "JPG", attempt: 1) == "foto.jpg")
        #expect(OutputNamer.candidateName(stem: "foto", extension: "JPG", attempt: 2, keepsExtensionCase: true) == "foto 2.JPG")
    }
}

// MARK: - Recent destinations

struct RecentDestinationsTests {
    private func store() throws -> (RecentDestinations, UserDefaults, String) {
        let suite = "shiftwheel-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        return (RecentDestinations(defaults: defaults), defaults, suite)
    }

    @Test func newestFirstWithoutDuplicates() throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let (recents, defaults, suite) = try store()
        defer { defaults.removePersistentDomain(forName: suite) }
        let a = try sandbox.folder("a"), b = try sandbox.folder("b"), c = try sandbox.folder("c")

        [a, b, c, a].forEach(recents.record)

        #expect(recents.folders().map(\.lastPathComponent) == ["a", "c", "b"])
    }

    @Test func keepsOnlyTheLastSix() throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let (recents, defaults, suite) = try store()
        defer { defaults.removePersistentDomain(forName: suite) }
        let folders = try (1...9).map { try sandbox.folder("f\($0)") }

        folders.forEach(recents.record)

        #expect(RecentDestinations.limit == 6)
        #expect(recents.folders().map(\.lastPathComponent) == ["f9", "f8", "f7", "f6", "f5", "f4"])
    }

    @Test func skipsFoldersThatNoLongerExistAndFiles() throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let (recents, defaults, suite) = try store()
        defer { defaults.removePersistentDomain(forName: suite) }
        let kept = try sandbox.folder("kept")
        let gone = try sandbox.folder("gone")
        let notAFolder = try sandbox.file("soubor.txt")
        [kept, gone, notAFolder].forEach(recents.record)
        try FileManager.default.removeItem(at: gone)

        #expect(recents.folders().map(\.lastPathComponent) == ["kept"])
    }

    @Test func clearForgetsEverything() throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let (recents, defaults, suite) = try store()
        defer { defaults.removePersistentDomain(forName: suite) }
        recents.record(try sandbox.folder("a"))
        recents.clear()
        #expect(recents.folders().isEmpty)
    }

    @Test func trailingSlashIsTheSameFolder() throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let (recents, defaults, suite) = try store()
        defer { defaults.removePersistentDomain(forName: suite) }
        let folder = try sandbox.folder("a")
        recents.record(folder)
        recents.record(URL(fileURLWithPath: folder.path(percentEncoded: false) + "/"))
        #expect(recents.folders().count == 1)
    }

    @Test func menuTitlesAddTheParentOnlyWhenNamesClash() {
        let folders = [
            URL(fileURLWithPath: "/tmp/Dovolená/Fotky", isDirectory: true),
            URL(fileURLWithPath: "/tmp/Práce/Fotky", isDirectory: true),
            URL(fileURLWithPath: "/tmp/Plocha", isDirectory: true),
        ]
        let titles = RecentDestinations.menuTitles(for: folders) { $0.lastPathComponent }
        #expect(titles == ["Fotky – Dovolená", "Fotky – Práce", "Plocha"])
    }

    @Test func usualFoldersAreNotRepeatedAfterTheRecentOnes() {
        let desktop = URL(fileURLWithPath: "/tmp/Plocha", isDirectory: true)
        let documents = URL(fileURLWithPath: "/tmp/Dokumenty", isDirectory: true)
        let recentDesktop = URL(fileURLWithPath: "/tmp/Plocha/", isDirectory: true)
        let rest = RecentDestinations.suggestions([desktop, documents], excluding: [recentDesktop])
        #expect(rest == [documents])
    }
}

// MARK: - Terminal

struct TerminalPathTests {
    @Test func folderOpensItselfAndFileOpensItsParent() throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let folder = try sandbox.folder("Projekt")
        let file = try sandbox.file("a.txt", in: try sandbox.folder("Jinde"))

        let result = TerminalAction.folders(for: [folder, file])

        #expect(result.map(\.lastPathComponent) == ["Projekt", "Jinde"])
    }

    @Test func filesInTheSameFolderOpenItOnce() throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let one = try sandbox.file("a.txt"), two = try sandbox.file("b.txt")
        let folder = try sandbox.folder("Podsložka")

        let result = TerminalAction.folders(for: [one, two, folder])

        #expect(result.map(\.lastPathComponent) == [sandbox.root.lastPathComponent, "Podsložka"])
    }

    @Test func bundleCountsAsFileAndOpensItsParent() throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let app = try sandbox.folder("Hra.app")
        // A bundle is a directory the check reports as „not browsable“.
        let result = TerminalAction.folders(for: [app]) { _ in false }
        #expect(result.map(\.lastPathComponent) == [sandbox.root.lastPathComponent])
    }

    @Test func linkToFolderCountsAsFolder() throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let real = try sandbox.folder("Skutečná")
        let link = sandbox.root.appendingPathComponent("Odkaz")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)

        #expect(TerminalAction.isBrowsableFolder(link))
        #expect(TerminalAction.folders(for: [link]).map(\.lastPathComponent) == ["Odkaz"])
    }

    @Test func plainFileIsNotAFolder() throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        #expect(!TerminalAction.isBrowsableFolder(try sandbox.file("a.txt")))
        #expect(!TerminalAction.isBrowsableFolder(sandbox.root.appendingPathComponent("neexistuje")))
        #expect(TerminalAction.isBrowsableFolder(sandbox.root))
    }

    @Test func diacriticsAndSpacesSurvive() throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let file = try sandbox.file("Zpráva.txt", in: try sandbox.folder("Můj projekt"))
        #expect(TerminalAction.folders(for: [file]).map(\.lastPathComponent) == ["Můj projekt"])
    }
}

// MARK: - Copy and move

struct FileTransferTests {
    @Test func copyKeepsTheOriginalAndNeverOverwrites() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let source = try sandbox.file("Zpráva.txt", in: try sandbox.folder("zdroj"), contents: "nový")
        let target = try sandbox.folder("cil")
        try sandbox.file("Zpráva.txt", in: target, contents: "starý")

        let outcome = try await FileTransfer.perform(.copy, item: source, into: target)

        #expect(outcome == .transferred(target.appendingPathComponent("Zpráva 2.txt")))
        #expect(try sandbox.text(source) == "nový")
        #expect(try sandbox.text(target.appendingPathComponent("Zpráva.txt")) == "starý")
        #expect(try sandbox.text(target.appendingPathComponent("Zpráva 2.txt")) == "nový")
    }

    @Test func copyIntoTheSameFolderMakesANumberedDuplicate() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let source = try sandbox.file("a.txt")

        _ = try await FileTransfer.perform(.copy, item: source, into: sandbox.root)

        #expect(try sandbox.names(in: sandbox.root) == ["a 2.txt", "a.txt"])
    }

    @Test func moveRemovesTheOriginalOnlyAfterTheCopy() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let source = try sandbox.file("a.txt", in: try sandbox.folder("zdroj"), contents: "data")
        let target = try sandbox.folder("cil")
        // The copier sees the original still in place – the removal comes strictly afterwards.
        let sawOriginal = SendableFlag()
        let copier: FileTransfer.Copier = { from, to, kind in
            sawOriginal.set(FileManager.default.fileExists(atPath: from.path(percentEncoded: false)))
            try await FileTransfer.copyContents(of: from, to: to, kind: kind)
        }

        let outcome = try await FileTransfer.perform(.move, item: source, into: target, copier: copier)

        #expect(sawOriginal.value)
        #expect(outcome == .transferred(target.appendingPathComponent("a.txt")))
        #expect(!sandbox.exists(source))
        #expect(try sandbox.text(target.appendingPathComponent("a.txt")) == "data")
    }

    @Test func failedCopyLeavesTheOriginalAndNoPartialFile() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let source = try sandbox.file("a.txt", in: try sandbox.folder("zdroj"))
        let target = try sandbox.folder("cil")
        let copier: FileTransfer.Copier = { _, _, _ in throw JobError.diskFull }

        await #expect(throws: JobError.diskFull) {
            try await FileTransfer.perform(.move, item: source, into: target, copier: copier)
        }

        #expect(sandbox.exists(source))
        #expect(try sandbox.names(in: target).isEmpty)
    }

    @Test func cancelledCopyLeavesTheOriginalAndNoPartialFile() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let source = try sandbox.file("a.txt", in: try sandbox.folder("zdroj"))
        let target = try sandbox.folder("cil")
        let copier: FileTransfer.Copier = { _, _, _ in throw CancellationError() }

        await #expect(throws: CancellationError.self) {
            try await FileTransfer.perform(.move, item: source, into: target, copier: copier)
        }

        #expect(sandbox.exists(source))
        #expect(try sandbox.names(in: target).isEmpty)
    }

    @Test func incompleteCopyKeepsTheOriginalOfAMove() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let source = try sandbox.folder("Projekt")
        try sandbox.file("a.txt", in: source)
        try sandbox.file("b.txt", in: source)
        let target = try sandbox.folder("cil")
        // Copies the folder, but loses one file on the way.
        let copier: FileTransfer.Copier = { from, to, kind in
            try await FileTransfer.copyContents(of: from, to: to, kind: kind)
            try FileManager.default.removeItem(at: to.appendingPathComponent("b.txt"))
        }

        await #expect(throws: JobError.copyIncomplete) {
            try await FileTransfer.perform(.move, item: source, into: target, copier: copier)
        }

        #expect(try sandbox.names(in: source) == ["a.txt", "b.txt"])
        #expect(try sandbox.names(in: target).isEmpty)
    }

    @Test func truncatedCopyKeepsTheOriginalOfAMove() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let source = try sandbox.file("velky.bin", in: try sandbox.folder("zdroj"), contents: "0123456789")
        let target = try sandbox.folder("cil")
        let copier: FileTransfer.Copier = { _, to, _ in try Data("0123".utf8).write(to: to) }

        await #expect(throws: JobError.copyIncomplete) {
            try await FileTransfer.perform(.move, item: source, into: target, copier: copier)
        }

        #expect(try sandbox.text(source) == "0123456789")
        #expect(try sandbox.names(in: target).isEmpty)
    }

    @Test func originalChangedDuringTheCopyIsKept() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let source = try sandbox.file("stahuje-se.bin", in: try sandbox.folder("zdroj"), contents: "část")
        let target = try sandbox.folder("cil")
        let copier: FileTransfer.Copier = { from, to, kind in
            try await FileTransfer.copyContents(of: from, to: to, kind: kind)
            let handle = try FileHandle(forWritingTo: from)
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(" a další".utf8))
            try handle.close()
        }

        await #expect(throws: JobError.copyIncomplete) {
            try await FileTransfer.perform(.move, item: source, into: target, copier: copier)
        }

        #expect(try sandbox.text(source) == "část a další")
        #expect(try sandbox.names(in: target).isEmpty)
    }

    @Test func copyDoesNotCareAboutChangesToTheOriginal() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let source = try sandbox.file("a.txt", in: try sandbox.folder("zdroj"))
        let target = try sandbox.folder("cil")
        let copier: FileTransfer.Copier = { from, to, kind in
            try await FileTransfer.copyContents(of: from, to: to, kind: kind)
            try Data("jiné".utf8).write(to: from)
        }

        _ = try await FileTransfer.perform(.copy, item: source, into: target, copier: copier)

        #expect(sandbox.exists(target.appendingPathComponent("a.txt")))
        #expect(sandbox.exists(source))
    }

    @Test func movingIntoTheFolderItIsAlreadyInChangesNothing() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let source = try sandbox.file("a.txt", contents: "data")

        let outcome = try await FileTransfer.perform(.move, item: source, into: sandbox.root)

        #expect(outcome == .alreadyThere)
        #expect(try sandbox.names(in: sandbox.root) == ["a.txt"])
    }

    @Test func folderCannotGoIntoItselfOrItsSubfolder() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let folder = try sandbox.folder("Projekt")
        let inner = try sandbox.folder("Projekt/vnitřní")
        try sandbox.file("a.txt", in: folder)

        for mode in [FileTransfer.Mode.copy, .move] {
            for target in [folder, inner] {
                await #expect(throws: JobError.self) {
                    try await FileTransfer.perform(mode, item: folder, into: target)
                }
            }
        }

        #expect(try sandbox.names(in: folder) == ["a.txt", "vnitřní"])
        #expect(try sandbox.names(in: inner).isEmpty)
    }

    @Test func missingDestinationIsReportedAndNothingChanges() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let source = try sandbox.file("a.txt")
        let gone = sandbox.root.appendingPathComponent("zmizela", isDirectory: true)

        await #expect(throws: JobError.destinationMissing) {
            try await FileTransfer.perform(.move, item: source, into: gone)
        }

        #expect(sandbox.exists(source))
    }

    @Test func destinationThatIsAFileIsRejected() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let source = try sandbox.file("a.txt")
        let notAFolder = try sandbox.file("b.txt")

        await #expect(throws: JobError.destinationMissing) {
            try await FileTransfer.perform(.copy, item: source, into: notAFolder)
        }
    }

    @Test func missingSourceIsReported() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let target = try sandbox.folder("cil")

        await #expect(throws: JobError.inputMissing) {
            try await FileTransfer.perform(.move, item: sandbox.root.appendingPathComponent("nic.txt"), into: target)
        }
    }

    @Test func readOnlyDestinationFailsWithoutTouchingTheOriginal() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let source = try sandbox.file("a.txt", in: try sandbox.folder("zdroj"))
        let target = try sandbox.folder("cil")
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: target.path(percentEncoded: false))

        await #expect(throws: JobError.cannotWrite) {
            try await FileTransfer.perform(.move, item: source, into: target)
        }

        #expect(sandbox.exists(source))
    }

    @Test func originalThatCannotBeRemovedKeepsTheFinishedCopy() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let sourceFolder = try sandbox.folder("zdroj")
        let source = try sandbox.file("a.txt", in: sourceFolder, contents: "data")
        let target = try sandbox.folder("cil")
        // A read-only folder: the file can be read and copied, but not deleted.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: sourceFolder.path(percentEncoded: false))

        await #expect(throws: JobError.originalNotRemoved) {
            try await FileTransfer.perform(.move, item: source, into: target)
        }

        #expect(try sandbox.text(source) == "data")
        #expect(try sandbox.text(target.appendingPathComponent("a.txt")) == "data")
    }

    @Test func folderCopyKeepsEverythingIncludingHiddenFilesAndLinks() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let source = try sandbox.folder("Projekt")
        try sandbox.file("a.txt", in: source, contents: "A")
        try sandbox.file(".skryty", in: source, contents: "S")
        try sandbox.file("hlubší/b.txt", in: source, contents: "B")
        try FileManager.default.createSymbolicLink(
            atPath: source.appendingPathComponent("odkaz").path(percentEncoded: false), withDestinationPath: "a.txt"
        )
        let target = try sandbox.folder("cil")

        let outcome = try await FileTransfer.perform(.move, item: source, into: target)

        let copy = target.appendingPathComponent("Projekt")
        guard case .transferred(let result) = outcome else {
            Issue.record("Expected a transfer, got \(outcome)")
            return
        }
        // Foundation spells an existing folder with a trailing slash.
        #expect(RecentDestinations.normalizedPath(result) == RecentDestinations.normalizedPath(copy))
        #expect(try sandbox.names(in: copy) == [".skryty", "a.txt", "hlubší", "odkaz"])
        #expect(try sandbox.text(copy.appendingPathComponent("hlubší/b.txt")) == "B")
        let linkTarget = try FileManager.default.destinationOfSymbolicLink(atPath: copy.appendingPathComponent("odkaz").path(percentEncoded: false))
        #expect(linkTarget == "a.txt")
        #expect(!sandbox.exists(source))
    }

    @Test func folderWithDotInItsNameGetsTheNumberAtTheEnd() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let source = try sandbox.folder("v1.2")
        try sandbox.file("a.txt", in: source)
        let target = try sandbox.folder("cil")
        _ = try sandbox.folder("cil/v1.2")

        _ = try await FileTransfer.perform(.copy, item: source, into: target)

        #expect(try sandbox.names(in: target) == ["v1.2", "v1.2 2"])
    }

    @Test func symlinkIsMovedAsALinkNotAsItsTarget() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let real = try sandbox.file("skutečný.txt", in: try sandbox.folder("zdroj"), contents: "data")
        let link = sandbox.root.appendingPathComponent("zdroj/odkaz.txt")
        try FileManager.default.createSymbolicLink(atPath: link.path(percentEncoded: false), withDestinationPath: real.path(percentEncoded: false))
        let target = try sandbox.folder("cil")

        _ = try await FileTransfer.perform(.move, item: link, into: target)

        let moved = target.appendingPathComponent("odkaz.txt")
        let linkTarget = try FileManager.default.destinationOfSymbolicLink(atPath: moved.path(percentEncoded: false))
        #expect(linkTarget == real.path(percentEncoded: false))
        // The file the link pointed to is untouched.
        #expect(try sandbox.text(real) == "data")
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: link.path(percentEncoded: false))) == nil)
    }

    @Test func filesWithDiacriticsAndSpacesArePreserved() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let source = try sandbox.file("Žluťoučký kůň (verze 2).PDF", in: try sandbox.folder("zdroj"), contents: "pdf")
        let target = try sandbox.folder("cil")

        _ = try await FileTransfer.perform(.copy, item: source, into: target)
        _ = try await FileTransfer.perform(.copy, item: source, into: target)

        #expect(try sandbox.names(in: target) == ["Žluťoučký kůň (verze 2) 2.PDF", "Žluťoučký kůň (verze 2).PDF"])
    }

    @Test func fileMetadataSurvivesTheCopy() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let source = try sandbox.file("a.txt", in: try sandbox.folder("zdroj"))
        let value = Array("červená".utf8)
        #expect(setxattr(source.path(percentEncoded: false), "com.shiftwheel.test", value, value.count, 0, 0) == 0)
        let target = try sandbox.folder("cil")

        _ = try await FileTransfer.perform(.copy, item: source, into: target)

        let copy = target.appendingPathComponent("a.txt").path(percentEncoded: false)
        #expect(getxattr(copy, "com.shiftwheel.test", nil, 0, 0, 0) == value.count)
    }

    // MARK: Protection

    @Test func volumesAndTheHomeFolderAreProtectedFromMoves() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        #expect(FileTransfer.isProtected(URL(fileURLWithPath: "/")))
        #expect(FileTransfer.isProtected(home))
        #expect(FileTransfer.isProtected(home.deletingLastPathComponent()))
        #expect(!FileTransfer.isProtected(home.appendingPathComponent("Documents")))
    }

    @Test func protectionFollowsTheGivenHome() throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let home = try sandbox.folder("domov/uživatel")
        let desktop = try sandbox.folder("domov/uživatel/Plocha")
        #expect(FileTransfer.isProtected(sandbox.root.appendingPathComponent("domov"), home: home))
        #expect(FileTransfer.isProtected(home, home: home))
        #expect(!FileTransfer.isProtected(desktop, home: home))
    }

    @Test func destinationInsideDetectsLookAlikes() throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let folder = try sandbox.folder("Projekt")
        let sibling = try sandbox.folder("Projekt 2")
        let inner = try sandbox.folder("Projekt/a/b")
        #expect(FileTransfer.isSame(inner, orInside: folder))
        #expect(FileTransfer.isSame(folder, orInside: folder))
        #expect(!FileTransfer.isSame(sibling, orInside: folder))
    }
}

// MARK: - Operation, wheel page, HUD text, pinned window

struct TransferOperationTests {
    private func context(notes: SendableLines) -> JobContext {
        JobContext(
            resolver: OutputFolderResolver { _ in nil }, tools: ToolLocator(), imageOptions: .init(), mediaOptions: .init(),
            reportProgress: { _ in }, reportNote: { notes.add($0) }
        )
    }

    @Test func copyReportsTheDestinationAndReturnsTheNewFile() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let source = try sandbox.file("a.txt")
        let target = try sandbox.folder("Fotky")
        let notes = SendableLines()

        let outputs = try await TransferOperation(mode: .copy, destination: target)
            .perform(inputs: [source], context: context(notes: notes))

        #expect(outputs == [target.appendingPathComponent("a.txt")])
        #expect(notes.lines == ["Zkopírováno do „Fotky“"])
    }

    @Test func moveIntoTheSameFolderSaysSoAndCreatesNothing() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.cleanUp() }
        let source = try sandbox.file("a.txt")
        let notes = SendableLines()

        let outputs = try await TransferOperation(mode: .move, destination: sandbox.root)
            .perform(inputs: [source], context: context(notes: notes))

        #expect(outputs.isEmpty)
        #expect(notes.lines.count == 1)
        #expect(notes.lines.first?.hasPrefix("Už je ve složce") == true)
    }

    @Test func labelsAndFlags() {
        let copy = TransferOperation(mode: .copy, destination: URL(fileURLWithPath: "/tmp"))
        let move = TransferOperation(mode: .move, destination: URL(fileURLWithPath: "/tmp"))
        #expect(copy.page == .actions && move.page == .actions)
        #expect(!copy.savesNextToOriginals)
        #expect(copy.progressTitle == "Kopíruju" && move.progressTitle == "Přesouvám")
        #expect(copy.id != move.id)
    }
}

struct ActionsPageTests {
    @Test func everyPetalOnAkceIsRealNow() throws {
        let akce = try #require(WheelCatalog.placeholderPages.first { $0.kind == .actions })
        #expect(akce.segments.count == 6)
        #expect(!akce.segments.contains { $0.action == .placeholder })
        let fileActions = akce.segments.compactMap { segment -> FileAction? in
            if case .file(let action) = segment.action { action } else { nil }
        }
        #expect(Set(fileActions) == Set(FileAction.allCases))
        #expect(akce.segments.contains { $0.action == .copyPath })
    }

    @Test func akceIsOfferedForAnyKindOfItem() {
        let nothingInstalled = ToolAvailability(tools: [])
        for kind in [FileKind.other, .folder, .image(.png), .video(nil), .archive(.zip)] {
            let pages = WheelCatalog.pages(forKinds: [kind], availability: nothingInstalled)
            #expect(pages.last?.kind == .actions)
            #expect(pages.last?.segments.count == 6)
        }
    }

    @Test func hintsAreCzechAndUnique() {
        let hints = FileAction.allCases.map(\.hint)
        #expect(Set(hints).count == hints.count)
        #expect(FileAction.copyTo.hint == "Kopírovat do…")
        #expect(FileAction.terminal.hint == "Otevřít v Terminálu")
    }

    @Test func petalIDsAreStable() {
        #expect(FileAction.allCases.map(\.rawValue) == ["airdrop", "pin", "copy-to", "move-to", "terminal"])
        #expect(WheelCatalog.action(forActionID: "copy-to") == .file(.copyTo))
        #expect(WheelCatalog.action(forActionID: WheelAction.copyPathID) == .copyPath)
        #expect(WheelCatalog.action(forActionID: "PNG") == .placeholder)
    }
}

@MainActor
struct TransferFeedbackTests {
    private let file = URL(fileURLWithPath: "/tmp/a.txt")

    @Test func resultsOfACopyAreNotSaidToBeNextToTheOriginals() {
        let detail = JobCenter.successDetail(
            outputs: [file, file, file], notes: ["Zkopírováno do „Plocha“"], nextToOriginals: false
        )
        #expect(detail == "3 soubory · Zkopírováno do „Plocha“")
    }

    @Test func eachNoteIsSaidOnce() {
        let detail = JobCenter.successDetail(
            outputs: [file, file], notes: ["Přesunuto do „X“", "Přesunuto do „X“"], nextToOriginals: false
        )
        #expect(detail == "2 soubory · Přesunuto do „X“")
    }

    @Test func conversionsKeepTheirWording() {
        #expect(JobCenter.successDetail(outputs: [file, file], notes: []).contains("vedle originálů"))
    }
}

struct PinnedPanelGeometryTests {
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)

    @Test func windowGrowsWithTheNumberOfFilesUpToAPoint() {
        let two = PinnedPanelGeometry.size(itemCount: 2)
        let five = PinnedPanelGeometry.size(itemCount: PinnedPanelGeometry.maxVisibleRows)
        let many = PinnedPanelGeometry.size(itemCount: 40)
        #expect(five.height > two.height)
        #expect(many == five)
        #expect(two.width == PinnedPanelGeometry.width)
    }

    @Test func staysBesideTheCursorWhenThereIsRoom() {
        let size = PinnedPanelGeometry.size(itemCount: 1)
        let frame = PinnedPanelGeometry.frame(size: size, near: CGPoint(x: 600, y: 600), alreadyPinned: 0, within: screen)
        #expect(frame.minX > 600)
        #expect(frame.maxY < 600)
        #expect(screen.contains(frame))
    }

    @Test(arguments: [CGPoint(x: 0, y: 0), CGPoint(x: 1440, y: 900), CGPoint(x: 1440, y: 0), CGPoint(x: 0, y: 900)])
    func alwaysFullyOnTheScreen(cursor: CGPoint) {
        for count in [1, 4, 40] {
            let size = PinnedPanelGeometry.size(itemCount: count)
            let frame = PinnedPanelGeometry.frame(size: size, near: cursor, alreadyPinned: 3, within: screen)
            #expect(screen.contains(frame))
        }
    }

    @Test func nextWindowsAreOffsetSoTheyDoNotHideEachOther() {
        let size = PinnedPanelGeometry.size(itemCount: 1)
        let first = PinnedPanelGeometry.frame(size: size, near: CGPoint(x: 400, y: 600), alreadyPinned: 0, within: screen)
        let second = PinnedPanelGeometry.frame(size: size, near: CGPoint(x: 400, y: 600), alreadyPinned: 1, within: screen)
        #expect(first.origin != second.origin)
    }

    @Test func worksOnASecondScreenWithNegativeCoordinates() {
        let left = CGRect(x: -1920, y: 100, width: 1920, height: 1080)
        let size = PinnedPanelGeometry.size(itemCount: 2)
        let frame = PinnedPanelGeometry.frame(size: size, near: CGPoint(x: -1900, y: 120), alreadyPinned: 0, within: left)
        #expect(left.contains(frame))
    }
}
