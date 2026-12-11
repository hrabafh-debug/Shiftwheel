import Foundation
import os

/// Video / audio tools on ffmpeg: compress, scale, speed, rotate, mute, normalize, trim, strip metadata.
enum MediaToolsEngine {
    /// Runs `action` on `input` and writes `destination` (a file the caller has claimed with `OutputNamer`).
    static func perform(
        _ action: MediaToolAction,
        input: URL,
        destination: URL,
        isVideo: Bool,
        tools: ToolLocator,
        options: MediaEngine.Options = .init(),
        compression: CompressionSettings = CompressionSettings(),
        progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        try Task.checkCancellation()
        guard let ffmpeg = tools.locate(.ffmpeg) else { throw JobError.toolMissing(.ffmpeg) }
        let path = input.path(percentEncoded: false)
        guard FileManager.default.fileExists(atPath: path) else { throw JobError.inputMissing }
        guard FileManager.default.isReadableFile(atPath: path) else { throw JobError.unreadable }

        let needsAudio: Bool
        switch action {
        case .normalize, .mute: needsAudio = true
        default: needsAudio = false
        }
        if needsAudio, await hasAudio(input, tools: tools) == false {
            throw action == .mute ? JobError.notApplicable("V tomhle videu žádný zvuk není.") : JobError.noAudioTrack
        }

        let encoders = try await FFmpegEncoders.available(ffmpeg: ffmpeg)
        let compressing = if case .compress = action { true } else { false }
        let container = FFmpegToolArguments.outputContainer(
            for: MediaFormat(url: input), isVideo: isVideo, compressing: compressing
        )
        let command = FFmpegToolArguments.build(
            action, input: input, output: destination, isVideo: isVideo, container: container, availableEncoders: encoders,
            options: options, compression: compression
        )
        let inputDuration = await FFmpegEngine.probeDuration(of: input, tools: tools)
        try await FFmpegEngine.run(
            command, ffmpeg: ffmpeg, encoders: encoders,
            expectedDuration: action.outputDuration(forInputDuration: inputDuration), progress: progress
        )
        progress(1)
    }

    /// File extension of the result for `input`.
    static func outputExtension(forInput input: URL, isVideo: Bool, compressing: Bool = false) -> String {
        FFmpegToolArguments.outputContainer(for: MediaFormat(url: input), isVideo: isVideo, compressing: compressing).rawValue
    }

    /// Whether the file has an audio stream; nil when ffprobe is missing or fails (the caller then just tries).
    static func hasAudio(_ input: URL, tools: ToolLocator) async -> Bool? {
        guard let ffprobe = tools.locate(.ffprobe) else { return nil }
        let lines = OSAllocatedUnfairLock(initialState: [String]())
        do {
            let result = try await ProcessRunner.run(executable: ffprobe, arguments: [
                "-v", "error", "-select_streams", "a", "-show_entries", "stream=index", "-of", "csv=p=0",
                input.path(percentEncoded: false),
            ]) { line in lines.withLock { $0.append(line) } }
            guard result.status == 0 else { return nil }
        } catch {
            return nil
        }
        return lines.withLock { $0.contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty } }
    }
}
