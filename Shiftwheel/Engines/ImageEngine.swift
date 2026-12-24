import AppKit
import CoreGraphics
import ImageIO

/// Page size of a PDF made from pictures.
enum PDFPageStyle: String, Codable, CaseIterable, Sendable, Identifiable {
    case image, a4

    var id: String { rawValue }

    var title: String {
        switch self {
        case .image: "Přesně podle obrázku"
        case .a4: "A4 s okraji"
        }
    }
}

/// Image conversion on ImageIO / CoreGraphics; WebP goes through `cwebp`.
/// Input may be any raster image ImageIO reads, RAW, SVG and PDF (first page). Pixels are rotated according to
/// EXIF orientation on load (and the orientation tag reset), colour profiles travel with the image.
enum ImageEngine {
    struct Options: Sendable, Equatable {
        var jpegQuality = 0.85
        var heicQuality = 0.8
        var avifQuality = 0.7
        var webpQuality = 85
        /// Resolution PDF pages are rendered at when a PDF is read as an image.
        var pdfRenderDPI = 300.0
        /// Page an image gets when it is converted to PDF.
        var pdfPage = PDFPageStyle.image
        /// Leave transparent areas of the image transparent in the PDF (white paper otherwise).
        var pdfKeepsTransparency = true
    }

    struct LoadedImage {
        let image: CGImage
        let metadata: [CFString: Any]
        let dpi: Double
    }

    static let defaultPDFRenderDPI = 300.0
    private static let svgMinSide = 2048.0
    private static let maxRenderSide = 8192.0
    private static let icnsSizes = [16, 32, 64, 128, 256, 512, 1024]

    // MARK: - Public API

    static func convert(
        _ input: URL,
        to format: ImageFormat,
        destination: URL,
        options: Options = .init(),
        tools: ToolLocator = ToolLocator()
    ) async throws {
        try Task.checkCancellation()
        let loaded = try load(input, pdfDPI: options.pdfRenderDPI)
        try await convert(loaded, to: format, destination: destination, options: options, tools: tools)
    }

    /// Writes an already loaded image (e.g. one rendered PDF page) in `format`.
    static func convert(
        _ loaded: LoadedImage,
        to format: ImageFormat,
        destination: URL,
        options: Options = .init(),
        tools: ToolLocator = ToolLocator()
    ) async throws {
        try Task.checkCancellation()
        switch format {
        case .pdf:
            try writePDF([loaded], to: destination, options: options)
        case .webp:
            try await writeWebP(loaded, to: destination, quality: options.webpQuality, tools: tools)
        default:
            try write(try prepared(loaded.image, for: format), as: format, metadata: loaded.metadata,
                      to: destination, options: options)
        }
    }

    /// One PDF page per image, in the given order.
    static func combineToPDF(
        _ inputs: [URL], destination: URL, options: Options = .init(), progress: @Sendable (Double) -> Void = { _ in }
    ) throws {
        var pages: [LoadedImage] = []
        for (index, input) in inputs.enumerated() {
            try Task.checkCancellation()
            pages.append(try load(input))
            progress(Double(index + 1) / Double(inputs.count + 1))
        }
        try writePDF(pages, to: destination, options: options)
        progress(1)
    }

    static func load(_ url: URL, pdfDPI: Double = defaultPDFRenderDPI) throws -> LoadedImage {
        let path = url.path(percentEncoded: false)
        guard FileManager.default.fileExists(atPath: path) else { throw JobError.inputMissing }
        guard FileManager.default.isReadableFile(atPath: path) else { throw JobError.unreadable }
        switch FileKind(url: url) {
        case .pdf: return try renderPDFFirstPage(url, dpi: pdfDPI)
        case .svg: return try renderSVG(url)
        case .image, .rawImage: return try loadRaster(url)
        case .video, .audio, .document, .archive, .folder, .other: throw JobError.unsupportedInput
        }
    }

    // MARK: - Reading

    private static func loadRaster(_ url: URL) throws -> LoadedImage {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions),
              CGImageSourceGetCount(source) > 0 else { throw JobError.corrupt }

        let index = bestFrameIndex(in: source)
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] ?? [:]
        let width = properties[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = properties[kCGImagePropertyPixelHeight] as? Int ?? 0

        // The thumbnail API with a max size of the full image applies the EXIF orientation without downscaling.
        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(width, height, 1) ,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, thumbnailOptions as CFDictionary) else {
            throw JobError.corrupt
        }
        let dpi = properties[kCGImagePropertyDPIWidth] as? Double ?? 72
        return LoadedImage(image: image, metadata: properties, dpi: dpi)
    }

    /// ICO / ICNS hold several sizes – take the largest. Everything else (also animated GIF) uses the first frame.
    private static func bestFrameIndex(in source: CGImageSource) -> Int {
        let count = CGImageSourceGetCount(source)
        guard count > 1, let type = CGImageSourceGetType(source) as String?,
              type == "com.microsoft.ico" || type == "com.apple.icns" else { return 0 }
        var best = (index: 0, pixels: 0)
        for index in 0..<count {
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let pixels = (properties?[kCGImagePropertyPixelWidth] as? Int ?? 0)
                * (properties?[kCGImagePropertyPixelHeight] as? Int ?? 0)
            if pixels > best.pixels { best = (index, pixels) }
        }
        return best.index
    }

    private static func renderPDFFirstPage(_ url: URL, dpi: Double) throws -> LoadedImage {
        try renderPDFPage(try openPDF(url), number: 1, dpi: dpi)
    }

    /// Opens a PDF for rendering; an encrypted one that needs a password is reported as such.
    static func openPDF(_ url: URL) throws -> CGPDFDocument {
        let path = url.path(percentEncoded: false)
        guard FileManager.default.fileExists(atPath: path) else { throw JobError.inputMissing }
        guard FileManager.default.isReadableFile(atPath: path) else { throw JobError.unreadable }
        guard let document = CGPDFDocument(url as CFURL) else { throw JobError.corrupt }
        if document.isEncrypted, !document.unlockWithPassword("") { throw JobError.passwordProtected }
        return document
    }

    /// One PDF page (1-based) as a bitmap at `dpi` (300 by default) on white, longest side capped at 8192 px.
    static func renderPDFPage(_ document: CGPDFDocument, number: Int, dpi: Double = defaultPDFRenderDPI) throws -> LoadedImage {
        guard let page = document.page(at: number) else { throw JobError.corrupt }

        var box = page.getBoxRect(.cropBox)
        if page.rotationAngle % 180 != 0 { box = CGRect(x: 0, y: 0, width: box.height, height: box.width) }
        guard box.width > 0, box.height > 0 else { throw JobError.corrupt }
        let scale = min(max(dpi, 36) / 72, maxRenderSide / max(box.width, box.height))
        let size = CGSize(width: (box.width * scale).rounded(.up), height: (box.height * scale).rounded(.up))

        guard let context = makeContext(width: Int(size.width), height: Int(size.height), space: nil, alpha: .premultipliedLast) else {
            throw JobError.cannotEncode("bitmap")
        }
        let canvas = CGRect(origin: .zero, size: size)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(canvas)
        // getDrawingTransform never scales a page up, so scale to the render size first and let it handle rotation.
        context.scaleBy(x: size.width / box.width, y: size.height / box.height)
        context.concatenate(page.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: box.size), rotate: 0, preserveAspectRatio: true))
        context.drawPDFPage(page)
        guard let image = context.makeImage() else { throw JobError.corrupt }
        return LoadedImage(image: image, metadata: [:], dpi: max(dpi, 36))
    }

    private static func renderSVG(_ url: URL) throws -> LoadedImage {
        guard let nsImage = NSImage(contentsOf: url), nsImage.size.width > 0, nsImage.size.height > 0 else {
            throw JobError.corrupt
        }
        let longest = max(nsImage.size.width, nsImage.size.height)
        let scale = min(max(longest, svgMinSide), maxRenderSide) / longest
        let width = max(Int((nsImage.size.width * scale).rounded()), 1)
        let height = max(Int((nsImage.size.height * scale).rounded()), 1)
        guard let context = makeContext(width: width, height: height, space: nil, alpha: .premultipliedLast) else {
            throw JobError.cannotEncode("bitmap")
        }
        let graphics = NSGraphicsContext(cgContext: context, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        nsImage.draw(in: CGRect(x: 0, y: 0, width: width, height: height), from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        guard let image = context.makeImage() else { throw JobError.corrupt }
        return LoadedImage(image: image, metadata: [:], dpi: 72)
    }

    // MARK: - Writing

    private static func write(
        _ image: CGImage,
        as format: ImageFormat,
        metadata: [CFString: Any],
        to url: URL,
        options: Options
    ) throws {
        guard let type = format.utType?.identifier,
              let destination = CGImageDestinationCreateWithURL(url as CFURL, type as CFString, 1, nil) else {
            throw JobError.cannotEncode(format.label)
        }
        var properties: [CFString: Any] = format.carriesMetadata ? normalizedMetadata(metadata) : [:]
        switch format {
        case .jpeg: properties[kCGImageDestinationLossyCompressionQuality] = options.jpegQuality
        case .heic: properties[kCGImageDestinationLossyCompressionQuality] = options.heicQuality
        case .avif: properties[kCGImageDestinationLossyCompressionQuality] = options.avifQuality
        case .icns where image.width == 64 || image.width == 1024:
            // These two sizes exist in ICNS only as „@2x“ variants; without 144 DPI ImageIO refuses to write them.
            properties[kCGImagePropertyDPIWidth] = 144
            properties[kCGImagePropertyDPIHeight] = 144
        default: break
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            Log.engine.error("ImageIO could not finalize \(format.label, privacy: .public)")
            throw isLowOnSpace(near: url) ? JobError.diskFull : JobError.cannotEncode(format.label)
        }
    }

    /// EXIF / TIFF / GPS / IPTC survive the conversion; the orientation is reset because the pixels are already upright.
    private static func normalizedMetadata(_ properties: [CFString: Any]) -> [CFString: Any] {
        var result: [CFString: Any] = [:]
        for key in [kCGImagePropertyExifDictionary, kCGImagePropertyTIFFDictionary,
                    kCGImagePropertyGPSDictionary, kCGImagePropertyIPTCDictionary] {
            if let dictionary = properties[key] { result[key] = dictionary }
        }
        result[kCGImagePropertyOrientation] = 1
        if var tiff = result[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            tiff[kCGImagePropertyTIFFOrientation] = 1
            result[kCGImagePropertyTIFFDictionary] = tiff
        }
        return result
    }

    private static func writeWebP(_ loaded: LoadedImage, to destination: URL, quality: Int, tools: ToolLocator) async throws {
        guard let cwebp = tools.locate(.cwebp) else { throw JobError.toolMissing(.cwebp) }
        let workDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("shiftwheel-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workDirectory, withIntermediateDirectories: true)
        defer {
            do { try FileManager.default.removeItem(at: workDirectory) } catch {
                Log.engine.error("Could not remove temp dir: \(error.localizedDescription, privacy: .public)")
            }
        }
        // cwebp only reads PNG/JPEG/TIFF, so every input goes through a lossless PNG that keeps alpha and ICC profile.
        let intermediate = workDirectory.appendingPathComponent("input.png")
        try write(loaded.image, as: .png, metadata: loaded.metadata, to: intermediate, options: .init())
        try Task.checkCancellation()

        let result = try await ProcessRunner.run(
            executable: cwebp,
            arguments: ["-quiet", "-mt", "-q", String(min(max(quality, 0), 100)), "-metadata", "all",
                        intermediate.path(percentEncoded: false), "-o", destination.path(percentEncoded: false)]
        )
        guard result.status == 0 else {
            throw isLowOnSpace(near: destination) ? JobError.diskFull : JobError.toolFailed(.cwebp, detail: result.stderrTail)
        }
    }

    /// A4 in PostScript points.
    static let a4PageSize = CGSize(width: 595.276, height: 841.89)
    /// Page margin around the image (0.5 in).
    static let pdfPageMargin = 36.0

    /// Where an image goes on an A4 page: portrait or landscape to match the image, fitted inside the margins
    /// (aspect ratio kept, scaled up or down) and centred.
    static func pdfPlacement(forImageSize size: CGSize) -> (page: CGRect, image: CGRect) {
        let landscape = size.width > size.height
        let page = CGRect(
            x: 0, y: 0,
            width: landscape ? a4PageSize.height : a4PageSize.width,
            height: landscape ? a4PageSize.width : a4PageSize.height
        )
        let area = page.insetBy(dx: pdfPageMargin, dy: pdfPageMargin)
        guard size.width > 0, size.height > 0 else { return (page, area) }
        let scale = min(area.width / size.width, area.height / size.height)
        let fitted = CGSize(width: size.width * scale, height: size.height * scale)
        let origin = CGPoint(x: area.midX - fitted.width / 2, y: area.midY - fitted.height / 2)
        return (page, CGRect(origin: origin, size: fitted))
    }

    /// Longest side of a page made to fit its image (A3); only the page gets smaller, no pixels are lost.
    static let maxImagePageSide = 1190.55

    /// A page exactly as large as the image at its own resolution – no margins, nothing scaled up.
    static func imagePageSize(pixels size: CGSize, dpi: Double) -> CGSize {
        let resolution = dpi.isFinite && dpi >= 36 ? dpi : 72
        let natural = CGSize(width: size.width * 72 / resolution, height: size.height * 72 / resolution)
        let scale = min(1, maxImagePageSide / max(natural.width, natural.height, 1))
        return CGSize(width: max(natural.width * scale, 1), height: max(natural.height * scale, 1))
    }

    /// One page per image.
    private static func writePDF(_ pages: [LoadedImage], to url: URL, options: Options) throws {
        guard let context = CGContext(url as CFURL, mediaBox: nil, nil) else { throw JobError.cannotEncode("PDF") }
        for page in pages {
            try Task.checkCancellation()
            let pixels = CGSize(width: page.image.width, height: page.image.height)
            var box: CGRect
            let imageRect: CGRect
            switch options.pdfPage {
            case .image:
                box = CGRect(origin: .zero, size: imagePageSize(pixels: pixels, dpi: page.dpi))
                imageRect = box
            case .a4:
                let placement = pdfPlacement(forImageSize: pixels)
                box = placement.page
                imageRect = placement.image
            }
            context.beginPage(mediaBox: &box)
            if !options.pdfKeepsTransparency {
                context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
                context.fill(box)
            }
            context.interpolationQuality = .high
            context.draw(page.image, in: imageRect)
            context.endPage()
        }
        context.closePDF()
    }

    // MARK: - Pixel preparation

    /// JPEG / BMP have no alpha → white background; ICO is capped at 256 px and ICNS padded to a standard square size.
    private static func prepared(_ image: CGImage, for format: ImageFormat) throws -> CGImage {
        var result = image
        if !format.supportsAlpha, hasAlpha(result) {
            result = try flattenedOnWhite(result)
        }
        switch format {
        case .ico: return try fitted(result, side: min(max(result.width, result.height), 256))
        case .icns:
            let longest = max(result.width, result.height)
            return try fitted(result, side: icnsSizes.first { $0 >= longest } ?? 1024)
        default: return result
        }
    }

    static func hasAlpha(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: false
        default: true
        }
    }

    private static func flattenedOnWhite(_ image: CGImage) throws -> CGImage {
        let canvas = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        guard let context = makeContext(width: image.width, height: image.height, space: image.colorSpace, alpha: .noneSkipLast) else {
            throw JobError.cannotEncode("JPG")
        }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(canvas)
        context.draw(image, in: canvas)
        guard let result = context.makeImage() else { throw JobError.cannotEncode("JPG") }
        return result
    }

    /// Scales down to fit (never up) and centres on a transparent `side`×`side` square.
    private static func fitted(_ image: CGImage, side: Int) throws -> CGImage {
        let longest = Double(max(image.width, image.height))
        let scale = min(1, Double(side) / longest)
        let width = Double(image.width) * scale
        let height = Double(image.height) * scale
        guard let context = makeContext(width: side, height: side, space: image.colorSpace, alpha: .premultipliedLast) else {
            throw JobError.cannotEncode("ikonu")
        }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: (Double(side) - width) / 2, y: (Double(side) - height) / 2, width: width, height: height))
        guard let result = context.makeImage() else { throw JobError.cannotEncode("ikonu") }
        return result
    }

    /// 8-bit RGB context in the given colour space (sRGB when it is missing or unsuitable for bitmaps).
    static func makeContext(width: Int, height: Int, space: CGColorSpace?, alpha: CGImageAlphaInfo) -> CGContext? {
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)
        let candidates = [space.flatMap { $0.model == .rgb ? $0 : nil }, srgb].compactMap { $0 }
        for candidate in candidates {
            if let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: candidate, bitmapInfo: alpha.rawValue
            ) {
                return context
            }
        }
        return nil
    }

    private static func isLowOnSpace(near url: URL) -> Bool {
        let folder = url.deletingLastPathComponent()
        guard let values = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityKey]),
              let free = values.volumeAvailableCapacity else { return false }
        return free < 10_000_000
    }
}
