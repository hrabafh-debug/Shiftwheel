import Foundation

/// Video / audio containers and codecs Shiftwheel recognises on input. Detected from the file extension, because
/// UTType knows nothing about some of them (MKV is a dynamic type) and cannot tell Opus from Ogg Vorbis.
enum MediaFormat: String, CaseIterable, Sendable, Hashable {
    // Video containers
    case mp4, m4v, mov, mkv, webm, avi, wmv, mpg, threeGP = "3gp"
    // Audio
    case mp3, m4a, aac, wav, flac, ogg, opus, aiff, caf, wma

    var isVideo: Bool {
        switch self {
        case .mp4, .m4v, .mov, .mkv, .webm, .avi, .wmv, .mpg, .threeGP: true
        case .mp3, .m4a, .aac, .wav, .flac, .ogg, .opus, .aiff, .caf, .wma: false
        }
    }

    var isAudio: Bool { !isVideo }

    /// Formats AVFoundation can open and export reliably. Everything else goes through ffmpeg.
    var avFoundationReadable: Bool {
        switch self {
        case .mp4, .m4v, .mov, .mp3, .m4a, .aac, .wav, .aiff, .caf: true
        default: false
        }
    }

    init?(fileExtension: String) {
        switch fileExtension.lowercased() {
        case "mp4": self = .mp4
        case "m4v": self = .m4v
        case "mov", "qt": self = .mov
        case "mkv": self = .mkv
        case "webm": self = .webm
        case "avi": self = .avi
        case "wmv", "asf": self = .wmv
        case "mpg", "mpeg": self = .mpg
        case "3gp": self = .threeGP
        case "mp3": self = .mp3
        case "m4a": self = .m4a
        case "aac": self = .aac
        case "wav", "wave": self = .wav
        case "flac": self = .flac
        case "ogg", "oga": self = .ogg
        case "opus": self = .opus
        case "aiff", "aif", "aifc": self = .aiff
        case "caf": self = .caf
        case "wma": self = .wma
        default: return nil
        }
    }

    init?(url: URL) {
        self.init(fileExtension: url.pathExtension)
    }
}

/// What the „Převést“ page can produce from a video or audio file.
enum MediaTarget: String, CaseIterable, Sendable, Hashable {
    case mp4, mp4HEVC = "mp4-hevc", mov, mkv, webm, avi, gif
    case mp3, m4a, wav, flac, ogg, opus, aiff

    var label: String {
        switch self {
        case .mp4HEVC: "HEVC"
        default: rawValue.uppercased()
        }
    }

    var hint: String {
        switch self {
        case .mp4: "→ MP4 (H.264)"
        case .mp4HEVC: "→ MP4 (HEVC)"
        default: "→ \(label)"
        }
    }

    var fileExtension: String {
        switch self {
        case .mp4HEVC: "mp4"
        default: rawValue
        }
    }

    var isAudio: Bool {
        switch self {
        case .mp3, .m4a, .wav, .flac, .ogg, .opus, .aiff: true
        case .mp4, .mp4HEVC, .mov, .mkv, .webm, .avi, .gif: false
        }
    }

    /// Audio targets offered for a *video* file („vytáhnout zvuk“). Other audio formats are for audio files only.
    var isExtractionFromVideo: Bool { self == .mp3 || self == .m4a }

    /// Converting a file to the format it already has is pointless, so the petal is hidden. HEVC is never hidden:
    /// MP4 → MP4 (HEVC) is a real re-encode (and the H.264 MP4 petal stays hidden for MP4 inputs).
    var redundantSource: MediaFormat? {
        switch self {
        case .mp4: .mp4
        case .mp4HEVC, .gif: nil
        case .mov: .mov
        case .mkv: .mkv
        case .webm: .webm
        case .avi: .avi
        case .mp3: .mp3
        case .m4a: .m4a
        case .wav: .wav
        case .flac: .flac
        case .ogg: .ogg
        case .opus: .opus
        case .aiff: .aiff
        }
    }

    /// Targets AVFoundation (`AVAssetExportSession`) can write: hardware H.264 / HEVC and AAC in M4A.
    var avFoundationCapable: Bool {
        switch self {
        case .mp4, .mp4HEVC, .mov, .m4a: true
        default: false
        }
    }
}

enum MediaEngineChoice: Sendable, Equatable {
    case avFoundation
    case ffmpeg
}

enum MediaPlan {
    /// AVFoundation when it can both read the input and write the target; ffmpeg otherwise.
    static func engine(for input: MediaFormat?, target: MediaTarget) -> MediaEngineChoice {
        if target.avFoundationCapable, input?.avFoundationReadable == true { return .avFoundation }
        return .ffmpeg
    }
}
