import Foundation
import PDFKit
import Quartz

/// PDF tools on PDFKit: compress, split, merge, reorder / delete / rotate pages, strip metadata.
/// New documents are assembled from copies of the source pages, so nothing of the source's catalog
/// (metadata, XMP, outlines) is carried over unless a tool wants it.
enum PDFToolsEngine {
    /// Opens a PDF; an encrypted one that needs a password is reported as such.
    static func open(_ url: URL) throws -> PDFDocument {
        let path = url.path(percentEncoded: false)
        guard FileManager.default.fileExists(atPath: path) else { throw JobError.inputMissing }
        guard FileManager.default.isReadableFile(atPath: path) else { throw JobError.unreadable }
        guard let document = PDFDocument(url: url) else { throw JobError.corrupt }
        if document.isLocked, !document.unlock(withPassword: "") { throw JobError.passwordProtected }
        guard document.pageCount > 0 else { throw JobError.corrupt }
        return document
    }

    static func pageCount(of url: URL) -> Int? {
        PDFDocument(url: url).map(\.pageCount)
    }

    // MARK: - Compress

    static func compress(_ input: URL, to destination: URL, level: PDFCompressionLevel) throws {
        let document = try open(input)
        try Task.checkCancellation()
        guard let filter = imageFilter(for: level) else {
            throw JobError.notApplicable("Kompresní filtr pro PDF se nepodařilo připravit.")
        }
        let options: [PDFDocumentWriteOption: Any] = [PDFDocumentWriteOption(rawValue: "QuartzFilter"): filter]
        guard document.write(to: destination, withOptions: options) else { throw JobError.cannotWrite }
    }

    /// A Quartz filter that re-encodes embedded images as JPEG and caps their longer side.
    /// PDFKit's own `saveImagesAsJPEG` / `optimizeImagesForScreen` options leave existing images untouched.
    private static func imageFilter(for level: PDFCompressionLevel) -> QuartzFilter? {
        let (quality, maxSide): (Double, Int) = switch level {
        case .light: (0.8, 3000)
        case .balanced: (0.55, 1600)
        case .strong: (0.3, 1000)
        }
        let scaling: [String: Any] = [
            "ImageScaleFactor": 1.0, "ImageScaleInterpolate": true, "ImageSizeMax": maxSide, "ImageSizeMin": 128,
        ]
        let images: [String: Any] = [
            "Compression Quality": quality, "ImageCompression": "ImageJPEGCompress", "ImageScaleSettings": scaling,
        ]
        return QuartzFilter(properties: [
            "Name": "Shiftwheel",
            "FilterType": 1,
            "Domains": ["Applications": true],
            "FilterData": ["ColorSettings": ["ImageSettings": images]],
        ])
    }

    // MARK: - Assemble

    /// Every page as its own PDF in `folder`, named `stem 01.pdf`, `stem 02.pdf`…; returns the files in page order.
    static func split(
        _ input: URL, into folder: URL, stem: String, progress: @Sendable (Double) -> Void = { _ in }
    ) throws -> [URL] {
        let document = try open(input)
        let count = document.pageCount
        guard count > 1 else { throw JobError.notApplicable("Tohle PDF má jen jednu stránku.") }
        let width = max(2, String(count).count)
        var outputs: [URL] = []
        for index in 0..<count {
            try Task.checkCancellation()
            guard let page = document.page(at: index), let copy = page.copy() as? PDFPage else { throw JobError.corrupt }
            let single = PDFDocument()
            single.insert(copy, at: 0)
            let number = String(index + 1)
            let padded = String(repeating: "0", count: width - number.count) + number
            let name = OutputNamer.candidateName(stem: "\(stem) \(padded)", extension: "pdf", attempt: 1)
            let url = folder.appendingPathComponent(name, isDirectory: false)
            guard single.write(to: url) else { throw JobError.cannotWrite }
            outputs.append(url)
            progress(Double(index + 1) / Double(count))
        }
        return outputs
    }

    /// One PDF out of several, in the order given.
    static func merge(_ inputs: [URL], to destination: URL, progress: @Sendable (Double) -> Void = { _ in }) throws {
        guard inputs.count >= 2 else { throw JobError.notApplicable("Ke sloučení jsou potřeba aspoň dvě PDF.") }
        let merged = PDFDocument()
        for (number, input) in inputs.enumerated() {
            try Task.checkCancellation()
            let source = try open(input)
            for index in 0..<source.pageCount {
                guard let page = source.page(at: index), let copy = page.copy() as? PDFPage else { throw JobError.corrupt }
                merged.insert(copy, at: merged.pageCount)
            }
            progress(Double(number + 1) / Double(inputs.count))
        }
        guard merged.write(to: destination) else { throw JobError.cannotWrite }
    }

    /// Writes the pages of `plan` (order, deletions, extra rotations) as a new PDF.
    static func apply(_ plan: PagePlan, to input: URL, destination: URL) throws {
        let source = try open(input)
        guard !plan.entries.isEmpty else { throw JobError.notApplicable("Nezbyla žádná stránka, kterou by šlo uložit.") }
        let result = PDFDocument()
        for entry in plan.entries {
            try Task.checkCancellation()
            guard let page = source.page(at: entry.sourceIndex), let copy = page.copy() as? PDFPage else {
                throw JobError.corrupt
            }
            copy.rotation = (((copy.rotation + entry.extraRotation) % 360) + 360) % 360
            result.insert(copy, at: result.pageCount)
        }
        guard result.write(to: destination) else { throw JobError.cannotWrite }
    }

    /// Rotates every page (flips are not possible for a PDF).
    static func rotate(_ input: URL, to destination: URL, orientation: Orientation) throws {
        guard let delta = orientation.pdfRotationDelta else {
            throw JobError.notApplicable("PDF jde jen otočit, ne zrcadlit.")
        }
        let source = try open(input)
        var plan = PagePlan(pageCount: source.pageCount)
        for index in plan.entries.indices { plan.rotate(at: index, by: delta) }
        try apply(plan, to: input, destination: destination)
    }

    /// Copies the pages into a new document: no title, author, keywords, XMP or outline.
    static func stripMetadata(_ input: URL, to destination: URL) throws {
        let source = try open(input)
        let result = PDFDocument()
        for index in 0..<source.pageCount {
            try Task.checkCancellation()
            guard let page = source.page(at: index), let copy = page.copy() as? PDFPage else { throw JobError.corrupt }
            result.insert(copy, at: result.pageCount)
        }
        result.documentAttributes = [:]
        guard result.write(to: destination) else { throw JobError.cannotWrite }
    }
}
