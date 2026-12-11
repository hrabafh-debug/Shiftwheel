import CoreGraphics
import CoreImage
import Foundation
import Vision

/// Everything that needs Apple's Vision framework: OCR, barcode / QR reading and background removal.
/// All calls are synchronous – run them off the main thread (the job queue does).
enum VisionEngine {
    /// Text recognised in `image`, line by line in reading order. Czech is requested when this macOS knows it,
    /// otherwise the language is detected automatically.
    static func recognizeText(in image: CGImage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let supported = (try? request.supportedRecognitionLanguages()) ?? []
        if let czech = supported.first(where: { $0.hasPrefix("cs") }) {
            request.recognitionLanguages = [czech] + supported.filter { $0.hasPrefix("en") }.prefix(1)
        } else {
            request.automaticallyDetectsLanguage = true
        }
        try perform(request, on: image)
        let text = lines(from: request.results ?? [])
        guard !text.isEmpty else { throw JobError.noRecognizedText }
        return text
    }

    /// Lines of the observations top to bottom (Vision's y axis points up), a new line for each observation.
    static func lines(from observations: [VNRecognizedTextObservation]) -> String {
        observations
            .sorted { $0.boundingBox.midY > $1.boundingBox.midY }
            .compactMap { $0.topCandidates(1).first?.string }
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .joined(separator: "\n")
    }

    /// Payloads of all QR codes and barcodes in `image`, without duplicates.
    static func readCodes(in image: CGImage) throws -> [String] {
        let request = VNDetectBarcodesRequest()
        try perform(request, on: image)
        var seen = Set<String>()
        let payloads = (request.results ?? []).compactMap { $0.payloadStringValue }.filter { seen.insert($0).inserted }
        guard !payloads.isEmpty else { throw JobError.noQRCode }
        return payloads
    }

    /// The foreground of `image` on a transparent background (full size, premultiplied RGBA).
    static func removeBackground(from image: CGImage) throws -> CGImage {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            Log.engine.error("Vision foreground mask failed: \(error.localizedDescription, privacy: .public)")
            throw JobError.noSubject
        }
        guard let observation = request.results?.first, !observation.allInstances.isEmpty else { throw JobError.noSubject }
        let buffer = try observation.generateMaskedImage(
            ofInstances: observation.allInstances, from: handler, croppedToInstancesExtent: false
        )
        let ciImage = CIImage(cvPixelBuffer: buffer)
        let context = CIContext()
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let result = context.createCGImage(ciImage, from: ciImage.extent, format: .RGBA8, colorSpace: colorSpace) else {
            throw JobError.cannotEncode("PNG")
        }
        return result
    }

    private static func perform(_ request: VNRequest, on image: CGImage) throws {
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            Log.engine.error("Vision request failed: \(error.localizedDescription, privacy: .public)")
            throw JobError.unknown(error.localizedDescription)
        }
    }
}
