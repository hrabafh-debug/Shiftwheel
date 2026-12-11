import AppKit
import Foundation

// „Nástroje“ page: one operation per tool, dispatching on the kind of the dropped file. Tools with presets are
// shown as an `OperationGroup` (a petal that opens a pop-up menu); tools that need a small window are
// `InteractiveOperation`s whose editor hands the finished parameters back as a job-only operation.

// MARK: - Support

/// A petal that opens a pop-up menu of presets (Komprese → Malý soubor / Vyvážená / Vysoká kvalita).
struct OperationGroup: Operation {
    let id: String
    let label: String
    let symbol: String?
    let hint: String
    let children: [any Operation]

    var page: PageKind { .tools }
    var progressTitle: String { label }

    func offeredChildren(for kinds: [FileKind], availability: ToolAvailability) -> [OfferedOperation] {
        children.compactMap { child in
            let offer = child.offer(for: kinds, availability: availability)
            return offer == .unavailable ? nil : OfferedOperation(operation: child, offer: offer)
        }
    }

    func offer(for kinds: [FileKind], availability: ToolAvailability) -> OperationOffer {
        let offered = offeredChildren(for: kinds, availability: availability)
        guard !offered.isEmpty else { return .unavailable }
        if offered.contains(where: \.isEnabled) { return .enabled }
        return .disabled(hint: offered.first?.disabledHint ?? "Nedostupné")
    }

    func perform(inputs: [URL], context: JobContext) async throws -> [URL] {
        throw JobError.unknown("group \(id) is not runnable")
    }
}

/// A tool with its own small window. `openEditor` shows it; when the user confirms, `launch` queues the real job.
protocol InteractiveOperation: Operation {
    @MainActor func openEditor(for urls: [URL], launch: @escaping @MainActor (any Operation, [URL]) -> Void)
}

extension InteractiveOperation {
    func perform(inputs: [URL], context: JobContext) async throws -> [URL] {
        throw JobError.unknown("editor operation \(id) is not runnable")
    }
}

extension JobContext {
    /// Claims `name label.ext` next to `input`, runs `work` on it and keeps or removes it depending on the outcome.
    func produce(
        from input: URL, extension ext: String, label: String, _ work: (URL) async throws -> Void
    ) async throws -> URL {
        let destination = try await claimOutput(for: input, extension: ext, label: label)
        do {
            try await work(destination)
            completeOutput(destination)
            return destination
        } catch {
            discardOutput(destination)
            throw error
        }
    }
}

enum ToolInput {
    static let ffmpegMissing = OperationOffer.disabled(hint: "Chybí ffmpeg – brew install ffmpeg")

    static func isRaster(_ kind: FileKind) -> Bool {
        switch kind {
        case .image, .rawImage: true
        default: false
        }
    }

    static func isVideo(_ kind: FileKind) -> Bool {
        if case .video = kind { true } else { false }
    }

    static func isAudio(_ kind: FileKind) -> Bool {
        if case .audio = kind { true } else { false }
    }

    static func isMedia(_ kind: FileKind) -> Bool { isVideo(kind) || isAudio(kind) }

    /// Read from disk every time: `URL.resourceValues` caches, so it can report the size an output had
    /// when it was still an empty placeholder.
    static func fileSize(_ url: URL) -> Int64? {
        let path = url.resolvingSymlinksInPath().path(percentEncoded: false)
        return (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.int64Value
    }

    /// „Ušetřeno 42 % (3,1 MB → 1,8 MB)“, or nil when the result is not smaller.
    static func savingsNote(original: Int64, result: Int64) -> String? {
        guard original > 0, result < original else { return nil }
        let percent = Int((Double(original - result) / Double(original) * 100).rounded())
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return "Ušetřeno \(max(percent, 1)) % (\(formatter.string(fromByteCount: original)) → \(formatter.string(fromByteCount: result)))"
    }

    @MainActor
    static func copyToClipboard(_ text: String) -> Bool {
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.setString(text, forType: .string)
    }
}

// MARK: - Komprimovat

struct CompressOperation: Operation {
    let preset: CompressPreset

    var id: String { "compress.\(preset.rawValue)" }
    var page: PageKind { .tools }
    var label: String { "KOMPRESE" }
    var symbol: String? { "arrow.down.right.and.arrow.up.left" }
    var hint: String { "Komprimovat: \(preset.label)" }
    var progressTitle: String { "Komprimuji" }

    func offer(for kinds: [FileKind], availability: ToolAvailability) -> OperationOffer {
        guard !kinds.isEmpty else { return .unavailable }
        var needsFFmpeg = false
        for kind in kinds {
            switch kind {
            case .image(let format):
                guard ImageToolsEngine.isCompressible(format, availability: availability) else { return .unavailable }
            case .video, .audio: needsFFmpeg = true
            case .pdf: break
            default: return .unavailable
            }
        }
        return needsFFmpeg && !availability.has(.ffmpeg) ? ToolInput.ffmpegMissing : .enabled
    }

    func perform(inputs: [URL], context: JobContext) async throws -> [URL] {
        guard let input = inputs.first else { return [] }
        try await ICloud.ensureAvailable(input)
        let kind = FileKind(url: input)
        let availability = ToolAvailability.current(locator: context.tools)
        let label = MediaToolAction.compress(preset).nameLabel
        let originalSize = ToolInput.fileSize(input) ?? 0

        func ensureSmaller(_ destination: URL) throws {
            let size = ToolInput.fileSize(destination) ?? 0
            guard size < originalSize else {
                throw JobError.notApplicable("Tenhle soubor je už zkomprimovaný tak, že by výsledek nebyl menší.")
            }
        }

        let output: URL
        switch kind {
        case .image(let format):
            let target = ImageToolsEngine.outputFormat(forInput: format, availability: availability)
            output = try await context.produce(from: input, extension: target.fileExtension, label: label) { destination in
                try await ImageToolsEngine.compress(
                    input, to: destination, preset: preset, tools: context.tools, availability: availability,
                    compression: context.compression
                )
                try ensureSmaller(destination)
            }
        case .video, .audio:
            let isVideo = ToolInput.isVideo(kind)
            let ext = MediaToolsEngine.outputExtension(forInput: input, isVideo: isVideo, compressing: true)
            output = try await context.produce(from: input, extension: ext, label: label) { destination in
                try await MediaToolsEngine.perform(
                    .compress(preset), input: input, destination: destination, isVideo: isVideo,
                    tools: context.tools, options: context.mediaOptions, compression: context.compression,
                    progress: context.reportProgress
                )
                try ensureSmaller(destination)
            }
        case .pdf:
            output = try await context.produce(from: input, extension: "pdf", label: label) { destination in
                try PDFToolsEngine.compress(input, to: destination, level: preset.pdfLevel)
                try ensureSmaller(destination)
            }
        default:
            throw JobError.unsupportedInput
        }
        context.reportProgress(1)
        if let note = ToolInput.savingsNote(original: originalSize, result: ToolInput.fileSize(output) ?? originalSize) {
            context.reportNote(note)
        }
        return [output]
    }
}

// MARK: - Rozměr (resize)

struct ResizeOperation: Operation {
    let preset: ResizePreset

    var id: String { "resize.\(preset.label)" }
    var page: PageKind { .tools }
    var label: String { "ROZMĚR" }
    var symbol: String? { "arrow.up.left.and.arrow.down.right" }
    var hint: String { preset.hint }
    var progressTitle: String { "Zmenšuji" }

    private var isVideoPreset: Bool {
        if case .videoHeight = preset { true } else { false }
    }

    func offer(for kinds: [FileKind], availability: ToolAvailability) -> OperationOffer {
        guard !kinds.isEmpty else { return .unavailable }
        if isVideoPreset {
            guard kinds.allSatisfy(ToolInput.isVideo) else { return .unavailable }
            return availability.has(.ffmpeg) ? .enabled : ToolInput.ffmpegMissing
        }
        return kinds.allSatisfy(ToolInput.isRaster) ? .enabled : .unavailable
    }

    func perform(inputs: [URL], context: JobContext) async throws -> [URL] {
        guard let input = inputs.first else { return [] }
        try await ICloud.ensureAvailable(input)
        let kind = FileKind(url: input)
        let availability = ToolAvailability.current(locator: context.tools)

        if case .videoHeight(let height) = preset {
            let action = MediaToolAction.scale(height: height)
            let ext = MediaToolsEngine.outputExtension(forInput: input, isVideo: true)
            let output = try await context.produce(from: input, extension: ext, label: action.nameLabel) { destination in
                try await MediaToolsEngine.perform(
                    action, input: input, destination: destination, isVideo: true,
                    tools: context.tools, options: context.mediaOptions, progress: context.reportProgress
                )
            }
            return [output]
        }
        let format = ImageToolsEngine.outputFormat(for: kind, availability: availability)
        let output = try await context.produce(from: input, extension: format.fileExtension, label: preset.label) { destination in
            try await ImageToolsEngine.resize(
                input, to: destination, preset: preset, options: context.imageOptions,
                tools: context.tools, availability: availability
            )
        }
        context.reportProgress(1)
        return [output]
    }
}

// MARK: - Ořez (crop)

/// Centre crop to a fixed ratio.
struct CropOperation: Operation {
    let aspect: CropAspect

    var id: String { "crop.\(aspect.label)" }
    var page: PageKind { .tools }
    var label: String { "OŘEZ" }
    var symbol: String? { "crop" }
    var hint: String { aspect.hint }
    var progressTitle: String { "Ořezávám" }

    func offer(for kinds: [FileKind], availability: ToolAvailability) -> OperationOffer {
        !kinds.isEmpty && kinds.allSatisfy(ToolInput.isRaster) ? .enabled : .unavailable
    }

    func perform(inputs: [URL], context: JobContext) async throws -> [URL] {
        guard let input = inputs.first else { return [] }
        try await ICloud.ensureAvailable(input)
        let availability = ToolAvailability.current(locator: context.tools)
        let format = ImageToolsEngine.outputFormat(for: FileKind(url: input), availability: availability)
        let output = try await context.produce(from: input, extension: format.fileExtension, label: "\(aspect.label.replacingOccurrences(of: ":", with: "-"))") { destination in
            try await ImageToolsEngine.crop(
                input, to: destination, aspect: aspect, options: context.imageOptions,
                tools: context.tools, availability: availability
            )
        }
        context.reportProgress(1)
        return [output]
    }
}

/// The crop editor's result: a pixel rectangle of the (orientation-corrected) image.
struct CropRectJobOperation: Operation {
    let rect: CGRect

    var id: String { "crop.rect" }
    var page: PageKind { .tools }
    var label: String { "OŘEZ" }
    var hint: String { "Oříznout" }
    var progressTitle: String { "Ořezávám" }

    func offer(for kinds: [FileKind], availability: ToolAvailability) -> OperationOffer { .unavailable }

    func perform(inputs: [URL], context: JobContext) async throws -> [URL] {
        guard let input = inputs.first else { return [] }
        try await ICloud.ensureAvailable(input)
        let availability = ToolAvailability.current(locator: context.tools)
        let format = ImageToolsEngine.outputFormat(for: FileKind(url: input), availability: availability)
        let output = try await context.produce(from: input, extension: format.fileExtension, label: "oříznuto") { destination in
            try await ImageToolsEngine.crop(
                input, to: destination, rect: rect, options: context.imageOptions,
                tools: context.tools, availability: availability
            )
        }
        context.reportProgress(1)
        return [output]
    }
}

struct CropEditorOperation: InteractiveOperation {
    var id: String { "crop.editor" }
    var page: PageKind { .tools }
    var label: String { "OŘEZ" }
    var symbol: String? { "crop" }
    var hint: String { "Oříznout ručně…" }
    var progressTitle: String { "Ořezávám" }

    func offer(for kinds: [FileKind], availability: ToolAvailability) -> OperationOffer {
        guard kinds.count == 1, let kind = kinds.first else { return .unavailable }
        return ToolInput.isRaster(kind) ? .enabled : .unavailable
    }

    @MainActor
    func openEditor(for urls: [URL], launch: @escaping @MainActor (any Operation, [URL]) -> Void) {
        guard let url = urls.first else { return }
        CropEditorWindow.show(for: url) { rect in launch(CropRectJobOperation(rect: rect), [url]) }
    }
}

// MARK: - Otočit / zrcadlit

struct OrientOperation: Operation {
    let orientation: Orientation

    var id: String { "orient.\(orientation.rawValue)" }
    var page: PageKind { .tools }
    var label: String { "OTOČIT" }
    var symbol: String? { "rotate.right" }
    var hint: String { orientation.label }
    var progressTitle: String { orientation.isFlip ? "Zrcadlím" : "Otáčím" }

    func offer(for kinds: [FileKind], availability: ToolAvailability) -> OperationOffer {
        guard !kinds.isEmpty else { return .unavailable }
        var needsFFmpeg = false
        for kind in kinds {
            switch kind {
            case .image, .rawImage: break
            case .video: needsFFmpeg = true
            case .pdf: if orientation.isFlip { return .unavailable }
            default: return .unavailable
            }
        }
        return needsFFmpeg && !availability.has(.ffmpeg) ? ToolInput.ffmpegMissing : .enabled
    }

    func perform(inputs: [URL], context: JobContext) async throws -> [URL] {
        guard let input = inputs.first else { return [] }
        try await ICloud.ensureAvailable(input)
        let kind = FileKind(url: input)
        let availability = ToolAvailability.current(locator: context.tools)
        let name = orientation.nameLabel
        let output: URL
        switch kind {
        case .video:
            let ext = MediaToolsEngine.outputExtension(forInput: input, isVideo: true)
            output = try await context.produce(from: input, extension: ext, label: name) { destination in
                try await MediaToolsEngine.perform(
                    .orient(orientation), input: input, destination: destination, isVideo: true,
                    tools: context.tools, options: context.mediaOptions, progress: context.reportProgress
                )
            }
        case .pdf:
            output = try await context.produce(from: input, extension: "pdf", label: name) { destination in
                try PDFToolsEngine.rotate(input, to: destination, orientation: orientation)
            }
        case .image, .rawImage:
            let format = ImageToolsEngine.outputFormat(for: kind, availability: availability)
            output = try await context.produce(from: input, extension: format.fileExtension, label: name) { destination in
                try await ImageToolsEngine.orient(
                    input, to: destination, orientation: orientation, options: context.imageOptions,
                    tools: context.tools, availability: availability
                )
            }
        default:
            throw JobError.unsupportedInput
        }
        context.reportProgress(1)
        return [output]
    }
}

// MARK: - Metadata

struct StripMetadataOperation: Operation {
    var id: String { "metadata.strip" }
    var page: PageKind { .tools }
    var label: String { "METADATA" }
    var symbol: String? { "eye.slash" }
    var hint: String { "Odstranit metadata (GPS, EXIF…)" }
    var progressTitle: String { "Odstraňuji metadata" }

    func offer(for kinds: [FileKind], availability: ToolAvailability) -> OperationOffer {
        guard !kinds.isEmpty else { return .unavailable }
        var needsFFmpeg = false
        for kind in kinds {
            switch kind {
            case .image(let format): if !ImageToolsEngine.canStripMetadata(format) { return .unavailable }
            case .pdf: break
            case .video, .audio: needsFFmpeg = true
            default: return .unavailable
            }
        }
        return needsFFmpeg && !availability.has(.ffmpeg) ? ToolInput.ffmpegMissing : .enabled
    }

    func perform(inputs: [URL], context: JobContext) async throws -> [URL] {
        guard let input = inputs.first else { return [] }
        try await ICloud.ensureAvailable(input)
        let kind = FileKind(url: input)
        let label = MediaToolAction.stripMetadata.nameLabel
        let output: URL
        switch kind {
        case .image(let format):
            let ext = input.pathExtension.isEmpty ? (format?.fileExtension ?? "jpg") : input.pathExtension
            output = try await context.produce(from: input, extension: ext, label: label) { destination in
                try ImageToolsEngine.stripMetadata(input, to: destination)
            }
        case .pdf:
            output = try await context.produce(from: input, extension: "pdf", label: label) { destination in
                try PDFToolsEngine.stripMetadata(input, to: destination)
            }
        case .video, .audio:
            let isVideo = ToolInput.isVideo(kind)
            let ext = MediaToolsEngine.outputExtension(forInput: input, isVideo: isVideo)
            output = try await context.produce(from: input, extension: ext, label: label) { destination in
                try await MediaToolsEngine.perform(
                    .stripMetadata, input: input, destination: destination, isVideo: isVideo,
                    tools: context.tools, options: context.mediaOptions, progress: context.reportProgress
                )
            }
        default:
            throw JobError.unsupportedInput
        }
        context.reportProgress(1)
        return [output]
    }
}

// MARK: - Vision: pozadí, text, QR

struct RemoveBackgroundOperation: Operation {
    var id: String { "background.remove" }
    var page: PageKind { .tools }
    var label: String { "POZADÍ" }
    var symbol: String? { "wand.and.stars" }
    var hint: String { "Odstranit pozadí → PNG" }
    var progressTitle: String { "Odstraňuji pozadí" }

    func offer(for kinds: [FileKind], availability: ToolAvailability) -> OperationOffer {
        !kinds.isEmpty && kinds.allSatisfy(ToolInput.isRaster) ? .enabled : .unavailable
    }

    func perform(inputs: [URL], context: JobContext) async throws -> [URL] {
        guard let input = inputs.first else { return [] }
        try await ICloud.ensureAvailable(input)
        let output = try await context.produce(from: input, extension: "png", label: "bez pozadí") { destination in
            let loaded = try ImageEngine.load(input)
            try Task.checkCancellation()
            let cutout = try VisionEngine.removeBackground(from: loaded.image)
            try await ImageEngine.convert(
                ImageEngine.LoadedImage(image: cutout, metadata: [:], dpi: loaded.dpi),
                to: .png, destination: destination, options: context.imageOptions, tools: context.tools
            )
        }
        context.reportProgress(1)
        return [output]
    }
}

/// OCR of one or more images into the clipboard.
struct ReadTextOperation: Operation {
    var id: String { "read.text" }
    var page: PageKind { .tools }
    var label: String { "ČÍST" }
    var symbol: String? { "text.viewfinder" }
    var hint: String { "Přečíst text z obrázku (OCR)" }
    var progressTitle: String { "Čtu text" }
    var isCombining: Bool { true }

    func offer(for kinds: [FileKind], availability: ToolAvailability) -> OperationOffer {
        !kinds.isEmpty && kinds.allSatisfy(ToolInput.isRaster) ? .enabled : .unavailable
    }

    func perform(inputs: [URL], context: JobContext) async throws -> [URL] {
        var parts: [String] = []
        for (index, input) in inputs.enumerated() {
            try Task.checkCancellation()
            try await ICloud.ensureAvailable(input)
            let loaded = try ImageEngine.load(input)
            parts.append(try VisionEngine.recognizeText(in: loaded.image))
            context.reportProgress(Double(index + 1) / Double(inputs.count))
        }
        let text = parts.joined(separator: "\n\n")
        guard await ToolInput.copyToClipboard(text) else { throw JobError.unknown("clipboard") }
        context.reportNote("Text zkopírován do schránky (\(text.count) znaků)")
        return []
    }
}

/// Reads QR codes / barcodes from one or more images into the clipboard.
struct ReadQROperation: Operation {
    var id: String { "read.qr" }
    var page: PageKind { .tools }
    var label: String { "ČÍST" }
    var symbol: String? { "qrcode.viewfinder" }
    var hint: String { "Přečíst QR kód" }
    var progressTitle: String { "Čtu QR kód" }
    var isCombining: Bool { true }

    func offer(for kinds: [FileKind], availability: ToolAvailability) -> OperationOffer {
        !kinds.isEmpty && kinds.allSatisfy(ToolInput.isRaster) ? .enabled : .unavailable
    }

    func perform(inputs: [URL], context: JobContext) async throws -> [URL] {
        var payloads: [String] = []
        var found = false
        for (index, input) in inputs.enumerated() {
            try Task.checkCancellation()
            try await ICloud.ensureAvailable(input)
            let loaded = try ImageEngine.load(input)
            do {
                payloads += try VisionEngine.readCodes(in: loaded.image)
                found = true
            } catch JobError.noQRCode where inputs.count > 1 {
                // One image without a code is fine in a batch; only an empty result as a whole is an error.
                Log.engine.info("No code in one of \(inputs.count) images")
            }
            context.reportProgress(Double(index + 1) / Double(inputs.count))
        }
        guard found else { throw JobError.noQRCode }
        let text = payloads.joined(separator: "\n")
        guard await ToolInput.copyToClipboard(text) else { throw JobError.unknown("clipboard") }
        let preview = text.count > 48 ? String(text.prefix(48)) + "…" : text
        context.reportNote("QR zkopírován do schránky: \(preview)")
        return []
    }
}

/// A QR code image from the contents of a short text file.
struct QRCodeOperation: Operation {
    static let maxCharacters = 1500

    var id: String { "qr.generate" }
    var page: PageKind { .tools }
    var label: String { "QR KÓD" }
    var symbol: String? { "qrcode" }
    var hint: String { "Vytvořit QR kód z textu" }
    var progressTitle: String { "Vytvářím QR kód" }

    func offer(for kinds: [FileKind], availability: ToolAvailability) -> OperationOffer {
        guard !kinds.isEmpty else { return .unavailable }
        let isText = kinds.allSatisfy { kind in
            if case .document(let format) = kind { format == .txt || format == .md } else { false }
        }
        return isText ? .enabled : .unavailable
    }

    func perform(inputs: [URL], context: JobContext) async throws -> [URL] {
        guard let input = inputs.first else { return [] }
        try await ICloud.ensureAvailable(input)
        let text: String
        do {
            text = try String(contentsOf: input, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            throw JobError.notApplicable("Tenhle text se nepodařilo přečíst (čekám UTF-8).")
        }
        guard !text.isEmpty else { throw JobError.notApplicable("Soubor je prázdný.") }
        guard text.count <= Self.maxCharacters else {
            throw JobError.notApplicable("Text je na QR kód moc dlouhý (nejvýš \(Self.maxCharacters) znaků).")
        }
        let output = try await context.produce(from: input, extension: "png", label: "QR") { destination in
            let image = try ImageToolsEngine.qrCode(for: text)
            try await ImageEngine.convert(
                ImageEngine.LoadedImage(image: image, metadata: [:], dpi: 72),
                to: .png, destination: destination, options: context.imageOptions, tools: context.tools
            )
        }
        context.reportProgress(1)
        return [output]
    }
}

// MARK: - Anotace / začernění

struct AnnotateJobOperation: Operation {
    let annotations: [Annotation]

    var id: String { "annotate.apply" }
    var page: PageKind { .tools }
    var label: String { "ANOTACE" }
    var hint: String { "Uložit anotace" }
    var progressTitle: String { "Ukládám anotace" }

    func offer(for kinds: [FileKind], availability: ToolAvailability) -> OperationOffer { .unavailable }

    /// „začerněno“ when the only marks are redactions, otherwise „anotace“.
    var nameLabel: String {
        let onlyRedactions = !annotations.isEmpty && annotations.allSatisfy { $0.kind == .redact }
        return onlyRedactions ? "začerněno" : "anotace"
    }

    func perform(inputs: [URL], context: JobContext) async throws -> [URL] {
        guard let input = inputs.first else { return [] }
        try await ICloud.ensureAvailable(input)
        let availability = ToolAvailability.current(locator: context.tools)
        let format = ImageToolsEngine.outputFormat(for: FileKind(url: input), availability: availability)
        let output = try await context.produce(from: input, extension: format.fileExtension, label: nameLabel) { destination in
            let loaded = try ImageEngine.load(input)
            let rendered = try AnnotationRenderer.render(loaded.image, annotations: annotations)
            // Metadata is left out on purpose: an annotated or redacted picture is usually about to be shared.
            try await ImageEngine.convert(
                ImageEngine.LoadedImage(image: rendered, metadata: [:], dpi: loaded.dpi),
                to: format, destination: destination, options: context.imageOptions, tools: context.tools
            )
        }
        context.reportProgress(1)
        return [output]
    }
}

struct AnnotateEditorOperation: InteractiveOperation {
    var id: String { "annotate.editor" }
    var page: PageKind { .tools }
    var label: String { "ANOTACE" }
    var symbol: String? { "pencil.tip" }
    var hint: String { "Anotovat nebo začernit" }
    var progressTitle: String { "Ukládám anotace" }

    func offer(for kinds: [FileKind], availability: ToolAvailability) -> OperationOffer {
        guard kinds.count == 1, let kind = kinds.first else { return .unavailable }
        return ToolInput.isRaster(kind) ? .enabled : .unavailable
    }

    @MainActor
    func openEditor(for urls: [URL], launch: @escaping @MainActor (any Operation, [URL]) -> Void) {
        guard let url = urls.first else { return }
        AnnotateEditorWindow.show(for: url) { annotations in
            launch(AnnotateJobOperation(annotations: annotations), [url])
        }
    }
}

// MARK: - Video / audio: zkrátit, rychlost, ztlumit, hlasitost

struct TrimJobOperation: Operation {
    let start: Double
    let end: Double
    let fastCopy: Bool

    var id: String { "trim.apply" }
    var page: PageKind { .tools }
    var label: String { "ZKRÁTIT" }
    var hint: String { "Zkrátit" }
    var progressTitle: String { "Zkracuji" }

    func offer(for kinds: [FileKind], availability: ToolAvailability) -> OperationOffer { .unavailable }

    func perform(inputs: [URL], context: JobContext) async throws -> [URL] {
        guard let input = inputs.first else { return [] }
        try await ICloud.ensureAvailable(input)
        guard end > start else { throw JobError.notApplicable("Konec musí být za začátkem.") }
        let isVideo = ToolInput.isVideo(FileKind(url: input))
        let action = MediaToolAction.trim(start: start, end: end, fastCopy: fastCopy)
        let ext = MediaToolsEngine.outputExtension(forInput: input, isVideo: isVideo)
        return [try await context.produce(from: input, extension: ext, label: action.nameLabel) { destination in
            try await MediaToolsEngine.perform(
                action, input: input, destination: destination, isVideo: isVideo,
                tools: context.tools, options: context.mediaOptions, progress: context.reportProgress
            )
        }]
    }
}

struct TrimEditorOperation: InteractiveOperation {
    var id: String { "trim.editor" }
    var page: PageKind { .tools }
    var label: String { "ZKRÁTIT" }
    var symbol: String? { "scissors" }
    var hint: String { "Zkrátit video nebo zvuk" }
    var progressTitle: String { "Zkracuji" }

    func offer(for kinds: [FileKind], availability: ToolAvailability) -> OperationOffer {
        guard kinds.count == 1, let kind = kinds.first, ToolInput.isMedia(kind) else { return .unavailable }
        return availability.has(.ffmpeg) ? .enabled : ToolInput.ffmpegMissing
    }

    @MainActor
    func openEditor(for urls: [URL], launch: @escaping @MainActor (any Operation, [URL]) -> Void) {
        guard let url = urls.first else { return }
        TrimEditorWindow.show(for: url) { start, end, fastCopy in
            launch(TrimJobOperation(start: start, end: end, fastCopy: fastCopy), [url])
        }
    }
}

struct SpeedOperation: Operation {
    let preset: SpeedPreset

    var id: String { "speed.\(preset.factor)" }
    var page: PageKind { .tools }
    var label: String { "RYCHLOST" }
    var symbol: String? { "gauge.with.needle" }
    var hint: String { preset.hint }
    var progressTitle: String { MediaToolAction.speed(preset.factor).progressTitle }

    func offer(for kinds: [FileKind], availability: ToolAvailability) -> OperationOffer {
        guard !kinds.isEmpty, kinds.allSatisfy(ToolInput.isMedia) else { return .unavailable }
        return availability.has(.ffmpeg) ? .enabled : ToolInput.ffmpegMissing
    }

    func perform(inputs: [URL], context: JobContext) async throws -> [URL] {
        try await MediaToolOperation.run(.speed(preset.factor), inputs: inputs, context: context)
    }
}

struct MuteOperation: Operation {
    var id: String { "mute" }
    var page: PageKind { .tools }
    var label: String { "ZTLUMIT" }
    var symbol: String? { "speaker.slash" }
    var hint: String { "Odstranit zvuk z videa" }
    var progressTitle: String { MediaToolAction.mute.progressTitle }

    func offer(for kinds: [FileKind], availability: ToolAvailability) -> OperationOffer {
        guard !kinds.isEmpty, kinds.allSatisfy(ToolInput.isVideo) else { return .unavailable }
        return availability.has(.ffmpeg) ? .enabled : ToolInput.ffmpegMissing
    }

    func perform(inputs: [URL], context: JobContext) async throws -> [URL] {
        try await MediaToolOperation.run(.mute, inputs: inputs, context: context)
    }
}

struct NormalizeOperation: Operation {
    var id: String { "normalize" }
    var page: PageKind { .tools }
    var label: String { "HLASITOST" }
    var symbol: String? { "waveform" }
    var hint: String { "Normalizovat hlasitost" }
    var progressTitle: String { MediaToolAction.normalize.progressTitle }

    func offer(for kinds: [FileKind], availability: ToolAvailability) -> OperationOffer {
        guard !kinds.isEmpty, kinds.allSatisfy(ToolInput.isMedia) else { return .unavailable }
        return availability.has(.ffmpeg) ? .enabled : ToolInput.ffmpegMissing
    }

    func perform(inputs: [URL], context: JobContext) async throws -> [URL] {
        try await MediaToolOperation.run(.normalize, inputs: inputs, context: context)
    }
}

/// Shared body of the one-step ffmpeg tools.
enum MediaToolOperation {
    static func run(_ action: MediaToolAction, inputs: [URL], context: JobContext) async throws -> [URL] {
        guard let input = inputs.first else { return [] }
        if context.tools.locate(.ffmpeg) == nil { throw JobError.toolMissing(.ffmpeg) }
        try await ICloud.ensureAvailable(input)
        let isVideo = ToolInput.isVideo(FileKind(url: input))
        let ext = MediaToolsEngine.outputExtension(forInput: input, isVideo: isVideo)
        return [try await context.produce(from: input, extension: ext, label: action.nameLabel) { destination in
            try await MediaToolsEngine.perform(
                action, input: input, destination: destination, isVideo: isVideo,
                tools: context.tools, options: context.mediaOptions, progress: context.reportProgress
            )
        }]
    }
}

// MARK: - PDF: rozdělit, sloučit, stránky

struct SplitPDFOperation: Operation {
    var id: String { "pdf.split" }
    var page: PageKind { .tools }
    var label: String { "ROZDĚLIT" }
    var symbol: String? { "square.split.2x1" }
    var hint: String { "Rozdělit na jednotlivé stránky" }
    var progressTitle: String { "Dělím PDF" }

    func offer(for kinds: [FileKind], availability: ToolAvailability) -> OperationOffer {
        !kinds.isEmpty && kinds.allSatisfy { $0 == .pdf } ? .enabled : .unavailable
    }

    func perform(inputs: [URL], context: JobContext) async throws -> [URL] {
        guard let input = inputs.first else { return [] }
        try await ICloud.ensureAvailable(input)
        let folder = try await context.claimFolder(for: input, label: "stránky")
        do {
            let stem = input.deletingPathExtension().lastPathComponent
            _ = try PDFToolsEngine.split(input, into: folder, stem: stem, progress: context.reportProgress)
            context.completeOutput(folder)
            return [folder]
        } catch {
            context.discardOutput(folder)
            throw error
        }
    }
}

struct MergePDFOperation: Operation {
    var id: String { "pdf.merge" }
    var page: PageKind { .tools }
    var label: String { "SLOUČIT" }
    var symbol: String? { "square.on.square" }
    var hint: String { "Sloučit do jednoho PDF" }
    var progressTitle: String { "Slučuji PDF" }
    var isCombining: Bool { true }

    func offer(for kinds: [FileKind], availability: ToolAvailability) -> OperationOffer {
        kinds.count >= 2 && kinds.allSatisfy { $0 == .pdf } ? .enabled : .unavailable
    }

    /// Natural order by file name (Finder's „1, 2, 10“), because the order of a drag is not reliable.
    static func ordered(_ inputs: [URL]) -> [URL] {
        inputs.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    func perform(inputs: [URL], context: JobContext) async throws -> [URL] {
        let sorted = Self.ordered(inputs)
        guard let first = sorted.first else { return [] }
        for input in sorted { try await ICloud.ensureAvailable(input) }
        let output = try await context.produce(from: first, extension: "pdf", label: "sloučeno") { destination in
            try PDFToolsEngine.merge(sorted, to: destination, progress: context.reportProgress)
        }
        return [output]
    }
}

/// The page editor's result: pages in their new order, minus deleted ones, with extra rotations.
struct PagePlanJobOperation: Operation {
    let plan: PagePlan

    var id: String { "pdf.pages.apply" }
    var page: PageKind { .tools }
    var label: String { "STRÁNKY" }
    var hint: String { "Uložit stránky" }
    var progressTitle: String { "Ukládám PDF" }

    func offer(for kinds: [FileKind], availability: ToolAvailability) -> OperationOffer { .unavailable }

    func perform(inputs: [URL], context: JobContext) async throws -> [URL] {
        guard let input = inputs.first else { return [] }
        try await ICloud.ensureAvailable(input)
        let output = try await context.produce(from: input, extension: "pdf", label: "upraveno") { destination in
            try PDFToolsEngine.apply(plan, to: input, destination: destination)
        }
        context.reportProgress(1)
        return [output]
    }
}

struct PageEditorOperation: InteractiveOperation {
    var id: String { "pdf.pages.editor" }
    var page: PageKind { .tools }
    var label: String { "STRÁNKY" }
    var symbol: String? { "square.grid.2x2" }
    var hint: String { "Přeuspořádat, smazat a otočit stránky" }
    var progressTitle: String { "Ukládám PDF" }

    func offer(for kinds: [FileKind], availability: ToolAvailability) -> OperationOffer {
        guard kinds.count == 1, let kind = kinds.first else { return .unavailable }
        return kind == .pdf ? .enabled : .unavailable
    }

    @MainActor
    func openEditor(for urls: [URL], launch: @escaping @MainActor (any Operation, [URL]) -> Void) {
        guard let url = urls.first else { return }
        PageEditorWindow.show(for: url) { plan in launch(PagePlanJobOperation(plan: plan), [url]) }
    }
}

// MARK: - Order on the wheel

extension OperationCatalog {
    /// Order matters: whatever the file type, the petals appear in this order (see the wheel pages).
    static let toolOperations: [any Operation] = [
        OperationGroup(
            id: "group.compress", label: "KOMPRESE", symbol: "arrow.down.right.and.arrow.up.left",
            hint: "Komprimovat…", children: CompressPreset.allCases.map { CompressOperation(preset: $0) }
        ),
        OperationGroup(
            id: "group.resize", label: "ROZMĚR", symbol: "arrow.up.left.and.arrow.down.right",
            hint: "Zmenšit rozměry…",
            children: (ResizePreset.imagePresets + ResizePreset.videoPresets).map { ResizeOperation(preset: $0) }
        ),
        TrimEditorOperation(),
        OperationGroup(
            id: "group.crop", label: "OŘEZ", symbol: "crop", hint: "Oříznout…",
            children: CropAspect.presets.map { CropOperation(aspect: $0) } + [CropEditorOperation()]
        ),
        SplitPDFOperation(),
        MergePDFOperation(),
        PageEditorOperation(),
        OperationGroup(
            id: "group.speed", label: "RYCHLOST", symbol: "gauge.with.needle", hint: "Změnit rychlost…",
            children: SpeedPreset.all.map { SpeedOperation(preset: $0) }
        ),
        OperationGroup(
            id: "group.orient", label: "OTOČIT", symbol: "rotate.right", hint: "Otočit nebo zrcadlit…",
            children: Orientation.allCases.map { OrientOperation(orientation: $0) }
        ),
        RemoveBackgroundOperation(),
        OperationGroup(
            id: "group.read", label: "ČÍST", symbol: "text.viewfinder", hint: "Přečíst text nebo QR kód…",
            children: [ReadTextOperation(), ReadQROperation()]
        ),
        AnnotateEditorOperation(),
        MuteOperation(),
        NormalizeOperation(),
        QRCodeOperation(),
        StripMetadataOperation(),
    ]
}
