import Foundation
import os

/// Everything about ffmpeg that does not need a running process: command lines, the `-progress` parser,
/// the encoder list parser and the mapping of failures to user-facing errors.

// MARK: - Command line

struct FFmpegCommand: Sendable, Equatable {
    var arguments: [String]
    /// Encoders that must exist in this ffmpeg build; checked up front for a clear message.
    var requiredEncoders: [String]
    /// Output is cut at this many seconds (GIF); used to scale the progress.
    var durationLimit: Double?
}

enum FFmpegArguments {
    static func build(
        input: URL,
        output: URL,
        target: MediaTarget,
        options: MediaEngine.Options = .init(),
        availableEncoders: Set<String> = []
    ) -> FFmpegCommand {
        var arguments = [
            "-hide_banner", "-nostdin", "-nostats", "-loglevel", "error", "-progress", "pipe:1",
            // The output path is a placeholder this app has just created itself (see `OutputNamer.claim`).
            "-y",
            "-i", input.path(percentEncoded: false),
        ]
        let evenSize = "scale=trunc(iw/2)*2:trunc(ih/2)*2"
        let audio = "\(options.audioBitrateKbps)k"
        var required: [String] = []
        var limit: Double?

        switch target {
        case .mp4:
            required = ["libx264"]
            arguments += ["-map", "0:v:0", "-map", "0:a?", "-vf", evenSize,
                          "-c:v", "libx264", "-preset", options.videoPreset, "-crf", "\(options.h264CRF)", "-pix_fmt", "yuv420p",
                          "-c:a", "aac", "-b:a", audio, "-movflags", "+faststart"]
        case .mp4HEVC:
            required = ["libx265"]
            arguments += ["-map", "0:v:0", "-map", "0:a?", "-vf", evenSize,
                          "-c:v", "libx265", "-preset", options.videoPreset, "-crf", "\(options.hevcCRF)", "-pix_fmt", "yuv420p",
                          "-tag:v", "hvc1", "-x265-params", "log-level=error",
                          "-c:a", "aac", "-b:a", audio, "-movflags", "+faststart"]
        case .mov, .mkv:
            required = ["libx264"]
            arguments += ["-map", "0:v:0", "-map", "0:a?", "-vf", evenSize,
                          "-c:v", "libx264", "-preset", options.videoPreset, "-crf", "\(options.h264CRF)", "-pix_fmt", "yuv420p",
                          "-c:a", "aac", "-b:a", audio]
        case .webm:
            required = ["libvpx-vp9", "libopus"]
            arguments += ["-map", "0:v:0", "-map", "0:a?", "-vf", evenSize,
                          "-c:v", "libvpx-vp9", "-crf", "\(options.vp9CRF)", "-b:v", "0", "-row-mt", "1",
                          "-deadline", "good", "-cpu-used", "4", "-pix_fmt", "yuv420p",
                          "-c:a", "libopus", "-b:a", "\(options.opusBitrateKbps)k"]
        case .avi:
            required = ["mpeg4", "libmp3lame"]
            arguments += ["-map", "0:v:0", "-map", "0:a?", "-vf", evenSize,
                          "-c:v", "mpeg4", "-q:v", "3", "-pix_fmt", "yuv420p",
                          "-c:a", "libmp3lame", "-b:a", audio]
        case .gif:
            required = ["gif"]
            limit = options.gifMaxSeconds
            let filter = "fps=\(options.gifFPS),scale=w='min(\(options.gifMaxWidth),iw)':h=-1:flags=lanczos,"
                + "split[s0][s1];[s0]palettegen[p];[s1][p]paletteuse"
            arguments += ["-map", "0:v:0", "-vf", filter, "-an", "-loop", "0", "-t", Self.seconds(options.gifMaxSeconds)]
        case .mp3:
            required = ["libmp3lame"]
            arguments += ["-map", "0:a:0", "-c:a", "libmp3lame", "-q:a", "\(options.mp3VBRQuality)"]
        case .m4a:
            required = ["aac"]
            arguments += ["-map", "0:a:0", "-c:a", "aac", "-b:a", audio]
        case .wav:
            required = ["pcm_s16le"]
            arguments += ["-map", "0:a:0", "-c:a", "pcm_s16le"]
        case .aiff:
            required = ["pcm_s16be"]
            arguments += ["-map", "0:a:0", "-c:a", "pcm_s16be"]
        case .flac:
            required = ["flac"]
            arguments += ["-map", "0:a:0", "-c:a", "flac"]
        case .ogg:
            if availableEncoders.contains("libvorbis") || availableEncoders.isEmpty {
                required = ["libvorbis"]
                arguments += ["-map", "0:a:0", "-c:a", "libvorbis", "-q:a", "5"]
            } else {
                // Builds without libvorbis still have ffmpeg's own (experimental, stereo-only) Vorbis encoder.
                required = ["vorbis"]
                arguments += ["-map", "0:a:0", "-c:a", "vorbis", "-strict", "-2", "-ac", "2", "-b:a", audio]
            }
        case .opus:
            required = ["libopus"]
            arguments += ["-map", "0:a:0", "-c:a", "libopus", "-b:a", "\(options.opusBitrateKbps)k"]
        }
        arguments.append(output.path(percentEncoded: false))
        return FFmpegCommand(arguments: arguments, requiredEncoders: required, durationLimit: limit)
    }

    private static func seconds(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(value)
    }
}

// MARK: - Progress (`-progress pipe:1`)

/// Turns the `key=value` lines ffmpeg prints with `-progress` into a fraction of the known duration.
struct FFmpegProgressParser: Sendable {
    /// Seconds of output expected (nil = unknown: no fraction is reported, only completion).
    var duration: Double?
    private var last = 0.0

    init(duration: Double?) {
        self.duration = duration.flatMap { $0 > 0 ? $0 : nil }
    }

    /// Returns a new fraction (0…1, never decreasing) when the line carries progress information.
    mutating func consume(_ line: String) -> Double? {
        guard let separator = line.firstIndex(of: "=") else { return nil }
        let key = line[..<separator].trimmingCharacters(in: .whitespaces)
        let value = line[line.index(after: separator)...].trimmingCharacters(in: .whitespaces)
        switch key {
        case "progress":
            guard value == "end" else { return nil }
            last = 1
            return 1
        case "out_time_us", "out_time_ms":
            // Despite its name `out_time_ms` is in microseconds as well.
            guard let duration, let microseconds = Double(value), microseconds >= 0 else { return nil }
            let fraction = min(max(microseconds / 1_000_000 / duration, 0), 1)
            guard fraction > last else { return nil }
            last = fraction
            return fraction
        default:
            return nil
        }
    }
}

/// Splits a byte stream into lines; chunks may end in the middle of a line.
struct LineBuffer: Sendable {
    private var pending = Data()

    mutating func append(_ data: Data) -> [String] {
        pending.append(data)
        var lines: [String] = []
        while let newline = pending.firstIndex(of: 0x0A) {
            lines.append(String(decoding: pending[pending.startIndex..<newline], as: UTF8.self))
            pending.removeSubrange(pending.startIndex...newline)
        }
        return lines
    }
}

// MARK: - Encoders

enum FFmpegEncoders {
    /// Parses `ffmpeg -encoders`: lines like ` V....D libx264   H.264 …` after the `------` separator.
    static func parse(listing: String) -> Set<String> {
        var names = Set<String>()
        var started = false
        for line in listing.split(whereSeparator: \.isNewline) {
            if !started {
                started = line.trimmingCharacters(in: .whitespaces).hasPrefix("------")
                continue
            }
            let fields = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard fields.count >= 2, fields[0].count == 6, "VAS".contains(fields[0].first ?? " ") else { continue }
            names.insert(String(fields[1]))
        }
        return names
    }

    private static let cache = OSAllocatedUnfairLock(initialState: [URL: Set<String>]())

    static func available(ffmpeg: URL) async throws -> Set<String> {
        if let cached = cache.withLock({ $0[ffmpeg] }) { return cached }
        let collected = OSAllocatedUnfairLock(initialState: [String]())
        let result = try await ProcessRunner.run(
            executable: ffmpeg, arguments: ["-hide_banner", "-encoders"]
        ) { line in collected.withLock { $0.append(line) } }
        guard result.status == 0 else {
            throw JobError.toolFailed(.ffmpeg, detail: result.stderrTail)
        }
        let names = parse(listing: collected.withLock { $0.joined(separator: "\n") })
        if !names.isEmpty { cache.withLock { $0[ffmpeg] = names } }
        return names
    }
}

// MARK: - Failures

enum FFmpegFailure {
    /// Maps the tail of ffmpeg's stderr to something a person can act on.
    static func map(stderr: String) -> JobError {
        let text = stderr.lowercased()
        if text.contains("matches no streams") || text.contains("does not contain any stream") {
            return .noAudioTrack
        }
        if text.contains("no space left on device") { return .diskFull }
        if text.contains("invalid data found when processing input") || text.contains("moov atom not found") {
            return .corrupt
        }
        if text.contains("no such file or directory") && text.contains("input") { return .inputMissing }
        return .toolFailed(.ffmpeg, detail: stderr)
    }
}
