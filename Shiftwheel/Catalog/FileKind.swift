import Foundation
import UniformTypeIdentifiers

/// What a dragged item is, as far as the wheel catalog cares. Detection goes through `UTType`.
enum FileKind: Hashable, Sendable {
    /// A raster image ImageIO can read; the format is nil for exotic ones (PSD, EXR…).
    case image(ImageFormat?)
    case rawImage
    case svg
    case pdf
    case folder
    case other

    /// Kinds the image engine accepts as input: raster, RAW, SVG and (first page of) PDF.
    var isImageInput: Bool {
        switch self {
        case .image, .rawImage, .svg, .pdf: true
        case .folder, .other: false
        }
    }

    /// Format of the file itself when it is one of the output formats (used to hide „convert to the same“).
    var imageFormat: ImageFormat? {
        switch self {
        case .image(let format): format
        case .pdf: .pdf
        default: nil
        }
    }

    static func detect(contentType: UTType?, isDirectory: Bool, isPackage: Bool) -> FileKind {
        if isPackage { return .other }
        if isDirectory { return .folder }
        guard let type = contentType else { return .other }
        // Order matters: SVG, RAW and PDF are detected before the generic image check
        // (SVG conforms to public.image, many RAW formats to TIFF).
        if type.conforms(to: .svg) { return .svg }
        if type.conforms(to: .rawImage) { return .rawImage }
        if type.conforms(to: .pdf) { return .pdf }
        if type.conforms(to: .image), ImageFormat.imageIOReadableTypes.contains(where: { type.conforms(to: $0) }) {
            return .image(ImageFormat(utType: type))
        }
        return .other
    }

    init(url: URL) {
        let resolved = url.resolvingSymlinksInPath()
        let values = try? resolved.resourceValues(forKeys: [.contentTypeKey, .isDirectoryKey, .isPackageKey])
        let type = values?.contentType ?? UTType(filenameExtension: resolved.pathExtension)
        self = Self.detect(
            contentType: type,
            isDirectory: values?.isDirectory ?? false,
            isPackage: values?.isPackage ?? false
        )
    }
}
