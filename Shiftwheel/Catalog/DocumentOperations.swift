import Foundation

/// „Převést“ → one target format for one document, spreadsheet or presentation.
struct ConvertDocumentOperation: Operation {
    let target: DocumentTarget

    var id: String { "convert-document.\(target.rawValue)" }
    var page: PageKind { .convert }
    var label: String { target.label }
    var hint: String { target.hint }
    var progressTitle: String { target.progressTitle }

    func offer(for kinds: [FileKind], availability: ToolAvailability) -> OperationOffer {
        let offers = kinds.map { kind -> OperationOffer in
            guard case .document(let format) = kind else { return .unavailable }
            return DocumentPlan.offer(from: format, to: target, availability: availability)
        }
        guard !offers.isEmpty, !offers.contains(.unavailable) else { return .unavailable }
        // One file without its tool greys the petal for the whole selection.
        return offers.first { $0 != .enabled } ?? .enabled
    }

    func perform(inputs: [URL], context: JobContext) async throws -> [URL] {
        guard let input = inputs.first else { return [] }
        guard let format = DocumentFormat(url: input) else { throw JobError.unsupportedInput }
        try await ICloud.ensureAvailable(input)

        // Fail before anything is created when the only way to do this is a tool that is not installed.
        let availability = ToolAvailability.current(locator: context.tools)
        guard DocumentPlan.route(from: format, to: target, availability: availability) != nil else {
            let missing = DocumentPlan.routes(from: format, to: target).first?.requiredTool
            throw missing.map(JobError.toolMissing) ?? JobError.unsupportedInput
        }

        if let imageFormat = target.imageFormat {
            return try await exportSlides(input, as: imageFormat, context: context)
        }

        let destination = try await context.claimOutput(for: input, extension: target.fileExtension)
        do {
            try await DocumentEngine.convert(
                input, from: format, to: target, destination: destination, tools: context.tools,
                progress: context.reportProgress
            )
            context.completeOutput(destination)
            return [destination]
        } catch {
            context.discardOutput(destination)
            throw error
        }
    }

    /// Slides → pictures: LibreOffice makes a PDF in a scratch folder, whose pages are then rendered one by one.
    private func exportSlides(_ input: URL, as format: ImageFormat, context: JobContext) async throws -> [URL] {
        let workspace = try TemporaryWorkspace.make()
        defer { workspace.cleanup() }
        let pdf = try await DocumentEngine.libreOfficeConvert(input, to: .pdf, workspace: workspace, tools: context.tools)
        return try await PDFPagesExport.run(pdf: pdf, naming: input, format: format, context: context)
    }
}
