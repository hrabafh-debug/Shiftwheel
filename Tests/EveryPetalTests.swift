import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import Shiftwheel

/// Runs every enabled petal of „Převést“ and „Nástroje“ (presets included) on real files with the tools installed here.
/// Left out: petals that open a window, and the ones that write to the user's clipboard.
struct EveryPetalTests {
    enum Sample: String, CaseIterable, Sendable { case png, svg, pdf, mp4, wav, md, html, docx, csv, zip, folder }

    private static let clipboardOperations: Set<String> = ["read.text", "read.qr"]
    private static let locator = ToolLocator()

    private func makeSample(_ sample: Sample, name: String, in folder: URL) async throws -> URL {
        let url = folder.appendingPathComponent(sample == .folder ? name : "\(name).\(sample.rawValue)")
        switch sample {
        case .png:
            let context = try #require(CGContext(
                data: nil, width: 4000, height: 2500, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.setFillColor(CGColor(red: 0.9, green: 0.4, blue: 0.1, alpha: 1))
            context.fillEllipse(in: CGRect(x: 700, y: 250, width: 2000, height: 2000))
            let image = try #require(context.makeImage())
            let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(destination, image, nil)
            #expect(CGImageDestinationFinalize(destination))
        case .svg:
            try write(##"<svg xmlns="http://www.w3.org/2000/svg" width="120" height="80"><rect width="60" height="80" fill="#f80"/></svg>"##, to: url)
        case .pdf:
            let picture = try await makeSample(.png, name: "zdroj-\(name)", in: folder)
            try ImageEngine.combineToPDF([picture, picture], destination: url)
            try FileManager.default.removeItem(at: picture)
        case .mp4:
            try await ffmpeg(["-f", "lavfi", "-i", "testsrc=s=160x120:r=10:d=1", "-f", "lavfi", "-i", "sine=d=1", "-pix_fmt", "yuv420p", "-shortest"], to: url)
        case .wav:
            try await ffmpeg(["-f", "lavfi", "-i", "sine=d=1"], to: url)
        case .md: try write("# Nadpis\n\nPříliš žluťoučký kůň\n\n- jedna\n- dvě\n", to: url)
        case .html: try write("<!DOCTYPE html><html><head><meta charset=\"utf-8\"></head><body><h1>Nadpis</h1><p>Text</p></body></html>", to: url)
        case .docx:
            let source = try await makeSample(.md, name: "zdroj-\(name)", in: folder)
            try await DocumentEngine.convert(source, from: .md, to: .docx, destination: url, tools: ToolLocator(searchDirectories: []))
            try FileManager.default.removeItem(at: source)
        case .csv: try write("jméno;počet\nŽofie;3\nJan;5\n", to: url)
        case .zip:
            let source = try await makeSample(.md, name: "obsah-\(name)", in: folder)
            let result = try await ProcessRunner.run(
                executable: URL(fileURLWithPath: "/usr/bin/zip"), arguments: ["-j", "-q", url.path(percentEncoded: false), source.path(percentEncoded: false)]
            )
            #expect(result.status == 0)
            try FileManager.default.removeItem(at: source)
        case .folder:
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try write("obsah", to: url.appendingPathComponent("soubor.txt"))
        }
        return url
    }

    private func write(_ text: String, to url: URL) throws { try Data(text.utf8).write(to: url) }

    private func ffmpeg(_ arguments: [String], to url: URL) async throws {
        let tool = try #require(Self.locator.locate(.ffmpeg))
        let result = try await ProcessRunner.run(
            executable: tool, arguments: ["-v", "error", "-y"] + arguments + [url.path(percentEncoded: false)]
        )
        #expect(result.status == 0)
    }

    private func size(of url: URL) -> Int {
        let path = url.path(percentEncoded: false)
        if url.resolvingSymlinksInPath().hasDirectoryPath || (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
           let inside = try? FileManager.default.subpathsOfDirectory(atPath: path) { return inside.count }
        return (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int) ?? 0
    }

    @Test(.enabled(if: ToolLocator().locate(.ffmpeg) != nil), arguments: Sample.allCases, [1, 2])
    func everyPetalMakesItsFile(sample: Sample, count: Int) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sw-petals-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var originals: [URL] = []
        for index in 0..<count { originals.append(try await makeSample(sample, name: "vzor \(index + 1)", in: root)) }

        let availability = ToolAvailability.current(locator: Self.locator)
        let kinds = FileKind.kinds(for: originals)
        let offers = [PageKind.convert, .tools].flatMap { OperationCatalog.offers(for: kinds, page: $0, availability: availability) }
        var ran = 0
        for offer in offers where offer.offer == .enabled {
            let operations = offer.children.isEmpty ? [offer.operation] : offer.children.filter { $0.offer == .enabled }.map(\.operation)
            for operation in operations {
                if operation is any InteractiveOperation || Self.clipboardOperations.contains(operation.id) { continue }
                let folder = root.appendingPathComponent("beh-\(ran)", isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let inputs = try originals.map { original in
                    let copy = folder.appendingPathComponent(original.lastPathComponent)
                    try FileManager.default.copyItem(at: original, to: copy)
                    return copy
                }
                let before = inputs.map { size(of: $0) }
                let context = JobContext(
                    resolver: OutputFolderResolver { _ in nil }, tools: Self.locator,
                    imageOptions: .init(), mediaOptions: .init(), reportProgress: { _ in }
                )
                ran += 1
                do {
                    var outputs: [URL] = []
                    for group in operation.isCombining ? [inputs] : inputs.map({ [$0] }) {
                        outputs += try await operation.perform(inputs: group, context: context)
                    }
                    #expect(!outputs.isEmpty, "\(operation.id)")
                    for output in outputs { #expect(size(of: output) > 0, "\(operation.id) → \(output.lastPathComponent)") }
                    #expect(inputs.map { size(of: $0) } == before, "\(operation.id) changed the original")
                } catch JobError.notApplicable, JobError.noText {
                    // An honest „nothing to do here“: already small enough, a PDF without text.
                } catch {
                    Issue.record("\(sample) ×\(count) \(operation.id): \(error.localizedDescription) [\(error)]")
                }
            }
        }
        #expect(ran > 0)
    }
}
