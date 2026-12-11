import Foundation

/// Copying and moving into a folder the user picked.
///
/// Rules: nothing at the destination is ever overwritten (collisions get „name 2“), and a move removes the original
/// only after a complete copy has been written and checked. Everything else leaves the original untouched.
enum FileTransfer {
    enum Mode: String, Sendable {
        case copy
        case move
    }

    enum Outcome: Equatable, Sendable {
        case transferred(URL)
        /// A move into the folder the item already is in – nothing to do.
        case alreadyThere
    }

    enum ItemKind: Sendable {
        case file
        case folder
        /// A folder that Finder shows as one file (`.app`, `.pages`).
        case package
        case symlink

        var isDirectory: Bool { self == .folder || self == .package }
    }

    /// Writes a copy of `source` into the claimed `destination`. Replaceable in tests.
    typealias Copier = @Sendable (_ source: URL, _ destination: URL, _ kind: ItemKind) async throws -> Void

    /// Double extensions that must stay together: `data.tar.gz` collides as `data 2.tar.gz`.
    private static let compoundExtensions = ["tar.gz", "tar.bz2", "tar.xz"]

    /// Splits a name for collision numbering. Plain folders have no extension (`v1.2` → `v1.2 2`).
    static func nameParts(of name: String, isPlainFolder: Bool) -> (stem: String, extension: String) {
        guard !isPlainFolder else { return (name, "") }
        let lowercased = name.lowercased()
        for compound in compoundExtensions where lowercased.hasSuffix("." + compound) && name.count > compound.count + 1 {
            return (String(name.dropLast(compound.count + 1)), String(name.suffix(compound.count)))
        }
        let ext = (name as NSString).pathExtension
        // „.gitignore“ has no extension; neither has „a. b“.
        guard !ext.isEmpty, !ext.contains(" "), name.count > ext.count + 1 else { return (name, "") }
        return (String(name.dropLast(ext.count + 1)), ext)
    }

    static func perform(
        _ mode: Mode,
        item source: URL,
        into folder: URL,
        collision: CollisionStyle = .space,
        copier: Copier = { try await copyContents(of: $0, to: $1, kind: $2) }
    ) async throws -> Outcome {
        let kind = try itemKind(of: source)
        guard isDirectory(folder) else { throw JobError.destinationMissing }
        if kind.isDirectory, isSame(folder, orInside: source) {
            throw JobError.notApplicable("Složku nejde \(mode == .copy ? "zkopírovat" : "přesunout") do ní samotné.")
        }
        if mode == .move {
            if isSameItem(source.deletingLastPathComponent(), folder) { return .alreadyThere }
            if kind != .symlink, isProtected(source) {
                throw JobError.notApplicable("Tuhle položku přesouvat nebudu – je to disk nebo tvoje domovská složka.")
            }
        }

        // Only a move needs to know what the original looked like before.
        let before = mode == .move ? try snapshot(of: source) : [:]
        let parts = nameParts(of: source.lastPathComponent, isPlainFolder: kind == .folder)
        let destination = try OutputNamer.claim(
            stem: parts.stem, extension: parts.extension, in: folder, isDirectory: kind.isDirectory,
            keepsExtensionCase: true, collision: collision
        )
        do {
            try await copier(source, destination, kind)
            try Task.checkCancellation()
            if mode == .move {
                // The original is only removed when it is unchanged and everything in it has arrived.
                guard try snapshot(of: source) == before, try contains(destination, everythingIn: before) else {
                    throw JobError.copyIncomplete
                }
            }
        } catch {
            PartialOutputs.shared.discard(destination)
            throw error
        }
        // From here on the copy is final: it must survive even if removing the original fails or the app quits.
        PartialOutputs.shared.complete(destination)

        if mode == .move {
            do {
                try FileManager.default.removeItem(at: source)
            } catch {
                Log.jobs.error("Copied, but could not remove the original: \(error.localizedDescription, privacy: .public)")
                throw JobError.originalNotRemoved
            }
        }
        return .transferred(destination)
    }

    // MARK: - Copying

    static func itemKind(of url: URL) throws -> ItemKind {
        let attributes: [FileAttributeKey: Any]
        do {
            attributes = try FileManager.default.attributesOfItem(atPath: path(url))
        } catch {
            throw JobError.inputMissing
        }
        switch attributes[.type] as? FileAttributeType {
        case .typeSymbolicLink: return .symlink
        case .typeDirectory:
            let values = try? URL(fileURLWithPath: path(url)).resourceValues(forKeys: [.isPackageKey])
            return values?.isPackage == true ? .package : .folder
        default: return .file
        }
    }

    /// Writes `source` into the already claimed `destination`. `ditto` keeps metadata, clones on APFS (instant)
    /// and is terminated when the job is cancelled.
    static func copyContents(of source: URL, to destination: URL, kind: ItemKind) async throws {
        if kind == .symlink {
            // `ditto` would follow the link; copy the link itself, replacing our own empty placeholder.
            let target = try FileManager.default.destinationOfSymbolicLink(atPath: path(source))
            try FileManager.default.removeItem(at: destination)
            try FileManager.default.createSymbolicLink(atPath: path(destination), withDestinationPath: target)
            return
        }
        let result = try await ProcessRunner.run(
            executable: URL(fileURLWithPath: "/usr/bin/ditto"),
            arguments: ["--clone", path(source), path(destination)]
        )
        guard result.status == 0 else {
            if result.stderrTail.contains("No space left") { throw JobError.diskFull }
            throw JobError.conversionFailed(tool: "ditto", detail: result.stderrTail)
        }
        // `ditto` leaves an existing folder's own attributes alone (permissions, Finder tags, icon).
        if kind.isDirectory, copyfile(path(source), path(destination), nil, copyfile_flags_t(COPYFILE_METADATA)) != 0 {
            Log.jobs.info("Folder attributes were not copied, errno \(errno)")
        }
    }

    // MARK: - Verification

    struct Entry: Equatable, Sendable {
        let type: String
        /// Bytes of a file, 0 for anything else (folder sizes differ between volumes).
        let size: Int64
        /// Target of a symlink.
        let target: String
        /// Of files only: folder dates change whenever Finder touches `.DS_Store`.
        let modified: Date?
    }

    /// Everything in `item`, keyed by path relative to it ("" is the item itself). Links are not followed.
    static func snapshot(of item: URL) throws -> [String: Entry] {
        let root = path(item)
        let own = try entry(atPath: root)
        var entries = ["": own]
        guard own.type == FileAttributeType.typeDirectory.rawValue else { return entries }
        // Throws when a subfolder cannot be read, so an unreadable part is never mistaken for an empty one.
        for relative in try FileManager.default.subpathsOfDirectory(atPath: root) {
            // Finder rewrites these on its own at any moment.
            if (relative as NSString).lastPathComponent == ".DS_Store" { continue }
            entries[relative] = try entry(atPath: (root as NSString).appendingPathComponent(relative))
        }
        return entries
    }

    /// True when `copy` holds every entry of the snapshot with the same type, size and link target.
    static func contains(_ copy: URL, everythingIn original: [String: Entry]) throws -> Bool {
        let copied = try snapshot(of: copy)
        return original.allSatisfy { relative, entry in
            guard let other = copied[relative] else { return false }
            return other.type == entry.type && other.size == entry.size && other.target == entry.target
        }
    }

    private static func entry(atPath path: String) throws -> Entry {
        let attributes = try FileManager.default.attributesOfItem(atPath: path)
        let type = attributes[.type] as? FileAttributeType ?? .typeUnknown
        let size = type == .typeRegular ? (attributes[.size] as? NSNumber)?.int64Value ?? 0 : 0
        let target = type == .typeSymbolicLink ? try FileManager.default.destinationOfSymbolicLink(atPath: path) : ""
        let modified = type == .typeRegular ? attributes[.modificationDate] as? Date : nil
        return Entry(type: type.rawValue, size: size, target: target, modified: modified)
    }

    // MARK: - Paths

    private static func path(_ url: URL) -> String {
        var path = url.path(percentEncoded: false)
        // A trailing slash would make the file system follow a symlink.
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return path
    }

    static func isDirectory(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path(url), isDirectory: &isDirectory) && isDirectory.boolValue
    }

    /// Same file system object, whatever the spelling (letter case, symlinks in the path).
    private static func isSameItem(_ a: URL, _ b: URL) -> Bool {
        var first = stat()
        var second = stat()
        guard stat(path(a), &first) == 0, stat(path(b), &second) == 0 else { return false }
        return first.st_dev == second.st_dev && first.st_ino == second.st_ino
    }

    /// Is `folder` the same as `item`, or somewhere below it?
    static func isSame(_ folder: URL, orInside item: URL) -> Bool {
        var current = folder.resolvingSymlinksInPath()
        while true {
            if isSameItem(current, item) { return true }
            guard current.pathComponents.count > 1 else { return false }
            current = current.deletingLastPathComponent()
        }
    }

    /// Things a move must never remove: a volume, the home folder or anything containing it.
    static func isProtected(_ url: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        if isSame(home, orInside: url) { return true }
        let values = try? URL(fileURLWithPath: path(url)).resourceValues(forKeys: [.isVolumeKey])
        return values?.isVolume == true
    }
}
