import Testing
import UniformTypeIdentifiers
@testable import Shiftwheel

struct FileKindTests {
    @Test(arguments: [
        ("png", FileKind.image(.png)), ("jpg", .image(.jpeg)), ("jpeg", .image(.jpeg)), ("heic", .image(.heic)),
        ("tiff", .image(.tiff)), ("bmp", .image(.bmp)), ("gif", .image(.gif)), ("webp", .image(.webp)),
        ("avif", .image(.avif)), ("icns", .image(.icns)), ("ico", .image(.ico)),
    ])
    func rasterImages(ext: String, expected: FileKind) {
        let kind = FileKind.detect(contentType: UTType(filenameExtension: ext), isDirectory: false, isPackage: false)
        #expect(kind == expected)
    }

    @Test(arguments: ["dng", "cr2", "nef", "arw"])
    func rawImages(ext: String) {
        #expect(FileKind.detect(contentType: UTType(filenameExtension: ext), isDirectory: false, isPackage: false) == .rawImage)
    }

    @Test func svgAndPdfAreImageInputs() {
        let svg = FileKind.detect(contentType: UTType(filenameExtension: "svg"), isDirectory: false, isPackage: false)
        let pdf = FileKind.detect(contentType: UTType(filenameExtension: "pdf"), isDirectory: false, isPackage: false)
        #expect(svg == .svg)
        #expect(pdf == .pdf)
        #expect(svg.isImageInput && pdf.isImageInput)
    }

    @Test func nonImages() {
        for ext in ["txt", "mp4", "zip", "docx", "swift"] {
            let kind = FileKind.detect(contentType: UTType(filenameExtension: ext), isDirectory: false, isPackage: false)
            #expect(!kind.isImageInput, "\(ext)")
        }
        #expect(FileKind.detect(contentType: nil, isDirectory: false, isPackage: false) == .other)
        #expect(FileKind.detect(contentType: .folder, isDirectory: true, isPackage: false) == .folder)
        #expect(FileKind.detect(contentType: .application, isDirectory: true, isPackage: true) == .other)
    }
}

struct OperationCatalogTests {
    private let everything = ToolAvailability(tools: [.cwebp], imageIOWritableTypes: Set(ImageFormat.allCases.compactMap { $0.utType?.identifier }))

    private func labels(_ kinds: [FileKind], availability: ToolAvailability? = nil) -> [String] {
        OperationCatalog.offers(for: kinds, page: .convert, availability: availability ?? everything).map(\.operation.label)
    }

    @Test func singlePNGOffersEverythingButPNG() {
        let offered = labels([.image(.png)])
        #expect(!offered.contains("PNG"))
        #expect(Set(["JPG", "WEBP", "HEIC", "PDF", "TIFF", "GIF", "BMP", "AVIF", "ICNS", "ICO"]).isSubset(of: offered))
        #expect(!offered.contains("JEDNO PDF"))
    }

    @Test func singlePDFOffersImagesButNotPDF() {
        let offered = labels([.pdf])
        #expect(offered.contains("PNG") && offered.contains("JPG"))
        #expect(!offered.contains("PDF"))
    }

    @Test func rawAndSvgAreConvertible() {
        #expect(labels([.rawImage]).contains("JPG"))
        #expect(labels([.svg]).contains("PNG"))
    }

    @Test func multipleImagesAddCombineAndIntersect() {
        let offered = labels([.image(.png), .image(.jpeg)])
        #expect(offered.contains("JEDNO PDF"))
        // Not hidden: only one of the two files is already a PNG.
        #expect(offered.contains("PNG") && offered.contains("JPG"))
        #expect(labels([.image(.png), .image(.png)]).contains("JEDNO PDF"))
    }

    @Test func mixedSelectionOffersNothingWhenOneFileIsUnsupported() {
        // Nothing is shared between a picture and an unknown file – except packing them together.
        #expect(labels([.image(.png), .other]) == ["ZIP", "TAR.GZ", "TAR"])
        #expect(labels([.image(.png), .folder]) == ["ZIP", "TAR.GZ", "TAR"])
        #expect(labels([.other]) == ["ZIP", "TAR.GZ", "TAR", "GZ"])
        #expect(labels([]).isEmpty)
    }

    @Test func combineNeedsTwoImagesAndNoPDF() {
        #expect(!labels([.image(.png)]).contains("JEDNO PDF"))
        #expect(!labels([.image(.png), .pdf]).contains("JEDNO PDF"))
    }

    @Test func missingCwebpGreysOutWebP() throws {
        let availability = ToolAvailability(tools: [], imageIOWritableTypes: everything.imageIOWritableTypes)
        let offers = OperationCatalog.offers(for: [.image(.png)], page: .convert, availability: availability)
        let webp = try #require(offers.first { $0.operation.label == "WEBP" })
        #expect(!webp.isEnabled)
        #expect(webp.disabledHint?.contains("cwebp") == true)
    }

    @Test func avifIsHiddenWhenImageIOCannotWriteIt() {
        var types = everything.imageIOWritableTypes
        types.remove("public.avif")
        let offered = labels([.image(.png)], availability: ToolAvailability(tools: [.cwebp], imageIOWritableTypes: types))
        #expect(!offered.contains("AVIF"))
    }

    @Test func overflowKeepsEightSegmentsMax() {
        let offers = OperationCatalog.offers(for: [.image(.png)], page: .convert, availability: everything)
        let (visible, overflow) = OperationCatalog.split(offers)
        #expect(visible.count == 7)
        #expect(visible.count + overflow.count == offers.count)
        let segments = WheelCatalog.segments(for: offers)
        #expect(segments.count == OperationCatalog.maxSegments)
        #expect(segments.last?.id == WheelAction.moreID)
    }

    @Test func noOverflowSegmentWhenEverythingFits() {
        let few = Array(OperationCatalog.offers(for: [.image(.png)], page: .convert, availability: everything).prefix(8))
        #expect(WheelCatalog.segments(for: few).count == 8)
        #expect(!WheelCatalog.segments(for: few).contains { $0.id == WheelAction.moreID })
    }

    @Test func convertPageIsSkippedForUnsupportedTypes() {
        let pages = WheelCatalog.pages(forKinds: [], availability: everything)
        #expect(pages.map(\.kind) == [.actions])
        // Unknown files can at least be packed, so they keep the Převést page. No tool applies to them.
        #expect(WheelCatalog.pages(forKinds: [.other], availability: everything).map(\.kind) == [.convert, .actions])
        let withImages = WheelCatalog.pages(forKinds: [.image(.heic)], availability: everything)
        #expect(withImages.map(\.kind) == [.convert, .tools, .actions])
    }

    @Test func greyedOutSegmentCarriesHint() throws {
        let availability = ToolAvailability(tools: [], imageIOWritableTypes: everything.imageIOWritableTypes)
        let offers = OperationCatalog.offers(for: [.image(.png)], page: .convert, availability: availability)
        let segment = try #require(WheelCatalog.segments(for: offers).first { $0.item.label == "WEBP" })
        #expect(!segment.isEnabled)
        #expect(segment.hint.contains("cwebp"))
    }
}
