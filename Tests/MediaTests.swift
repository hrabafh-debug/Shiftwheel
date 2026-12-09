import AVFoundation
import Foundation
import Testing
import UniformTypeIdentifiers
@testable import Shiftwheel

// MARK: - Pure logic

struct MediaFormatTests {
    @Test(arguments: [
        ("mp4", MediaFormat.mp4), ("MOV", .mov), ("mkv", .mkv), ("webm", .webm), ("avi", .avi), ("mp3", .mp3),
        ("m4a", .m4a), ("WAV", .wav), ("flac", .flac), ("ogg", .ogg), ("opus", .opus), ("aif", .aiff), ("aiff", .aiff),
    ])
    func extensionMapping(ext: String, expected: MediaFormat) {
        #expect(MediaFormat(fileExtension: ext) == expected)
    }

    @Test func unknownExtensionsAreNotMedia() {
        #expect(MediaFormat(fileExtension: "png") == nil)
        #expect(MediaFormat(fileExtension: "") == nil)
    }

    @Test func fileKindDetectsVideoAndAudio() {
        func kind(_ ext: String) -> FileKind {
            FileKind.detect(contentType: UTType(filenameExtension: ext), isDirectory: false, isPackage: false, fileExtension: ext)
        }
        #expect(kind("mp4") == .video(.mp4))
        #expect(kind("mov") == .video(.mov))
        #expect(kind("webm") == .video(.webm))
        #expect(kind("mp3") == .audio(.mp3))
        #expect(kind("flac") == .audio(.flac))
        #expect(kind("opus") == .audio(.opus))
        // MKV has only a dynamic UTType – the extension decides.
        #expect(kind("mkv") == .video(.mkv))
        // Still images, not video.
        #expect(kind("gif") == .image(.gif))
        #expect(kind("txt") == .document(.txt))
        #expect(kind("swift") == .other)
    }

    @Test func containersAreNotImageInput() {
        #expect(!FileKind.video(.mp4).isImageInput && !FileKind.audio(.mp3).isImageInput)
        #expect(FileKind.video(nil).isMedia && FileKind.audio(nil).isMedia)
    }

    @Test func engineChoice() {
        #expect(MediaPlan.engine(for: .mov, target: .mp4) == .avFoundation)
        #expect(MediaPlan.engine(for: .mp4, target: .mp4HEVC) == .avFoundation)
        #expect(MediaPlan.engine(for: .mp4, target: .m4a) == .avFoundation)
        #expect(MediaPlan.engine(for: .mp3, target: .m4a) == .avFoundation)
        #expect(MediaPlan.engine(for: .mkv, target: .mp4) == .ffmpeg)
        #expect(MediaPlan.engine(for: .mov, target: .webm) == .ffmpeg)
        #expect(MediaPlan.engine(for: .mov, target: .gif) == .ffmpeg)
        #expect(MediaPlan.engine(for: .wav, target: .mp3) == .ffmpeg)
        #expect(MediaPlan.engine(for: .flac, target: .m4a) == .ffmpeg)
        #expect(MediaPlan.engine(for: nil, target: .mp4) == .ffmpeg)
    }

    @Test func targetNamingAndExtensions() {
        #expect(MediaTarget.mp4HEVC.fileExtension == "mp4")
        #expect(MediaTarget.mp4HEVC.label == "HEVC")
        #expect(MediaTarget.mp4.hint == "→ MP4 (H.264)")
        #expect(MediaTarget.opus.fileExtension == "opus")
        #expect(Set(MediaTarget.allCases.map(\.label)).count == MediaTarget.allCases.count)
    }
}

struct MediaOfferTests {
    private let all = ToolAvailability(tools: [.ffmpeg, .ffprobe])
    private let none = ToolAvailability(tools: [])

    private func labels(_ kinds: [FileKind], _ availability: ToolAvailability) -> [String] {
        OperationCatalog.offers(for: kinds, page: .convert, availability: availability).map(\.operation.label)
    }

    @Test func movVideoOffersVideoTargetsAndAudioExtraction() {
        #expect(labels([.video(.mov)], all) == ["MP4", "HEVC", "MKV", "WEBM", "GIF", "MP3", "M4A", "AVI"])
    }

    @Test func mp4HidesPlainMP4ButKeepsHEVC() {
        let offered = labels([.video(.mp4)], all)
        #expect(!offered.contains("MP4") && offered.contains("HEVC"))
    }

    @Test func videoNeverOffersLosslessAudioFormats() {
        let offered = labels([.video(.mkv)], all)
        #expect(!offered.contains("WAV") && !offered.contains("FLAC") && !offered.contains("OPUS"))
    }

    @Test func audioOffersOnlyAudioFormatsWithoutItself() {
        #expect(labels([.audio(.mp3)], all) == ["M4A", "WAV", "FLAC", "OGG", "OPUS", "AIFF"])
        #expect(labels([.audio(.flac)], all) == ["MP3", "M4A", "WAV", "OGG", "OPUS", "AIFF"])
    }

    @Test func mixedVideoAndAudioIntersectsToExtractionTargets() {
        #expect(labels([.video(.mov), .audio(.wav)], all) == ["MP3", "M4A", "ZIP", "TAR.GZ", "TAR"])
    }

    @Test func mediaDoesNotMixWithImagesOrOtherFiles() {
        // Only the generic „pack the selection“ petals are shared with other kinds.
        let packing = ["ZIP", "TAR.GZ", "TAR"]
        #expect(labels([.video(.mp4), .image(.png)], all) == packing)
        #expect(labels([.audio(.mp3), .other], all) == packing)
        #expect(labels([.image(.png)], all).allSatisfy { !["MP4", "MP3", "MKV"].contains($0) })
    }

    @Test func withoutFFmpegOnlyAVFoundationTargetsStayEnabled() throws {
        let offers = OperationCatalog.offers(for: [.video(.mov)], page: .convert, availability: none)
        #expect(Set(offers.filter(\.isEnabled).map(\.operation.label)) == ["MP4", "HEVC", "M4A"])
        let webm = try #require(offers.first { $0.operation.label == "WEBM" })
        #expect(webm.disabledHint == "Chybí ffmpeg – brew install ffmpeg")
    }

    @Test func mkvNeedsFFmpegEvenForMP4() throws {
        let offers = OperationCatalog.offers(for: [.video(.mkv)], page: .convert, availability: none)
        let mp4 = try #require(offers.first { $0.operation.label == "MP4" })
        #expect(!mp4.isEnabled && mp4.disabledHint?.contains("ffmpeg") == true)
    }

    @Test func audioToM4AViaAVFoundationButFLACNeedsFFmpeg() throws {
        let offers = OperationCatalog.offers(for: [.audio(.wav)], page: .convert, availability: none)
        #expect(try #require(offers.first { $0.operation.label == "M4A" }).isEnabled)
        #expect(!(try #require(offers.first { $0.operation.label == "FLAC" }).isEnabled))
    }

    @Test func wheelSegmentsStayWithinEightPetals() {
        let mov = WheelCatalog.segments(for: OperationCatalog.offers(for: [.video(.mov)], page: .convert, availability: all))
        #expect(mov.count <= OperationCatalog.maxSegments)
        // An MP4 input hides plain MP4, so the eight remaining targets fit without „Další…“.
        let mp4 = WheelCatalog.segments(for: OperationCatalog.offers(for: [.video(.mp4)], page: .convert, availability: all))
        #expect(mp4.count == 8 && !mp4.contains { $0.id == WheelAction.moreID })
        let audio = WheelCatalog.segments(for: OperationCatalog.offers(for: [.audio(.mp3)], page: .convert, availability: all))
        #expect(audio.count == 6)
    }

    @Test func convertPageAppearsForMediaFiles() {
        let pages = WheelCatalog.pages(forKinds: [.video(.mkv)], availability: all)
        #expect(pages.map(\.kind) == [.convert, .tools, .actions])
    }
}

struct FFmpegArgumentsTests {
    private let input = URL(fileURLWithPath: "/tmp/in put.mkv")
    private let output = URL(fileURLWithPath: "/tmp/out.mp4")

    private func command(_ target: MediaTarget, encoders: Set<String> = [], options: MediaEngine.Options = .init()) -> FFmpegCommand {
        FFmpegArguments.build(input: input, output: output, target: target, options: options, availableEncoders: encoders)
    }

    private func value(after flag: String, in arguments: [String]) -> String? {
        arguments.firstIndex(of: flag).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
    }

    @Test func everyCommandHasProgressInputAndOutput() {
        for target in MediaTarget.allCases {
            let built = command(target)
            #expect(Array(built.arguments.prefix(7)) == ["-hide_banner", "-nostdin", "-nostats", "-loglevel", "error", "-progress", "pipe:1"], "\(target)")
            // Paths stay single arguments (spaces!) and the output comes last.
            #expect(value(after: "-i", in: built.arguments) == "/tmp/in put.mkv", "\(target)")
            #expect(built.arguments.last == "/tmp/out.mp4", "\(target)")
            #expect(!built.requiredEncoders.isEmpty, "\(target)")
        }
    }

    @Test func h264Mp4() {
        let c = command(.mp4)
        #expect(value(after: "-c:v", in: c.arguments) == "libx264")
        #expect(value(after: "-crf", in: c.arguments) == "20")
        #expect(value(after: "-pix_fmt", in: c.arguments) == "yuv420p")
        #expect(value(after: "-c:a", in: c.arguments) == "aac")
        #expect(value(after: "-b:a", in: c.arguments) == "192k")
        #expect(value(after: "-movflags", in: c.arguments) == "+faststart")
        #expect(c.arguments.contains("scale=trunc(iw/2)*2:trunc(ih/2)*2"))
        #expect(value(after: "-map", in: c.arguments) == "0:v:0")
        #expect(c.requiredEncoders == ["libx264"])
    }

    @Test func hevcIsTaggedForApplePlayers() {
        let c = command(.mp4HEVC)
        #expect(value(after: "-c:v", in: c.arguments) == "libx265")
        #expect(value(after: "-tag:v", in: c.arguments) == "hvc1")
        #expect(value(after: "-crf", in: c.arguments) == "24")
    }

    @Test func movAndMkvReencodeToH264WithoutFaststart() {
        for target in [MediaTarget.mov, .mkv] {
            let c = command(target)
            #expect(value(after: "-c:v", in: c.arguments) == "libx264")
            #expect(!c.arguments.contains("-movflags"))
        }
    }

    @Test func webmUsesVP9AndOpus() {
        let c = command(.webm)
        #expect(value(after: "-c:v", in: c.arguments) == "libvpx-vp9")
        #expect(value(after: "-b:v", in: c.arguments) == "0")
        #expect(value(after: "-c:a", in: c.arguments) == "libopus")
        #expect(c.requiredEncoders == ["libvpx-vp9", "libopus"])
    }

    @Test func aviUsesWidelyPlayableCodecs() {
        let c = command(.avi)
        #expect(value(after: "-c:v", in: c.arguments) == "mpeg4")
        #expect(value(after: "-c:a", in: c.arguments) == "libmp3lame")
    }

    @Test func gifIsCappedAndSilent() {
        let c = command(.gif)
        #expect(c.arguments.contains("-an"))
        #expect(value(after: "-t", in: c.arguments) == "60")
        #expect(c.durationLimit == 60)
        #expect(value(after: "-loop", in: c.arguments) == "0")
        let filter = value(after: "-vf", in: c.arguments) ?? ""
        #expect(filter.contains("fps=15") && filter.contains("palettegen") && filter.contains("paletteuse"))
        #expect(filter.contains("min(640,iw)"))
    }

    @Test func customOptionsAreHonoured() {
        var options = MediaEngine.Options()
        options.h264CRF = 28
        options.audioBitrateKbps = 128
        options.gifFPS = 10
        options.gifMaxSeconds = 12.5
        #expect(value(after: "-crf", in: command(.mp4, options: options).arguments) == "28")
        #expect(value(after: "-b:a", in: command(.m4a, options: options).arguments) == "128k")
        #expect(value(after: "-vf", in: command(.gif, options: options).arguments)?.contains("fps=10") == true)
        #expect(value(after: "-t", in: command(.gif, options: options).arguments) == "12.5")
    }

    @Test func audioTargetsMapOnlyTheFirstAudioStream() {
        let expectations: [(MediaTarget, String)] = [
            (.mp3, "libmp3lame"), (.m4a, "aac"), (.wav, "pcm_s16le"), (.aiff, "pcm_s16be"),
            (.flac, "flac"), (.opus, "libopus"),
        ]
        for (target, codec) in expectations {
            let c = command(target)
            #expect(value(after: "-map", in: c.arguments) == "0:a:0", "\(target)")
            #expect(value(after: "-c:a", in: c.arguments) == codec, "\(target)")
            #expect(!c.arguments.contains("-c:v") && !c.arguments.contains("-vf"), "\(target)")
        }
        #expect(value(after: "-q:a", in: command(.mp3).arguments) == "2")
        #expect(value(after: "-b:a", in: command(.opus).arguments) == "128k")
    }

    @Test func oggPrefersLibvorbisAndFallsBackToTheNativeEncoder() {
        #expect(value(after: "-c:a", in: command(.ogg, encoders: ["libvorbis", "vorbis"]).arguments) == "libvorbis")
        let fallback = command(.ogg, encoders: ["vorbis", "libopus"])
        #expect(value(after: "-c:a", in: fallback.arguments) == "vorbis")
        #expect(value(after: "-strict", in: fallback.arguments) == "-2")
        #expect(fallback.requiredEncoders == ["vorbis"])
    }
}

struct FFmpegProgressTests {
    @Test func fractionFromMicroseconds() {
        var parser = FFmpegProgressParser(duration: 10)
        #expect(parser.consume("frame=12") == nil)
        #expect(parser.consume("out_time_us=2500000") == 0.25)
        #expect(parser.consume("out_time_ms=5000000") == 0.5)
        #expect(parser.consume("progress=continue") == nil)
        #expect(parser.consume("out_time_us=10000000") == 1)
    }

    @Test func neverDecreasesAndIgnoresNoise() {
        var parser = FFmpegProgressParser(duration: 10)
        #expect(parser.consume("out_time_us=5000000") == 0.5)
        #expect(parser.consume("out_time_us=4000000") == nil)
        #expect(parser.consume("out_time_us=N/A") == nil)
        #expect(parser.consume("out_time_us=-9223372036854775808") == nil)
        #expect(parser.consume("garbage") == nil)
        #expect(parser.consume("out_time_us=99000000") == 1)
    }

    @Test func endAlwaysCompletes() {
        var parser = FFmpegProgressParser(duration: nil)
        #expect(parser.consume("out_time_us=1000000") == nil)
        #expect(parser.consume("progress=end") == 1)
    }

    @Test func unknownOrZeroDurationReportsNoFractions() {
        var zero = FFmpegProgressParser(duration: 0)
        #expect(zero.consume("out_time_us=1000000") == nil)
    }

    @Test func lineBufferJoinsChunks() {
        var buffer = LineBuffer()
        #expect(buffer.append(Data("out_time_us=1".utf8)).isEmpty)
        #expect(buffer.append(Data("00\nprogress=cont".utf8)) == ["out_time_us=100"])
        #expect(buffer.append(Data("inue\nfoo=bar\n".utf8)) == ["progress=continue", "foo=bar"])
    }

    @Test func encoderListParsing() {
        let listing = """
        Encoders:
         V..... = Video
         A..... = Audio
         ------
         V....D libx264              libx264 H.264 / AVC
         V....D gif                  GIF (Graphics Interchange Format)
         A....D libmp3lame           libmp3lame MP3 (MPEG audio layer 3)
         A..X.D vorbis               Vorbis
        """
        #expect(FFmpegEncoders.parse(listing: listing) == ["libx264", "gif", "libmp3lame", "vorbis"])
        #expect(FFmpegEncoders.parse(listing: "").isEmpty)
    }

    @Test func failureMapping() {
        #expect(FFmpegFailure.map(stderr: "Stream map '0:a:0' matches no streams.") == .noAudioTrack)
        #expect(FFmpegFailure.map(stderr: "Output file does not contain any stream") == .noAudioTrack)
        #expect(FFmpegFailure.map(stderr: "av_write_frame(): No space left on device") == .diskFull)
        #expect(FFmpegFailure.map(stderr: "Invalid data found when processing input") == .corrupt)
        #expect(FFmpegFailure.map(stderr: "moov atom not found") == .corrupt)
        #expect(FFmpegFailure.map(stderr: "weird") == .toolFailed(.ffmpeg, detail: "weird"))
    }

    @Test func czechMessages() {
        #expect(JobError.toolMissing(.ffmpeg).errorDescription == "Chybí nástroj ffmpeg. Nainstaluj ho přes Homebrew: brew install ffmpeg.")
        #expect(JobError.noAudioTrack.errorDescription == "V tomhle souboru není žádná zvuková stopa.")
        #expect(JobError.encoderMissing("libx265").errorDescription?.contains("libx265") == true)
    }
}

struct MediaNamingTests {
    @Test func namesFollowTheSharedRules() {
        let clip = URL(fileURLWithPath: "/tmp/Dovolená 2025.MOV")
        #expect(OutputNamer.destination(for: clip, extension: MediaTarget.mp4.fileExtension, exists: { _ in false })
            .lastPathComponent == "Dovolená 2025.mp4")
        #expect(OutputNamer.destination(for: clip, extension: MediaTarget.mp4HEVC.fileExtension, exists: { $0.lastPathComponent == "Dovolená 2025.mp4" })
            .lastPathComponent == "Dovolená 2025 2.mp4")
        let song = URL(fileURLWithPath: "/tmp/song.flac")
        #expect(OutputNamer.destination(for: song, extension: MediaTarget.mp3.fileExtension, exists: { _ in false })
            .lastPathComponent == "song.mp3")
    }
}

// MARK: - Fixtures (generated with ffmpeg into a temp folder)

private let ffmpegTools = ToolLocator()
private let ffmpegAvailable = ffmpegTools.locate(.ffmpeg) != nil
private let noTools = ToolLocator(searchDirectories: [])

private func makeFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("sw-media-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

private func listing(_ folder: URL) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)).sorted()
}

/// A tiny clip made by ffmpeg: video (testsrc) and optionally a sine tone.
@discardableResult
private func generateClip(
    named name: String, in folder: URL, seconds: Double = 1, size: String = "160x120", audio: Bool = true,
    codecs: [String] = ["-c:v", "libx264", "-c:a", "aac"]
) async throws -> URL {
    let ffmpeg = try #require(ffmpegTools.locate(.ffmpeg))
    let url = folder.appendingPathComponent(name)
    var arguments = ["-hide_banner", "-loglevel", "error", "-f", "lavfi", "-i", "testsrc=duration=\(seconds):size=\(size):rate=15"]
    if audio { arguments += ["-f", "lavfi", "-i", "sine=frequency=440:duration=\(seconds)"] }
    arguments += codecs + ["-pix_fmt", "yuv420p", "-y", url.path(percentEncoded: false)]
    let result = try await ProcessRunner.run(executable: ffmpeg, arguments: arguments)
    #expect(result.status == 0, "fixture \(name): \(result.stderrTail)")
    return url
}

@discardableResult
private func generateTone(named name: String, in folder: URL, seconds: Double = 1) async throws -> URL {
    let ffmpeg = try #require(ffmpegTools.locate(.ffmpeg))
    let url = folder.appendingPathComponent(name)
    let result = try await ProcessRunner.run(executable: ffmpeg, arguments: [
        "-hide_banner", "-loglevel", "error", "-f", "lavfi", "-i", "sine=frequency=440:duration=\(seconds)",
        "-y", url.path(percentEncoded: false),
    ])
    #expect(result.status == 0, "fixture \(name): \(result.stderrTail)")
    return url
}

private final class ProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Double] = []
    func add(_ value: Double) { lock.withLock { values.append(value) } }
    var all: [Double] { lock.withLock { values } }
}

private final class LockedArray: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []
    func add(_ value: String) { lock.withLock { values.append(value) } }
    var all: [String] { lock.withLock { values } }
}

private func convert(
    _ input: URL, to target: MediaTarget, in folder: URL, tools: ToolLocator = ffmpegTools, progress: ProgressLog = .init()
) async throws -> URL {
    let destination = try OutputNamer.claim(for: input, extension: target.fileExtension, in: folder)
    do {
        try await MediaEngine.convert(input, to: target, destination: destination, tools: tools) { progress.add($0) }
        PartialOutputs.shared.complete(destination)
    } catch {
        PartialOutputs.shared.discard(destination)
        throw error
    }
    return destination
}

private func context(tools: ToolLocator) -> JobContext {
    JobContext(
        resolver: OutputFolderResolver { _ in nil }, tools: tools,
        imageOptions: .init(), mediaOptions: .init(), reportProgress: { _ in }
    )
}

private func fileSize(_ url: URL) -> Int {
    (try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))[.size] as? Int) ?? 0
}

private func trackCount(of url: URL, _ type: AVMediaType) async throws -> Int {
    try await AVURLAsset(url: url).loadTracks(withMediaType: type).count
}

// MARK: - ProcessRunner streaming

struct ProcessStreamingTests {
    @Test func deliversEveryStdoutLineBeforeReturning() async throws {
        let lines = LockedArray()
        let result = try await ProcessRunner.run(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "for i in 1 2 3 4 5; do echo line$i; done; echo err >&2"]
        ) { lines.add($0) }
        #expect(result.status == 0)
        #expect(result.stderrTail == "err")
        #expect(lines.all == ["line1", "line2", "line3", "line4", "line5"])
    }

    @Test func cancellationStillStopsAStreamingProcess() async {
        let started = ContinuousClock.now
        let task = Task {
            try await ProcessRunner.run(executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", "echo hi; sleep 30"]) { _ in }
        }
        try? await Task.sleep(for: .milliseconds(300))
        task.cancel()
        let result = await task.result
        #expect(throws: CancellationError.self) { try result.get() }
        #expect(ContinuousClock.now - started < .seconds(5))
    }

    @Test func missingExecutableFailsInsteadOfHanging() async {
        await #expect(throws: (any Error).self) {
            try await ProcessRunner.run(executable: URL(fileURLWithPath: "/nonexistent/tool"), arguments: []) { _ in }
        }
    }
}

// MARK: - Conversion (needs the generated fixtures, i.e. ffmpeg on the machine running the tests)

@Suite(.enabled(if: ffmpegAvailable, "ffmpeg is not installed"))
struct MediaConversionTests {
    @Test func avFoundationConvertsMovToMp4WithoutFFmpeg() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = try await generateClip(named: "clip.mov", in: folder)
        let log = ProgressLog()
        // No ffmpeg in the locator: this has to work on AVFoundation alone.
        let output = try await convert(source, to: .mp4, in: folder, tools: noTools, progress: log)
        #expect(output.lastPathComponent == "clip.mp4")
        #expect(fileSize(output) > 1000)
        #expect(try await trackCount(of: output, .video) == 1)
        #expect(try await trackCount(of: output, .audio) == 1)
        #expect(log.all.last == 1)
        // No temp files left behind, original untouched.
        #expect(try listing(folder) == ["clip.mov", "clip.mp4"])
    }

    @Test func avFoundationEncodesHEVC() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = try await generateClip(named: "clip.mp4", in: folder)
        let output = try await convert(source, to: .mp4HEVC, in: folder, tools: noTools)
        // `clip.mp4` is taken by the original, so the collision rule kicks in.
        #expect(output.lastPathComponent == "clip 2.mp4")
        let track = try #require(try await AVURLAsset(url: output).loadTracks(withMediaType: .video).first)
        let descriptions = try await track.load(.formatDescriptions)
        #expect(descriptions.first.map { CMFormatDescriptionGetMediaSubType($0) } == kCMVideoCodecType_HEVC)
    }

    @Test func avFoundationExtractsM4AFromVideoAndConvertsWav() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let video = try await generateClip(named: "clip.mov", in: folder)
        let fromVideo = try await convert(video, to: .m4a, in: folder, tools: noTools)
        #expect(try await trackCount(of: fromVideo, .audio) == 1)
        #expect(try await trackCount(of: fromVideo, .video) == 0)

        let tone = try await generateTone(named: "tone.wav", in: folder)
        let fromWav = try await convert(tone, to: .m4a, in: folder, tools: noTools)
        #expect(fromWav.lastPathComponent == "tone.m4a" && fileSize(fromWav) > 500)
    }

    @Test func ffmpegConvertsMkvToEveryVideoTargetWithProgress() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = try await generateClip(named: "film.mkv", in: folder, seconds: 2)
        for target in [MediaTarget.mp4, .mp4HEVC, .mov, .webm, .avi, .gif] {
            let log = ProgressLog()
            let output = try await convert(source, to: target, in: folder, progress: log)
            #expect(fileSize(output) > 500, "\(target)")
            #expect(output.pathExtension == target.fileExtension, "\(target)")
            let values = log.all
            #expect(values == values.sorted(), "progress must not go backwards for \(target)")
            #expect(values.last == 1, "\(target)")
            #expect(values.allSatisfy { (0...1).contains($0) })
        }
        #expect(try listing(folder).contains("film.mkv"))
    }

    @Test func ffmpegConvertsAudioBetweenAllFormats() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let tone = try await generateTone(named: "tone.wav", in: folder)
        for target in [MediaTarget.mp3, .flac, .ogg, .opus, .aiff] {
            let output = try await convert(tone, to: target, in: folder)
            #expect(fileSize(output) > 500, "\(target)")
        }
        // Extraction from a video through the ffmpeg route (MKV is not readable by AVFoundation).
        let film = try await generateClip(named: "film.mkv", in: folder)
        let mp3 = try await convert(film, to: .mp3, in: folder)
        #expect(mp3.lastPathComponent == "film.mp3" && fileSize(mp3) > 500)
    }

    @Test func extractingAudioFromASilentVideoIsAClearError() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let silent = try await generateClip(named: "silent.mkv", in: folder, audio: false, codecs: ["-c:v", "libx264"])
        await #expect(throws: JobError.noAudioTrack) { _ = try await convert(silent, to: .mp3, in: folder) }
        let silentMov = try await generateClip(named: "silent.mov", in: folder, audio: false, codecs: ["-c:v", "libx264"])
        await #expect(throws: JobError.noAudioTrack) { _ = try await convert(silentMov, to: .m4a, in: folder) }
        // A failed job leaves nothing behind.
        #expect(try listing(folder) == ["silent.mkv", "silent.mov"])
    }

    @Test func corruptFileFailsCleanly() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let broken = folder.appendingPathComponent("broken.mkv")
        try Data("this is not a video".utf8).write(to: broken)
        await #expect(throws: JobError.corrupt) { _ = try await convert(broken, to: .mp4, in: folder) }
        #expect(try listing(folder) == ["broken.mkv"])
    }

    @Test func missingFFmpegIsReportedInCzechAndNothingIsCreated() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = try await generateClip(named: "clip.mov", in: folder)
        let error = await #expect(throws: JobError.self) {
            _ = try await ConvertMediaOperation(target: .webm).perform(inputs: [source], context: context(tools: noTools))
        }
        #expect(error == .toolMissing(.ffmpeg))
        #expect(error?.errorDescription?.contains("brew install ffmpeg") == true)
        #expect(try listing(folder) == ["clip.mov"])
    }

    @Test func operationWritesNextToTheOriginalAndNeverOverwrites() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = try await generateClip(named: "holiday.mov", in: folder)
        let originalSize = fileSize(source)
        let existing = folder.appendingPathComponent("holiday.mp4")
        try Data("precious".utf8).write(to: existing)

        let outputs = try await ConvertMediaOperation(target: .mp4).perform(inputs: [source], context: context(tools: ffmpegTools))
        #expect(outputs.map(\.lastPathComponent) == ["holiday 2.mp4"])
        #expect(try Data(contentsOf: existing) == Data("precious".utf8))
        #expect(fileSize(source) == originalSize)
        #expect(fileSize(outputs[0]) > 1000)
    }

    @Test func cancellingFFmpegStopsItAndRemovesThePartialFile() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        // Big enough that VP9 takes a few seconds.
        let source = try await generateClip(
            named: "long.mkv", in: folder, seconds: 10, size: "1280x720",
            // Noise makes VP9 slow (tens of seconds), so the job is certainly still running when it is cancelled.
            codecs: ["-vf", "noise=alls=80:allf=t+u", "-c:v", "libx264", "-preset", "ultrafast", "-c:a", "aac"]
        )
        let tools = ffmpegTools
        let started = ContinuousClock.now
        let task = Task { try await ConvertMediaOperation(target: .webm).perform(inputs: [source], context: context(tools: tools)) }
        try await Task.sleep(for: .seconds(1.5))
        task.cancel()
        let result = await task.result
        #expect(throws: CancellationError.self) { try result.get() }
        #expect(ContinuousClock.now - started < .seconds(10))
        #expect(try listing(folder) == ["long.mkv"])
    }

    @Test func cancellingAnAVFoundationExportRemovesTemporaryFiles() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = try await generateClip(
            named: "long.mov", in: folder, seconds: 60, size: "1920x1080",
            codecs: ["-c:v", "libx264", "-preset", "ultrafast", "-c:a", "aac"]
        )
        let task = Task { try await ConvertMediaOperation(target: .mp4HEVC).perform(inputs: [source], context: context(tools: noTools)) }
        try await Task.sleep(for: .seconds(0.6))
        task.cancel()
        let result = await task.result
        // Either it was fast enough to finish (then the output is complete) or it was cancelled cleanly.
        switch result {
        case .success(let outputs):
            #expect(outputs.allSatisfy { fileSize($0) > 1000 })
        case .failure(let error):
            #expect(error is CancellationError)
            #expect(try listing(folder) == ["long.mov"])
        }
    }
}
