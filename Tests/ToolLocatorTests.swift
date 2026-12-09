import Foundation
import Testing
@testable import Shiftwheel

struct ToolLocatorTests {
    private let fileManager = FileManager.default

    private func makeTempDirectory() throws -> URL {
        let url = fileManager.temporaryDirectory
            .appendingPathComponent("ShiftwheelTests-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @discardableResult
    private func makeFile(named name: String, in directory: URL, executable: Bool) throws -> URL {
        let url = directory.appendingPathComponent(name)
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: url)
        try fileManager.setAttributes([.posixPermissions: executable ? 0o755 : 0o644],
                                      ofItemAtPath: url.path(percentEncoded: false))
        return url
    }

    @Test func findsExecutableInSearchDirectory() throws {
        let directory = try makeTempDirectory()
        defer { try? fileManager.removeItem(at: directory) }
        let expected = try makeFile(named: "cwebp", in: directory, executable: true)

        let locator = ToolLocator(searchDirectories: [directory])
        #expect(locator.locate(.cwebp)?.standardizedFileURL == expected.standardizedFileURL)
    }

    @Test func ignoresNonExecutableFile() throws {
        let directory = try makeTempDirectory()
        defer { try? fileManager.removeItem(at: directory) }
        try makeFile(named: "pandoc", in: directory, executable: false)

        let locator = ToolLocator(searchDirectories: [directory])
        #expect(locator.locate(.pandoc) == nil)
    }

    @Test func ignoresDirectoryWithToolName() throws {
        let directory = try makeTempDirectory()
        defer { try? fileManager.removeItem(at: directory) }
        try fileManager.createDirectory(at: directory.appendingPathComponent("ffmpeg"), withIntermediateDirectories: false)

        let locator = ToolLocator(searchDirectories: [directory])
        #expect(locator.locate(.ffmpeg) == nil)
    }

    @Test func firstDirectoryWins() throws {
        let first = try makeTempDirectory()
        let second = try makeTempDirectory()
        defer {
            try? fileManager.removeItem(at: first)
            try? fileManager.removeItem(at: second)
        }
        let expected = try makeFile(named: "ffmpeg", in: first, executable: true)
        try makeFile(named: "ffmpeg", in: second, executable: true)

        let locator = ToolLocator(searchDirectories: [first, second])
        #expect(locator.locate(.ffmpeg)?.standardizedFileURL == expected.standardizedFileURL)
    }

    @Test func overrideTakesPrecedenceWhenValid() throws {
        let directory = try makeTempDirectory()
        let custom = try makeTempDirectory()
        defer {
            try? fileManager.removeItem(at: directory)
            try? fileManager.removeItem(at: custom)
        }
        try makeFile(named: "exiftool", in: directory, executable: true)
        let override = try makeFile(named: "my-exiftool", in: custom, executable: true)

        var locator = ToolLocator(searchDirectories: [directory])
        locator.overrides[.exiftool] = override
        #expect(locator.locate(.exiftool)?.standardizedFileURL == override.standardizedFileURL)

        locator.overrides[.exiftool] = custom.appendingPathComponent("missing")
        #expect(locator.locate(.exiftool)?.lastPathComponent == "exiftool")
    }

    @Test func rejectsPathLikeNames() {
        let locator = ToolLocator()
        #expect(locator.locate(executableNamed: "") == nil)
        #expect(locator.locate(executableNamed: "../bin/sh") == nil)
    }
}
