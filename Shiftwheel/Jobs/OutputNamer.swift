import Foundation
import os

/// Chooses names for converted files: next to the original, `foto.png` → `foto.webp`, on collision
/// `foto 2.webp`, `foto 3.webp`… Never overwrites or removes anything that exists.
enum OutputNamer {
    /// File name limit of APFS/HFS+ in UTF-8 bytes.
    static let maxNameBytes = 255
    private static let maxAttempts = 10_000

    /// `attempt` 1 is the plain name, 2 gives „name 2“, and so on. A `label` (what was done: „komprimováno“) goes
    /// between the stem and the counter: `foto komprimováno 2.jpg`. The stem is shortened to keep the name legal.
    /// `suffix` (from „Výstup“ → Pojmenování) is appended as it is, before the counter: `foto_web 2.webp`.
    static func candidateName(
        stem: String, extension ext: String, attempt: Int, label: String = "", keepsExtensionCase: Bool = false,
        suffix: String = "", collision: CollisionStyle = .space
    ) -> String {
        let counter = attempt <= 1 ? "" : collision.counter(attempt)
        let labelPart = (label.isEmpty ? "" : " " + label) + suffix
        let dotExtension = ext.isEmpty ? "" : "." + (keepsExtensionCase ? ext : ext.lowercased())
        let budget = max(maxNameBytes - dotExtension.utf8.count - counter.utf8.count - labelPart.utf8.count, 1)
        var shortened = stem
        while shortened.utf8.count > budget, !shortened.isEmpty {
            shortened.removeLast()
        }
        return shortened + labelPart + counter + dotExtension
    }

    /// Name of the original without its extension – and without a left-over one from an earlier conversion or a web
    /// download: `0x0.jpg.webp` → `0x0`, so the PDF is `0x0.pdf`, not the fake-looking `0x0.jpg.pdf`.
    static func outputStem(for input: URL) -> String {
        let stem = input.deletingPathExtension().lastPathComponent
        let inner = (stem as NSString).pathExtension.lowercased()
        let known = inner == "jpeg" || inner == "tif" || ImageFormat.allCases.contains { $0.fileExtension == inner }
            || MediaFormat(fileExtension: inner) != nil || DocumentFormat(fileExtension: inner) != nil
        let bare = (stem as NSString).deletingPathExtension
        return known && !bare.isEmpty ? bare : stem
    }

    /// First free name according to `exists` (pure; used by tests and as a preview).
    static func destination(
        for input: URL,
        extension ext: String,
        in folder: URL? = nil,
        label: String = "",
        suffix: String = "",
        collision: CollisionStyle = .space,
        exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) }
    ) -> URL {
        let directory = folder ?? input.deletingLastPathComponent()
        let stem = outputStem(for: input)
        for attempt in 1...maxAttempts {
            let candidate = directory.appendingPathComponent(
                candidateName(stem: stem, extension: ext, attempt: attempt, label: label, suffix: suffix, collision: collision),
                isDirectory: false
            )
            if !exists(candidate) { return candidate }
        }
        return directory.appendingPathComponent(
            candidateName(stem: stem + " " + UUID().uuidString.prefix(8), extension: ext, attempt: 1), isDirectory: false
        )
    }

    /// Atomically creates the (empty) output file with `O_EXCL`, so two parallel jobs can never pick the same name.
    /// The caller writes into it and either `complete`s or `discard`s it in `PartialOutputs`.
    /// With `isDirectory` an empty folder is created instead (`mkdir` is just as atomic).
    static func claim(
        for input: URL, extension ext: String, in folder: URL? = nil, isDirectory: Bool = false, label: String = "",
        suffix: String = "", collision: CollisionStyle = .space
    ) throws -> URL {
        try claim(
            stem: outputStem(for: input), extension: ext,
            in: folder ?? input.deletingLastPathComponent(), isDirectory: isDirectory, label: label,
            suffix: suffix, collision: collision
        )
    }

    /// Same, for a name given as stem + extension. Copies and moves use it to keep the original's name as it is.
    static func claim(
        stem: String, extension ext: String, in directory: URL, isDirectory: Bool = false, label: String = "",
        keepsExtensionCase: Bool = false, suffix: String = "", collision: CollisionStyle = .space
    ) throws -> URL {
        for attempt in 1...maxAttempts {
            let name = candidateName(
                stem: stem, extension: ext, attempt: attempt, label: label, keepsExtensionCase: keepsExtensionCase,
                suffix: suffix, collision: collision
            )
            let candidate = directory.appendingPathComponent(name, isDirectory: false)
            let created: Bool = candidate.path(percentEncoded: false).withCString { path in
                if isDirectory { return mkdir(path, 0o755) == 0 }
                let descriptor = open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o644)
                if descriptor >= 0 { close(descriptor) }
                return descriptor >= 0
            }
            if created {
                PartialOutputs.shared.add(candidate)
                return candidate
            }
            switch errno {
            case EEXIST: continue
            case EACCES, EPERM, EROFS, ENOENT, ENOTDIR: throw JobError.cannotWrite
            case ENOSPC, EDQUOT: throw JobError.diskFull
            case let code: throw JobError.writeFailed(code: code)
            }
        }
        throw JobError.cannotWrite
    }
}

/// Output files that were claimed but not finished yet. Removed when a job fails and when the app quits,
/// so no empty or truncated file is left behind. Only ever contains files this app created itself.
final class PartialOutputs: Sendable {
    static let shared = PartialOutputs()

    private let urls = OSAllocatedUnfairLock(initialState: Set<URL>())

    func add(_ url: URL) {
        urls.withLock { _ = $0.insert(url) }
    }

    /// The output is complete – keep it.
    func complete(_ url: URL) {
        urls.withLock { _ = $0.remove(url) }
    }

    /// The job failed or was cancelled – delete what it had created.
    func discard(_ url: URL) {
        let wasPartial = urls.withLock { $0.remove(url) != nil }
        guard wasPartial else { return }
        Self.remove(url)
    }

    func discardAll() {
        let pending = urls.withLock { current -> Set<URL> in
            defer { current.removeAll() }
            return current
        }
        pending.forEach(Self.remove)
    }

    private static func remove(_ url: URL) {
        // Already gone (e.g. the exporter cleaned up after itself) – nothing to do.
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return }
        do {
            try FileManager.default.removeItem(at: url)
        } catch {
            Log.jobs.error("Could not remove partial output: \(error.localizedDescription, privacy: .public)")
        }
    }
}
