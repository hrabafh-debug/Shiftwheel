import AVFoundation
import Foundation
import os

/// Video / audio conversion. AVFoundation (hardware H.264 / HEVC, AAC) when it covers both input and target,
/// ffmpeg for everything else – and as the fallback when an AVFoundation export cannot be started.
enum MediaEngine {
    struct Options: Sendable, Equatable {
        var h264CRF = 20
        var hevcCRF = 24
        var vp9CRF = 32
        /// x264 / x265 `-preset` (`ultrafast` … `slower`).
        var videoPreset = "medium"
        /// AAC (and AVI's MP3) bitrate.
        var audioBitrateKbps = 192
        var opusBitrateKbps = 128
        /// LAME VBR quality, 0 (best) … 9.
        var mp3VBRQuality = 2
        var gifFPS = 15
        var gifMaxWidth = 640
        /// Longer videos are cut here – a GIF of a whole film would fill the disk.
        var gifMaxSeconds = 60.0
    }

    /// Converts `input` into `destination` (a file the caller has claimed with `OutputNamer`).
    /// Cancelling the task stops the work; the caller removes the unfinished destination.
    static func convert(
        _ input: URL,
        to target: MediaTarget,
        destination: URL,
        options: Options = .init(),
        tools: ToolLocator = ToolLocator(),
        progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws {
        try Task.checkCancellation()
        let path = input.path(percentEncoded: false)
        guard FileManager.default.fileExists(atPath: path) else { throw JobError.inputMissing }
        guard FileManager.default.isReadableFile(atPath: path) else { throw JobError.unreadable }

        let inputFormat = MediaFormat(url: input)
        if MediaPlan.engine(for: inputFormat, target: target) == .avFoundation {
            do {
                try await AVExportEngine.export(input, to: target, destination: destination, progress: progress)
                progress(1)
                return
            } catch let failure as AVExportEngine.Failure {
                // AVFoundation cannot do this one (unusual codec, DRM…) – ffmpeg may still manage.
                guard tools.locate(.ffmpeg) != nil else { throw failure.jobError }
                Log.engine.info("AVFoundation export failed (\(failure.detail, privacy: .public)), trying ffmpeg")
            }
        }
        try await FFmpegEngine.convert(
            input, to: target, destination: destination, options: options, tools: tools, progress: progress
        )
        progress(1)
    }
}

/// `AVAssetExportSession` based export: MP4 / MOV (H.264 or HEVC) and M4A.
enum AVExportEngine {
    enum Failure: Error {
        case unsupported(String)
        case failed(String)

        var detail: String {
            switch self {
            case .unsupported(let text), .failed(let text): text
            }
        }

        var jobError: JobError {
            switch self {
            case .unsupported: .unsupportedInput
            case .failed: .cannotEncode("soubor")
            }
        }
    }

    /// The export session is not `Sendable`; it is only touched through its own thread-safe API.
    private final class SessionBox: @unchecked Sendable {
        let session: AVAssetExportSession
        init(_ session: AVAssetExportSession) { self.session = session }
    }

    static func export(
        _ input: URL,
        to target: MediaTarget,
        destination: URL,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        let asset = AVURLAsset(url: input)
        let (preset, fileType) = try presetAndType(for: target)

        guard try await asset.load(.isExportable), try await asset.load(.isReadable) else {
            throw Failure.unsupported("asset is not exportable")
        }
        let hasVideo = try await !asset.loadTracks(withMediaType: .video).isEmpty
        let hasAudio = try await !asset.loadTracks(withMediaType: .audio).isEmpty
        if target.isAudio {
            guard hasAudio else { throw JobError.noAudioTrack }
        } else if !hasVideo {
            throw Failure.unsupported("no video track")
        }

        guard let session = AVAssetExportSession(asset: asset, presetName: preset),
              session.supportedFileTypes.contains(fileType) else {
            throw Failure.unsupported("preset \(preset) not available for this asset")
        }

        // The exporter refuses to overwrite, and `destination` already exists (our reservation) – so it writes
        // to a sibling temp file which then atomically replaces the reservation.
        let temporary = destination.deletingLastPathComponent()
            .appendingPathComponent(".shiftwheel-\(UUID().uuidString).\(destination.pathExtension)", isDirectory: false)
        PartialOutputs.shared.add(temporary)
        session.outputURL = temporary
        session.outputFileType = fileType
        session.shouldOptimizeForNetworkUse = fileType == .mp4

        let box = SessionBox(session)
        do {
            try await run(box, progress: progress)
            try Task.checkCancellation()
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: temporary)
            PartialOutputs.shared.complete(temporary)
        } catch {
            PartialOutputs.shared.discard(temporary)
            throw error
        }
    }

    private static func presetAndType(for target: MediaTarget) throws -> (String, AVFileType) {
        switch target {
        case .mp4: return (AVAssetExportPresetHighestQuality, .mp4)
        case .mp4HEVC: return (AVAssetExportPresetHEVCHighestQuality, .mp4)
        case .mov: return (AVAssetExportPresetHighestQuality, .mov)
        case .m4a: return (AVAssetExportPresetAppleM4A, .m4a)
        default: throw Failure.unsupported("\(target.rawValue) is not an AVFoundation target")
        }
    }

    private static func run(_ box: SessionBox, progress: @escaping @Sendable (Double) -> Void) async throws {
        try Task.checkCancellation()
        let poller = Task {
            while !Task.isCancelled {
                progress(Double(box.session.progress))
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
        defer { poller.cancel() }

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                box.session.exportAsynchronously {
                    switch box.session.status {
                    case .completed:
                        continuation.resume()
                    case .cancelled:
                        continuation.resume(throwing: CancellationError())
                    default:
                        let reason = box.session.error?.localizedDescription ?? "status \(box.session.status.rawValue)"
                        continuation.resume(throwing: Failure.failed(reason))
                    }
                }
            }
        } onCancel: {
            box.session.cancelExport()
        }
    }
}

/// ffmpeg based conversion with real progress from `-progress pipe:1`.
enum FFmpegEngine {
    static func convert(
        _ input: URL,
        to target: MediaTarget,
        destination: URL,
        options: MediaEngine.Options,
        tools: ToolLocator,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        guard let ffmpeg = tools.locate(.ffmpeg) else { throw JobError.toolMissing(.ffmpeg) }
        let encoders = try await FFmpegEncoders.available(ffmpeg: ffmpeg)
        let command = FFmpegArguments.build(
            input: input, output: destination, target: target, options: options, availableEncoders: encoders
        )
        var duration = await probeDuration(of: input, tools: tools)
        if let limit = command.durationLimit { duration = duration.map { min($0, limit) } ?? limit }
        try await run(command, ffmpeg: ffmpeg, encoders: encoders, expectedDuration: duration, progress: progress)
    }

    /// Runs a prepared command: checks the encoders it needs, streams `-progress` into `progress` (scaled by
    /// `expectedDuration` seconds of output) and maps a failure to a user-facing error.
    static func run(
        _ command: FFmpegCommand,
        ffmpeg: URL,
        encoders: Set<String>,
        expectedDuration: Double?,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        if let missing = command.requiredEncoders.first(where: { !encoders.contains($0) }) {
            throw JobError.encoderMissing(missing)
        }
        let parser = OSAllocatedUnfairLock(initialState: FFmpegProgressParser(duration: expectedDuration))

        let result = try await ProcessRunner.run(executable: ffmpeg, arguments: command.arguments) { line in
            if let fraction = parser.withLock({ $0.consume(line) }) { progress(fraction) }
        }
        guard result.status == 0 else {
            Log.engine.error("ffmpeg exit \(result.status): \(result.stderrTail, privacy: .public)")
            throw FFmpegFailure.map(stderr: result.stderrTail)
        }
    }

    /// Duration in seconds via ffprobe; nil (progress then only jumps to 100 %) when unknown.
    static func probeDuration(of input: URL, tools: ToolLocator) async -> Double? {
        guard let ffprobe = tools.locate(.ffprobe) else { return nil }
        let lines = OSAllocatedUnfairLock(initialState: [String]())
        do {
            let result = try await ProcessRunner.run(executable: ffprobe, arguments: [
                "-v", "error", "-show_entries", "format=duration", "-of", "default=noprint_wrappers=1:nokey=1",
                input.path(percentEncoded: false),
            ]) { line in lines.withLock { $0.append(line) } }
            guard result.status == 0 else { return nil }
        } catch {
            return nil
        }
        return lines.withLock { $0.compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }.first }
    }
}
