import Foundation

/// „Převést“ → one video / audio target for one file.
/// Video files get video containers, GIF and audio extraction (MP3, M4A); audio files get audio formats.
struct ConvertMediaOperation: Operation {
    let target: MediaTarget

    var id: String { "convert-media.\(target.rawValue)" }
    var page: PageKind { .convert }
    var label: String { target.label }
    var hint: String { target.hint }
    var progressTitle: String { "Převádím na \(target.label)" }

    func offer(for kinds: [FileKind], availability: ToolAvailability) -> OperationOffer {
        guard !kinds.isEmpty, kinds.allSatisfy(applies(to:)) else { return .unavailable }
        // Nothing to do when every file already is in this format.
        if kinds.allSatisfy({ $0.mediaFormat != nil && $0.mediaFormat == target.redundantSource }) { return .unavailable }
        let needsFFmpeg = kinds.contains { MediaPlan.engine(for: $0.mediaFormat, target: target) == .ffmpeg }
        if needsFFmpeg, !availability.has(.ffmpeg) {
            return .disabled(hint: "Chybí ffmpeg – brew install ffmpeg")
        }
        return .enabled
    }

    private func applies(to kind: FileKind) -> Bool {
        switch kind {
        case .video: !target.isAudio || target.isExtractionFromVideo
        case .audio: target.isAudio
        default: false
        }
    }

    func perform(inputs: [URL], context: JobContext) async throws -> [URL] {
        guard let input = inputs.first else { return [] }
        // Fail before anything is created when the only way to do this is a tool that is not installed.
        if MediaPlan.engine(for: MediaFormat(url: input), target: target) == .ffmpeg,
           context.tools.locate(.ffmpeg) == nil {
            throw JobError.toolMissing(.ffmpeg)
        }
        try await ICloud.ensureAvailable(input)
        let destination = try await context.claimOutput(for: input, extension: target.fileExtension)
        do {
            try await MediaEngine.convert(
                input, to: target, destination: destination, options: context.mediaOptions,
                tools: context.tools, progress: context.reportProgress
            )
            context.completeOutput(destination)
            return [destination]
        } catch {
            context.discardOutput(destination)
            throw error
        }
    }
}
