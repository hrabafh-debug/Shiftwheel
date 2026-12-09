import Foundation

/// Command lines of the document tools – pure functions, unit-tested without running anything.
enum TextutilArguments {
    /// `format` is textutil's own name: txt, rtf, html, docx, doc, odt.
    /// HTML without a declared charset is read as UTF-8 (textutil would guess Latin-1 and garble Czech letters);
    /// remote resources get a short timeout so an offline page does not hang the job.
    static func build(
        input: URL, format: String, output: URL, isHTMLInput: Bool, assumeUTF8: Bool = false, baseURL: URL? = nil,
        forcedInputFormat: String? = nil
    ) -> [String] {
        var arguments = ["-convert", format, "-output", output.path(percentEncoded: false)]
        // Without it textutil quietly reads a broken .docx as plain text; forced, it reports an error instead.
        if let forcedInputFormat { arguments += ["-format", forcedInputFormat] }
        if isHTMLInput {
            arguments += ["-timeout", "10"]
            if assumeUTF8 { arguments += ["-inputencoding", "UTF-8"] }
            if let baseURL { arguments += ["-baseurl", baseURL.absoluteString] }
        }
        return arguments + ["--", input.path(percentEncoded: false)]
    }

    /// Input formats textutil can be told to expect (binary / structured ones where garbage must not pass as text).
    static func forcedFormat(for source: DocumentFormat) -> String? {
        switch source {
        case .doc, .docx, .odt, .rtf: source.rawValue
        default: nil
        }
    }

    /// textutil prints „Error reading …“ but still exits 0.
    static func reportsReadError(_ stderr: String) -> Bool {
        stderr.contains("Error reading")
    }

    /// True when the HTML says which encoding it uses (a BOM or a charset / encoding declaration near the top).
    static func declaresCharset(_ head: Data) -> Bool {
        if head.starts(with: [0xEF, 0xBB, 0xBF]) || head.starts(with: [0xFF, 0xFE]) || head.starts(with: [0xFE, 0xFF]) {
            return true
        }
        let text = String(decoding: head.prefix(4096), as: UTF8.self).lowercased()
        return text.contains("charset") || text.contains("encoding=")
    }
}

enum PandocArguments {
    static func build(input: URL, source: DocumentFormat, target: DocumentTarget, output: URL, title: String) -> [String] {
        var arguments = ["-f", reader(for: source), "-t", writer(for: target)]
        switch target {
        case .html, .rtf, .epub: arguments.append("--standalone")
        case .md, .txt: arguments.append("--wrap=none")
        default: break
        }
        // An EPUB without a title is invalid; the file name is the best guess.
        if target == .epub || target == .html { arguments += ["--metadata", "title=\(title)"] }
        return arguments + ["-o", output.path(percentEncoded: false), input.path(percentEncoded: false)]
    }

    static func reader(for format: DocumentFormat) -> String {
        switch format {
        case .md, .txt: "markdown"
        case .html: "html"
        case .docx: "docx"
        case .odt: "odt"
        case .rtf: "rtf"
        case .epub: "epub"
        default: format.rawValue
        }
    }

    static func writer(for target: DocumentTarget) -> String {
        switch target {
        case .md: "gfm"
        case .txt: "plain"
        case .html: "html5"
        case .epub: "epub3"
        default: target.rawValue
        }
    }
}

enum LibreOfficeArguments {
    /// Headless conversion into `outputDirectory`. A throwaway profile keeps it independent of a running LibreOffice.
    static func build(input: URL, target: DocumentTarget, outputDirectory: URL, profileDirectory: URL) -> [String] {
        [
            "-env:UserInstallation=\(profileDirectory.absoluteString)",
            "--headless", "--norestore", "--nolockcheck", "--nodefault", "--nologo",
            "--convert-to", filter(for: target),
            "--outdir", outputDirectory.path(percentEncoded: false),
            input.path(percentEncoded: false),
        ]
    }

    /// Value of `--convert-to`: extension, optionally with a filter name (and options for CSV: delimiter, quote,
    /// UTF-8, first line, …).
    static func filter(for target: DocumentTarget) -> String {
        switch target {
        case .csv: "csv:Text - txt - csv (StarCalc):44,34,76,1"
        case .tsv: "csv:Text - txt - csv (StarCalc):9,34,76,1"
        case .txt: "txt:Text"
        default: target.fileExtension
        }
    }
}
