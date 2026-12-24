import AppKit
import CoreGraphics
import PDFKit
import Testing
import UniformTypeIdentifiers
@testable import Shiftwheel

// MARK: - Helpers

private let noTools = ToolLocator(searchDirectories: [])
private let locator = ToolLocator()
private let pandocAvailable = ToolLocator().locate(.pandoc) != nil
private let libreOfficeAvailable = ToolLocator().locate(.soffice) != nil

private let czech = "Příliš žluťoučký kůň"

private func makeFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("sw-doc-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

private func makeContext(tools: ToolLocator = locator) -> JobContext {
    JobContext(
        resolver: OutputFolderResolver { _ in nil }, tools: tools,
        imageOptions: .init(), mediaOptions: .init(), reportProgress: { _ in }
    )
}

private func listing(_ folder: URL) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)).sorted()
}

@discardableResult
private func convertDocument(
    _ input: URL, to target: DocumentTarget, in folder: URL, tools: ToolLocator = locator
) async throws -> URL {
    let format = try #require(DocumentFormat(url: input))
    let destination = try OutputNamer.claim(for: input, extension: target.fileExtension, in: folder)
    do {
        try await DocumentEngine.convert(input, from: format, to: target, destination: destination, tools: tools)
        PartialOutputs.shared.complete(destination)
    } catch {
        PartialOutputs.shared.discard(destination)
        throw error
    }
    return destination
}

/// Plain text of any convertible document (through the engine itself).
private func plainText(of url: URL, in folder: URL) async throws -> String {
    let txt = try await convertDocument(url, to: .txt, in: folder)
    return try String(contentsOf: txt, encoding: .utf8)
}

private func writeFile(_ name: String, _ text: String, in folder: URL) throws -> URL {
    let url = folder.appendingPathComponent(name)
    try Data(text.utf8).write(to: url)
    return url
}

private func sampleHTML(in folder: URL, name: String = "note.html") throws -> URL {
    try writeFile(name, "<html><head><meta charset=\"utf-8\"></head><body><h1>Titulek</h1><p>\(czech) skáče přes <b>plot</b>.</p></body></html>", in: folder)
}

private func pageCount(_ pdf: URL) -> Int { PDFDocument(url: pdf)?.pageCount ?? 0 }

private func makePDF(pages: Int, in folder: URL, name: String = "pages.pdf") throws -> URL {
    let url = folder.appendingPathComponent(name)
    var box = CGRect(x: 0, y: 0, width: 200, height: 100)
    let pdf = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
    for index in 0..<pages {
        pdf.beginPage(mediaBox: &box)
        pdf.setFillColor(CGColor(red: index == 0 ? 1 : 0, green: 0, blue: index == 0 ? 0 : 1, alpha: 1))
        pdf.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
        pdf.endPage()
    }
    pdf.closePDF()
    return url
}

/// How many dark pixels the image has in the given vertical band (fractions of the height, top = 0).
private func darkPixels(_ image: CGImage, from top: Double, to bottom: Double) throws -> Int {
    let width = image.width, height = image.height
    let context = try #require(CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    let data = try #require(context.data).assumingMemoryBound(to: UInt8.self)
    var count = 0
    for row in Int(Double(height) * top)..<Int(Double(height) * bottom) {
        for column in 0..<width where data[(row * width + column) * 4] < 100 { count += 1 }
    }
    return count
}

// MARK: - Formats and routing

struct DocumentFormatTests {
    @Test(arguments: [
        ("docx", DocumentFormat.docx), ("DOC", .doc), ("rtf", .rtf), ("rtfd", .rtfd), ("html", .html), ("htm", .html),
        ("txt", .txt), ("md", .md), ("markdown", .md), ("odt", .odt), ("epub", .epub), ("xlsx", .xlsx), ("xls", .xls),
        ("ods", .ods), ("csv", .csv), ("tsv", .tsv), ("pptx", .pptx), ("ppt", .ppt), ("odp", .odp), ("key", .key),
        ("numbers", .numbers), ("pages", .pages),
    ])
    func extensionMapping(ext: String, expected: DocumentFormat) {
        #expect(DocumentFormat(fileExtension: ext) == expected)
    }

    @Test func fileKindDetectsDocumentsByExtension() {
        func kind(_ ext: String) -> FileKind {
            FileKind.detect(contentType: UTType(filenameExtension: ext), isDirectory: false, isPackage: false, fileExtension: ext)
        }
        // DOCX / XLSX / EPUB conform to „zip“ – the extension must win.
        #expect(kind("docx") == .document(.docx))
        #expect(kind("xlsx") == .document(.xlsx))
        #expect(kind("epub") == .document(.epub))
        #expect(kind("csv") == .document(.csv))
        #expect(kind("md") == .document(.md))
        #expect(kind("swift") == .other)
        #expect(!FileKind.document(.docx).isImageInput)
    }

    @Test func bundlesAreDocumentsOnlyWhenTheyAreDocumentBundles() {
        func kind(_ ext: String) -> FileKind {
            FileKind.detect(contentType: nil, isDirectory: true, isPackage: true, fileExtension: ext)
        }
        #expect(kind("rtfd") == .document(.rtfd))
        #expect(kind("pages") == .document(.pages))
        #expect(kind("app") == .other)
    }

    @Test func routingIsNativeWhereMacOSCanDoIt() {
        for source in [DocumentFormat.txt, .md, .html, .rtf, .doc, .docx, .odt] {
            for target in [DocumentTarget.pdf, .txt, .html, .rtf, .docx, .doc, .odt] where source.asTarget != target {
                #expect(DocumentPlan.routes(from: source, to: target).contains(.native), "\(source) → \(target)")
            }
        }
        #expect(DocumentPlan.routes(from: .rtfd, to: .pdf) == [.native])
        #expect(DocumentPlan.routes(from: .docx, to: .docx).isEmpty)
        #expect(DocumentPlan.routes(from: .html, to: .html).isEmpty)
    }

    @Test func officePDFPrefersLibreOfficeButKeepsTheNativeFallback() {
        #expect(DocumentPlan.routes(from: .docx, to: .pdf) == [.libreOffice, .native])
        #expect(DocumentPlan.routes(from: .md, to: .pdf) == [.native])
    }

    @Test func pandocOnlyWhereMacOSCannot() {
        #expect(DocumentPlan.routes(from: .docx, to: .md) == [.pandoc])
        #expect(DocumentPlan.routes(from: .md, to: .epub) == [.pandoc])
        #expect(DocumentPlan.routes(from: .epub, to: .docx) == [.pandoc])
        #expect(DocumentPlan.routes(from: .txt, to: .md).isEmpty)
        #expect(DocumentPlan.routes(from: .rtfd, to: .md).isEmpty)
    }

    @Test func spreadsheetsAndSlidesNeedLibreOfficeExceptCsvTsv() {
        #expect(DocumentPlan.routes(from: .csv, to: .tsv) == [.native])
        #expect(DocumentPlan.routes(from: .tsv, to: .csv) == [.native])
        #expect(DocumentPlan.routes(from: .xlsx, to: .csv) == [.libreOffice])
        #expect(DocumentPlan.routes(from: .csv, to: .xlsx) == [.libreOffice])
        #expect(DocumentPlan.routes(from: .xlsx, to: .pdf) == [.libreOffice])
        #expect(DocumentPlan.routes(from: .pptx, to: .png) == [.libreOffice])
        #expect(DocumentPlan.routes(from: .key, to: .pdf) == [.libreOffice])
        #expect(DocumentPlan.routes(from: .pptx, to: .docx).isEmpty)
        #expect(DocumentPlan.routes(from: .docx, to: .xlsx).isEmpty)
        #expect(DocumentPlan.routes(from: .pages, to: .md).isEmpty)
    }

    @Test func offerDependsOnInstalledTools() {
        let none = ToolAvailability(tools: [])
        let office = ToolAvailability(tools: [.soffice])
        #expect(DocumentPlan.offer(from: .docx, to: .pdf, availability: none) == .enabled)   // native fallback
        #expect(DocumentPlan.offer(from: .docx, to: .md, availability: none) == .disabled(hint: "Chybí pandoc – brew install pandoc"))
        #expect(DocumentPlan.offer(from: .docx, to: .md, availability: ToolAvailability(tools: [.pandoc])) == .enabled)
        #expect(DocumentPlan.offer(from: .xlsx, to: .pdf, availability: none)
                == .disabled(hint: "Chybí LibreOffice – brew install --cask libreoffice"))
        #expect(DocumentPlan.offer(from: .xlsx, to: .pdf, availability: office) == .enabled)
        #expect(DocumentPlan.offer(from: .docx, to: .xlsx, availability: office) == .unavailable)
        #expect(DocumentPlan.route(from: .docx, to: .pdf, availability: office) == .libreOffice)
        #expect(DocumentPlan.route(from: .docx, to: .pdf, availability: none) == .native)
        #expect(DocumentPlan.route(from: .xlsx, to: .csv, availability: none) == nil)
    }

    @Test func tools() {
        #expect(ToolLocator.defaultSearchDirectories.map(\.path).contains("/Applications/LibreOffice.app/Contents/MacOS"))
        #expect(ExternalTool.soffice.brewInstallCommand == "brew install --cask libreoffice")
        #expect(ExternalTool.pandoc.brewInstallCommand == "brew install pandoc")
        #expect(JobError.toolMissing(.soffice).errorDescription?.contains("brew install --cask libreoffice") == true)
    }
}

struct DocumentOfferTests {
    private let nothing = ToolAvailability(tools: [])
    private let everything = ToolAvailability(tools: [.pandoc, .soffice])

    private func offers(_ kinds: [FileKind], _ availability: ToolAvailability) -> [(String, OperationOffer)] {
        OperationCatalog.offers(for: kinds, page: .convert, availability: availability).map { ($0.operation.label, $0.offer) }
    }

    @Test func docxWithoutExtraTools() {
        let result = offers([.document(.docx)], nothing)
        #expect(result.map(\.0).prefix(8) == ["PDF", "TXT", "HTML", "RTF", "MD", "EPUB", "ODT", "DOC"])
        let disabled = result.filter { $0.1 != .enabled }.map(\.0)
        #expect(disabled == ["MD", "EPUB"])
    }

    @Test func docxWithEverythingIsAllEnabled() {
        #expect(offers([.document(.docx)], everything).allSatisfy { $0.1 == .enabled })
    }

    @Test func spreadsheetsAreGreyWithoutLibreOffice() {
        let result = offers([.document(.xlsx)], nothing)
        #expect(result.prefix(4).map(\.0) == ["PDF", "CSV", "ODS", "TSV"])
        #expect(result.prefix(4).allSatisfy { $0.1 == .disabled(hint: "Chybí LibreOffice – brew install --cask libreoffice") })
        #expect(offers([.document(.xlsx)], everything).prefix(4).allSatisfy { $0.1 == .enabled })
    }

    @Test func csvAndTsvConvertToEachOtherNatively() {
        let csv = offers([.document(.csv)], nothing)
        #expect(csv.contains { $0.0 == "TSV" && $0.1 == .enabled })
        #expect(csv.contains { $0.0 == "XLSX" && $0.1 != .enabled })
        #expect(!csv.contains { $0.0 == "CSV" })
    }

    @Test func slidesOfferPicturesAndOfficeFormats() {
        let result = offers([.document(.pptx)], everything).map(\.0)
        #expect(result.prefix(4) == ["PDF", "PNG", "JPG", "ODP"])
        #expect(!result.contains("PPTX"))
    }

    @Test func mixedDocumentKindsIntersect() {
        // A docx and an xlsx share only the PDF petal.
        let result = offers([.document(.docx), .document(.xlsx)], everything).map(\.0)
        #expect(result.first == "PDF")
        #expect(!result.contains("DOCX") && !result.contains("CSV"))
    }

    @Test func oneFileWithoutItsToolGreysThePetalForTheWholeSelection() {
        let result = offers([.document(.docx), .document(.odt)], nothing)
        #expect(result.contains { $0.0 == "MD" && $0.1 != .enabled })
    }

    @Test func pdfOffersTextNextToPictures() {
        let labels = offers([.pdf], nothing).map(\.0)
        #expect(Array(labels.prefix(3)) == ["PNG", "JPG", "TXT"])
        #expect(!labels.contains("ZIP"))
    }

    @Test func imagesGetNoTextOrArchiveTargets() {
        let labels = offers([.image(.png)], nothing).map(\.0)
        #expect(!labels.contains("TXT") && !labels.contains("ZIP") && !labels.contains("ROZBALIT"))
    }
}

// MARK: - Arguments

struct DocumentArgumentTests {
    private let input = URL(fileURLWithPath: "/tmp/in put.html")
    private let output = URL(fileURLWithPath: "/tmp/out.docx")

    @Test func textutilArguments() {
        let plain = TextutilArguments.build(input: input, format: "docx", output: output, isHTMLInput: false)
        #expect(plain == ["-convert", "docx", "-output", "/tmp/out.docx", "--", "/tmp/in put.html"])
        let html = TextutilArguments.build(
            input: input, format: "rtf", output: output, isHTMLInput: true, assumeUTF8: true,
            baseURL: URL(fileURLWithPath: "/tmp/", isDirectory: true)
        )
        #expect(html.contains("-inputencoding") && html.contains("UTF-8"))
        #expect(html.contains("-timeout") && html.contains("-baseurl") && html.contains("file:///tmp/"))
        #expect(html.suffix(2) == ["--", "/tmp/in put.html"])
        let declared = TextutilArguments.build(input: input, format: "rtf", output: output, isHTMLInput: true, assumeUTF8: false)
        #expect(!declared.contains("-inputencoding"))
    }

    @Test func charsetDetection() {
        #expect(TextutilArguments.declaresCharset(Data("<html><head><meta charset=\"utf-8\">".utf8)))
        #expect(TextutilArguments.declaresCharset(Data("<meta http-equiv=\"Content-Type\" content=\"text/html; charset=iso-8859-2\">".utf8)))
        #expect(TextutilArguments.declaresCharset(Data([0xEF, 0xBB, 0xBF, 0x3C])))
        #expect(!TextutilArguments.declaresCharset(Data("<html><body>Ahoj</body></html>".utf8)))
    }

    @Test func pandocArguments() {
        let md = PandocArguments.build(
            input: URL(fileURLWithPath: "/tmp/a.docx"), source: .docx, target: .md,
            output: URL(fileURLWithPath: "/tmp/a.md"), title: "a"
        )
        #expect(md == ["-f", "docx", "-t", "gfm", "--wrap=none", "-o", "/tmp/a.md", "/tmp/a.docx"])
        let epub = PandocArguments.build(
            input: URL(fileURLWithPath: "/tmp/a.md"), source: .md, target: .epub,
            output: URL(fileURLWithPath: "/tmp/a.epub"), title: "Moje kniha"
        )
        #expect(epub.starts(with: ["-f", "markdown", "-t", "epub3", "--standalone"]))
        #expect(epub.contains("title=Moje kniha"))
        #expect(epub.suffix(3) == ["-o", "/tmp/a.epub", "/tmp/a.md"])
    }

    @Test func libreOfficeArguments() {
        let arguments = LibreOfficeArguments.build(
            input: URL(fileURLWithPath: "/tmp/tabulka.xlsx"), target: .pdf,
            outputDirectory: URL(fileURLWithPath: "/tmp/out", isDirectory: true),
            profileDirectory: URL(fileURLWithPath: "/tmp/profile", isDirectory: true)
        )
        #expect(arguments.first == "-env:UserInstallation=file:///tmp/profile/")
        #expect(arguments.contains("--headless") && arguments.contains("--norestore"))
        let convert = arguments.firstIndex(of: "--convert-to").map { arguments[$0 + 1] }
        #expect(convert == "pdf")
        #expect(arguments.last == "/tmp/tabulka.xlsx")
        #expect(arguments.contains("--outdir") && arguments.contains { $0.hasPrefix("/tmp/out") })
        #expect(LibreOfficeArguments.filter(for: .xlsx) == "xlsx")
        #expect(LibreOfficeArguments.filter(for: .csv).hasPrefix("csv:Text - txt - csv (StarCalc):44,34,76"))
        #expect(LibreOfficeArguments.filter(for: .tsv).hasPrefix("csv:Text - txt - csv (StarCalc):9,34,76"))
    }

    @Test func naming() {
        #expect(DocumentTarget.md.label == "MD" && DocumentTarget.md.fileExtension == "md")
        #expect(DocumentTarget.jpg.imageFormat == .jpeg && DocumentTarget.png.imageFormat == .png)
        #expect(DocumentTarget.pdf.imageFormat == nil)
        #expect(Set(DocumentTarget.allCases.map(\.label)).count == DocumentTarget.allCases.count)
    }
}

// MARK: - Markdown and CSV (pure)

struct MarkdownRendererTests {
    private func html(_ markdown: String) -> String { MarkdownRenderer.body(from: markdown) }

    @Test func headingsAndParagraphs() {
        let result = html("# Nadpis\n\nProstý **tučný** a *šikmý* text s `kódem`.\n\n## Druhý")
        #expect(result.contains("<h1>Nadpis</h1>"))
        #expect(result.contains("<b>tučný</b>") && result.contains("<i>šikmý</i>") && result.contains("<code>kódem</code>"))
        #expect(result.contains("<h2>Druhý</h2>"))
    }

    @Test func setextHeading() {
        #expect(html("Titulek\n=======").contains("<h1>Titulek</h1>"))
        #expect(html("Podtitul\n--------").contains("<h2>Podtitul</h2>"))
    }

    @Test func listsIncludingNesting() {
        let result = html("- jedna\n- dvě\n  - vnořená\n- tři\n\n1. první\n2. druhá")
        #expect(result.contains("<ul>") && result.contains("<li>jedna</li>") && result.contains("<li>tři</li>"))
        #expect(result.contains("<li>vnořená</li>"))
        #expect(result.components(separatedBy: "<ul>").count == 3)
        #expect(result.contains("<ol>") && result.contains("<li>druhá</li>"))
    }

    @Test func codeBlocksAreEscapedAndNotInterpreted() {
        let result = html("```\n<b>*x*</b> & co\n```")
        #expect(result.contains("<pre><code>&lt;b&gt;*x*&lt;/b&gt; &amp; co</code></pre>"))
        #expect(!result.contains("<i>"))
        #expect(html("Zavolej `a<b>c` hned").contains("<code>a&lt;b&gt;c</code>"))
    }

    @Test func rawHTMLIsEscaped() {
        let result = html("Ahoj <script>alert(1)</script>")
        #expect(!result.contains("<script>") && result.contains("&lt;script&gt;"))
    }

    @Test func linksImagesAndUnsafeLinks() {
        let result = html("[web](https://example.com) a ![obr](kocka.png) a [zlo](javascript:alert(1))")
        #expect(result.contains("<a href=\"https://example.com\">web</a>"))
        #expect(result.contains("<img src=\"kocka.png\" alt=\"obr\">"))
        #expect(!result.contains("javascript:") && result.contains("zlo"))
    }

    @Test func blockQuoteRuleAndTable() {
        let result = html("> citace\n\n---\n\n| A | B |\n|---|---|\n| 1 | 2 |")
        #expect(result.contains("<blockquote><p>citace</p></blockquote>"))
        #expect(result.contains("<hr>"))
        #expect(result.contains("<th>A</th>") && result.contains("<td>2</td>"))
    }

    @Test func snakeCaseIsNotItalic() {
        #expect(!html("proměnná some_variable_name tady").contains("<i>"))
    }

    @Test func documentDeclaresUTF8() {
        let page = MarkdownRenderer.document(from: "# Čau", title: "x & y")
        #expect(page.contains("<meta charset=\"utf-8\">") && page.contains("<title>x &amp; y</title>"))
    }
}

struct SeparatedValuesTests {
    @Test func commaToTabWithQuoting() {
        let csv = "jméno,poznámka\nAnna,\"řekla: \"\"ahoj\"\"\"\nBob,\"dva\nřádky\"\n"
        let tsv = SeparatedValues.convert(csv, to: .tsv, from: .csv)
        #expect(tsv == "jméno\tpoznámka\nAnna\t\"řekla: \"\"ahoj\"\"\"\nBob\t\"dva\nřádky\"\n")
        #expect(SeparatedValues.convert(tsv, to: .csv, from: .tsv) == csv)
    }

    @Test func czechSemicolonCSVIsDetected() {
        #expect(SeparatedValues.detectDelimiter("a;b;c\n1,5;2,5;3") == ";")
        #expect(SeparatedValues.convert("a;b\n1,5;x\n", to: .tsv, from: .csv) == "a\tb\n1,5\tx\n")
        #expect(SeparatedValues.detectDelimiter("\"a;b\",c\n") == ",")
    }

    @Test func bomAndMissingFinalNewline() {
        #expect(SeparatedValues.convert("\u{FEFF}a,b\n1,2", to: .tsv, from: .csv) == "a\tb\n1\t2\n")
        #expect(SeparatedValues.convert("", to: .tsv, from: .csv) == "")
    }

    @Test func tabInsideAFieldIsQuotedInTSV() {
        #expect(SeparatedValues.serialize([["a\tb", "c"]], delimiter: "\t") == "\"a\tb\"\tc\n")
    }
}

// MARK: - Real conversions with built-in tools

struct NativeDocumentConversionTests {
    @Test func htmlToDocxToTextKeepsCzechLetters() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let html = try sampleHTML(in: folder)
        let docx = try await convertDocument(html, to: .docx, in: folder)
        #expect(docx.lastPathComponent == "note.docx")
        let text = try await plainText(of: docx, in: folder)
        #expect(text.contains("Titulek") && text.contains(czech))
    }

    @Test func everyNativeTargetWorksFromHTML() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let html = try sampleHTML(in: folder)
        for target in [DocumentTarget.docx, .doc, .odt, .rtf, .txt, .pdf] {
            let output = try await convertDocument(html, to: target, in: folder)
            let size = (try FileManager.default.attributesOfItem(atPath: output.path(percentEncoded: false))[.size] as? Int) ?? 0
            #expect(size > 20, "\(target)")
        }
        // Round trips through the formats keep the text.
        for source in ["note.docx", "note.doc", "note.odt", "note.rtf"] {
            let text = try await plainText(of: folder.appendingPathComponent(source), in: folder)
            #expect(text.contains(czech), "\(source)")
        }
    }

    @Test func plainTextAndRTFConvert() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let txt = try writeFile("poznamky.txt", "\(czech)\nDruhý řádek\n", in: folder)
        let rtf = try await convertDocument(txt, to: .rtf, in: folder)
        let odt = try await convertDocument(rtf, to: .odt, in: folder)
        #expect(try await plainText(of: odt, in: folder).contains("Druhý řádek"))
        let html = try await convertDocument(odt, to: .html, in: folder)
        #expect(try String(contentsOf: html, encoding: .utf8).contains(czech))
    }

    @Test func htmlWithoutCharsetIsReadAsUTF8() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let html = try writeFile("bez.html", "<html><body><p>\(czech)</p></body></html>", in: folder)
        #expect(try await plainText(of: html, in: folder).contains(czech))
    }

    @Test func markdownToHTMLDocxAndText() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let md = try writeFile("readme.md", "# Nadpis\n\nText s **důrazem** a seznamem:\n\n- jedna\n- dvě\n\n\(czech)\n", in: folder)
        let html = try await convertDocument(md, to: .html, in: folder)
        let page = try String(contentsOf: html, encoding: .utf8)
        #expect(page.contains("<h1>Nadpis</h1>") && page.contains("<b>důrazem</b>") && page.contains("<li>dvě</li>"))
        let docx = try await convertDocument(md, to: .docx, in: folder)
        let text = try await plainText(of: docx, in: folder)
        #expect(text.contains("Nadpis") && text.contains("důrazem") && text.contains(czech))
    }

    @Test func csvAndTsvConvert() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let csv = try writeFile("tabulka.csv", "město;počet\nPraha;1 300 000\nBrno;380 000\n", in: folder)
        let tsv = try await convertDocument(csv, to: .tsv, in: folder, tools: noTools)
        #expect(try String(contentsOf: tsv, encoding: .utf8) == "město\tpočet\nPraha\t1 300 000\nBrno\t380 000\n")
        let back = try await convertDocument(tsv, to: .csv, in: folder, tools: noTools)
        #expect(back.lastPathComponent == "tabulka 2.csv")
        #expect(try String(contentsOf: back, encoding: .utf8).hasPrefix("město,počet\n"))
    }

    @Test func outputNeverOverwritesOriginalsOrEarlierResults() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let html = try sampleHTML(in: folder)
        let first = try await convertDocument(html, to: .rtf, in: folder)
        let second = try await convertDocument(html, to: .rtf, in: folder)
        #expect(first.lastPathComponent == "note.rtf" && second.lastPathComponent == "note 2.rtf")
        #expect(try listing(folder) == ["note 2.rtf", "note.html", "note.rtf"])
    }

    @Test func corruptDocumentIsReportedAndLeavesNothingBehind() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let broken = try writeFile("rozbite.docx", "tohle není docx", in: folder)
        await #expect(throws: JobError.self) { try await convertDocument(broken, to: .pdf, in: folder, tools: noTools) }
        #expect(try listing(folder) == ["rozbite.docx"])
    }

    @Test func missingFileIsReported() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let ghost = folder.appendingPathComponent("duch.docx")
        let destination = folder.appendingPathComponent("duch.pdf")
        await #expect(throws: JobError.inputMissing) {
            try await DocumentEngine.convert(ghost, from: .docx, to: .pdf, destination: destination, tools: noTools)
        }
    }
}

struct DocumentToPDFTests {
    @Test func htmlToPDFHasSelectableTextAndUprightLayout() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let pdf = try await convertDocument(try sampleHTML(in: folder), to: .pdf, in: folder, tools: noTools)
        let document = try #require(PDFDocument(url: pdf))
        #expect(document.pageCount == 1)
        #expect(document.string?.contains("Titulek") == true && document.string?.contains(czech) == true)
        // A4, and the text sits at the top of the page (not mirrored to the bottom).
        let bounds = try #require(document.page(at: 0)?.bounds(for: .mediaBox))
        #expect(abs(bounds.width - 595) < 2 && abs(bounds.height - 842) < 2)
        let image = try ImageEngine.load(pdf).image
        #expect(try darkPixels(image, from: 0, to: 0.25) > 200)
        #expect(try darkPixels(image, from: 0.5, to: 1) == 0)
    }

    @Test func htmlToPDFKeepsStylesAndLocalPictures() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        // No charset, a background colour, a flex layout and a picture next to the file.
        try Data(##"<svg xmlns="http://www.w3.org/2000/svg" width="80" height="80"><rect width="80" height="80" fill="#00f"/></svg>"##.utf8)
            .write(to: folder.appendingPathComponent("modrá.svg"))
        let html = try writeFile("styl.html", """
        <!DOCTYPE html><html><body style="margin:0"><script>document.write('SKRIPT')</script>
        <div style="display:flex"><div style="width:100px;height:100px;background:#f00;-webkit-print-color-adjust:exact"></div>
        <img src="modrá.svg"></div><p>\(czech)</p></body></html>
        """, in: folder)
        let pdf = try await convertDocument(html, to: .pdf, in: folder, tools: noTools)
        let document = try #require(PDFDocument(url: pdf))
        #expect(document.pageCount == 1)
        #expect(document.string?.contains(czech) == true)
        #expect(document.string?.contains("SKRIPT") == false)
        let image = try ImageEngine.load(pdf).image
        #expect(try pixelCount(image) { $0 > 200 && $1 < 80 && $2 < 80 } > 1000, "red box")
        #expect(try pixelCount(image) { $0 < 80 && $1 < 80 && $2 > 200 } > 1000, "blue picture")
    }

    @Test func htmlToPDFFindsStylesAboveItsFolderInAnyCharset() async throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("web & más", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = try writeFile("styl.css", "div { width: 100px; height: 100px; background: #f00; -webkit-print-color-adjust: exact }", in: root)
        for (charset, encoding) in [("windows-1250", String.Encoding.windowsCP1250), ("utf-8", .utf8)] {
            let html = folder.appendingPathComponent("\(charset).html")
            let text = "<!DOCTYPE html><html><head><meta charset=\"\(charset)\"><link rel=\"stylesheet\" href=\"../styl.css\"></head><body><div></div>\(czech)</body></html>"
            try #require(text.data(using: encoding)).write(to: html)
            let pdf = try await convertDocument(html, to: .pdf, in: folder, tools: noTools)
            #expect(PDFDocument(url: pdf)?.string?.contains(czech) == true, "\(charset)")
            #expect(try pixelCount(try ImageEngine.load(pdf).image) { $0 > 200 && $1 < 80 && $2 < 80 } > 1000, "\(charset)")
        }
    }

    @Test func cancellingWhileThePageLoadsStopsAtOnce() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        // A local socket that accepts and never answers: the picture keeps loading.
        let server = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(server) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let port = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { raw in
                bind(server, raw, length) == 0 && listen(server, 4) == 0 && getsockname(server, raw, &length) == 0
            }
        } ? UInt16(bigEndian: address.sin_port) : 0
        try #require(port != 0)
        let html = try writeFile("visi.html", "<meta charset=\"utf-8\"><img src=\"http://127.0.0.1:\(port)/a.png\">", in: folder)
        let start = ContinuousClock.now
        let job = Task { try await convertDocument(html, to: .pdf, in: folder, tools: noTools) }
        try await Task.sleep(for: .seconds(1))
        job.cancel()
        await #expect(throws: CancellationError.self) { try await job.value }
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    private func pixelCount(_ image: CGImage, where matches: (UInt8, UInt8, UInt8) -> Bool) throws -> Int {
        let context = try #require(CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let bytes = UnsafeRawBufferPointer(start: try #require(context.data), count: image.width * image.height * 4)
        return stride(from: 0, to: bytes.count, by: 4).count { matches(bytes[$0], bytes[$0 + 1], bytes[$0 + 2]) }
    }

    @Test func longTextFlowsOverSeveralPages() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let paragraph = String(repeating: "\(czech) skáče přes plot a běží dál. ", count: 12)
        let txt = try writeFile("dlouhy.txt", (0..<40).map { "Odstavec \($0): \(paragraph)" }.joined(separator: "\n\n"), in: folder)
        let pdf = try await convertDocument(txt, to: .pdf, in: folder, tools: noTools)
        let document = try #require(PDFDocument(url: pdf))
        #expect(document.pageCount >= 5)
        #expect(document.string?.contains("Odstavec 39") == true)
    }

    @Test func markdownAndDocxToPDF() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let md = try writeFile("deník.md", "# Deník\n\n\(czech)\n\n```\nlet x = 1\n```\n", in: folder)
        let fromMarkdown = try await convertDocument(md, to: .pdf, in: folder, tools: noTools)
        #expect(PDFDocument(url: fromMarkdown)?.string?.contains("Deník") == true)
        let docx = try await convertDocument(md, to: .docx, in: folder, tools: noTools)
        let fromDocx = try await convertDocument(docx, to: .pdf, in: folder, tools: noTools)
        #expect(PDFDocument(url: fromDocx)?.string?.contains(czech) == true)
    }
}

// MARK: - Operations

struct DocumentOperationTests {
    @Test func performCreatesOutputNextToTheOriginal() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let html = try sampleHTML(in: folder)
        let outputs = try await ConvertDocumentOperation(target: .pdf).perform(inputs: [html], context: makeContext(tools: noTools))
        #expect(outputs.map(\.lastPathComponent) == ["note.pdf"])
        #expect(try listing(folder) == ["note.html", "note.pdf"])
    }

    @Test func missingToolFailsBeforeAnythingIsCreated() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let sheet = try writeFile("tabulka.xlsx", "x", in: folder)
        await #expect(throws: JobError.toolMissing(.soffice)) {
            try await ConvertDocumentOperation(target: .pdf).perform(inputs: [sheet], context: makeContext(tools: noTools))
        }
        let notes = try writeFile("poznamka.docx", "x", in: folder)
        await #expect(throws: JobError.toolMissing(.pandoc)) {
            try await ConvertDocumentOperation(target: .md).perform(inputs: [notes], context: makeContext(tools: noTools))
        }
        #expect(try listing(folder) == ["poznamka.docx", "tabulka.xlsx"])
    }
}

// MARK: - Only with pandoc / LibreOffice installed (skipped otherwise)

@Suite(.enabled(if: pandocAvailable, "pandoc is not installed"))
struct PandocConversionTests {
    @Test func htmlToMarkdownAndMarkdownToEpub() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let md = try await convertDocument(try sampleHTML(in: folder), to: .md, in: folder)
        let text = try String(contentsOf: md, encoding: .utf8)
        #expect(text.contains("Titulek") && text.contains(czech))
        let epub = try await convertDocument(md, to: .epub, in: folder)
        #expect((try FileManager.default.attributesOfItem(atPath: epub.path(percentEncoded: false))[.size] as? Int ?? 0) > 500)
    }
}

@Suite(.enabled(if: libreOfficeAvailable, "LibreOffice is not installed"))
struct LibreOfficeConversionTests {
    @Test func csvToXlsxToPDF() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let csv = try writeFile("data.csv", "a,b\n1,2\n", in: folder)
        let xlsx = try await convertDocument(csv, to: .xlsx, in: folder)
        let pdf = try await convertDocument(xlsx, to: .pdf, in: folder)
        #expect(pageCount(pdf) >= 1)
        let back = try await convertDocument(xlsx, to: .csv, in: folder)
        #expect(try String(contentsOf: back, encoding: .utf8).contains("1,2"))
    }

    @Test func docxToPDFThroughLibreOffice() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let docx = try await convertDocument(try sampleHTML(in: folder), to: .docx, in: folder)
        let pdf = try await convertDocument(docx, to: .pdf, in: folder)
        #expect(PDFDocument(url: pdf)?.string?.contains("Titulek") == true)
    }
}
