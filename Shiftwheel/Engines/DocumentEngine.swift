import CoreGraphics
import Foundation

/// Document / spreadsheet / presentation conversion. `DocumentPlan` chooses the route:
/// native (textutil + built-in renderers), pandoc or LibreOffice – the latter two only when installed.
enum DocumentEngine {
    private static let textutil = URL(fileURLWithPath: "/usr/bin/textutil")

    /// Converts `input` into `destination` (a file the caller has claimed with `OutputNamer`).
    /// Picture targets (slides → PNG/JPG) are not handled here – see `ConvertDocumentOperation`.
    static func convert(
        _ input: URL,
        from format: DocumentFormat,
        to target: DocumentTarget,
        destination: URL,
        tools: ToolLocator = ToolLocator(),
        progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws {
        try Task.checkCancellation()
        try checkReadable(input)
        let availability = ToolAvailability.current(locator: tools)
        let routes = DocumentPlan.routes(from: format, to: target)
        let usable = routes.filter { DocumentPlan.isAvailable($0, availability) }
        guard let first = routes.first else { throw JobError.unsupportedInput }
        guard !usable.isEmpty else {
            throw first.requiredTool.map(JobError.toolMissing) ?? JobError.unsupportedInput
        }

        for (index, route) in usable.enumerated() {
            do {
                try await run(route, input: input, format: format, target: target, destination: destination, tools: tools)
                progress(1)
                return
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // LibreOffice failing on a DOCX is not the end: the native writer may still manage a PDF.
                if index == usable.count - 1 || (error as? JobError) == .cancelled { throw error }
                Log.engine.info("\(String(describing: route), privacy: .public) failed, trying the next route")
            }
        }
    }

    private static func run(
        _ route: DocumentRoute, input: URL, format: DocumentFormat, target: DocumentTarget,
        destination: URL, tools: ToolLocator
    ) async throws {
        switch route {
        case .native: try await nativeConvert(input, from: format, to: target, destination: destination)
        case .pandoc: try await pandocConvert(input, from: format, to: target, destination: destination, tools: tools)
        case .libreOffice:
            let workspace = try TemporaryWorkspace.make()
            defer { workspace.cleanup() }
            let converted = try await libreOfficeConvert(input, to: target, workspace: workspace, tools: tools)
            try Task.checkCancellation()
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: converted)
        }
    }

    private static func checkReadable(_ input: URL) throws {
        let path = input.path(percentEncoded: false)
        guard FileManager.default.fileExists(atPath: path) else { throw JobError.inputMissing }
        guard FileManager.default.isReadableFile(atPath: path) else { throw JobError.unreadable }
    }

    // MARK: - Native

    private static func nativeConvert(
        _ input: URL, from format: DocumentFormat, to target: DocumentTarget, destination: URL
    ) async throws {
        if format.category == .spreadsheet {
            let converted = SeparatedValues.convert(try readText(input), to: target, from: format)
            try write(Data(converted.utf8), to: destination)
            return
        }

        let workspace = try TemporaryWorkspace.make()
        defer { workspace.cleanup() }
        var source = input
        var sourceFormat = format
        var baseURL: URL?
        if format == .md {
            let html = MarkdownRenderer.document(
                from: try readText(input), title: input.deletingPathExtension().lastPathComponent
            )
            let htmlURL = workspace.url.appendingPathComponent("input.html")
            try write(Data(html.utf8), to: htmlURL)
            if target == .html {
                try write(Data(html.utf8), to: destination)
                return
            }
            source = htmlURL
            sourceFormat = .html
            baseURL = input.deletingLastPathComponent()   // so relative images in the Markdown still resolve
        }

        if target == .pdf, sourceFormat == .html {
            do {
                try await webKitPDF(source, original: input, workspace: workspace, destination: destination)
                return
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                Log.engine.error("WebKit could not make the PDF, using the text layout: \(error.localizedDescription, privacy: .public)")
            }
        }

        if target == .pdf {
            var rtf = source
            if sourceFormat != .rtf {
                rtf = workspace.url.appendingPathComponent("input.rtf")
                try await runTextutil(source, sourceFormat: sourceFormat, format: "rtf", output: rtf, baseURL: baseURL)
            }
            try Task.checkCancellation()
            // Page setup is trusted only where the author could have made one; textutil's default for HTML / text is US Letter.
            try PDFTextRenderer.render(rtf: rtf, to: destination, usesDocumentPageSetup: [.rtf, .doc, .docx, .odt].contains(sourceFormat))
        } else {
            try await runTextutil(source, sourceFormat: sourceFormat, format: target.fileExtension, output: destination, baseURL: baseURL)
        }
    }

    /// Lays the page out with WebKit. It loads a copy with a `<base>` pointing to the original's folder, so relative
    /// pictures and styles are found wherever they are (`../css` too), and Czech letters survive a missing charset.
    private static func webKitPDF(
        _ html: URL, original: URL, workspace: TemporaryWorkspace, destination: URL
    ) async throws {
        let folder = original.deletingLastPathComponent()
        let page = workspace.url.appendingPathComponent("page.html")
        try write(try pageForWebKit(html, folder: folder), to: page)
        let output = workspace.url.appendingPathComponent("page.pdf")
        // The copy lives in the scratch folder and its pictures next to the original.
        try await WebPDFRenderer.render(html: page, readAccess: URL(fileURLWithPath: "/"), to: output)
        try Task.checkCancellation()
        guard let pdf = CGPDFDocument(output as CFURL), pdf.numberOfPages > 0 else { throw JobError.cannotEncode("PDF") }
        try write(try Data(contentsOf: output), to: destination)
    }

    private static func pageForWebKit(_ html: URL, folder: URL) throws -> Data {
        var data = try Data(contentsOf: html)
        var charset = ""
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            guard let text = String(data: data, encoding: .utf16) else { throw JobError.corrupt }
            data = Data(text.utf8)
            charset = "<meta charset=\"utf-8\">"
        } else if data.starts(with: [0xEF, 0xBB, 0xBF]) {
            data = Data(data.dropFirst(3))
            charset = "<meta charset=\"utf-8\">"
        } else if !TextutilArguments.declaresCharset(data.prefix(4096)) {
            data = Data(try readText(html).utf8)
            charset = "<meta charset=\"utf-8\">"
        }
        // Read access is wide, so a downloaded page must not be able to embed other local documents.
        let policy = "<meta http-equiv=\"Content-Security-Policy\" content=\"frame-src 'none'; object-src 'none'\">"
        // The doctype has to stay first, or WebKit falls into quirks mode and lays the page out differently.
        let head = String(decoding: data.prefix(1024), as: UTF8.self)
        let doctype = head.range(of: "<!doctype html", options: .caseInsensitive) == nil ? "" : "<!DOCTYPE html>"
        // Percent-encoded, so plain ASCII in front of a page in any declared encoding.
        let base = folder.absoluteString.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
        return Data("\(doctype)\(charset)\(policy)<base href=\"\(base)\">\n".utf8) + data
    }

    private static func runTextutil(
        _ input: URL, sourceFormat: DocumentFormat, format: String, output: URL, baseURL: URL?
    ) async throws {
        let isHTML = sourceFormat == .html
        var assumeUTF8 = false
        if isHTML, let handle = try? FileHandle(forReadingFrom: input) {
            let head = (try? handle.read(upToCount: 4096)) ?? Data()
            try? handle.close()
            assumeUTF8 = !TextutilArguments.declaresCharset(head)
        }
        let arguments = TextutilArguments.build(
            input: input, format: format, output: output, isHTMLInput: isHTML, assumeUTF8: assumeUTF8, baseURL: baseURL,
            forcedInputFormat: TextutilArguments.forcedFormat(for: sourceFormat)
        )
        let result = try await ProcessRunner.run(executable: textutil, arguments: arguments)
        if TextutilArguments.reportsReadError(result.stderrTail) {
            Log.engine.error("textutil could not read the input: \(result.stderrTail, privacy: .public)")
            throw JobError.corrupt
        }
        guard result.status == 0 else {
            Log.engine.error("textutil exit \(result.status): \(result.stderrTail, privacy: .public)")
            throw failure(tool: "textutil", stderr: result.stderrTail, near: output)
        }
    }

    // MARK: - pandoc

    private static func pandocConvert(
        _ input: URL, from format: DocumentFormat, to target: DocumentTarget, destination: URL, tools: ToolLocator
    ) async throws {
        guard let pandoc = tools.locate(.pandoc) else { throw JobError.toolMissing(.pandoc) }
        let arguments = PandocArguments.build(
            input: input, source: format, target: target, output: destination,
            title: input.deletingPathExtension().lastPathComponent
        )
        let result = try await ProcessRunner.run(executable: pandoc, arguments: arguments)
        guard result.status == 0 else {
            Log.engine.error("pandoc exit \(result.status): \(result.stderrTail, privacy: .public)")
            throw isLowOnSpace(near: destination) ? JobError.diskFull : JobError.toolFailed(.pandoc, detail: result.stderrTail)
        }
    }

    // MARK: - LibreOffice

    /// Runs `soffice --headless --convert-to` and returns the converted file, which lives inside `workspace`.
    static func libreOfficeConvert(
        _ input: URL, to target: DocumentTarget, workspace: TemporaryWorkspace, tools: ToolLocator
    ) async throws -> URL {
        guard let soffice = tools.locate(.soffice) else { throw JobError.toolMissing(.soffice) }
        let outputDirectory = try workspace.subdirectory("out")
        let profile = try workspace.subdirectory("profile")
        let arguments = LibreOfficeArguments.build(
            input: input, target: target, outputDirectory: outputDirectory, profileDirectory: profile
        )
        let result = try await ProcessRunner.run(executable: soffice, arguments: arguments)
        // LibreOffice exits 0 even when it could not open the file – the result is whatever landed in the folder.
        let produced = (try? FileManager.default.contentsOfDirectory(
            at: outputDirectory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        )) ?? []
        guard result.status == 0, let file = produced.first else {
            Log.engine.error("soffice exit \(result.status): \(result.stderrTail, privacy: .public)")
            throw JobError.toolFailed(.soffice, detail: result.stderrTail)
        }
        return file
    }

    // MARK: - Helpers

    private static func readText(_ url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        if let text = String(data: data, encoding: .utf8) { return text }
        if let text = String(data: data, encoding: .windowsCP1250) { return text }
        throw JobError.corrupt
    }

    private static func write(_ data: Data, to url: URL) throws {
        do {
            try data.write(to: url)
        } catch {
            let code = (error as NSError).code
            throw code == NSFileWriteOutOfSpaceError ? JobError.diskFull : JobError.writeFailed(code: Int32(truncatingIfNeeded: code))
        }
    }

    private static func failure(tool: String, stderr: String, near output: URL) -> JobError {
        if isLowOnSpace(near: output) { return .diskFull }
        return .conversionFailed(tool: tool, detail: stderr)
    }

    private static func isLowOnSpace(near url: URL) -> Bool {
        let folder = url.deletingLastPathComponent()
        guard let values = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityKey]),
              let free = values.volumeAvailableCapacity else { return false }
        return free < 10_000_000
    }
}
