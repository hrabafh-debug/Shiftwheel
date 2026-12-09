import ImageIO
import UniformTypeIdentifiers

/// Image formats Shiftwheel can write (and recognise on input).
enum ImageFormat: String, CaseIterable, Sendable, Hashable {
    case png, jpeg, webp, heic, pdf, tiff, gif, bmp, avif, icns, ico

    var fileExtension: String { self == .jpeg ? "jpg" : rawValue }
    var label: String { self == .jpeg ? "JPG" : rawValue.uppercased() }

    var utType: UTType? {
        switch self {
        case .png: .png
        case .jpeg: .jpeg
        case .webp: .webP
        case .heic: .heic
        case .pdf: .pdf
        case .tiff: .tiff
        case .gif: .gif
        case .bmp: .bmp
        case .avif: UTType("public.avif")
        case .icns: .icns
        case .ico: .ico
        }
    }

    /// JPEG and BMP cannot hold transparency – it is filled with white.
    var supportsAlpha: Bool {
        switch self {
        case .jpeg, .bmp: false
        default: true
        }
    }

    /// Formats where ImageIO stores EXIF / GPS / IPTC dictionaries.
    var carriesMetadata: Bool {
        switch self {
        case .jpeg, .png, .heic, .tiff, .avif: true
        default: false
        }
    }

    /// Maps a file type to the matching format (HEIF counts as HEIC); nil for exotic types.
    init?(utType: UTType) {
        if utType == .heif {
            self = .heic
            return
        }
        for format in Self.allCases {
            if let type = format.utType, utType.conforms(to: type) {
                self = format
                return
            }
        }
        return nil
    }

    // MARK: - ImageIO capabilities of this Mac

    static let imageIOWritableTypeIdentifiers: Set<String> =
        Set((CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? [])

    static let imageIOReadableTypes: [UTType] =
        ((CGImageSourceCopyTypeIdentifiers() as? [String]) ?? []).compactMap { UTType($0) }
}
