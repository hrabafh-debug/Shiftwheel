import Foundation

/// ZIP / TAR / TAR.GZ / GZ with the tools macOS ships: `bsdtar` (libarchive: also reads 7z, RAR, bz2, xz) and `gzip`.
enum ArchiveEngine {
    private static let bsdtar = URL(fileURLWithPath: "/usr/bin/bsdtar")
    private static let gzip = URL(fileURLWithPath: "/usr/bin/gzip")

    // MARK: - Create

    /// Packs `inputs` into `destination` (a file the caller has claimed). Several inputs share one archive root;
    /// equal file names from different folders are told apart („a.txt“, „a 2.txt“).
    static func create(_ inputs: [URL], as target: ArchiveTarget, destination: URL) async throws {
        try Task.checkCancellation()
        guard !inputs.isEmpty else { return }
        for input in inputs {
            let path = input.path(percentEncoded: false)
            guard FileManager.default.fileExists(atPath: path) else { throw JobError.inputMissing }
            guard FileManager.default.isReadableFile(atPath: path) else { throw JobError.unreadable }
        }

        if target == .gz {
            guard inputs.count == 1, let input = inputs.first else { throw JobError.notAFile }
            var isDirectory: ObjCBool = false
            FileManager.default.fileExists(atPath: input.path(percentEncoded: false), isDirectory: &isDirectory)
            guard !isDirectory.boolValue else { throw JobError.notAFile }
            let result = try await ProcessRunner.run(
                executable: gzip, arguments: ["-c", "--", input.path(percentEncoded: false)], outputFile: destination
            )
            guard result.status == 0 else { throw failure(tool: "gzip", stderr: result.stderrTail) }
            return
        }

        let workspace = try TemporaryWorkspace.make()
        defer { workspace.cleanup() }
        let plan = try layout(for: inputs, workspace: workspace)
        let arguments = tarArguments(target: target, destination: destination, directory: plan.directory, names: plan.names)
        let result = try await ProcessRunner.run(executable: bsdtar, arguments: arguments)
        guard result.status == 0 else { throw failure(tool: "bsdtar", stderr: result.stderrTail) }
    }

    /// Where bsdtar should run (`-C`) and which entries it packs. One input: its own folder. Several: a staging
    /// folder of symlinks with unique names (followed by `-H`), so nothing is copied.
    private static func layout(for inputs: [URL], workspace: TemporaryWorkspace) throws -> (directory: URL, names: [String]) {
        if inputs.count == 1, let input = inputs.first {
            return (input.deletingLastPathComponent(), [input.lastPathComponent])
        }
        let staging = try workspace.subdirectory("staging")
        let names = uniqueEntryNames(for: inputs.map(\.lastPathComponent))
        for (input, name) in zip(inputs, names) {
            try FileManager.default.createSymbolicLink(at: staging.appendingPathComponent(name), withDestinationURL: input)
        }
        return (staging, names)
    }

    /// Keeps names as they are and numbers repeats: `a.txt`, `a 2.txt`, `a 3.txt`.
    static func uniqueEntryNames(for names: [String]) -> [String] {
        var used = Set<String>()
        return names.map { name in
            var candidate = name
            var attempt = 1
            while used.contains(candidate.lowercased()) {
                attempt += 1
                let url = URL(fileURLWithPath: name)
                let ext = url.pathExtension
                let stem = ext.isEmpty ? name : String(name.dropLast(ext.count + 1))
                candidate = ext.isEmpty ? "\(stem) \(attempt)" : "\(stem) \(attempt).\(ext)"
            }
            used.insert(candidate.lowercased())
            return candidate
        }
    }

    /// `bsdtar -c` command line. `--no-mac-metadata` keeps `._` files out of the archive; `-H` follows the
    /// command-line symlinks only (the staging links), never symlinks inside folders.
    static func tarArguments(target: ArchiveTarget, destination: URL, directory: URL, names: [String]) -> [String] {
        var arguments = ["-c", "-H", "--no-mac-metadata", "-f", destination.path(percentEncoded: false)]
        switch target {
        case .zip: arguments += ["--format", "zip"]
        case .tarGz: arguments.append("-z")
        case .tar, .gz: break
        }
        arguments += ["-C", directory.path(percentEncoded: false)]
        // A name starting with „-“ would be taken for an option.
        return arguments + names.map { $0.hasPrefix("-") ? "./" + $0 : $0 }
    }

    // MARK: - Extract

    /// Extracts into `folder` (empty, created by the caller). A single top-level folder inside the archive is not
    /// nested a second time (`foo.zip` holding `foo/…` gives `foo/…`, not `foo/foo/…`).
    static func extract(_ archive: URL, into folder: URL) async throws {
        try Task.checkCancellation()
        let path = archive.path(percentEncoded: false)
        guard FileManager.default.fileExists(atPath: path) else { throw JobError.inputMissing }
        guard FileManager.default.isReadableFile(atPath: path) else { throw JobError.unreadable }

        // bsdtar already refuses „..“ and absolute paths on extraction; looking at the list first gives a clear error.
        let entries = try await list(archive)
        if entries.contains(where: isUnsafe) { throw JobError.unsafeArchive }

        let staging = folder.appendingPathComponent(".shiftwheel-extract-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false)
        let result = try await ProcessRunner.run(
            executable: bsdtar, arguments: ["-x", "-f", path, "-C", staging.path(percentEncoded: false)]
        )
        guard result.status == 0 else { throw extractionFailure(stderr: result.stderrTail) }
        try Task.checkCancellation()
        try flatten(staging, into: folder)
    }

    /// Single-file gzip: `foo.txt.gz` → `foo.txt`.
    static func gunzip(_ archive: URL, to destination: URL) async throws {
        try Task.checkCancellation()
        let path = archive.path(percentEncoded: false)
        guard FileManager.default.fileExists(atPath: path) else { throw JobError.inputMissing }
        let result = try await ProcessRunner.run(executable: gzip, arguments: ["-d", "-c", "--", path], outputFile: destination)
        guard result.status == 0 else { throw extractionFailure(stderr: result.stderrTail) }
    }

    static func list(_ archive: URL) async throws -> [String] {
        let lines = LockedLines()
        let result = try await ProcessRunner.run(
            executable: bsdtar, arguments: ["-t", "-f", archive.path(percentEncoded: false)]
        ) { lines.add($0) }
        guard result.status == 0 else { throw extractionFailure(stderr: result.stderrTail) }
        return lines.all
    }

    /// An entry that would land outside the target folder.
    static func isUnsafe(_ entry: String) -> Bool {
        entry.hasPrefix("/") || entry.split(separator: "/", omittingEmptySubsequences: true).contains("..")
    }

    private static func flatten(_ staging: URL, into folder: URL) throws {
        let fileManager = FileManager.default
        defer {
            do { try fileManager.removeItem(at: staging) } catch {
                Log.engine.error("Could not remove extraction staging: \(error.localizedDescription, privacy: .public)")
            }
        }
        // „__MACOSX“ is Finder's sidecar folder for resource forks; bsdtar has already applied them.
        let items = try fileManager.contentsOfDirectory(at: staging, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            .filter { $0.lastPathComponent != "__MACOSX" }
        var source = items
        if items.count == 1, let only = items.first {
            let values = try only.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if values.isDirectory == true, values.isSymbolicLink != true {
                source = try fileManager.contentsOfDirectory(at: only, includingPropertiesForKeys: nil)
            }
        }
        for item in source {
            try fileManager.moveItem(at: item, to: folder.appendingPathComponent(item.lastPathComponent))
        }
    }

    // MARK: - Errors

    private static func extractionFailure(stderr: String) -> JobError {
        Log.engine.error("archive tool failed: \(stderr, privacy: .public)")
        let text = stderr.lowercased()
        if text.contains("passphrase") || text.contains("encrypted") || text.contains("password") { return .passwordProtected }
        if text.contains("no space left") { return .diskFull }
        return .cannotExtract
    }

    private static func failure(tool: String, stderr: String) -> JobError {
        let text = stderr.lowercased()
        if text.contains("no space left") { return .diskFull }
        if text.contains("permission denied") || text.contains("operation not permitted") { return .unreadable }
        return .conversionFailed(tool: tool, detail: stderr)
    }
}

/// Lines collected from a streaming process (callbacks arrive on a background task).
private final class LockedLines: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    func add(_ line: String) { lock.withLock { lines.append(line) } }
    var all: [String] { lock.withLock { lines } }
}
