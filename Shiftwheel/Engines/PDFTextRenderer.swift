import AppKit
import CoreGraphics

/// Lays rich text out on pages and writes a PDF (TextKit; no WebKit, no main thread). Used for documents that are
/// converted to PDF without LibreOffice: txt, rtf, html, docx, doc, odt, markdown.
enum PDFTextRenderer {
    struct PageGeometry {
        var size = CGSize(width: 595, height: 842)        // A4
        var margins = NSEdgeInsets(top: 62, left: 62, bottom: 62, right: 62)

        var contentSize: CGSize {
            CGSize(width: size.width - margins.left - margins.right, height: size.height - margins.top - margins.bottom)
        }
    }

    private static let maxPages = 5000

    /// Reads an RTF (converted from the real source by textutil) and writes `destination` as PDF.
    static func render(rtf url: URL, to destination: URL, usesDocumentPageSetup: Bool = true) throws {
        let data = try Data(contentsOf: url)
        var attributes: NSDictionary?
        let text: NSAttributedString
        do {
            text = try NSAttributedString(
                data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: &attributes
            )
        } catch {
            Log.engine.error("RTF could not be read: \(error.localizedDescription, privacy: .public)")
            throw JobError.corrupt
        }
        try render(text, page: usesDocumentPageSetup ? geometry(from: attributes) : PageGeometry(), to: destination)
    }

    /// Paper size and margins stored in the document, when sensible; A4 with ~2.2 cm margins otherwise.
    static func geometry(from attributes: NSDictionary?) -> PageGeometry {
        var geometry = PageGeometry()
        guard let attributes else { return geometry }
        if let size = (attributes[NSAttributedString.DocumentAttributeKey.paperSize] as? NSValue)?.sizeValue,
           (200...2000).contains(size.width), (200...3000).contains(size.height) {
            geometry.size = size
        }
        func margin(_ key: NSAttributedString.DocumentAttributeKey) -> CGFloat? {
            (attributes[key] as? NSNumber).map { CGFloat($0.doubleValue) }.flatMap { (0...200).contains($0) ? $0 : nil }
        }
        geometry.margins = NSEdgeInsets(
            top: margin(.topMargin) ?? 62, left: margin(.leftMargin) ?? 62,
            bottom: margin(.bottomMargin) ?? 62, right: margin(.rightMargin) ?? 62
        )
        if geometry.contentSize.width < 100 || geometry.contentSize.height < 100 { geometry = PageGeometry() }
        return geometry
    }

    static func render(_ source: NSAttributedString, page: PageGeometry, to destination: URL) throws {
        let storage = NSTextStorage(attributedString: source)
        // Dynamic colours would follow the app's appearance; paper is always black on white.
        storage.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            if value == nil { storage.addAttribute(.foregroundColor, value: NSColor.black, range: range) }
        }
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)

        var containers: [NSTextContainer] = []
        while containers.count < maxPages {
            try Task.checkCancellation()
            let container = NSTextContainer(size: page.contentSize)
            container.lineFragmentPadding = 0
            layout.addTextContainer(container)
            containers.append(container)
            let range = layout.glyphRange(for: container)
            // Done when everything is placed; an empty page means something unbreakable – stop rather than loop.
            if NSMaxRange(range) >= layout.numberOfGlyphs || range.length == 0 { break }
        }

        var mediaBox = CGRect(origin: .zero, size: page.size)
        guard let pdf = CGContext(destination as CFURL, mediaBox: &mediaBox, nil) else { throw JobError.cannotEncode("PDF") }
        for container in containers {
            try Task.checkCancellation()
            let range = layout.glyphRange(for: container)
            pdf.beginPDFPage(nil)
            pdf.saveGState()
            // TextKit draws top-down; PDF's origin is bottom-left.
            pdf.translateBy(x: 0, y: page.size.height)
            pdf.scaleBy(x: 1, y: -1)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: pdf, flipped: true)
            let origin = CGPoint(x: page.margins.left, y: page.margins.top)
            layout.drawBackground(forGlyphRange: range, at: origin)
            layout.drawGlyphs(forGlyphRange: range, at: origin)
            NSGraphicsContext.restoreGraphicsState()
            pdf.restoreGState()
            pdf.endPDFPage()
        }
        pdf.closePDF()
    }
}
