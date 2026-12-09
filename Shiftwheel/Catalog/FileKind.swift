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
    case folder
    case other

    /// Kinds the image engine accepts as input: raster, RAW, SVG and (first page of) PDF.
    var isImageInput: Bool {
        switch self {
        case .image, .rawImage, .svg, .pdf: true
        case .video, .audio, .folder, .other: false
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

    static func detect(contentType: UTType?, isDirectory: Bool, isPackage: Bool, fileExtension: String? = nil) -> FileKind {
        if isPackage { return .other }
        if isDirectory { return .folder }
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
            fileExtension: resolved.pathExtension
        )
    }
}
