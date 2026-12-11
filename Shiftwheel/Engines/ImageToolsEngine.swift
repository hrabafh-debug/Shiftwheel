import CoreGraphics
import CoreImage
import Foundation
import ImageIO

/// Image tools on ImageIO / CoreGraphics: compress, resize, crop, rotate and flip, strip metadata, QR generation.
/// Results are saved in the input's own format when this Mac can write it, otherwise as PNG.
enum ImageToolsEngine {
    /// Format a tool saves its result in: the input's own when it is a good fit, else PNG.
    static func outputFormat(forInput format: ImageFormat?, availability: ToolAvailability) -> ImageFormat {
        guard let format else { return .png }
        switch format {
        case .jpeg, .png, .tiff, .bmp: return availability.imageIOCanWrite(format) ? format : .png
        case .heic, .avif: return availability.imageIOCanWrite(format) ? format : .png
        case .webp: return availability.has(.cwebp) ? .webp : .png
        // Animated GIFs would lose their frames, icons are tiny fixed-size sets, PDF is not a raster format.
        case .gif, .ico, .icns, .pdf: return .png
        }
    }

    static func outputFormat(for kind: FileKind, availability: ToolAvailability) -> ImageFormat {
        outputFormat(forInput: kind.imageFormat, availability: availability)
    }

    /// Formats „Komprimovat“ can shrink: lossy ones with a quality setting.
    static func isCompressible(_ format: ImageFormat?, availability: ToolAvailability) -> Bool {
        switch format {
        case .jpeg: true
        case .heic: availability.imageIOCanWrite(.heic)
        case .avif: availability.imageIOCanWrite(.avif)
        case .webp: availability.has(.cwebp)
        default: false
        }
    }

    /// Formats whose EXIF / GPS / IPTC / XMP ImageIO can remove without touching the pixels.
    static func canStripMetadata(_ format: ImageFormat?) -> Bool {
        format?.carriesMetadata ?? false
    }

    // MARK: - Compress / resize / crop / rotate

    static func compress(
        _ input: URL, to destination: URL, preset: CompressPreset, tools: ToolLocator, availability: ToolAvailability,
        compression: CompressionSettings = CompressionSettings()
    ) async throws {
        let loaded = try ImageEngine.load(input)
        let format = outputFormat(for: FileKind(url: input), availability: availability)
        let values = compression[preset]
        let options = ImageEngine.Options(
            jpegQuality: values.jpegQuality, heicQuality: values.heicQuality,
            avifQuality: values.avifQuality, webpQuality: values.webpQuality
        )
        try await ImageEngine.convert(loaded, to: format, destination: destination, options: options, tools: tools)
    }

    static func resize(
        _ input: URL, to destination: URL, preset: ResizePreset,
        options: ImageEngine.Options, tools: ToolLocator, availability: ToolAvailability
    ) async throws {
        let loaded = try ImageEngine.load(input)
        let size = CGSize(width: loaded.image.width, height: loaded.image.height)
        guard let target = ResizeMath.targetSize(for: size, preset: preset) else {
            throw JobError.notApplicable("Obrázek už je stejně malý nebo menší než \(preset.label).")
        }
        let resized = try scaled(loaded.image, to: target)
        try await save(resized, like: loaded, from: input, to: destination, options: options, tools: tools, availability: availability)
    }

    /// Crops to `rect` (pixels, origin top-left).
    static func crop(
        _ input: URL, to destination: URL, rect: CGRect,
        options: ImageEngine.Options, tools: ToolLocator, availability: ToolAvailability
    ) async throws {
        let loaded = try ImageEngine.load(input)
        let result = try cropped(loaded.image, to: rect)
        try await save(result, like: loaded, from: input, to: destination, options: options, tools: tools, availability: availability)
    }

    static func crop(
        _ input: URL, to destination: URL, aspect: CropAspect,
        options: ImageEngine.Options, tools: ToolLocator, availability: ToolAvailability
    ) async throws {
        let loaded = try ImageEngine.load(input)
        let size = CGSize(width: loaded.image.width, height: loaded.image.height)
        let rect = CropMath.centeredRect(in: size, ratio: aspect.ratio(forImageSize: size))
        let result = try cropped(loaded.image, to: rect)
        try await save(result, like: loaded, from: input, to: destination, options: options, tools: tools, availability: availability)
    }

    static func orient(
        _ input: URL, to destination: URL, orientation: Orientation,
        options: ImageEngine.Options, tools: ToolLocator, availability: ToolAvailability
    ) async throws {
        let loaded = try ImageEngine.load(input)
        let result = try oriented(loaded.image, orientation)
        try await save(result, like: loaded, from: input, to: destination, options: options, tools: tools, availability: availability)
    }

    /// Writes `image` with the metadata and DPI of `original`, in the format a tool uses for `input`.
    static func save(
        _ image: CGImage, like original: ImageEngine.LoadedImage, from input: URL, to destination: URL,
        options: ImageEngine.Options, tools: ToolLocator, availability: ToolAvailability
    ) async throws {
        let format = outputFormat(for: FileKind(url: input), availability: availability)
        try await ImageEngine.convert(
            ImageEngine.LoadedImage(image: image, metadata: original.metadata, dpi: original.dpi),
            to: format, destination: destination, options: options, tools: tools
        )
    }

    // MARK: - Pixel operations

    static func cropped(_ image: CGImage, to rect: CGRect) throws -> CGImage {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let clipped = rect.integral.intersection(bounds)
        guard clipped.width >= 1, clipped.height >= 1, let result = image.cropping(to: clipped) else {
            throw JobError.notApplicable("Výřez je prázdný.")
        }
        return result
    }

    static func scaled(_ image: CGImage, to size: CGSize) throws -> CGImage {
        let width = max(Int(size.width.rounded()), 1)
        let height = max(Int(size.height.rounded()), 1)
        let alpha: CGImageAlphaInfo = ImageEngine.hasAlpha(image) ? .premultipliedLast : .noneSkipLast
        guard let context = ImageEngine.makeContext(width: width, height: height, space: image.colorSpace, alpha: alpha) else {
            throw JobError.cannotEncode("bitmap")
        }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let result = context.makeImage() else { throw JobError.cannotEncode("bitmap") }
        return result
    }

    static func oriented(_ image: CGImage, _ orientation: Orientation) throws -> CGImage {
        let width = CGFloat(image.width), height = CGFloat(image.height)
        let swaps = orientation == .clockwise || orientation == .counterClockwise
        let alpha: CGImageAlphaInfo = ImageEngine.hasAlpha(image) ? .premultipliedLast : .noneSkipLast
        guard let context = ImageEngine.makeContext(
            width: swaps ? image.height : image.width, height: swaps ? image.width : image.height,
            space: image.colorSpace, alpha: alpha
        ) else { throw JobError.cannotEncode("bitmap") }
        context.interpolationQuality = .none
        switch orientation {
        case .clockwise:
            context.translateBy(x: 0, y: width)
            context.rotate(by: -.pi / 2)
        case .counterClockwise:
            context.translateBy(x: height, y: 0)
            context.rotate(by: .pi / 2)
        case .upsideDown:
            context.translateBy(x: width, y: height)
            context.rotate(by: .pi)
        case .flipHorizontal:
            context.translateBy(x: width, y: 0)
            context.scaleBy(x: -1, y: 1)
        case .flipVertical:
            context.translateBy(x: 0, y: height)
            context.scaleBy(x: 1, y: -1)
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let result = context.makeImage() else { throw JobError.cannotEncode("bitmap") }
        return result
    }

    // MARK: - Metadata

    /// Writes a copy without EXIF, GPS, IPTC, TIFF camera data and XMP; only the display orientation is kept.
    static func stripMetadata(_ input: URL, to destination: URL) throws {
        guard let source = CGImageSourceCreateWithURL(input as CFURL, nil), CGImageSourceGetCount(source) > 0,
              let type = CGImageSourceGetType(source),
              let writer = CGImageDestinationCreateWithURL(destination as CFURL, type, 1, nil) else {
            throw JobError.corrupt
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        var removal: [CFString: Any] = [:]
        for key in [
            kCGImagePropertyExifDictionary, kCGImagePropertyExifAuxDictionary, kCGImagePropertyGPSDictionary,
            kCGImagePropertyIPTCDictionary, kCGImagePropertyTIFFDictionary, kCGImagePropertyMakerAppleDictionary,
            kCGImagePropertyMakerCanonDictionary, kCGImagePropertyMakerNikonDictionary, kCGImagePropertyJFIFDictionary,
            kCGImagePropertyPNGDictionary, kCGImagePropertyCIFFDictionary,
        ] {
            removal[key] = kCFNull
        }
        if let orientation = properties[kCGImagePropertyOrientation] {
            removal[kCGImagePropertyOrientation] = orientation
        }
        removal[kCGImageDestinationMetadata] = CGImageMetadataCreateMutable()
        removal[kCGImageDestinationMergeMetadata] = false
        CGImageDestinationAddImageFromSource(writer, source, 0, removal as CFDictionary)
        guard CGImageDestinationFinalize(writer) else { throw JobError.cannotEncode("obrázek") }
    }

    // MARK: - QR code

    /// A QR code of `text` as a black-on-white bitmap with a 4-module quiet zone. Throws when the text does not fit.
    static func qrCode(for text: String, side: Int = 1024) throws -> CGImage {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { throw JobError.cannotEncode("QR kód") }
        filter.setValue(Data(text.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { throw JobError.notApplicable("Text je na QR kód moc dlouhý.") }
        let context = CIContext(options: [.useSoftwareRenderer: true])
        guard let modules = context.createCGImage(output, from: output.extent) else { throw JobError.cannotEncode("QR kód") }

        let quiet = 4
        let total = modules.width + 2 * quiet
        let scale = max(side / total, 1)
        let size = total * scale
        guard let canvas = ImageEngine.makeContext(
            width: size, height: size, space: CGColorSpace(name: CGColorSpace.sRGB), alpha: .noneSkipLast
        ) else { throw JobError.cannotEncode("QR kód") }
        canvas.setFillColor(CGColor(gray: 1, alpha: 1))
        canvas.fill(CGRect(x: 0, y: 0, width: size, height: size))
        canvas.interpolationQuality = .none
        canvas.draw(modules, in: CGRect(x: quiet * scale, y: quiet * scale, width: modules.width * scale, height: modules.height * scale))
        guard let result = canvas.makeImage() else { throw JobError.cannotEncode("QR kód") }
        return result
    }
}
