import Foundation
import UniformTypeIdentifiers

/// What a dragged item is, as far as the wheel catalog cares. Detection goes through `UTType`.
enum FileKind: Hashable, Sendable {
    /// A raster image ImageIO can read; the format is nil for exotic ones (PSD, EXR…).
    case image(ImageFormat?)
    case rawImage
    case svg
    case pdf
    /// Video container ffmpeg / AVFoundation can read; the format is nil for ones Shiftwheel does not name.
    case video(MediaFormat?)
    case audio(MediaFormat?)
    /// Text document, spreadsheet or presentation (by extension).
    case document(DocumentFormat)
    case archive(ArchiveFormat)
    case folder
    case other

    /// Kinds the image engine accepts as input: raster, RAW, SVG and (first page of) PDF.
    var isImageInput: Bool {
        switch self {
        case .image, .rawImage, .svg, .pdf: true
        case .video, .audio, .document, .archive, .folder, .other: false
        }
    }

    var isMedia: Bool {
        switch self {
        case .video, .audio: true
        default: false
        }
    }

    /// Container / codec of a video or audio file, when it is one Shiftwheel knows.
    var mediaFormat: MediaFormat? {
        switch self {
        case .video(let format), .audio(let format): format
        default: nil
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

    static func detect(
        contentType: UTType?, isDirectory: Bool, isPackage: Bool, fileExtension: String? = nil, fileName: String? = nil
    ) -> FileKind {
        let document = fileExtension.flatMap(DocumentFormat.init(fileExtension:))
        if isPackage {
            // RTFD, Pages, Keynote and Numbers are bundles; any other bundle (an app…) is not ours.
            if let document, document.isPackage { return .document(document) }
            return .other
        }
        if isDirectory { return .folder }
        // Extension wins over the UTType here: DOCX/XLSX/EPUB/… conform to „zip“, many others have dynamic types.
        if let document { return .document(document) }
        let archiveName = fileName ?? fileExtension.map { "x." + $0 }
        if let archive = archiveName.flatMap(ArchiveFormat.init(fileName:)) { return .archive(archive) }
        let mediaFormat = fileExtension.flatMap(MediaFormat.init(fileExtension:))
        guard let type = contentType else { return media(from: mediaFormat) }
        // Order matters: SVG, RAW and PDF are detected before the generic image check
        // (SVG conforms to public.image, many RAW formats to TIFF).
        if type.conforms(to: .svg) { return .svg }
        if type.conforms(to: .rawImage) { return .rawImage }
        if type.conforms(to: .pdf) { return .pdf }
        if type.conforms(to: .image), ImageFormat.imageIOReadableTypes.contains(where: { type.conforms(to: $0) }) {
            return .image(ImageFormat(utType: type))
        }
        // UTType first, then the extension for what it does not know (MKV is a dynamic type).
        if type.conforms(to: .audio) { return .audio(mediaFormat?.isAudio == true ? mediaFormat : nil) }
        if type.conforms(to: .movie) { return .video(mediaFormat?.isVideo == true ? mediaFormat : nil) }
        return media(from: mediaFormat)
    }

    private static func media(from format: MediaFormat?) -> FileKind {
        guard let format else { return .other }
        return format.isVideo ? .video(format) : .audio(format)
    }

    init(url: URL) {
        let resolved = url.resolvingSymlinksInPath()
        let values = try? resolved.resourceValues(forKeys: [.contentTypeKey, .isDirectoryKey, .isPackageKey])
        let type = values?.contentType ?? UTType(filenameExtension: resolved.pathExtension)
        self = Self.detect(
            contentType: type,
            isDirectory: values?.isDirectory ?? false,
            isPackage: values?.isPackage ?? false,
            fileExtension: resolved.pathExtension,
            fileName: resolved.lastPathComponent
        )
    }

    /// Selections above this size are classified once per extension instead of once per file.
    static let perExtensionThreshold = 64

    /// Kinds for a whole selection. A huge selection (thousands of files) would otherwise cost one symlink
    /// resolution and one UTType lookup per file on the main thread, long before the wheel can open.
    /// Beyond `perExtensionThreshold` items, files with an extension share one lookup per extension;
    /// folders and extension-less items are always classified individually.
    static func kinds(for urls: [URL]) -> [FileKind] {
        guard urls.count > perExtensionThreshold else { return urls.map(FileKind.init(url:)) }
        var byExtension: [String: FileKind] = [:]
        return urls.map { url in
            let ext = url.pathExtension.lowercased()
            guard !ext.isEmpty, !url.hasDirectoryPath else { return FileKind(url: url) }
            if let known = byExtension[ext] { return known }
            let kind = FileKind(url: url)
            byExtension[ext] = kind
            return kind
        }
    }
}
