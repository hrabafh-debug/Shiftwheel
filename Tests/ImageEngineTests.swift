import AppKit
import CoreGraphics
import ImageIO
import PDFKit
import Testing
import UniformTypeIdentifiers
@testable import Shiftwheel

/// Smoke tests on tiny images generated in a temp folder (nothing binary is committed).
struct ImageEngineTests {
    // MARK: - Fixtures

    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("sw-image-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Opaque-red left half, fully transparent right half.
    private func makeImage(width: Int = 48, height: Int = 32, space: CGColorSpace? = nil) throws -> CGImage {
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: space ?? CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        return try #require(context.makeImage())
    }

    @discardableResult
    private func write(_ image: CGImage, as type: UTType, to url: URL, orientation: Int? = nil) throws -> URL {
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        var properties: [CFString: Any] = [:]
        if let orientation { properties[kCGImagePropertyOrientation] = orientation }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }

    private func convert(_ input: URL, to format: ImageFormat, in folder: URL) async throws -> URL {
        let output = try OutputNamer.claim(for: input, extension: format.fileExtension, in: folder)
        do {
            try await ImageEngine.convert(input, to: format, destination: output)
            PartialOutputs.shared.complete(output)
        } catch {
            PartialOutputs.shared.discard(output)
            throw error
        }
        return output
    }

    private func read(_ url: URL) throws -> CGImage {
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    private func hasAlpha(_ image: CGImage) -> Bool {
        ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
    }

    /// RGBA of the pixel at (x, y), y from the top, drawn into sRGB.
    private func pixel(_ image: CGImage, x: Int, y: Int) throws -> [UInt8] {
        var data = [UInt8](repeating: 0, count: 4)
        let context = try #require(CGContext(
            data: &data, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
        return data
    }

    // MARK: - Raster → raster

    @Test(arguments: [ImageFormat.png, .jpeg, .tiff, .bmp, .gif, .heic, .avif])
    func convertsPNGToFormat(format: ImageFormat) async throws {
        try #require(ImageFormat.imageIOWritableTypeIdentifiers.contains(format.utType?.identifier ?? ""))
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = try write(try makeImage(), as: .png, to: folder.appendingPathComponent("foto.png"))

        let output = try await convert(input, to: format, in: folder)
        // PNG → PNG must not overwrite the original either.
        #expect(output.lastPathComponent == (format == .png ? "foto 2.png" : "foto.\(format.fileExtension)"))
        let image = try read(output)
        #expect(image.width == 48 && image.height == 32)
        // The original is untouched.
        #expect(FileManager.default.fileExists(atPath: input.path))
    }

    @Test(arguments: [ImageFormat.jpeg, .bmp])
    func transparencyIsFilledWithWhite(format: ImageFormat) async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = try write(try makeImage(), as: .png, to: folder.appendingPathComponent("a.png"))

        let image = try read(try await convert(input, to: format, in: folder))
        #expect(!hasAlpha(image))
        let transparentSide = try pixel(image, x: 44, y: 16)
        #expect(transparentSide[0] > 245 && transparentSide[1] > 245 && transparentSide[2] > 245)
        let redSide = try pixel(image, x: 4, y: 16)
        #expect(redSide[0] > 200 && redSide[1] < 60)
    }

    @Test func pngKeepsTransparency() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = try write(try makeImage(), as: .tiff, to: folder.appendingPathComponent("a.tiff"))
        let image = try read(try await convert(input, to: .png, in: folder))
        #expect(hasAlpha(image))
        #expect(try pixel(image, x: 44, y: 16)[3] == 0)
    }

    @Test func exifOrientationIsAppliedToPixels() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        // Orientation 6 = rotate 90° clockwise to display → a 48×32 file shows as 32×48.
        let input = try write(try makeImage(), as: .jpeg, to: folder.appendingPathComponent("rot.jpg"), orientation: 6)
        let image = try read(try await convert(input, to: .png, in: folder))
        #expect(image.width == 32 && image.height == 48)
    }

    @Test func colourProfileSurvives() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let p3 = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        let input = try write(try makeImage(space: p3), as: .png, to: folder.appendingPathComponent("p3.png"))
        for format in [ImageFormat.tiff, .png, .heic] {
            let image = try read(try await convert(input, to: format, in: folder))
            let name = image.colorSpace?.name as String?
            #expect(name?.contains("P3") == true, "\(format.label): \(name ?? "nil")")
        }
    }

    // MARK: - Special outputs

    @Test func producesPDFWithOnePage() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = try write(try makeImage(), as: .png, to: folder.appendingPathComponent("a.png"))
        let output = try await convert(input, to: .pdf, in: folder)
        let document = try #require(PDFDocument(url: output))
        #expect(document.pageCount == 1)
        #expect(try Data(contentsOf: output).prefix(5) == Data("%PDF-".utf8))
        // The page is the picture: same proportions, no margins.
        let bounds = try #require(document.page(at: 0)?.bounds(for: .mediaBox))
        #expect(abs(bounds.width / bounds.height - 48.0 / 32.0) < 0.01)
    }

    @Test func pdfKeepsTransparencyUnlessTurnedOff() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = try write(try makeImage(), as: .png, to: folder.appendingPathComponent("a.png"))
        func alphaRange(_ options: ImageEngine.Options) throws -> (min: UInt8, max: UInt8) {
            let output = folder.appendingPathComponent(UUID().uuidString + ".pdf")
            try ImageEngine.combineToPDF([input], destination: output, options: options)
            let page = try #require(CGPDFDocument(output as CFURL)?.page(at: 1))
            let context = try #require(CGContext(
                data: nil, width: 48, height: 32, bitsPerComponent: 8, bytesPerRow: 48 * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.drawPDFPage(page)
            let data = try #require(context.data)
            let bytes = UnsafeRawBufferPointer(start: data, count: 48 * 32 * 4)
            let alphas = stride(from: 3, to: bytes.count, by: 4).map { bytes[$0] }
            return (try #require(alphas.min()), try #require(alphas.max()))
        }
        #expect(try alphaRange(.init()).min == 0)
        #expect(try alphaRange(.init(pdfKeepsTransparency: false)).min == 255)
    }

    @Test func imagePageFollowsResolutionAndIsCapped() {
        #expect(ImageEngine.imagePageSize(pixels: CGSize(width: 600, height: 300), dpi: 300) == CGSize(width: 144, height: 72))
        #expect(ImageEngine.imagePageSize(pixels: CGSize(width: 416, height: 416), dpi: 0) == CGSize(width: 416, height: 416))
        let huge = ImageEngine.imagePageSize(pixels: CGSize(width: 8000, height: 4000), dpi: 72)
        #expect(abs(huge.width - 1190.55) < 0.01 && abs(huge.width / huge.height - 2) < 0.001)
    }

    @Test func combinesSeveralImagesIntoOnePDF() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let inputs = [
            try write(try makeImage(), as: .png, to: folder.appendingPathComponent("1.png")),
            try write(try makeImage(width: 20, height: 50), as: .jpeg, to: folder.appendingPathComponent("2.jpg")),
            try write(try makeImage(), as: .tiff, to: folder.appendingPathComponent("3.tiff")),
        ]
        let output = folder.appendingPathComponent("all.pdf")
        try ImageEngine.combineToPDF(inputs, destination: output, options: .init(pdfPage: .a4))
        let document = try #require(PDFDocument(url: output))
        #expect(document.pageCount == 3)
        // Every page is A4, portrait or landscape to follow the image.
        for index in 0..<document.pageCount {
            let bounds = try #require(document.page(at: index)?.bounds(for: .mediaBox))
            let sides = [bounds.width, bounds.height].sorted()
            #expect(abs(sides[0] - 595.276) < 0.5 && abs(sides[1] - 841.89) < 0.5)
        }
    }

    @Test func pdfPlacementFitsImageOnA4WithMargins() {
        let wide = ImageEngine.pdfPlacement(forImageSize: CGSize(width: 640, height: 420))
        #expect(wide.page.width > wide.page.height)  // landscape A4
        #expect(abs(wide.page.width - 841.89) < 0.01)
        #expect(wide.page.insetBy(dx: 35.9, dy: 35.9).contains(wide.image))
        #expect(abs(wide.image.width / wide.image.height - 640.0 / 420.0) < 0.001)
        #expect(abs(wide.image.midX - wide.page.midX) < 0.01 && abs(wide.image.midY - wide.page.midY) < 0.01)

        let tall = ImageEngine.pdfPlacement(forImageSize: CGSize(width: 1000, height: 3000))
        #expect(tall.page.height > tall.page.width)  // portrait A4
        #expect(abs(tall.image.height - (841.89 - 72)) < 0.01)  // height is the limiting side

        let tiny = ImageEngine.pdfPlacement(forImageSize: CGSize(width: 10, height: 10))
        #expect(abs(tiny.image.width - (595.276 - 72)) < 0.01)  // small images are scaled up to fit
    }

    @Test(arguments: [10, 20, 40, 100, 200, 400, 600, 1000, 3000])
    func icnsWorksForEverySourceSize(side: Int) async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = try write(try makeImage(width: side, height: side / 2), as: .png, to: folder.appendingPathComponent("logo.png"))
        let icon = try read(try await convert(input, to: .icns, in: folder))
        #expect(icon.width == icon.height && icon.width >= min(side, 1024))
    }

    @Test(arguments: [ImageFormat.ico, .icns])
    func producesIcons(format: ImageFormat) async throws {
        try #require(ImageFormat.imageIOWritableTypeIdentifiers.contains(format.utType?.identifier ?? ""))
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = try write(try makeImage(width: 300, height: 200), as: .png, to: folder.appendingPathComponent("logo.png"))
        let output = try await convert(input, to: format, in: folder)
        let image = try ImageEngine.load(output)
        #expect(image.image.width == image.image.height)
        #expect(image.image.width <= (format == .ico ? 256 : 512))
    }

    @Test func producesWebPThroughCwebp() async throws {
        try #require(ToolLocator().locate(.cwebp) != nil, "cwebp is not installed")
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = try write(try makeImage(), as: .png, to: folder.appendingPathComponent("foto.png"))
        let output = try await convert(input, to: .webp, in: folder)
        #expect(output.lastPathComponent == "foto.webp")
        let image = try read(output)
        #expect(image.width == 48 && image.height == 32)
        #expect(hasAlpha(image))
    }

    @Test func missingCwebpIsReportedHumanly() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = try write(try makeImage(), as: .png, to: folder.appendingPathComponent("foto.png"))
        let nowhere = ToolLocator(searchDirectories: [folder.appendingPathComponent("none")])
        await #expect(throws: JobError.toolMissing(.cwebp)) {
            try await ImageEngine.convert(input, to: .webp, destination: folder.appendingPathComponent("x.webp"), tools: nowhere)
        }
        #expect(JobError.toolMissing(.cwebp).errorDescription?.contains("brew install webp") == true)
    }

    // MARK: - Inputs

    @Test func readsSVG() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let svg = """
        <svg xmlns="http://www.w3.org/2000/svg" width="40" height="20" viewBox="0 0 40 20">
          <rect width="40" height="20" fill="#ff0000"/>
        </svg>
        """
        let input = folder.appendingPathComponent("logo.svg")
        try svg.write(to: input, atomically: true, encoding: .utf8)
        let image = try read(try await convert(input, to: .png, in: folder))
        #expect(image.width == 2048 && image.height == 1024)
        let centre = try pixel(image, x: 1000, y: 500)
        #expect(centre[0] > 200 && centre[1] < 60 && centre[3] == 255)
    }

    @Test func readsFirstPageOfPDF() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("doc.pdf")
        var box = CGRect(x: 0, y: 0, width: 200, height: 100)
        let pdf = try #require(CGContext(input as CFURL, mediaBox: &box, nil))
        for _ in 0..<2 {
            pdf.beginPage(mediaBox: &box)
            pdf.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
            pdf.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
            pdf.endPage()
        }
        pdf.closePDF()

        let image = try read(try await convert(input, to: .jpeg, in: folder))
        // 200×100 pt at 300 dpi.
        #expect(abs(image.width - 833) <= 1 && abs(image.height - 417) <= 1)
        #expect(!hasAlpha(image))
        let blue = try pixel(image, x: 100, y: 200)
        #expect(blue[2] > 200 && blue[0] < 60, "blue pixel: \(blue)")
        let paper = try pixel(image, x: 700, y: 200)
        #expect(paper[0] > 245 && paper[1] > 245 && paper[2] > 245)
    }

    // MARK: - Errors

    @Test func corruptFileIsReportedAsCorrupt() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("broken.png")
        try Data("this is not a png".utf8).write(to: input)
        await #expect(throws: JobError.corrupt) {
            try await ImageEngine.convert(input, to: .jpeg, destination: folder.appendingPathComponent("x.jpg"))
        }
        #expect(JobError.corrupt.errorDescription == "Tenhle soubor je poškozený.")
    }

    @Test func missingFileIsReported() async throws {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("nope-\(UUID().uuidString).png")
        await #expect(throws: JobError.inputMissing) {
            try await ImageEngine.convert(missing, to: .jpeg, destination: missing.appendingPathExtension("jpg"))
        }
    }
}
