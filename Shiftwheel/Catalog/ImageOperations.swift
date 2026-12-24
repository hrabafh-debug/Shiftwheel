import Foundation

/// „Převést“ → one output format for one image.
struct ConvertImageOperation: Operation {
    let format: ImageFormat

    var id: String { "convert-image.\(format.rawValue)" }
    var page: PageKind { .convert }
    var label: String { format.label }
    var hint: String { "→ \(format.label)" }
    var progressTitle: String { "Převádím na \(format.label)" }

    func offer(for kinds: [FileKind], availability: ToolAvailability) -> OperationOffer {
        guard !kinds.isEmpty, kinds.allSatisfy(\.isImageInput) else { return .unavailable }
        // Nothing to do when every file already is in this format.
        if kinds.allSatisfy({ $0.imageFormat == format }) { return .unavailable }
        switch format {
        case .pdf:
            return .enabled
        case .webp:
            return availability.has(.cwebp) ? .enabled : .disabled(hint: "Chybí cwebp – brew install webp")
        default:
            // E.g. AVIF on a Mac whose ImageIO cannot write it: hidden rather than broken.
            return availability.imageIOCanWrite(format) ? .enabled : .unavailable
        }
    }

    func perform(inputs: [URL], context: JobContext) async throws -> [URL] {
        guard let input = inputs.first else { return [] }
        try await ICloud.ensureAvailable(input)
        if FileKind(url: input) == .pdf, PDFPagesExport.supports(format) {
            return try await PDFPagesExport.run(pdf: input, naming: input, format: format, context: context)
        }
        let destination = try await context.claimOutput(for: input, extension: format.fileExtension)
        do {
            try await ImageEngine.convert(
                input, to: format, destination: destination, options: context.imageOptions, tools: context.tools
            )
            context.completeOutput(destination)
            return [destination]
        } catch {
            context.discardOutput(destination)
            throw error
        }
    }
}

/// „Převést“ → several images into one PDF, one page per image.
struct CombineImagesToPDFOperation: Operation {
    var id: String { "combine-images.pdf" }
    var page: PageKind { .convert }
    var label: String { "JEDNO PDF" }
    var symbol: String? { "doc.on.doc" }
    var hint: String { "→ jedno PDF" }
    var progressTitle: String { "Skládám do jednoho PDF" }
    var isCombining: Bool { true }

    func offer(for kinds: [FileKind], availability: ToolAvailability) -> OperationOffer {
        let combinable = kinds.allSatisfy { kind in
            switch kind {
            case .image, .rawImage, .svg: true
            case .pdf, .video, .audio, .document, .archive, .folder, .other: false
            }
        }
        return kinds.count >= 2 && combinable ? .enabled : .unavailable
    }

    func perform(inputs: [URL], context: JobContext) async throws -> [URL] {
        guard let first = inputs.first else { return [] }
        for input in inputs {
            try await ICloud.ensureAvailable(input)
        }
        let destination = try await context.claimOutput(for: first, extension: ImageFormat.pdf.fileExtension)
        do {
            try ImageEngine.combineToPDF(inputs, destination: destination, options: context.imageOptions, progress: context.reportProgress)
            context.completeOutput(destination)
            return [destination]
        } catch {
            context.discardOutput(destination)
            throw error
        }
    }
}
