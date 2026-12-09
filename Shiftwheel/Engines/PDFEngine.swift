import Foundation
import PDFKit

/// Reading PDFs: text extraction. (Rendering pages to bitmaps lives in `ImageEngine`, which already owns the pixels.)
enum PDFEngine {
    /// All text of the document, pages separated by a blank line.
    /// A scan without a text layer gives `JobError.noText`.
    static func text(of url: URL) throws -> String {
        let path = url.path(percentEncoded: false)
        guard FileManager.default.fileExists(atPath: path) else { throw JobError.inputMissing }
        guard FileManager.default.isReadableFile(atPath: path) else { throw JobError.unreadable }
        guard let document = PDFDocument(url: url) else { throw JobError.corrupt }
        if document.isLocked, !document.unlock(withPassword: "") { throw JobError.passwordProtected }

        var pages: [String] = []
        for index in 0..<document.pageCount {
            try Task.checkCancellation()
            guard let text = document.page(at: index)?.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty else { continue }
            pages.append(text)
        }
        guard !pages.isEmpty else { throw JobError.noText }
        return pages.joined(separator: "\n\n") + "\n"
    }
}
