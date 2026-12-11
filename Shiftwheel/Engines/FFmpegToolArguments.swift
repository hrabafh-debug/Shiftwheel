import Foundation

/// What a „Nástroje“ operation does to a video or audio file with ffmpeg.
enum MediaToolAction: Sendable, Equatable {
    case compress(CompressPreset)
    /// Video only: scale down to this height (never up).
    case scale(height: Int)
    case speed(Double)
    case orient(Orientation)
    /// Video only: drop the audio track.
    case mute
    case normalize
    /// Seconds into the file; `fastCopy` cuts without re-encoding (snaps to key frames).
    case trim(start: Double, end: Double, fastCopy: Bool)
    case stripMetadata

    /// What the output file name says (`clip komprimováno.mp4`).
    var nameLabel: String {
        switch self {
        case .compress: "komprimováno"
        case .scale(let height): "\(height) p"
        case .speed(let factor): "\(SpeedPreset.format(factor))×"
        case .orient(let orientation): orientation.nameLabel
        case .mute: "bez zvuku"
        case .normalize: "normalizováno"
        case .trim: "zkráceno"
        case .stripMetadata: "bez metadat"
        }
    }

    var progressTitle: String {
        switch self {
        case .compress: "Komprimuji"
        case .scale: "Zmenšuji video"
        case .speed(let factor): factor < 1 ? "Zpomaluji" : "Zrychluji"
        case .orient(let orientation): orientation.isFlip ? "Zrcadlím" : "Otáčím"
        case .mute: "Odstraňuji zvuk"
        case .normalize: "Normalizuji hlasitost"
        case .trim: "Zkracuji"
        case .stripMetadata: "Odstraňuji metadata"
        }
    }

    /// Seconds of output for an input of `inputDuration` seconds; used to scale the progress.
    func outputDuration(forInputDuration inputDuration: Double?) -> Double? {
        switch self {
        case .speed(let factor): inputDuration.map { $0 / max(factor, 0.01) }
        case .trim(let start, let end, _): max(end - start, 0)
        default: inputDuration
        }
    }
}

enum FFmpegToolArguments {
    /// Containers a tool writes: the input's own when ffmpeg can encode for it, otherwise MP4 (video) / M4A (audio).
    /// When `compressing`, lossless audio becomes M4A: re-encoding it losslessly would save nothing.
    static func outputContainer(for format: MediaFormat?, isVideo: Bool, compressing: Bool = false) -> MediaFormat {
        if compressing, !isVideo, let format, [.wav, .aiff, .flac].contains(format) { return .m4a }
        if isVideo {
            switch format {
            case .mp4, .m4v, .mov, .mkv, .webm, .avi: return format ?? .mp4
            default: return .mp4
            }
        }
        switch format {
        case .mp3, .m4a, .wav, .flac, .ogg, .opus, .aiff: return format ?? .m4a
        default: return .m4a
        }
    }

    static func build(
        _ action: MediaToolAction,
        input: URL,
        output: URL,
        isVideo: Bool,
        container: MediaFormat,
        availableEncoders: Set<String> = [],
        options: MediaEngine.Options = .init(),
        compression: CompressionSettings = CompressionSettings()
    ) -> FFmpegCommand {
        var arguments = [
            "-hide_banner", "-nostdin", "-nostats", "-loglevel", "error", "-progress", "pipe:1",
            // The output path is a placeholder this app has just created itself (see `OutputNamer.claim`).
            "-y",
        ]
        var required: [String] = []

        func addVideoCodec(crf: Int) {
            let codec = videoCodec(for: container, crf: crf, x264Preset: options.videoPreset)
            arguments += codec.arguments
            required += codec.encoders
        }
        func addAudioCodec(kbps: Int) {
            let codec = audioCodec(for: container, kbps: kbps, availableEncoders: availableEncoders)
            arguments += codec.arguments
            required += codec.encoders
        }

        if case .trim(let start, let end, _) = action {
            arguments += ["-ss", seconds(start)]
            arguments += ["-i", input.path(percentEncoded: false), "-t", seconds(max(end - start, 0.01))]
        } else {
            arguments += ["-i", input.path(percentEncoded: false)]
        }
        let maps = isVideo ? ["-map", "0:v:0", "-map", "0:a?"] : ["-map", "0:a:0"]
        let evenSize = "scale=trunc(iw/2)*2:trunc(ih/2)*2"

        switch action {
        case .compress(let preset):
            arguments += maps
            if isVideo {
                arguments += ["-vf", evenSize]
                addVideoCodec(crf: compression[preset].videoCRF)
            }
            addAudioCodec(kbps: compression[preset].audioKbps)
        case .scale(let height):
            arguments += maps + ["-vf", "scale=-2:'min(\(height),ih)'"]
            addVideoCodec(crf: 21)
            arguments += ["-c:a", "copy"]
        case .speed(let factor):
            arguments += maps
            if isVideo {
                arguments += ["-vf", "setpts=PTS/\(formatFactor(factor)),\(evenSize)"]
                addVideoCodec(crf: 20)
            }
            let tempo = SpeedPreset.atempoChain(for: factor).map { "atempo=\(formatFactor($0))" }
            if !tempo.isEmpty { arguments += ["-af", tempo.joined(separator: ",")] }
            addAudioCodec(kbps: options.audioBitrateKbps)
        case .orient(let orientation):
            arguments += maps + ["-vf", "\(orientation.ffmpegFilter),\(evenSize)"]
            addVideoCodec(crf: 20)
            arguments += ["-c:a", "copy"]
        case .mute:
            arguments += ["-map", "0:v:0", "-c", "copy", "-an"]
        case .normalize:
            arguments += maps
            if isVideo { arguments += ["-c:v", "copy"] }
            arguments += ["-af", "loudnorm=I=-16:TP=-1.5:LRA=11", "-ar", "48000"]
            addAudioCodec(kbps: 192)
        case .trim(_, _, let fastCopy):
            arguments += maps
            if fastCopy {
                arguments += ["-c", "copy", "-avoid_negative_ts", "make_zero"]
            } else {
                if isVideo {
                    arguments += ["-vf", evenSize]
                    addVideoCodec(crf: 18)
                }
                addAudioCodec(kbps: 192)
            }
        case .stripMetadata:
            arguments += isVideo ? ["-map", "0:v?", "-map", "0:a?", "-map", "0:s?"] : ["-map", "0:a:0"]
            arguments += ["-map_metadata", "-1", "-map_chapters", "-1", "-c", "copy", "-fflags", "+bitexact"]
        }
        if isVideo, [.mp4, .m4v, .mov].contains(container), !isMuxOnlyCopy(action) {
            arguments += ["-movflags", "+faststart"]
        }
        arguments.append(output.path(percentEncoded: false))
        return FFmpegCommand(arguments: arguments, requiredEncoders: required, durationLimit: nil)
    }

    private static func isMuxOnlyCopy(_ action: MediaToolAction) -> Bool {
        if case .trim(_, _, true) = action { return true }
        return action == .stripMetadata
    }

    // MARK: - Codecs per container

    static func videoCodec(
        for container: MediaFormat, crf: Int, x264Preset: String = "medium"
    ) -> (arguments: [String], encoders: [String]) {
        switch container {
        case .webm:
            return (["-c:v", "libvpx-vp9", "-crf", "\(crf + 6)", "-b:v", "0", "-row-mt", "1", "-deadline", "good",
                     "-cpu-used", "4", "-pix_fmt", "yuv420p"], ["libvpx-vp9"])
        case .avi:
            return (["-c:v", "mpeg4", "-q:v", "\(max(2, (crf - 17) / 2))", "-pix_fmt", "yuv420p"], ["mpeg4"])
        default:
            return (["-c:v", "libx264", "-preset", x264Preset, "-crf", "\(crf)", "-pix_fmt", "yuv420p"], ["libx264"])
        }
    }

    static func audioCodec(
        for container: MediaFormat, kbps: Int, availableEncoders: Set<String>
    ) -> (arguments: [String], encoders: [String]) {
        switch container {
        case .webm, .opus:
            return (["-c:a", "libopus", "-b:a", "\(kbps)k"], ["libopus"])
        case .avi, .mp3:
            return (["-c:a", "libmp3lame", "-b:a", "\(kbps)k"], ["libmp3lame"])
        case .wav:
            return (["-c:a", "pcm_s16le"], ["pcm_s16le"])
        case .aiff:
            return (["-c:a", "pcm_s16be"], ["pcm_s16be"])
        case .flac:
            return (["-c:a", "flac"], ["flac"])
        case .ogg:
            if availableEncoders.contains("libvorbis") || availableEncoders.isEmpty {
                return (["-c:a", "libvorbis", "-b:a", "\(kbps)k"], ["libvorbis"])
            }
            return (["-c:a", "vorbis", "-strict", "-2", "-ac", "2", "-b:a", "\(kbps)k"], ["vorbis"])
        default:
            return (["-c:a", "aac", "-b:a", "\(kbps)k"], ["aac"])
        }
    }

    // MARK: - Number formatting

    /// ffmpeg wants a plain decimal point and no trailing noise (`0.5`, `1.5`, `2`).
    static func formatFactor(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%g", value)
    }

    static func seconds(_ value: Double) -> String {
        String(format: "%.3f", max(value, 0))
    }
}
