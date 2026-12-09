import Foundation

/// Document, spreadsheet and presentation formats Shiftwheel recognises on input (by file extension – UTTypes
/// for these are unreliable and many are dynamic).
enum DocumentFormat: String, CaseIterable, Sendable, Hashable {
    // Text documents
    case txt, md, html, rtf, rtfd, doc, docx, odt, epub, pages
    // Spreadsheets
    case xlsx, xls, ods, csv, tsv, numbers
    // Presentations
    case pptx, ppt, odp, key

    enum Category: Sendable {
        case text, spreadsheet, presentation
    }

    var category: Category {
        switch self {
        case .txt, .md, .html, .rtf, .rtfd, .doc, .docx, .odt, .epub, .pages: .text
        case .xlsx, .xls, .ods, .csv, .tsv, .numbers: .spreadsheet
        case .pptx, .ppt, .odp, .key: .presentation
        }
    }

    init?(fileExtension: String) {
        switch fileExtension.lowercased() {
        case "htm": self = .html
        case "markdown", "mdown", "mkd": self = .md
        case "text": self = .txt
        case let other: self.init(rawValue: other)
        }
    }

    init?(url: URL) {
        self.init(fileExtension: url.pathExtension)
    }

    /// Formats that Finder usually stores as bundles (directories).
    var isPackage: Bool {
        switch self {
        case .rtfd, .pages, .numbers, .key: true
        default: false
        }
    }

    /// The matching output format, when this one can be produced too (used to hide „convert to the same“).
    var asTarget: DocumentTarget? {
        DocumentTarget(rawValue: rawValue)
    }
}

/// Output formats of the document conversions (everything the „Převést“ wheel offers for documents).
enum DocumentTarget: String, CaseIterable, Sendable, Hashable {
    case pdf, docx, txt, html, rtf, md, epub, odt, doc
    case csv, tsv, xlsx, ods
    case pptx, odp
    /// Slides as pictures (one per slide).
    case png, jpg

    var label: String { rawValue.uppercased() }
    var fileExtension: String { rawValue }
    var hint: String { "→ \(label)" }
    var progressTitle: String { "Převádím na \(label)" }

    var imageFormat: ImageFormat? {
        switch self {
        case .png: .png
        case .jpg: .jpeg
        default: nil
        }
    }
}

/// Which engine does a document conversion.
enum DocumentRoute: Sendable, Equatable {
    /// textutil, the built-in Markdown renderer, a TextKit PDF writer, CSV/TSV rewriting.
    case native
    case pandoc
    case libreOffice

    var requiredTool: ExternalTool? {
        switch self {
        case .native: nil
        case .pandoc: .pandoc
        case .libreOffice: .soffice
        }
    }

    var missingToolHint: String {
        switch self {
        case .native: ""
        case .pandoc: "Chybí pandoc – brew install pandoc"
        case .libreOffice: "Chybí LibreOffice – brew install --cask libreoffice"
        }
    }
}

/// Pure mapping source format → target → engines. Native means built into macOS; pandoc and LibreOffice are used
/// only when they are already installed.
enum DocumentPlan {
    private static let nativeSources: Set<DocumentFormat> = [.txt, .md, .html, .rtf, .rtfd, .doc, .docx, .odt]
    private static let nativeTargets: Set<DocumentTarget> = [.pdf, .txt, .html, .rtf, .docx, .doc, .odt]
    /// Office text formats where LibreOffice lays pages out far better than the native TextKit writer.
    private static let officeSources: Set<DocumentFormat> = [.doc, .docx, .odt, .rtf]

    /// Engines able to convert `source` to `target`, in order of preference. Empty = not possible.
    static func routes(from source: DocumentFormat, to target: DocumentTarget) -> [DocumentRoute] {
        if source.asTarget == target { return [] }
        switch source.category {
        case .text: return textRoutes(from: source, to: target)
        case .spreadsheet: return spreadsheetRoutes(from: source, to: target)
        case .presentation:
            return [.pdf, .png, .jpg, .pptx, .odp].contains(target) ? [.libreOffice] : []
        }
    }

    private static func textRoutes(from source: DocumentFormat, to target: DocumentTarget) -> [DocumentRoute] {
        if source == .pages {
            return [.pdf, .docx].contains(target) ? [.libreOffice] : []
        }
        if nativeSources.contains(source), nativeTargets.contains(target) {
            return target == .pdf && officeSources.contains(source) ? [.libreOffice, .native] : [.native]
        }
        // Only pandoc writes Markdown and EPUB, and only it reads EPUB.
        let pandocPairs: [DocumentTarget: Set<DocumentFormat>] = [
            .md: [.html, .docx, .odt, .rtf, .epub],
            .epub: [.md, .html, .docx, .odt, .rtf, .txt],
            .docx: [.epub], .html: [.epub], .txt: [.epub], .rtf: [.epub], .odt: [.epub],
        ]
        return pandocPairs[target]?.contains(source) == true ? [.pandoc] : []
    }

    private static func spreadsheetRoutes(from source: DocumentFormat, to target: DocumentTarget) -> [DocumentRoute] {
        switch (source, target) {
        case (.csv, .tsv), (.tsv, .csv): return [.native]
        case (_, .pdf), (_, .csv), (_, .tsv), (_, .xlsx), (_, .ods): return [.libreOffice]
        default: return []
        }
    }

    static func isAvailable(_ route: DocumentRoute, _ availability: ToolAvailability) -> Bool {
        route.requiredTool.map(availability.has) ?? true
    }

    /// The route that will actually run (first one whose tool exists).
    static func route(from source: DocumentFormat, to target: DocumentTarget, availability: ToolAvailability) -> DocumentRoute? {
        routes(from: source, to: target).first { isAvailable($0, availability) }
    }

    static func offer(from source: DocumentFormat, to target: DocumentTarget, availability: ToolAvailability) -> OperationOffer {
        let candidates = routes(from: source, to: target)
        guard let first = candidates.first else { return .unavailable }
        return candidates.contains { isAvailable($0, availability) } ? .enabled : .disabled(hint: first.missingToolHint)
    }
}
