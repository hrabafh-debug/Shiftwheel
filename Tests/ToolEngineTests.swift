import AppKit
import AVFoundation
import CoreGraphics
import ImageIO
import PDFKit
import Testing
import UniformTypeIdentifiers
@testable import Shiftwheel

// Real operations on tiny fixtures generated into a temp folder (nothing binary is committed).

private let tools = ToolLocator()
private let ffmpegAvailable = tools.locate(.ffmpeg) != nil

private func makeFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("sw-tools-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

private func listing(_ folder: URL) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)).sorted()
}

private final class Notes: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []
    func add(_ value: String) { lock.withLock { values.append(value) } }
    var all: [String] { lock.withLock { values } }
}

private func makeContext(notes: Notes = Notes()) -> JobContext {
    JobContext(
        resolver: OutputFolderResolver { _ in nil }, tools: tools,
        imageOptions: .init(), mediaOptions: .init(), reportProgress: { _ in },
        reportNote: { notes.add($0) }
    )
}

private let everything = ToolAvailability(
    tools: Set(ExternalTool.allCases.filter { tools.locate($0) != nil }),
    imageIOWritableTypes: ImageFormat.imageIOWritableTypeIdentifiers
)

// MARK: - Image fixtures

/// Left half red, right half blue, fully opaque.
private func makeTwoColorImage(width: Int = 200, height: Int = 100) throws -> CGImage {
    let context = try #require(CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    ))
    context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
    context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
    context.fill(CGRect(x: width / 2, y: 0, width: width - width / 2, height: height))
    return try #require(context.makeImage())
}

/// Deterministic noise: compresses badly, so quality settings visibly matter.
private func makeNoiseImage(width: Int = 400, height: Int = 300) throws -> CGImage {
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    var state: UInt64 = 0x9E3779B97F4A7C15
    for index in 0..<bytes.count {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        bytes[index] = index % 4 == 3 ? 255 : UInt8(truncatingIfNeeded: state >> 33)
    }
    let provider = try #require(CGDataProvider(data: Data(bytes) as CFData))
    return try #require(CGImage(
        width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
        provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
    ))
}

@discardableResult
private func write(
    _ image: CGImage, as type: UTType, to url: URL, extra: [CFString: Any] = [:]
) throws -> URL {
    let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, extra as CFDictionary)
    #expect(CGImageDestinationFinalize(destination))
    return url
}

private func readImage(_ url: URL) throws -> CGImage {
    let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
    return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
}

private func properties(of url: URL) throws -> [CFString: Any] {
    let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
    return CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
}

/// RGB of the pixel at (x, y), y from the top.
private func pixel(_ image: CGImage, x: Int, y: Int) throws -> [Int] {
    var data = [UInt8](repeating: 0, count: 4)
    let context = try #require(CGContext(
        data: &data, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
    context.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
    return data.prefix(3).map(Int.init)
}

private func isRed(_ rgb: [Int]) -> Bool { rgb[0] > 200 && rgb[1] < 60 && rgb[2] < 60 }
private func isBlue(_ rgb: [Int]) -> Bool { rgb[2] > 200 && rgb[0] < 60 && rgb[1] < 60 }
private func isBlack(_ rgb: [Int]) -> Bool { rgb.allSatisfy { $0 < 12 } }

private func fileSize(_ url: URL) -> Int {
    (try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))[.size] as? Int) ?? 0
}

// MARK: - Image tools

struct ImageToolsTests {
    @Test func resizeToHalf() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = try write(try makeTwoColorImage(), as: .png, to: folder.appendingPathComponent("foto.png"))
        let outputs = try await ResizeOperation(preset: .percent(50)).perform(inputs: [input], context: makeContext())
        let output = try #require(outputs.first)
        #expect(output.lastPathComponent == "foto 50 %.png")
        let image = try readImage(output)
        #expect(image.width == 100 && image.height == 50)
        #expect(try isRed(pixel(image, x: 10, y: 25)) && isBlue(pixel(image, x: 90, y: 25)))
        #expect(try listing(folder) == ["foto 50 %.png", "foto.png"], "the original stays untouched")
    }

    @Test func resizeByLongestSide() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = try write(try makeTwoColorImage(width: 100, height: 300), as: .jpeg, to: folder.appendingPathComponent("vyska.jpg"))
        let output = try #require(try await ResizeOperation(preset: .longSide(150)).perform(inputs: [input], context: makeContext()).first)
        let image = try readImage(output)
        #expect(image.width == 50 && image.height == 150)
        #expect(output.pathExtension == "jpg")
    }

    @Test func resizeRefusesToEnlargeAndLeavesNoFile() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = try write(try makeTwoColorImage(), as: .png, to: folder.appendingPathComponent("maly.png"))
        await #expect(throws: JobError.self) {
            try await ResizeOperation(preset: .longSide(1920)).perform(inputs: [input], context: makeContext())
        }
        #expect(try listing(folder) == ["maly.png"])
    }

    @Test func cropToCentreSquare() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = try write(try makeTwoColorImage(), as: .png, to: folder.appendingPathComponent("foto.png"))
        let output = try #require(try await CropOperation(aspect: .square).perform(inputs: [input], context: makeContext()).first)
        #expect(output.lastPathComponent == "foto 1-1.png")
        let image = try readImage(output)
        #expect(image.width == 100 && image.height == 100)
        // The centre square of a half red, half blue picture is split down the middle.
        #expect(try isRed(pixel(image, x: 10, y: 50)) && isBlue(pixel(image, x: 90, y: 50)))
    }

    @Test func cropToAPixelRectangle() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = try write(try makeTwoColorImage(), as: .png, to: folder.appendingPathComponent("foto.png"))
        let job = CropRectJobOperation(rect: CGRect(x: 120, y: 10, width: 60, height: 40))
        let output = try #require(try await job.perform(inputs: [input], context: makeContext()).first)
        #expect(output.lastPathComponent == "foto oříznuto.png")
        let image = try readImage(output)
        #expect(image.width == 60 && image.height == 40)
        #expect(isBlue(try pixel(image, x: 30, y: 20)))
    }

    @Test func rotationsAndFlipsMovePixelsTheRightWay() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = try makeTwoColorImage()
        let clockwise = try ImageToolsEngine.oriented(source, .clockwise)
        #expect(clockwise.width == 100 && clockwise.height == 200)
        #expect(try isRed(pixel(clockwise, x: 50, y: 10)) && isBlue(pixel(clockwise, x: 50, y: 190)), "clockwise: left goes to the top")
        let counter = try ImageToolsEngine.oriented(source, .counterClockwise)
        #expect(try isBlue(pixel(counter, x: 50, y: 10)) && isRed(pixel(counter, x: 50, y: 190)))
        let upside = try ImageToolsEngine.oriented(source, .upsideDown)
        #expect(upside.width == 200)
        #expect(try isBlue(pixel(upside, x: 10, y: 50)) && isRed(pixel(upside, x: 190, y: 50)))
        let mirrored = try ImageToolsEngine.oriented(source, .flipHorizontal)
        #expect(try isBlue(pixel(mirrored, x: 10, y: 50)) && isRed(pixel(mirrored, x: 190, y: 50)))

        let input = try write(source, as: .png, to: folder.appendingPathComponent("foto.png"))
        let output = try #require(try await OrientOperation(orientation: .clockwise).perform(inputs: [input], context: makeContext()).first)
        #expect(output.lastPathComponent == "foto otočeno.png")
        #expect(try readImage(output).height == 200)
    }

    @Test func stripMetadataRemovesGPSAndCameraData() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let extra: [CFString: Any] = [
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifUserComment: "tajne"],
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: 50.08, kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLongitude: 14.42, kCGImagePropertyGPSLongitudeRef: "E",
            ],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "ACME", kCGImagePropertyTIFFModel: "Cam 1"],
            kCGImagePropertyIPTCDictionary: [kCGImagePropertyIPTCCaptionAbstract: "popisek"],
            kCGImagePropertyOrientation: 6,
        ]
        let input = try write(try makeTwoColorImage(), as: .jpeg, to: folder.appendingPathComponent("foto.jpg"), extra: extra)
        let before = try properties(of: input)
        try #require(before[kCGImagePropertyGPSDictionary] != nil, "the fixture must carry GPS data")
        try #require((before[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFMake] != nil)

        let output = try #require(try await StripMetadataOperation().perform(inputs: [input], context: makeContext()).first)
        #expect(output.lastPathComponent == "foto bez metadat.jpg")
        let after = try properties(of: output)
        #expect(after[kCGImagePropertyGPSDictionary] == nil)
        #expect((after[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFMake] == nil)
        #expect((after[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFModel] == nil)
        #expect((after[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifUserComment] == nil)
        #expect(after[kCGImagePropertyIPTCDictionary] == nil)
        #expect(after[kCGImagePropertyOrientation] as? Int == 6, "the display orientation is not metadata worth losing")
        #expect(after[kCGImagePropertyPixelWidth] as? Int == 200)
        // The source is unchanged.
        #expect(try properties(of: input)[kCGImagePropertyGPSDictionary] != nil)
    }

    @Test func compressShrinksANoisyJPEGAndReportsTheSaving() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = try write(
            try makeNoiseImage(), as: .jpeg, to: folder.appendingPathComponent("sum.jpg"),
            extra: [kCGImageDestinationLossyCompressionQuality: 1.0]
        )
        let notes = Notes()
        let output = try #require(try await CompressOperation(preset: .small).perform(inputs: [input], context: makeContext(notes: notes)).first)
        #expect(output.lastPathComponent == "sum komprimováno.jpg")
        #expect(fileSize(output) < fileSize(input) / 2)
        #expect(notes.all.first?.hasPrefix("Ušetřeno") == true)
        #expect(fileSize(input) > 0)
    }

    @Test func compressKeepsNothingWhenTheResultWouldNotBeSmaller() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        // Noise already crushed to the lowest quality: re-encoding it at a high quality can only grow it.
        let input = try write(
            try makeNoiseImage(), as: .jpeg, to: folder.appendingPathComponent("maly.jpg"),
            extra: [kCGImageDestinationLossyCompressionQuality: 0.05]
        )
        await #expect(throws: JobError.self) {
            try await CompressOperation(preset: .high).perform(inputs: [input], context: makeContext())
        }
        #expect(try listing(folder) == ["maly.jpg"])
    }

    @Test func compressedHEICKeepsItsFormat() async throws {
        try #require(ImageFormat.imageIOWritableTypeIdentifiers.contains(UTType.heic.identifier))
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = try write(try makeNoiseImage(), as: .heic, to: folder.appendingPathComponent("sum.heic"),
                              extra: [kCGImageDestinationLossyCompressionQuality: 1.0])
        let output = try #require(try await CompressOperation(preset: .small).perform(inputs: [input], context: makeContext()).first)
        #expect(output.pathExtension == "heic")
        #expect(fileSize(output) < fileSize(input))
    }

    @Test func qrCodeRoundTripsThroughVision() throws {
        let text = "https://example.com/a?b=1"
        let image = try ImageToolsEngine.qrCode(for: text)
        #expect(image.width == image.height && image.width >= 512)
        #expect(try VisionEngine.readCodes(in: image) == [text])
    }

    @Test func qrCodeFromATextFile() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("odkaz.txt")
        try Data("https://example.com\n".utf8).write(to: input)
        let output = try #require(try await QRCodeOperation().perform(inputs: [input], context: makeContext()).first)
        #expect(output.lastPathComponent == "odkaz QR.png")
        #expect(try VisionEngine.readCodes(in: try readImage(output)) == ["https://example.com"])

        let long = folder.appendingPathComponent("dlouhy.txt")
        try Data(String(repeating: "a", count: QRCodeOperation.maxCharacters + 1).utf8).write(to: long)
        await #expect(throws: JobError.self) { try await QRCodeOperation().perform(inputs: [long], context: makeContext()) }
        let empty = folder.appendingPathComponent("prazdny.txt")
        try Data().write(to: empty)
        await #expect(throws: JobError.self) { try await QRCodeOperation().perform(inputs: [empty], context: makeContext()) }
    }

    @Test func imageWithoutACodeIsReportedInCzech() throws {
        let error = #expect(throws: JobError.self) { try VisionEngine.readCodes(in: try makeTwoColorImage()) }
        #expect(error == .noQRCode)
        #expect(error?.errorDescription?.contains("QR") == true)
    }

    @Test func recognizesPrintedText() throws {
        let size = CGSize(width: 900, height: 260)
        let context = try #require(CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        NSAttributedString(string: "HELLO WORLD", attributes: [
            .font: NSFont.systemFont(ofSize: 110, weight: .bold), .foregroundColor: NSColor.black,
        ]).draw(at: CGPoint(x: 40, y: 70))
        NSGraphicsContext.restoreGraphicsState()
        let image = try #require(context.makeImage())
        let text = try VisionEngine.recognizeText(in: image)
        #expect(text.uppercased().contains("HELLO"))
    }

    @Test func removingTheBackgroundEitherCutsOutASubjectOrSaysThereIsNone() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = try write(try makeTwoColorImage(width: 320, height: 240), as: .png, to: folder.appendingPathComponent("plocha.png"))
        do {
            let output = try #require(try await RemoveBackgroundOperation().perform(inputs: [input], context: makeContext()).first)
            #expect(output.lastPathComponent == "plocha bez pozadí.png")
            let image = try readImage(output)
            #expect(image.width == 320 && image.height == 240)
            #expect(ImageEngine.hasAlpha(image))
        } catch let error as JobError {
            #expect(error == .noSubject)
            #expect(try listing(folder) == ["plocha.png"], "no half-written output is left")
        }
    }
}

// MARK: - Annotations

struct AnnotationTests {
    @Test func redactionIsPaintedIntoThePixels() throws {
        let image = try makeTwoColorImage()
        let redaction = Annotation(kind: .redact, start: CGPoint(x: 0.1, y: 0.2), end: CGPoint(x: 0.4, y: 0.8))
        let result = try AnnotationRenderer.render(image, annotations: [redaction])
        #expect(result.width == 200 && result.height == 100)
        #expect(isBlack(try pixel(result, x: 50, y: 50)), "inside the box")
        #expect(isRed(try pixel(result, x: 5, y: 50)), "outside the box")
        #expect(isBlue(try pixel(result, x: 150, y: 50)))
    }

    @Test func dragDirectionDoesNotMatter() throws {
        let image = try makeTwoColorImage()
        let reversed = Annotation(kind: .redact, start: CGPoint(x: 0.4, y: 0.8), end: CGPoint(x: 0.1, y: 0.2))
        #expect(isBlack(try pixel(try AnnotationRenderer.render(image, annotations: [reversed]), x: 50, y: 50)))
    }

    @Test func rectangleDrawsAnOutlineOnly() throws {
        let image = try makeTwoColorImage(width: 400, height: 400)
        let frame = Annotation(kind: .rectangle, start: CGPoint(x: 0.25, y: 0.25), end: CGPoint(x: 0.75, y: 0.75), color: .green)
        let result = try AnnotationRenderer.render(image, annotations: [frame])
        let edge = try pixel(result, x: 100, y: 200)
        #expect(edge[1] > 150 && edge[0] < 100, "the left edge is green")
        #expect(isRed(try pixel(result, x: 60, y: 200)))
        #expect(try isRed(pixel(result, x: 150, y: 200)), "the inside is untouched")
    }

    @Test func arrowAndTextLeaveMarks() throws {
        let image = try makeTwoColorImage(width: 400, height: 300)
        let arrow = Annotation(kind: .arrow, start: CGPoint(x: 0.1, y: 0.1), end: CGPoint(x: 0.5, y: 0.1), color: .yellow)
        let arrowed = try AnnotationRenderer.render(image, annotations: [arrow])
        let shaft = try pixel(arrowed, x: 120, y: 30)
        #expect(shaft[0] > 200 && shaft[1] > 150 && shaft[2] < 100, "a yellow shaft")
        let note = Annotation(kind: .text("Ahoj"), start: CGPoint(x: 0.1, y: 0.5), end: CGPoint(x: 0.1, y: 0.5), color: .white)
        let texted = try AnnotationRenderer.render(image, annotations: [note])
        #expect(texted.width == 400)
        // Some pixel in the text's row differs from the plain background.
        var changed = false
        for x in stride(from: 40, to: 120, by: 2) {
            for y in stride(from: 150, to: 175, by: 2) where try pixel(texted, x: x, y: y) != pixel(image, x: x, y: y) { changed = true }
        }
        #expect(changed)
    }

    @Test func emptyMarksAreIgnored() throws {
        let image = try makeTwoColorImage()
        let click = Annotation(kind: .redact, start: CGPoint(x: 0.5, y: 0.5), end: CGPoint(x: 0.5, y: 0.5))
        #expect(click.isEmpty)
        #expect(Annotation(kind: .text("  "), start: .zero, end: .zero).isEmpty)
        let result = try AnnotationRenderer.render(image, annotations: [click])
        #expect(isRed(try pixel(result, x: 50, y: 50)))
    }

    @Test func savingRedactionsDropsMetadataAndNamesTheFile() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let extra: [CFString: Any] = [
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: 50.0, kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLongitude: 14.0, kCGImagePropertyGPSLongitudeRef: "E",
            ],
        ]
        let input = try write(try makeTwoColorImage(), as: .jpeg, to: folder.appendingPathComponent("foto.jpg"), extra: extra)
        let job = AnnotateJobOperation(annotations: [Annotation(kind: .redact, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0.5, y: 1))])
        let output = try #require(try await job.perform(inputs: [input], context: makeContext()).first)
        #expect(output.lastPathComponent == "foto začerněno.jpg")
        #expect(isBlack(try pixel(try readImage(output), x: 50, y: 50)))
        #expect(try properties(of: output)[kCGImagePropertyGPSDictionary] == nil)
        let mixed = AnnotateJobOperation(annotations: [Annotation(kind: .redact, start: .zero, end: CGPoint(x: 1, y: 1)),
                                                       Annotation(kind: .arrow, start: .zero, end: CGPoint(x: 1, y: 1))])
        #expect(mixed.nameLabel == "anotace")
    }
}

// MARK: - PDF tools

/// A PDF whose page `n` is `n`-th in `sizes` (width × 100), so the page order can be read back from the page widths.
private func makePDF(widths: [Int], in folder: URL, name: String, title: String? = nil) throws -> URL {
    let url = folder.appendingPathComponent(name)
    var first = CGRect(x: 0, y: 0, width: widths.first ?? 100, height: 100)
    let info: [CFString: Any] = title.map { [kCGPDFContextTitle: $0, kCGPDFContextAuthor: "Tajný autor"] } ?? [:]
    let pdf = try #require(CGContext(url as CFURL, mediaBox: &first, info as CFDictionary))
    for width in widths {
        var box = CGRect(x: 0, y: 0, width: width, height: 100)
        pdf.beginPage(mediaBox: &box)
        pdf.setFillColor(CGColor(gray: 0.5, alpha: 1))
        pdf.fill(box)
        pdf.endPage()
    }
    pdf.closePDF()
    return url
}

private func pageWidths(_ url: URL) throws -> [Int] {
    let document = try #require(PDFDocument(url: url))
    return (0..<document.pageCount).compactMap { document.page(at: $0)?.bounds(for: .mediaBox) }.map { Int($0.width) }
}

private func makeImagePDF(in folder: URL, name: String) throws -> URL {
    let url = folder.appendingPathComponent(name)
    var box = CGRect(x: 0, y: 0, width: 400, height: 300)
    let pdf = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
    pdf.beginPage(mediaBox: &box)
    pdf.draw(try makeNoiseImage(width: 800, height: 600), in: box)
    pdf.endPage()
    pdf.closePDF()
    return url
}

struct PDFToolsTests {
    @Test func mergesInNaturalNameOrder() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let second = try makePDF(widths: [200, 300], in: folder, name: "2.pdf")
        let tenth = try makePDF(widths: [500], in: folder, name: "10.pdf")
        let first = try makePDF(widths: [100], in: folder, name: "1.pdf")
        let output = try #require(try await MergePDFOperation().perform(inputs: [tenth, second, first], context: makeContext()).first)
        #expect(output.lastPathComponent == "1 sloučeno.pdf")
        #expect(try pageWidths(output) == [100, 200, 300, 500])
        #expect(try listing(folder) == ["1 sloučeno.pdf", "1.pdf", "10.pdf", "2.pdf"])
    }

    @Test func mergeNeedsTwoFiles() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let single = try makePDF(widths: [100], in: folder, name: "a.pdf")
        #expect(throws: JobError.self) { try PDFToolsEngine.merge([single], to: folder.appendingPathComponent("x.pdf")) }
    }

    @Test func splitsIntoOnePDFPerPage() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = try makePDF(widths: [100, 200, 300], in: folder, name: "dokument.pdf")
        let output = try #require(try await SplitPDFOperation().perform(inputs: [input], context: makeContext()).first)
        #expect(output.lastPathComponent == "dokument stránky")
        #expect(try listing(output) == ["dokument 01.pdf", "dokument 02.pdf", "dokument 03.pdf"])
        #expect(try pageWidths(output.appendingPathComponent("dokument 02.pdf")) == [200])
    }

    @Test func splittingASinglePagePDFExplainsWhy() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = try makePDF(widths: [100], in: folder, name: "jedna.pdf")
        await #expect(throws: JobError.self) { try await SplitPDFOperation().perform(inputs: [input], context: makeContext()) }
        #expect(try listing(folder) == ["jedna.pdf"], "the empty output folder is removed again")
    }

    @Test func appliesAPagePlan() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = try makePDF(widths: [100, 200, 300, 400], in: folder, name: "dokument.pdf")
        var plan = PagePlan(pageCount: 4)
        plan.move(from: 3, to: 0)
        plan.remove(at: 2)
        plan.rotate(at: 0, by: 90)
        let output = try #require(try await PagePlanJobOperation(plan: plan).perform(inputs: [input], context: makeContext()).first)
        #expect(output.lastPathComponent == "dokument upraveno.pdf")
        let document = try #require(PDFDocument(url: output))
        #expect(document.pageCount == 3)
        // Source pages 4, 1, 3 → page 4 (400 wide) is first and rotated by 90°.
        #expect(document.page(at: 0)?.rotation == 90)
        #expect(Int(document.page(at: 1)?.bounds(for: .mediaBox).width ?? 0) == 100)
        #expect(Int(document.page(at: 2)?.bounds(for: .mediaBox).width ?? 0) == 300)
        #expect(try pageWidths(input) == [100, 200, 300, 400])
    }

    @Test func emptyPlanIsRefused() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = try makePDF(widths: [100], in: folder, name: "a.pdf")
        #expect(throws: JobError.self) {
            try PDFToolsEngine.apply(PagePlan(entries: []), to: input, destination: folder.appendingPathComponent("x.pdf"))
        }
    }

    @Test func rotatesEveryPage() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = try makePDF(widths: [100, 200], in: folder, name: "dokument.pdf")
        let output = try #require(try await OrientOperation(orientation: .counterClockwise).perform(inputs: [input], context: makeContext()).first)
        let document = try #require(PDFDocument(url: output))
        #expect((0..<document.pageCount).allSatisfy { document.page(at: $0)?.rotation == 270 })
        #expect(throws: JobError.self) { try PDFToolsEngine.rotate(input, to: folder.appendingPathComponent("x.pdf"), orientation: .flipHorizontal) }
    }

    @Test func stripsTitleAndAuthor() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = try makePDF(widths: [100, 200], in: folder, name: "dokument.pdf", title: "Tajný název")
        let attributes = try #require(PDFDocument(url: input)?.documentAttributes)
        try #require(attributes[PDFDocumentAttribute.titleAttribute] as? String == "Tajný název", "the fixture must carry a title")
        let output = try #require(try await StripMetadataOperation().perform(inputs: [input], context: makeContext()).first)
        #expect(output.lastPathComponent == "dokument bez metadat.pdf")
        let stripped = try #require(PDFDocument(url: output)?.documentAttributes)
        #expect(stripped[PDFDocumentAttribute.titleAttribute] == nil)
        #expect(stripped[PDFDocumentAttribute.authorAttribute] == nil)
        #expect(try pageWidths(output) == [100, 200])
    }

    @Test(arguments: [PDFCompressionLevel.light, .balanced, .strong])
    func compressingKeepsAValidDocument(level: PDFCompressionLevel) throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = try makeImagePDF(in: folder, name: "sken.pdf")
        let output = folder.appendingPathComponent("maly.pdf")
        try PDFToolsEngine.compress(input, to: output, level: level)
        #expect(PDFDocument(url: output)?.pageCount == 1)
        #expect(fileSize(output) > 0)
    }

    @Test func compressionShrinksAPDFFullOfPictures() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = try makeImagePDF(in: folder, name: "sken.pdf")
        let notes = Notes()
        let output = try #require(try await CompressOperation(preset: .balanced).perform(inputs: [input], context: makeContext(notes: notes)).first)
        #expect(output.lastPathComponent == "sken komprimováno.pdf")
        #expect(fileSize(output) < fileSize(input))
        #expect(notes.all.first?.hasPrefix("Ušetřeno") == true)
    }

    @Test func brokenPDFIsReportedAsCorrupt() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let broken = folder.appendingPathComponent("rozbite.pdf")
        try Data("not a pdf".utf8).write(to: broken)
        #expect(throws: JobError.corrupt) { try PDFToolsEngine.open(broken) }
    }
}

// MARK: - Media tools

private func generateClip(
    named name: String, in folder: URL, seconds: Double = 2, size: String = "160x120", audio: Bool = true,
    extra: [String] = [], codecs: [String] = ["-c:v", "libx264", "-c:a", "aac"]
) async throws -> URL {
    let ffmpeg = try #require(tools.locate(.ffmpeg))
    let url = folder.appendingPathComponent(name)
    var arguments = ["-hide_banner", "-loglevel", "error", "-f", "lavfi", "-i", "testsrc=duration=\(seconds):size=\(size):rate=15"]
    if audio { arguments += ["-f", "lavfi", "-i", "sine=frequency=440:duration=\(seconds)"] }
    arguments += codecs + ["-pix_fmt", "yuv420p"] + extra + ["-y", url.path(percentEncoded: false)]
    let result = try await ProcessRunner.run(executable: ffmpeg, arguments: arguments)
    #expect(result.status == 0, "fixture \(name): \(result.stderrTail)")
    return url
}

private func generateTone(named name: String, in folder: URL, seconds: Double = 2, extra: [String] = []) async throws -> URL {
    let ffmpeg = try #require(tools.locate(.ffmpeg))
    let url = folder.appendingPathComponent(name)
    let result = try await ProcessRunner.run(executable: ffmpeg, arguments: [
        "-hide_banner", "-loglevel", "error", "-f", "lavfi", "-i", "sine=frequency=440:duration=\(seconds)",
    ] + extra + ["-y", url.path(percentEncoded: false)])
    #expect(result.status == 0, "fixture \(name): \(result.stderrTail)")
    return url
}

private func duration(of url: URL) async throws -> Double {
    try #require(await FFmpegEngine.probeDuration(of: url, tools: tools))
}

private func trackCount(of url: URL, _ type: AVMediaType) async throws -> Int {
    try await AVURLAsset(url: url).loadTracks(withMediaType: type).count
}

private func videoSize(of url: URL) async throws -> CGSize {
    let track = try #require(try await AVURLAsset(url: url).loadTracks(withMediaType: .video).first)
    let size = try await track.load(.naturalSize)
    let transform = try await track.load(.preferredTransform)
    let applied = size.applying(transform)
    return CGSize(width: abs(applied.width), height: abs(applied.height))
}

@Suite(.enabled(if: ffmpegAvailable, "ffmpeg is not installed"))
struct MediaToolsTests {
    @Test func trimKeepsOnlyTheChosenPart() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = try await generateClip(named: "klip.mp4", in: folder, seconds: 3)
        let job = TrimJobOperation(start: 1, end: 2.5, fastCopy: false)
        let output = try #require(try await job.perform(inputs: [input], context: makeContext()).first)
        #expect(output.lastPathComponent == "klip zkráceno.mp4")
        let length = try await duration(of: output)
        #expect(abs(length - 1.5) < 0.25, "got \(length)")
        #expect(try await trackCount(of: output, .audio) == 1)
        #expect(try await trackCount(of: output, .video) == 1)
        #expect(try await duration(of: input) > 2.8, "the original is untouched")
    }

    @Test func fastTrimCopiesWithoutReencoding() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = try await generateClip(named: "klip.mp4", in: folder, seconds: 3, extra: ["-g", "5"])
        let job = TrimJobOperation(start: 0.5, end: 2.5, fastCopy: true)
        let output = try #require(try await job.perform(inputs: [input], context: makeContext()).first)
        let length = try await duration(of: output)
        #expect(length > 1.2 && length < 2.8, "got \(length)")
    }

    @Test func trimmingAnAudioFile() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = try await generateTone(named: "tón.mp3", in: folder, seconds: 3)
        let output = try #require(try await TrimJobOperation(start: 0.5, end: 1.5, fastCopy: false).perform(inputs: [input], context: makeContext()).first)
        #expect(output.pathExtension == "mp3")
        #expect(abs(try await duration(of: output) - 1.0) < 0.2)
    }

    @Test func invalidTrimRangeIsRefused() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = try await generateClip(named: "klip.mp4", in: folder, seconds: 1)
        await #expect(throws: JobError.self) {
            try await TrimJobOperation(start: 2, end: 1, fastCopy: false).perform(inputs: [input], context: makeContext())
        }
        #expect(try listing(folder) == ["klip.mp4"])
    }

    @Test func speedHalvesTheLength() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = try await generateClip(named: "klip.mp4", in: folder, seconds: 2)
        let output = try #require(try await SpeedOperation(preset: SpeedPreset(factor: 2)).perform(inputs: [input], context: makeContext()).first)
        #expect(output.lastPathComponent == "klip 2×.mp4")
        #expect(abs(try await duration(of: output) - 1.0) < 0.25)
    }

    @Test func slowingDownDoublesIt() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = try await generateClip(named: "klip.mp4", in: folder, seconds: 1)
        let output = try #require(try await SpeedOperation(preset: SpeedPreset(factor: 0.5)).perform(inputs: [input], context: makeContext()).first)
        #expect(abs(try await duration(of: output) - 2.0) < 0.3)
    }

    @Test func speedWorksOnAVideoWithoutSound() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = try await generateClip(named: "nemy.mp4", in: folder, seconds: 2, audio: false)
        let output = try #require(try await SpeedOperation(preset: SpeedPreset(factor: 4)).perform(inputs: [input], context: makeContext()).first)
        #expect(try await trackCount(of: output, .audio) == 0)
        #expect(abs(try await duration(of: output) - 0.5) < 0.25)
    }

    @Test func speedOfAnAudioFile() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = try await generateTone(named: "tón.wav", in: folder, seconds: 2)
        let output = try #require(try await SpeedOperation(preset: SpeedPreset(factor: 2)).perform(inputs: [input], context: makeContext()).first)
        #expect(output.pathExtension == "wav")
        #expect(abs(try await duration(of: output) - 1.0) < 0.1)
    }

    @Test func muteRemovesTheAudioTrackAndKeepsTheVideo() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = try await generateClip(named: "klip.mp4", in: folder)
        let output = try #require(try await MuteOperation().perform(inputs: [input], context: makeContext()).first)
        #expect(output.lastPathComponent == "klip bez zvuku.mp4")
        #expect(try await trackCount(of: output, .audio) == 0)
        #expect(try await trackCount(of: output, .video) == 1)
        #expect(try await trackCount(of: input, .audio) == 1)
    }

    @Test func mutingASilentVideoSaysSo() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = try await generateClip(named: "nemy.mp4", in: folder, audio: false)
        let error = await #expect(throws: JobError.self) { try await MuteOperation().perform(inputs: [input], context: makeContext()) }
        #expect(error?.errorDescription?.contains("žádný zvuk") == true)
        #expect(try listing(folder) == ["nemy.mp4"])
    }

    @Test func normalizeKeepsBothTracks() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = try await generateClip(named: "klip.mp4", in: folder, seconds: 3)
        let output = try #require(try await NormalizeOperation().perform(inputs: [input], context: makeContext()).first)
        #expect(output.lastPathComponent == "klip normalizováno.mp4")
        #expect(try await trackCount(of: output, .audio) == 1)
        #expect(try await trackCount(of: output, .video) == 1)
        #expect(abs(try await duration(of: output) - 3) < 0.4)
    }

    @Test func normalizingASilentVideoReportsTheMissingTrack() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = try await generateClip(named: "nemy.mp4", in: folder, audio: false)
        let error = await #expect(throws: JobError.self) { try await NormalizeOperation().perform(inputs: [input], context: makeContext()) }
        #expect(error == .noAudioTrack)
    }

    @Test func compressesAVideoAndAnAudioFile() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let video = try await generateClip(
            named: "klip.mp4", in: folder, seconds: 2, size: "320x240", codecs: ["-c:v", "libx264", "-crf", "10", "-c:a", "aac", "-b:a", "256k"]
        )
        let notes = Notes()
        let compressed = try #require(try await CompressOperation(preset: .small).perform(inputs: [video], context: makeContext(notes: notes)).first)
        #expect(compressed.lastPathComponent == "klip komprimováno.mp4")
        #expect(fileSize(compressed) < fileSize(video))
        #expect(notes.all.first?.hasPrefix("Ušetřeno") == true)

        let wav = try await generateTone(named: "tón.wav", in: folder, seconds: 3)
        let audio = try #require(try await CompressOperation(preset: .balanced).perform(inputs: [wav], context: makeContext()).first)
        #expect(audio.pathExtension == "m4a", "lossless audio is compressed into AAC")
        #expect(fileSize(audio) < fileSize(wav) / 4)
    }

    @Test func scalesVideoDownButNotUp() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = try await generateClip(named: "klip.mp4", in: folder, size: "320x240")
        let output = try #require(try await ResizeOperation(preset: .videoHeight(120)).perform(inputs: [input], context: makeContext()).first)
        #expect(output.lastPathComponent == "klip 120 p.mp4")
        #expect(try await videoSize(of: output) == CGSize(width: 160, height: 120))
        let same = try #require(try await ResizeOperation(preset: .videoHeight(720)).perform(inputs: [input], context: makeContext()).first)
        #expect(try await videoSize(of: same) == CGSize(width: 320, height: 240), "never enlarged")
    }

    @Test func rotatesAVideo() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = try await generateClip(named: "klip.mp4", in: folder, size: "160x120")
        let output = try #require(try await OrientOperation(orientation: .clockwise).perform(inputs: [input], context: makeContext()).first)
        #expect(output.lastPathComponent == "klip otočeno.mp4")
        #expect(try await videoSize(of: output) == CGSize(width: 120, height: 160))
        let flipped = try #require(try await OrientOperation(orientation: .flipHorizontal).perform(inputs: [input], context: makeContext()).first)
        #expect(try await videoSize(of: flipped) == CGSize(width: 160, height: 120))
    }

    @Test func stripsMetadataWithoutReencoding() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = try await generateClip(
            named: "klip.mp4", in: folder, extra: ["-metadata", "title=Tajný název", "-metadata", "comment=GPS 50N 14E"]
        )
        let ffprobe = try #require(tools.locate(.ffprobe))
        func titleTag(_ url: URL) async throws -> String {
            let lines = LockedLines()
            _ = try await ProcessRunner.run(executable: ffprobe, arguments: [
                "-v", "error", "-show_entries", "format_tags=title,comment", "-of", "default=noprint_wrappers=1",
                url.path(percentEncoded: false),
            ]) { lines.add($0) }
            return lines.all.joined(separator: "|")
        }
        try #require(try await titleTag(input).contains("Tajný"), "the fixture must carry a title")
        let output = try #require(try await StripMetadataOperation().perform(inputs: [input], context: makeContext()).first)
        #expect(output.lastPathComponent == "klip bez metadat.mp4")
        let remaining = try await titleTag(output)
        #expect(!remaining.contains("Tajný") && !remaining.contains("GPS"), "got \(remaining)")
        #expect(try await trackCount(of: output, .video) == 1)
        #expect(try await trackCount(of: output, .audio) == 1)
    }

    @Test func containerStaysTheSame() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let mkv = try await generateClip(named: "film.mkv", in: folder, seconds: 1)
        let output = try #require(try await MuteOperation().perform(inputs: [mkv], context: makeContext()).first)
        #expect(output.pathExtension == "mkv")
        #expect(await MediaToolsEngine.hasAudio(output, tools: tools) == false)
        #expect(await MediaToolsEngine.hasAudio(mkv, tools: tools) == true, "the original is untouched")
    }

    @Test func missingFFmpegFailsBeforeAnythingIsCreated() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = try await generateClip(named: "klip.mp4", in: folder, seconds: 1)
        let noTools = JobContext(
            resolver: OutputFolderResolver { _ in nil }, tools: ToolLocator(searchDirectories: []),
            imageOptions: .init(), mediaOptions: .init(), reportProgress: { _ in }
        )
        let error = await #expect(throws: JobError.self) { try await MuteOperation().perform(inputs: [input], context: noTools) }
        #expect(error == .toolMissing(.ffmpeg))
        #expect(try listing(folder) == ["klip.mp4"])
    }

    @Test func cancellationRemovesTheUnfinishedOutput() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        // Noise is slow to encode, so the job is certainly still running when it is cancelled.
        let input = try await generateClip(
            named: "klip.mp4", in: folder, seconds: 10, size: "1280x720",
            codecs: ["-vf", "noise=alls=80:allf=t+u", "-c:v", "libx264", "-preset", "ultrafast", "-c:a", "aac"]
        )
        let task = Task { try await SpeedOperation(preset: SpeedPreset(factor: 0.5)).perform(inputs: [input], context: makeContext()) }
        try await Task.sleep(for: .seconds(1))
        task.cancel()
        let result = await task.result
        #expect(throws: CancellationError.self) { try result.get() }
        #expect(try listing(folder) == ["klip.mp4"])
    }
}

private final class LockedLines: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []
    func add(_ value: String) { lock.withLock { values.append(value) } }
    var all: [String] { lock.withLock { values } }
}
