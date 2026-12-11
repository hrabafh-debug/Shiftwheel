import CoreGraphics
import Foundation
import Testing
@testable import Shiftwheel

// Pure logic of the „Nástroje“ page: presets, size / crop arithmetic, page plans, argument building, catalog offers.

struct PresetTests {
    @Test func compressPresetsGetStrongerFromHighToSmall() {
        #expect(CompressPreset.small.jpegQuality < CompressPreset.balanced.jpegQuality)
        #expect(CompressPreset.balanced.jpegQuality < CompressPreset.high.jpegQuality)
        #expect(CompressPreset.small.videoCRF > CompressPreset.balanced.videoCRF)
        #expect(CompressPreset.balanced.videoCRF > CompressPreset.high.videoCRF)
        #expect(CompressPreset.small.audioKbps < CompressPreset.high.audioKbps)
        #expect(CompressPreset.small.pdfLevel == .strong)
        #expect(CompressPreset.high.pdfLevel == .light)
    }

    @Test func resizeNeverEnlarges() {
        let size = CGSize(width: 4000, height: 3000)
        #expect(ResizeMath.targetSize(for: size, preset: .percent(50)) == CGSize(width: 2000, height: 1500))
        #expect(ResizeMath.targetSize(for: size, preset: .longSide(1920)) == CGSize(width: 1920, height: 1440))
        #expect(ResizeMath.targetSize(for: size, preset: .longSide(4000)) == nil)
        #expect(ResizeMath.targetSize(for: size, preset: .longSide(8000)) == nil)
        #expect(ResizeMath.targetSize(for: size, preset: .percent(100)) == nil)
        #expect(ResizeMath.targetSize(for: CGSize(width: 600, height: 800), preset: .longSide(400)) == CGSize(width: 300, height: 400))
        #expect(ResizeMath.targetSize(for: CGSize(width: 1920, height: 1080), preset: .videoHeight(720)) == CGSize(width: 1280, height: 720))
        #expect(ResizeMath.targetSize(for: CGSize(width: 1280, height: 720), preset: .videoHeight(1080)) == nil)
        #expect(ResizeMath.targetSize(for: .zero, preset: .percent(50)) == nil)
    }

    @Test func resizeNeverReturnsZeroSides() throws {
        let tiny = try #require(ResizeMath.targetSize(for: CGSize(width: 3, height: 1), preset: .percent(25)))
        #expect(tiny.width >= 1 && tiny.height >= 1)
    }

    @Test func presetLabelsAreCzech() {
        #expect(ResizePreset.percent(50).label == "50 %")
        #expect(ResizePreset.longSide(1920).label == "1920 px")
        #expect(ResizePreset.videoHeight(720).hint == "Výška 720 p")
        #expect(CropAspect.square.label == "1:1")
        #expect(CropAspect.ratio(16, 9).hint == "Oříznout na 16:9")
    }

    @Test func orientationMapsToPDFAndFFmpeg() {
        #expect(Orientation.clockwise.pdfRotationDelta == 90)
        #expect(Orientation.counterClockwise.pdfRotationDelta == 270)
        #expect(Orientation.upsideDown.pdfRotationDelta == 180)
        #expect(Orientation.flipHorizontal.pdfRotationDelta == nil)
        #expect(Orientation.clockwise.ffmpegFilter == "transpose=1")
        #expect(Orientation.upsideDown.ffmpegFilter == "hflip,vflip")
        #expect(Orientation.flipVertical.isFlip && !Orientation.clockwise.isFlip)
    }

    @Test(arguments: [(2.0, [2.0]), (4.0, [2.0, 2.0]), (0.5, [0.5]), (0.25, [0.5, 0.5]), (1.5, [1.5]), (8.0, [2.0, 2.0, 2.0])])
    func atempoChainStaysInRangeAndMultipliesBack(factor: Double, expected: [Double]) {
        let chain = SpeedPreset.atempoChain(for: factor)
        #expect(chain == expected)
        #expect(chain.allSatisfy { (0.5...2.0).contains($0) })
        #expect(abs(chain.reduce(1, *) - factor) < 0.0001)
    }

    @Test func noChainForNormalSpeed() {
        #expect(SpeedPreset.atempoChain(for: 1).isEmpty)
        #expect(SpeedPreset(factor: 0.75).label == "0,75×")
        #expect(SpeedPreset(factor: 2).hint == "Zrychlit na 2×")
        #expect(SpeedPreset(factor: 0.5).hint == "Zpomalit na 0,5×")
    }
}

struct CropMathTests {
    @Test func centeredSquareInLandscape() {
        let rect = CropMath.centeredRect(in: CGSize(width: 4000, height: 3000), ratio: 1)
        #expect(rect == CGRect(x: 500, y: 0, width: 3000, height: 3000))
    }

    @Test func centeredWideRatioInSquare() {
        let rect = CropMath.centeredRect(in: CGSize(width: 1000, height: 1000), ratio: 16.0 / 9.0)
        #expect(rect.width == 1000 && rect.height == 562)
        #expect(rect.minX == 0 && rect.minY == 219)
    }

    @Test func portraitImagesGetPortraitPresets() {
        let portrait = CGSize(width: 100, height: 200)
        #expect(abs(CropAspect.ratio(3, 2).ratio(forImageSize: portrait) - 2.0 / 3.0) < 0.0001)
        #expect(CropAspect.square.ratio(forImageSize: portrait) == 1)
        #expect(CropAspect.ratio(3, 2).ratio(forImageSize: CGSize(width: 200, height: 100)) == 1.5)
        let rect = CropMath.centeredRect(in: portrait, ratio: CropAspect.ratio(3, 2).ratio(forImageSize: portrait))
        #expect(rect.width == 100 && rect.height == 150)
    }

    @Test func normalizedRectIsClampedToThePicture() {
        let size = CGSize(width: 200, height: 100)
        #expect(CropMath.pixelRect(fromNormalized: CGRect(x: 0.25, y: 0.5, width: 0.5, height: 0.25), imageSize: size)
            == CGRect(x: 50, y: 50, width: 100, height: 25))
        let overflow = CropMath.pixelRect(fromNormalized: CGRect(x: 0.9, y: 0.9, width: 0.5, height: 0.5), imageSize: size)
        #expect(overflow.maxX <= 200 && overflow.maxY <= 100 && overflow.width >= 1 && overflow.height >= 1)
    }
}

struct CropSelectionTests {
    private let bounds = CGSize(width: 400, height: 300)

    @Test func startsAsTheWholeImage() {
        let selection = CropSelection(bounds: bounds)
        #expect(selection.rect == CGRect(origin: .zero, size: bounds))
        #expect(selection.pixelRect == CGRect(origin: .zero, size: bounds))
    }

    @Test func lockingARatioShrinksAroundTheCentre() {
        var selection = CropSelection(bounds: CGSize(width: 400, height: 200))
        selection.setRatio(1)
        #expect(selection.rect == CGRect(x: 100, y: 0, width: 200, height: 200))
        selection.setRatio(nil)
        #expect(selection.lockedRatio == nil)
    }

    @Test func moveStaysInsideTheImage() {
        var selection = CropSelection(bounds: bounds, rect: CGRect(x: 100, y: 100, width: 100, height: 100))
        selection.move(by: CGSize(width: 1000, height: -1000))
        #expect(selection.rect == CGRect(x: 300, y: 0, width: 100, height: 100))
    }

    @Test func freeDragMovesOnlyTheTouchedEdges() {
        var selection = CropSelection(bounds: bounds)
        selection.drag(.topLeft, to: CGPoint(x: 50, y: 40))
        #expect(selection.rect == CGRect(x: 50, y: 40, width: 350, height: 260))
        selection.drag(.right, to: CGPoint(x: 300, y: 999))
        #expect(selection.rect == CGRect(x: 50, y: 40, width: 250, height: 260))
        selection.drag(.bottom, to: CGPoint(x: 0, y: 5000))
        #expect(selection.rect.maxY == 300)
    }

    @Test func dragNeverInvertsOrShrinksBelowTheMinimum() {
        var selection = CropSelection(bounds: bounds, rect: CGRect(x: 100, y: 100, width: 100, height: 100))
        selection.drag(.bottomRight, to: CGPoint(x: 10, y: 10))
        #expect(selection.rect.width >= CropSelection.minimumSide)
        #expect(selection.rect.height >= CropSelection.minimumSide)
        #expect(selection.rect.minX >= 0 && selection.rect.minY >= 0)
    }

    @Test func lockedCornerKeepsTheRatioAndStaysInside() {
        var selection = CropSelection(bounds: bounds, lockedRatio: 4.0 / 3.0)
        selection.drag(.bottomRight, to: CGPoint(x: 200, y: 100))
        #expect(selection.rect.origin == .zero)
        #expect(abs(selection.rect.width / selection.rect.height - 4.0 / 3.0) < 0.001)
        #expect(selection.rect.width == 200)
        selection.drag(.bottomRight, to: CGPoint(x: 5000, y: 5000))
        #expect(selection.rect.maxX <= 400 && selection.rect.maxY <= 300)
        #expect(abs(selection.rect.width / selection.rect.height - 4.0 / 3.0) < 0.001)
    }

    @Test func lockedRatioIgnoresEdgeHandles() {
        var selection = CropSelection(bounds: bounds, lockedRatio: 1)
        let before = selection.rect
        selection.drag(.right, to: CGPoint(x: 10, y: 10))
        #expect(selection.rect == before)
    }

    @Test func lockedTopLeftCornerAnchorsTheOppositeCorner() {
        var selection = CropSelection(bounds: bounds, rect: CGRect(x: 100, y: 100, width: 200, height: 200), lockedRatio: 1)
        selection.drag(.topLeft, to: CGPoint(x: 200, y: 200))
        #expect(selection.rect.maxX == 300 && selection.rect.maxY == 300)
        #expect(selection.rect.width == selection.rect.height)
    }
}

struct PagePlanTests {
    @Test func startsAsIdentity() {
        let plan = PagePlan(pageCount: 3)
        #expect(plan.isIdentity)
        #expect(plan.entries.map(\.sourceIndex) == [0, 1, 2])
    }

    @Test func moveReordersAndKeepsEveryPage() {
        var plan = PagePlan(pageCount: 4)
        plan.move(from: 3, to: 0)
        #expect(plan.entries.map(\.sourceIndex) == [3, 0, 1, 2])
        plan.move(from: 0, to: 99)
        #expect(plan.entries.map(\.sourceIndex) == [0, 1, 2, 3])
        plan.move(from: 9, to: 0)
        #expect(plan.entries.count == 4)
        #expect(plan.isIdentity)
    }

    @Test func removeAndRotate() {
        var plan = PagePlan(pageCount: 3)
        plan.remove(at: 1)
        #expect(plan.entries.map(\.sourceIndex) == [0, 2])
        #expect(!plan.isIdentity)
        plan.rotate(at: 0, by: -90)
        #expect(plan.entries[0].extraRotation == 270)
        plan.rotate(at: 0, by: 90)
        #expect(plan.entries[0].extraRotation == 0)
        plan.rotate(at: 5, by: 90)
        plan.remove(at: 7)
        #expect(plan.entries.count == 2)
    }

    @Test func reverse() {
        var plan = PagePlan(pageCount: 3)
        plan.reverse()
        #expect(plan.entries.map(\.sourceIndex) == [2, 1, 0])
    }

    @Test func parsesRanges() {
        #expect(PagePlan.parseRanges("1-3, 5, 8–9", pageCount: 10) == [0, 1, 2, 4, 7, 8])
        #expect(PagePlan.parseRanges("2", pageCount: 2) == [1])
        #expect(PagePlan.parseRanges("0", pageCount: 5) == nil)
        #expect(PagePlan.parseRanges("6", pageCount: 5) == nil)
        #expect(PagePlan.parseRanges("3-1", pageCount: 5) == nil)
        #expect(PagePlan.parseRanges("a", pageCount: 5) == nil)
        #expect(PagePlan.parseRanges("", pageCount: 5) == nil)
        #expect(PagePlan.parseRanges("1-2-3", pageCount: 5) == nil)
    }
}

struct TrimLogicTests {
    @Test func rangeStaysInsideTheFile() {
        var range = TrimRange(duration: 10)
        #expect(range.isFullRange)
        range.setStart(-5)
        #expect(range.start == 0)
        range.setEnd(99)
        #expect(range.end == 10)
        range.setStart(4)
        range.setEnd(3)
        #expect(range.end == 4 + TrimRange.minimumLength)
        range.setStart(50)
        #expect(range.start == range.end - TrimRange.minimumLength)
        #expect(!range.isFullRange)
        #expect(range.length > 0)
    }

    @Test func tinyFilesStillWork() {
        var empty = TrimRange(duration: 0)
        empty.setStart(1)
        empty.setEnd(1)
        #expect(empty.start == 0 && empty.end == 0)
        var tiny = TrimRange(duration: 0.05)
        tiny.setStart(0.04)
        #expect(tiny.start >= 0 && tiny.end <= 0.05)
    }

    @Test func formatsTime() {
        #expect(TimeFormat.string(0) == "0:00.0")
        #expect(TimeFormat.string(65.3) == "1:05.3")
        #expect(TimeFormat.string(3725.5) == "1:02:05.5")
        #expect(TimeFormat.string(-4) == "0:00.0")
    }

    @Test func parsesTime() {
        #expect(TimeFormat.parse("65,3") == 65.3)
        #expect(TimeFormat.parse("1:05.3") == 65.3)
        #expect(TimeFormat.parse("1:02:05") == 3725)
        #expect(TimeFormat.parse(" 7 ") == 7)
        #expect(TimeFormat.parse("abc") == nil)
        #expect(TimeFormat.parse("") == nil)
        #expect(TimeFormat.parse("1:2:3:4") == nil)
        #expect(TimeFormat.parse("-3") == nil)
    }
}

struct ToolNamingTests {
    @Test func labelGoesBetweenNameAndCounter() {
        #expect(OutputNamer.candidateName(stem: "foto", extension: "JPG", attempt: 1, label: "komprimováno") == "foto komprimováno.jpg")
        #expect(OutputNamer.candidateName(stem: "foto", extension: "jpg", attempt: 2, label: "komprimováno") == "foto komprimováno 2.jpg")
        #expect(OutputNamer.candidateName(stem: "foto", extension: "jpg", attempt: 1) == "foto.jpg")
    }

    @Test func longNamesAreShortenedButKeepTheLabel() {
        let stem = String(repeating: "ž", count: 200)
        let name = OutputNamer.candidateName(stem: stem, extension: "jpg", attempt: 12, label: "bez metadat")
        #expect(name.utf8.count <= OutputNamer.maxNameBytes)
        #expect(name.hasSuffix(" bez metadat 12.jpg"))
    }

    @Test func destinationUsesTheLabelAndNeverTheOriginalName() {
        let input = URL(fileURLWithPath: "/tmp/foto.jpg")
        let first = OutputNamer.destination(for: input, extension: "jpg", label: "1920 px", exists: { _ in false })
        #expect(first.lastPathComponent == "foto 1920 px.jpg")
        let second = OutputNamer.destination(for: input, extension: "jpg", label: "1920 px", exists: { $0.lastPathComponent == "foto 1920 px.jpg" })
        #expect(second.lastPathComponent == "foto 1920 px 2.jpg")
    }

    @Test func savingsNote() {
        #expect(ToolInput.savingsNote(original: 1000, result: 1000) == nil)
        #expect(ToolInput.savingsNote(original: 1000, result: 1500) == nil)
        #expect(ToolInput.savingsNote(original: 0, result: 0) == nil)
        let note = ToolInput.savingsNote(original: 1_000_000, result: 250_000)
        #expect(note?.hasPrefix("Ušetřeno 75 %") == true)
    }

    @MainActor @Test func hudDetailJoinsFileAndNotes() {
        let file = URL(fileURLWithPath: "/tmp/a.jpg")
        #expect(JobCenter.successDetail(outputs: [file], notes: []) == "a.jpg")
        #expect(JobCenter.successDetail(outputs: [file], notes: ["Ušetřeno 40 %"]) == "a.jpg · Ušetřeno 40 %")
        #expect(JobCenter.successDetail(outputs: [], notes: ["Text zkopírován"]) == "Text zkopírován")
        #expect(JobCenter.successDetail(outputs: [file, file], notes: []).contains("2 soubory"))
    }
}

struct FFmpegToolArgumentsTests {
    private let input = URL(fileURLWithPath: "/tmp/in.mp4")
    private let output = URL(fileURLWithPath: "/tmp/out.mp4")

    private func build(_ action: MediaToolAction, isVideo: Bool = true, container: MediaFormat = .mp4) -> FFmpegCommand {
        FFmpegToolArguments.build(action, input: input, output: output, isVideo: isVideo, container: container, availableEncoders: [])
    }

    private func value(after flag: String, in arguments: [String]) -> String? {
        arguments.firstIndex(of: flag).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
    }

    @Test func containersFallBackToMP4AndM4A() {
        #expect(FFmpegToolArguments.outputContainer(for: .mkv, isVideo: true) == .mkv)
        #expect(FFmpegToolArguments.outputContainer(for: .mov, isVideo: true) == .mov)
        #expect(FFmpegToolArguments.outputContainer(for: .wmv, isVideo: true) == .mp4)
        #expect(FFmpegToolArguments.outputContainer(for: nil, isVideo: true) == .mp4)
        #expect(FFmpegToolArguments.outputContainer(for: .flac, isVideo: false) == .flac)
        #expect(FFmpegToolArguments.outputContainer(for: .aac, isVideo: false) == .m4a)
        #expect(FFmpegToolArguments.outputContainer(for: .wma, isVideo: false) == .m4a)
        // Compressing lossless audio switches to AAC; lossy audio keeps its container.
        for lossless in [MediaFormat.wav, .aiff, .flac] {
            #expect(FFmpegToolArguments.outputContainer(for: lossless, isVideo: false, compressing: true) == .m4a)
        }
        #expect(FFmpegToolArguments.outputContainer(for: .mp3, isVideo: false, compressing: true) == .mp3)
    }

    @Test func compressUsesPresetCRFAndBitrate() {
        let command = build(.compress(.small))
        #expect(value(after: "-crf", in: command.arguments) == "32")
        #expect(value(after: "-b:a", in: command.arguments) == "64k")
        #expect(command.requiredEncoders == ["libx264", "aac"])
        #expect(command.arguments.last == output.path)
        #expect(command.arguments.contains("-movflags"))
    }

    @Test func compressVP9AndAudioOnly() {
        let webm = build(.compress(.balanced), container: .webm)
        #expect(webm.requiredEncoders == ["libvpx-vp9", "libopus"])
        #expect(value(after: "-crf", in: webm.arguments) == "33")
        let audio = build(.compress(.high), isVideo: false, container: .mp3)
        #expect(audio.requiredEncoders == ["libmp3lame"])
        #expect(!audio.arguments.contains("-vf"))
        #expect(value(after: "-map", in: audio.arguments) == "0:a:0")
    }

    @Test func scaleNeverEnlarges() {
        let command = build(.scale(height: 720))
        #expect(value(after: "-vf", in: command.arguments) == "scale=-2:'min(720,ih)'")
        #expect(value(after: "-c:a", in: command.arguments) == "copy")
    }

    @Test func speedChangesVideoAndAudioTogether() {
        let fast = build(.speed(2))
        #expect(value(after: "-vf", in: fast.arguments)?.hasPrefix("setpts=PTS/2,") == true)
        #expect(value(after: "-af", in: fast.arguments) == "atempo=2")
        #expect(value(after: "-af", in: build(.speed(4)).arguments) == "atempo=2,atempo=2")
        let slow = build(.speed(0.5))
        #expect(value(after: "-vf", in: slow.arguments)?.hasPrefix("setpts=PTS/0.5,") == true)
        #expect(value(after: "-af", in: slow.arguments) == "atempo=0.5")
        let audio = build(.speed(1.5), isVideo: false, container: .m4a)
        #expect(!audio.arguments.contains("-vf"))
        #expect(value(after: "-af", in: audio.arguments) == "atempo=1.5")
    }

    @Test func orientUsesTheFilterAndCopiesAudio() {
        let command = build(.orient(.clockwise))
        #expect(value(after: "-vf", in: command.arguments)?.hasPrefix("transpose=1,") == true)
        #expect(value(after: "-c:a", in: command.arguments) == "copy")
    }

    @Test func muteCopiesVideoWithoutAudio() {
        let command = build(.mute)
        #expect(command.arguments.contains("-an"))
        #expect(value(after: "-map", in: command.arguments) == "0:v:0")
        #expect(value(after: "-c", in: command.arguments) == "copy")
        #expect(command.requiredEncoders.isEmpty)
        #expect(value(after: "-movflags", in: command.arguments) == "+faststart")
    }

    @Test func normalizeKeepsTheVideoStream() {
        let command = build(.normalize)
        #expect(value(after: "-c:v", in: command.arguments) == "copy")
        #expect(value(after: "-af", in: command.arguments)?.hasPrefix("loudnorm=") == true)
        #expect(command.requiredEncoders == ["aac"])
    }

    @Test func trimSeeksBeforeTheInputAndLimitsTheDuration() throws {
        let command = build(.trim(start: 1.5, end: 4, fastCopy: false))
        let seek = try #require(command.arguments.firstIndex(of: "-ss"))
        let source = try #require(command.arguments.firstIndex(of: "-i"))
        #expect(seek < source)
        #expect(value(after: "-ss", in: command.arguments) == "1.500")
        #expect(value(after: "-t", in: command.arguments) == "2.500")
        #expect(command.requiredEncoders.contains("libx264"))
    }

    @Test func fastTrimCopiesStreams() {
        let command = build(.trim(start: 1, end: 3, fastCopy: true))
        #expect(value(after: "-c", in: command.arguments) == "copy")
        #expect(command.requiredEncoders.isEmpty)
        #expect(!command.arguments.contains("-movflags"))
    }

    @Test func stripDropsMetadataAndChaptersWithoutReencoding() {
        let command = build(.stripMetadata)
        #expect(value(after: "-map_metadata", in: command.arguments) == "-1")
        #expect(value(after: "-map_chapters", in: command.arguments) == "-1")
        #expect(value(after: "-c", in: command.arguments) == "copy")
        #expect(command.requiredEncoders.isEmpty)
    }

    @Test func vorbisFallsBackWhenLibvorbisIsMissing() {
        let command = FFmpegToolArguments.build(
            .compress(.small), input: input, output: output, isVideo: false, container: .ogg, availableEncoders: ["aac"]
        )
        #expect(command.requiredEncoders == ["vorbis"])
        #expect(command.arguments.contains("-strict"))
    }

    @Test func outputDurationFollowsTheAction() {
        #expect(MediaToolAction.speed(2).outputDuration(forInputDuration: 10) == 5)
        #expect(MediaToolAction.speed(0.5).outputDuration(forInputDuration: 10) == 20)
        #expect(MediaToolAction.speed(2).outputDuration(forInputDuration: nil) == nil)
        #expect(MediaToolAction.trim(start: 2, end: 5, fastCopy: false).outputDuration(forInputDuration: 100) == 3)
        #expect(MediaToolAction.normalize.outputDuration(forInputDuration: 7) == 7)
    }

    @Test func nameLabels() {
        #expect(MediaToolAction.compress(.balanced).nameLabel == "komprimováno")
        #expect(MediaToolAction.scale(height: 720).nameLabel == "720 p")
        #expect(MediaToolAction.speed(1.5).nameLabel == "1,5×")
        #expect(MediaToolAction.orient(.flipHorizontal).nameLabel == "zrcadleno")
        #expect(MediaToolAction.mute.nameLabel == "bez zvuku")
    }

    @Test func factorFormattingUsesADecimalPoint() {
        #expect(FFmpegToolArguments.formatFactor(2) == "2")
        #expect(FFmpegToolArguments.formatFactor(0.75) == "0.75")
        #expect(FFmpegToolArguments.seconds(1.5) == "1.500")
    }
}

struct ToolCatalogTests {
    private let everything = ToolAvailability(
        tools: [.ffmpeg, .ffprobe, .cwebp],
        imageIOWritableTypes: Set(ImageFormat.allCases.compactMap { $0.utType?.identifier })
    )

    private func labels(_ kinds: [FileKind], availability: ToolAvailability? = nil) -> [String] {
        OperationCatalog.offers(for: kinds, page: .tools, availability: availability ?? everything).map(\.operation.label)
    }

    @Test func jpegGetsAllEightImageTools() {
        #expect(labels([.image(.jpeg)]) == ["KOMPRESE", "ROZMĚR", "OŘEZ", "OTOČIT", "POZADÍ", "ČÍST", "ANOTACE", "METADATA"])
    }

    @Test func pngHasNothingToCompressAndWebpHasNoMetadataStrip() {
        #expect(!labels([.image(.png)]).contains("KOMPRESE"))
        #expect(labels([.image(.png)]).contains("METADATA"))
        #expect(!labels([.image(.webp)]).contains("METADATA"))
        #expect(labels([.image(.webp)]).contains("KOMPRESE"))
        let noCwebp = ToolAvailability(tools: [], imageIOWritableTypes: everything.imageIOWritableTypes)
        #expect(!labels([.image(.webp)], availability: noCwebp).contains("KOMPRESE"))
        #expect(labels([.rawImage]) == ["ROZMĚR", "OŘEZ", "OTOČIT", "POZADÍ", "ČÍST", "ANOTACE"])
    }

    @Test func videoToolsNeedFFmpeg() throws {
        #expect(labels([.video(.mp4)]) == ["KOMPRESE", "ROZMĚR", "ZKRÁTIT", "RYCHLOST", "OTOČIT", "ZTLUMIT", "HLASITOST", "METADATA"])
        let none = ToolAvailability(tools: [], imageIOWritableTypes: everything.imageIOWritableTypes)
        let offers = OperationCatalog.offers(for: [.video(.mp4)], page: .tools, availability: none)
        #expect(offers.count == 8)
        #expect(offers.allSatisfy { !$0.isEnabled })
        #expect(try #require(offers.first).disabledHint?.contains("ffmpeg") == true)
    }

    @Test func audioTools() {
        #expect(labels([.audio(.mp3)]) == ["KOMPRESE", "ZKRÁTIT", "RYCHLOST", "HLASITOST", "METADATA"])
    }

    @Test func pdfTools() {
        #expect(labels([.pdf]) == ["KOMPRESE", "ROZDĚLIT", "STRÁNKY", "OTOČIT", "METADATA"])
        #expect(labels([.pdf, .pdf]) == ["KOMPRESE", "ROZDĚLIT", "SLOUČIT", "OTOČIT", "METADATA"])
    }

    @Test func textFilesCanBecomeQRCodes() {
        #expect(labels([.document(.txt)]) == ["QR KÓD"])
        #expect(labels([.document(.md)]) == ["QR KÓD"])
        #expect(labels([.document(.docx)]).isEmpty)
        #expect(labels([.folder]).isEmpty)
        #expect(labels([.archive(.zip)]).isEmpty)
        #expect(labels([.other]).isEmpty)
        #expect(labels([]).isEmpty)
    }

    @Test func mixedSelectionKeepsOnlyWhatFitsEveryFile() {
        #expect(labels([.image(.jpeg), .video(.mp4)]) == ["KOMPRESE", "OTOČIT", "METADATA"])
        #expect(labels([.image(.jpeg), .pdf]) == ["KOMPRESE", "OTOČIT", "METADATA"])
        #expect(labels([.image(.jpeg), .document(.txt)]).isEmpty)
    }

    @Test func windowToolsNeedExactlyOneFile() {
        #expect(!labels([.image(.jpeg), .image(.png)]).contains("ANOTACE"))
        #expect(!labels([.video(.mp4), .video(.mov)]).contains("ZKRÁTIT"))
        let multiple = OperationCatalog.offers(for: [.image(.jpeg), .image(.png)], page: .tools, availability: everything)
        #expect(multiple.first { $0.operation.label == "OŘEZ" }?.children.count == CropAspect.presets.count)
        let single = OperationCatalog.offers(for: [.image(.jpeg)], page: .tools, availability: everything)
        #expect(single.first { $0.operation.label == "OŘEZ" }?.children.count == CropAspect.presets.count + 1)
    }

    @Test func groupsOfferOnlyApplicablePresets() {
        func children(_ kinds: [FileKind], _ label: String) -> [String] {
            OperationCatalog.offers(for: kinds, page: .tools, availability: everything)
                .first { $0.operation.label == label }?.children.map(\.operation.hint) ?? []
        }
        #expect(children([.image(.jpeg)], "ROZMĚR").count == ResizePreset.imagePresets.count)
        #expect(children([.video(.mp4)], "ROZMĚR").count == ResizePreset.videoPresets.count)
        #expect(children([.pdf], "KOMPRESE").count == 3)
        #expect(children([.pdf], "OTOČIT").count == 3, "a PDF page cannot be mirrored")
        #expect(children([.image(.jpeg)], "OTOČIT").count == Orientation.allCases.count)
        #expect(children([.audio(.mp3)], "RYCHLOST").count == SpeedPreset.all.count)
        #expect(children([.image(.jpeg)], "ČÍST") == ["Přečíst text z obrázku (OCR)", "Přečíst QR kód"])
    }

    @Test func groupsBecomeMenuPetalsAndWindowToolsStayDirect() throws {
        let offers = OperationCatalog.offers(for: [.image(.jpeg)], page: .tools, availability: everything)
        let segments = WheelCatalog.segments(for: offers)
        #expect(segments.count == 8)
        let compress = try #require(segments.first { $0.item.label == "KOMPRESE" })
        guard case .more(let presets) = compress.action else {
            Issue.record("a group petal opens a menu")
            return
        }
        #expect(presets.count == 3)
        let annotate = try #require(segments.first { $0.item.label == "ANOTACE" })
        guard case .run(let operation) = annotate.action else {
            Issue.record("a window tool runs directly")
            return
        }
        #expect(operation is any InteractiveOperation)
    }

    @Test func toolsPageAppearsOnlyWhenSomethingApplies() {
        #expect(WheelCatalog.pages(forKinds: [.image(.jpeg)], availability: everything).map(\.kind) == [.convert, .tools, .actions])
        #expect(WheelCatalog.pages(forKinds: [.document(.docx)], availability: everything).map(\.kind) == [.convert, .actions])
        #expect(WheelCatalog.pages(forKinds: [.folder], availability: everything).map(\.kind) == [.convert, .actions])
        #expect(WheelCatalog.pages(forKinds: [.document(.txt)], availability: everything).map(\.kind).contains(.tools))
    }

    @Test func jobOnlyOperationsAreNeverOffered() {
        let jobOnly: [any Shiftwheel.Operation] = [
            CropRectJobOperation(rect: .zero), AnnotateJobOperation(annotations: []),
            TrimJobOperation(start: 0, end: 1, fastCopy: false), PagePlanJobOperation(plan: PagePlan(pageCount: 1)),
        ]
        for operation in jobOnly {
            #expect(operation.offer(for: [.image(.jpeg), .video(.mp4), .pdf], availability: everything) == .unavailable)
        }
    }

    @Test func mergeOrdersFilesNaturally() {
        let urls = ["10.pdf", "2.pdf", "1.pdf", "b.pdf", "a.pdf"].map { URL(fileURLWithPath: "/tmp/\($0)") }
        #expect(MergePDFOperation.ordered(urls).map(\.lastPathComponent) == ["1.pdf", "2.pdf", "10.pdf", "a.pdf", "b.pdf"])
    }

    @Test func outputFormatKeepsTheInputFormatWhenPossible() {
        #expect(ImageToolsEngine.outputFormat(forInput: .jpeg, availability: everything) == .jpeg)
        #expect(ImageToolsEngine.outputFormat(forInput: .png, availability: everything) == .png)
        #expect(ImageToolsEngine.outputFormat(forInput: .webp, availability: everything) == .webp)
        #expect(ImageToolsEngine.outputFormat(forInput: .webp, availability: ToolAvailability(tools: [], imageIOWritableTypes: [])) == .png)
        #expect(ImageToolsEngine.outputFormat(forInput: .gif, availability: everything) == .png)
        #expect(ImageToolsEngine.outputFormat(forInput: .ico, availability: everything) == .png)
        #expect(ImageToolsEngine.outputFormat(forInput: nil, availability: everything) == .png)
        #expect(ImageToolsEngine.outputFormat(for: .rawImage, availability: everything) == .png)
    }
}
