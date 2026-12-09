import Foundation

/// „Převést“ → unpack an archive into a folder next to it (`foo.zip` → `foo/`; `foo.txt.gz` → `foo.txt`).
struct ExtractArchiveOperation: Operation {
    var id: String { "archive.extract" }
    var page: PageKind { .convert }
    var label: String { "ROZBALIT" }
    var symbol: String? { "archivebox" }
    var hint: String { "→ rozbalit do složky" }
    var progressTitle: String { "Rozbaluju" }

    func offer(for kinds: [FileKind], availability: ToolAvailability) -> OperationOffer {
        !kinds.isEmpty && kinds.allSatisfy { if case .archive = $0 { true } else { false } } ? .enabled : .unavailable
    }

    func perform(inputs: [URL], context: JobContext) async throws -> [URL] {
        guard let input = inputs.first, let format = ArchiveFormat(url: input) else { throw JobError.unsupportedInput }
        try await ICloud.ensureAvailable(input)

        if format.isSingleFileCompression {
            // `foo.txt.gz`: the result is the file `foo.txt`; naming goes by the name without „.gz“.
            let inner = input.deletingPathExtension()
            let destination = try await context.claimOutput(for: inner, extension: inner.pathExtension)
            do {
                try await ArchiveEngine.gunzip(input, to: destination)
                context.completeOutput(destination)
                return [destination]
            } catch {
                context.discardOutput(destination)
                throw error
            }
        }

        let folder = try await context.claimFolder(for: format.namingURL(for: input))
        do {
            try await ArchiveEngine.extract(input, into: folder)
            context.reportProgress(1)
            context.completeOutput(folder)
            return [folder]
        } catch {
            context.discardOutput(folder)
            throw error
        }
    }
}

/// „Převést“ → pack files or folders into an archive. One item gives one archive named after it;
/// `combine` packs a whole selection into one archive („Archiv.zip“).
struct CreateArchiveOperation: Operation {
    let target: ArchiveTarget
    let combine: Bool

    var id: String { "archive.\(combine ? "combine" : "create").\(target.rawValue)" }
    var page: PageKind { .convert }
    var label: String { target.label }
    var symbol: String? { nil }
    var hint: String { combine ? "→ jeden \(target.label)" : "→ \(target.label)" }
    var progressTitle: String { "Balím do \(target.label)" }
    var isCombining: Bool { combine }

    func offer(for kinds: [FileKind], availability: ToolAvailability) -> OperationOffer {
        if combine {
            // GZIP packs exactly one file, so there is no combined variant.
            return kinds.count >= 2 && target != .gz ? .enabled : .unavailable
        }
        guard kinds.count == 1, let kind = kinds.first else { return .unavailable }
        switch kind {
        case .other, .document: return .enabled
        // Folders and bundles cannot be gzipped, only archived.
        case .folder: return target == .gz ? .unavailable : .enabled
        // Pictures, video, audio, PDFs and archives are already compressed – no ZIP petal crowding the wheel.
        case .image, .rawImage, .svg, .pdf, .video, .audio, .archive: return .unavailable
        }
    }

    func perform(inputs: [URL], context: JobContext) async throws -> [URL] {
        guard let first = inputs.first else { return [] }
        for input in inputs {
            try await ICloud.ensureAvailable(input)
        }
        // A combined archive is named „Archiv“ (the extension-less stand-in makes the namer keep it as is).
        let naming = combine ? first.deletingLastPathComponent().appendingPathComponent("Archiv") : first
        // GZIP keeps the original name inside: `zprava.txt` → `zprava.txt.gz` (and unpacks back to `zprava.txt`).
        var fileExtension = target.fileExtension
        if target == .gz, !combine, !first.pathExtension.isEmpty { fileExtension = first.pathExtension + ".gz" }
        let destination = try await context.claimOutput(for: naming, extension: fileExtension)
        do {
            try await ArchiveEngine.create(inputs, as: target, destination: destination)
            context.reportProgress(1)
            context.completeOutput(destination)
            return [destination]
        } catch {
            context.discardOutput(destination)
            throw error
        }
    }
}
