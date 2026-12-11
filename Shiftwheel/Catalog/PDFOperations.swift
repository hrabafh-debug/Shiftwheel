import Foundation

/// „Převést“ → PDF as plain text (the text layer; a scan has none).
struct ConvertPDFToTextOperation: Operation {
    var id: String { "convert-pdf.txt" }
    var page: PageKind { .convert }
    var label: String { "TXT" }
    var hint: String { "→ TXT" }
    var progressTitle: String { "Čtu text z PDF" }

    func offer(for kinds: [FileKind], availability: ToolAvailability) -> OperationOffer {
        !kinds.isEmpty && kinds.allSatisfy { $0 == .pdf } ? .enabled : .unavailable
    }

    func perform(inputs: [URL], context: JobContext) async throws -> [URL] {
        guard let input = inputs.first else { return [] }
        try await ICloud.ensureAvailable(input)
        let text = try PDFEngine.text(of: input)
        let destination = try await context.claimOutput(for: input, extension: "txt")
        do {
            try Task.checkCancellation()
            try Data(text.utf8).write(to: destination)
            context.reportProgress(1)
            context.completeOutput(destination)
            return [destination]
        } catch {
            context.discardOutput(destination)
            throw Self.mapWriteError(error)
        }
    }

    private static func mapWriteError(_ error: Error) -> Error {
        if error is CancellationError || error is JobError { return error }
        let code = (error as NSError).code
        return code == NSFileWriteOutOfSpaceError ? JobError.diskFull : JobError.writeFailed(code: Int32(truncatingIfNeeded: code))
    }
}

/// Every page of a PDF as a picture. One page → `name.png` next to the original; several → a folder `name`
/// holding `name 01.png`, `name 02.png`…
enum PDFPagesExport {
    static func run(pdf: URL, naming: URL, format: ImageFormat, context: JobContext) async throws -> [URL] {
        let document = try ImageEngine.openPDF(pdf)
        let count = document.numberOfPages
        guard count > 0 else { throw JobError.corrupt }

        if count == 1 {
            let destination = try await context.claimOutput(for: naming, extension: format.fileExtension)
            do {
                let loaded = try ImageEngine.renderPDFPage(document, number: 1, dpi: context.imageOptions.pdfRenderDPI)
                try await ImageEngine.convert(loaded, to: format, destination: destination,
                                              options: context.imageOptions, tools: context.tools)
                context.reportProgress(1)
                context.completeOutput(destination)
                return [destination]
            } catch {
                context.discardOutput(destination)
                throw error
            }
        }

        let folder = try await context.claimFolder(for: naming)
        do {
            let stem = naming.deletingPathExtension().lastPathComponent
            let width = max(2, String(count).count)
            for number in 1...count {
                try Task.checkCancellation()
                let padded = String(repeating: "0", count: width - String(number).count) + String(number)
                let name = OutputNamer.candidateName(stem: "\(stem) \(padded)", extension: format.fileExtension, attempt: 1)
                let loaded = try ImageEngine.renderPDFPage(document, number: number, dpi: context.imageOptions.pdfRenderDPI)
                try await ImageEngine.convert(loaded, to: format, destination: folder.appendingPathComponent(name),
                                              options: context.imageOptions, tools: context.tools)
                context.reportProgress(Double(number) / Double(count))
            }
            context.completeOutput(folder)
            return [folder]
        } catch {
            context.discardOutput(folder)
            throw error
        }
    }

    /// Formats where one picture per page makes sense (an icon of every page does not).
    static func supports(_ format: ImageFormat) -> Bool {
        switch format {
        case .pdf, .ico, .icns: false
        default: true
        }
    }
}
