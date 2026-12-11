import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import Shiftwheel

// MARK: - Helpers

private func makeDefaults() throws -> (UserDefaults, String) {
    let name = "shiftwheel-tests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    return (defaults, name)
}

private func makeFolder(_ prefix: String = "sw-prefs") throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

private func decode(_ json: String) -> Preferences {
    PreferencesStore.decode(Data(json.utf8))
}

// MARK: - Store: encoding, migration, fallback

struct PreferencesStoreTests {
    @Test func defaultsRoundTrip() throws {
        let original = Preferences()
        let data = try #require(PreferencesStore.encode(original))
        #expect(PreferencesStore.decode(data) == original)
        #expect(original.version == Preferences.currentVersion)
    }

    @Test func customValuesRoundTrip() throws {
        var preferences = Preferences()
        preferences.quality.jpegQuality = 0.6
        preferences.quality.videoPreset = .slow
        preferences.quality.compression[.small].videoCRF = 35
        preferences.output.mode = .fixedFolder
        preferences.output.fixedFolderPath = "/tmp/out"
        preferences.output.suffix = "_web"
        preferences.output.collisionStyle = .parentheses
        preferences.actions.terminal = .iTerm
        preferences.actions.favoriteFolders = ["/tmp/a", "/tmp/b"]
        preferences.wheels.setSlots(
            [WheelSlot(id: "b"), WheelSlot(id: "a", hidden: true)], category: .image, page: .convert, defaultIDs: ["a", "b"]
        )
        let data = try #require(PreferencesStore.encode(preferences))
        #expect(PreferencesStore.decode(data) == preferences)
    }

    @Test func garbageGivesDefaults() {
        #expect(PreferencesStore.decode(Data("not json at all".utf8)) == Preferences())
        #expect(PreferencesStore.decode(Data()) == Preferences())
        #expect(PreferencesStore.decode(Data("[1,2,3]".utf8)) == Preferences())
        #expect(PreferencesStore.decode(Data("null".utf8)) == Preferences())
    }

    @Test func emptyObjectGivesDefaults() {
        #expect(decode("{}") == Preferences())
    }

    @Test func versionFromTheFutureGivesDefaults() {
        let future = decode("{\"version\": 99, \"quality\": {\"jpegQuality\": 0.5}}")
        #expect(future == Preferences())
    }

    @Test func unversionedDataIsMigratedToTheCurrentVersion() {
        // Data from before the version field existed: kept, brought to the current version, clamped.
        let migrated = decode("{\"quality\": {\"jpegQuality\": 0.5, \"gifFPS\": 999}, \"output\": {\"suffix\": \"_x\"}}")
        #expect(migrated.version == Preferences.currentVersion)
        #expect(migrated.quality.jpegQuality == 0.5)
        #expect(migrated.quality.gifFPS == QualitySettings.gifFPSRange.upperBound)
        #expect(migrated.output.suffix == "_x")
    }

    @Test func aMistypedFieldFallsBackAloneAndKeepsTheRest() {
        let result = decode("{\"quality\": {\"jpegQuality\": \"wat\", \"gifFPS\": 10, \"videoPreset\": \"warp\"}, \"output\": {\"mode\": 7}}")
        #expect(result.quality.jpegQuality == QualitySettings().jpegQuality)
        #expect(result.quality.gifFPS == 10)
        #expect(result.quality.videoPreset == .medium)
        #expect(result.output.mode == .nextToOriginal)
    }

    @Test func aWholeSectionOfTheWrongTypeFallsBack() {
        let result = decode("{\"version\": 1, \"quality\": 5, \"actions\": {\"terminal\": \"ghostty\"}}")
        #expect(result.quality == QualitySettings())
        #expect(result.actions.terminal == .ghostty)
    }

    @Test func numbersAreClamped() {
        let result = decode("""
        {"version": 1, "quality": {"jpegQuality": 7, "heicQuality": -3, "webpQuality": 500, "h264CRF": 0, "audioBitrateKbps": 1,
        "gifMaxSeconds": 100000, "pdfRenderDPI": 5, "compression": {"small": {"videoCRF": 99, "jpegQuality": 0}}},
        "output": {"maxParallelJobs": 99}}
        """)
        #expect(result.quality.jpegQuality == QualitySettings.imageQualityRange.upperBound)
        #expect(result.quality.heicQuality == QualitySettings.imageQualityRange.lowerBound)
        #expect(result.quality.webpQuality == 100)
        #expect(result.quality.h264CRF == QualitySettings.crfRange.lowerBound)
        #expect(result.quality.audioBitrateKbps == QualitySettings.audioKbpsRange.lowerBound)
        #expect(result.quality.gifMaxSeconds == QualitySettings.gifSecondsRange.upperBound)
        #expect(result.quality.pdfRenderDPI == QualitySettings.dpiRange.lowerBound)
        #expect(result.quality.compression.small.videoCRF == 45)
        #expect(result.quality.compression.small.jpegQuality == 0.1)
        #expect(result.output.maxParallelJobs == OutputSettings.parallelJobsRange.upperBound)
    }

    @Test func suffixCannotEscapeTheFileName() {
        #expect(OutputSettings.cleanSuffix("a/b:c\nd") == "abcd")
        #expect(OutputSettings.cleanSuffix(String(repeating: "x", count: 500)).count == OutputSettings.maxSuffixLength)
        #expect(OutputSettings.cleanSuffix("_převedeno") == "_převedeno")
    }

    @Test func favoritesAreDeduplicatedAbsoluteAndBounded() {
        var settings = ActionSettings()
        settings.favoriteFolders = ["/a", "/a", "relative", ""] + (0..<30).map { "/f\($0)" }
        let clean = settings.sanitized().favoriteFolders
        #expect(clean.first == "/a")
        #expect(!clean.contains("relative"))
        #expect(clean.count == ActionSettings.maxFavorites)
        #expect(Set(clean).count == clean.count)
    }

    @Test func defaultsMatchWhatTheEnginesDidBeforeThereWereSettings() {
        #expect(QualitySettings().imageOptions == ImageEngine.Options())
        #expect(QualitySettings().mediaOptions == MediaEngine.Options())
        for preset in CompressPreset.allCases {
            #expect(CompressionSettings()[preset] == CompressionPresetValues.defaults(for: preset))
        }
    }

    // MARK: Persistence

    @Test func updatesArePersistedAndReloaded() throws {
        let (defaults, name) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = PreferencesStore(defaults: defaults)
        store.update { $0.quality.gifFPS = 12 }
        #expect(store.current.quality.gifFPS == 12)
        #expect(PreferencesStore(defaults: defaults).current.quality.gifFPS == 12)
    }

    @Test func updatesAreClamped() throws {
        let (defaults, name) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = PreferencesStore(defaults: defaults)
        let result = store.update { $0.output.maxParallelJobs = 0 }
        #expect(result.output.maxParallelJobs == 1)
    }

    @Test func corruptedStoredDataGivesDefaultsAndIsReplacedOnNextSave() throws {
        let (defaults, name) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(Data("{{{ broken".utf8), forKey: PreferencesStore.storageKey)
        let store = PreferencesStore(defaults: defaults)
        #expect(store.current == Preferences())
        store.update { $0.quality.gifFPS = 8 }
        #expect(PreferencesStore(defaults: defaults).current.quality.gifFPS == 8)
    }

    @Test func storedValueOfTheWrongTypeGivesDefaults() throws {
        let (defaults, name) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("a string where data is expected", forKey: PreferencesStore.storageKey)
        #expect(PreferencesStore(defaults: defaults).current == Preferences())
    }

    @Test func resetAllRestoresDefaults() throws {
        let (defaults, name) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = PreferencesStore(defaults: defaults)
        store.update {
            $0.quality.gifFPS = 8
            $0.output.suffix = "_x"
        }
        store.resetAll()
        #expect(store.current == Preferences())
        #expect(PreferencesStore(defaults: defaults).current == Preferences())
    }
}

// MARK: - Wheel configuration

struct WheelConfigurationTests {
    private let ids = ["a", "b", "c", "d"]

    private func arranged(_ configuration: WheelConfiguration, categories: [WheelFileCategory] = [.image]) -> [String] {
        configuration.arranged(ids, id: { $0 }, page: .convert, categories: categories)
    }

    @Test func noConfigurationKeepsTheDefaultOrder() {
        #expect(arranged(WheelConfiguration()) == ids)
    }

    @Test func orderFollowsTheStoredLayout() {
        var configuration = WheelConfiguration()
        configuration.setSlots(["c", "a", "d", "b"].map { WheelSlot(id: $0) }, category: .image, page: .convert, defaultIDs: ids)
        #expect(arranged(configuration) == ["c", "a", "d", "b"])
        // Other categories and pages are untouched.
        #expect(arranged(configuration, categories: [.video]) == ids)
        #expect(configuration.arranged(ids, id: { $0 }, page: .tools, categories: [.image]) == ids)
    }

    @Test func hiddenPetalsAreLeftOut() {
        var configuration = WheelConfiguration()
        configuration.setSlots(
            [WheelSlot(id: "a"), WheelSlot(id: "b", hidden: true), WheelSlot(id: "c"), WheelSlot(id: "d")],
            category: .image, page: .convert, defaultIDs: ids
        )
        #expect(arranged(configuration) == ["a", "c", "d"])
    }

    @Test func petalsNotInTheLayoutKeepTheirOrderAfterTheListedOnes() {
        var configuration = WheelConfiguration()
        configuration.setSlots([WheelSlot(id: "c"), WheelSlot(id: "a")], category: .image, page: .convert, defaultIDs: ids)
        #expect(arranged(configuration) == ["c", "a", "b", "d"])
    }

    @Test func storedIDsThatNoLongerExistAreIgnored() {
        var configuration = WheelConfiguration()
        configuration.setSlots([WheelSlot(id: "gone"), WheelSlot(id: "b", hidden: true)], category: .image, page: .convert, defaultIDs: ids)
        #expect(arranged(configuration) == ["a", "c", "d"])
    }

    @Test func mixedSelectionHidesWhatAnyCategoryHidesAndOrdersByTheFirstCustomOne() {
        var configuration = WheelConfiguration()
        configuration.setSlots(["d", "c", "b", "a"].map { WheelSlot(id: $0) }, category: .video, page: .convert, defaultIDs: ids)
        configuration.setSlots(
            [WheelSlot(id: "a", hidden: true)] + ["b", "c", "d"].map { WheelSlot(id: $0) },
            category: .audio, page: .convert, defaultIDs: ids
        )
        // The image category has no layout of its own: order comes from video, the hiding from audio.
        #expect(arranged(configuration, categories: [.image, .video, .audio]) == ["d", "c", "b"])
    }

    @Test func aLayoutEqualToTheDefaultIsNotStored() {
        var configuration = WheelConfiguration()
        configuration.setSlots(["b", "a", "c", "d"].map { WheelSlot(id: $0) }, category: .image, page: .convert, defaultIDs: ids)
        #expect(configuration.isCustomized(category: .image, page: .convert))
        configuration.setSlots(ids.map { WheelSlot(id: $0) }, category: .image, page: .convert, defaultIDs: ids)
        #expect(!configuration.isCustomized)
        #expect(configuration == WheelConfiguration())
    }

    @Test func resetPageCategoryAndAll() {
        var configuration = WheelConfiguration()
        let custom = ["b", "a", "c", "d"].map { WheelSlot(id: $0) }
        configuration.setSlots(custom, category: .image, page: .convert, defaultIDs: ids)
        configuration.setSlots(custom, category: .image, page: .tools, defaultIDs: ids)
        configuration.setSlots(custom, category: .video, page: .convert, defaultIDs: ids)

        configuration.reset(category: .image, page: .convert)
        #expect(!configuration.isCustomized(category: .image, page: .convert))
        #expect(configuration.isCustomized(category: .image, page: .tools))

        configuration.reset(category: .image)
        #expect(!configuration.isCustomized(category: .image, page: .tools))
        #expect(configuration.isCustomized(category: .video, page: .convert))

        configuration.resetAll()
        #expect(configuration == WheelConfiguration())
    }

    @Test func mergedReconcilesTheStoredLayoutWithWhatExists() {
        var configuration = WheelConfiguration()
        configuration.setSlots(
            [WheelSlot(id: "c"), WheelSlot(id: "gone"), WheelSlot(id: "a", hidden: true), WheelSlot(id: "c")],
            category: .image, page: .convert, defaultIDs: ids
        )
        let merged = configuration.merged(defaultIDs: ids, category: .image, page: .convert)
        #expect(merged.map(\.id) == ["c", "a", "b", "d"])
        #expect(merged.first { $0.id == "a" }?.hidden == true)
        #expect(merged.first { $0.id == "b" }?.hidden == false)
    }

    @Test func sanitizingDropsDuplicatesAndEmptyIDs() throws {
        let json = "{\"layouts\": {\"image\": {\"convert\": [{\"id\": \"a\"}, {\"id\": \"a\", \"hidden\": true}, {\"id\": \"\"}], \"tools\": []}}}"
        let configuration = try JSONDecoder().decode(WheelConfiguration.self, from: Data(json.utf8)).sanitized()
        #expect(configuration.slots(category: .image, page: .convert) == [WheelSlot(id: "a")])
        #expect(!configuration.isCustomized(category: .image, page: .tools))
    }

    @Test func categoriesOfKinds() {
        #expect(WheelFileCategory(kind: .rawImage) == .image)
        #expect(WheelFileCategory(kind: .svg) == .image)
        #expect(WheelFileCategory(kind: .pdf) == .pdf)
        #expect(WheelFileCategory(kind: .video(.mp4)) == .video)
        #expect(WheelFileCategory(kind: .document(.docx)) == .document)
        #expect(WheelFileCategory(kind: .folder) == .folder)
        #expect(WheelFileCategory.categories(for: [.audio(nil), .image(.png), .audio(.mp3)]) == [.audio, .image])
    }

    // MARK: Applied to the real catalog

    private let everything = WheelConfigurationCatalog.fullAvailability

    @Test func settingsListMatchesTheCatalog() {
        for category in WheelFileCategory.allCases {
            for page in PageKind.allCases {
                let entries = WheelConfigurationCatalog.entries(category: category, page: page)
                #expect(Set(entries.map(\.id)).count == entries.count, "duplicate id in \(category) / \(page)")
            }
        }
        #expect(WheelConfigurationCatalog.entries(category: .image, page: .convert).count > 5)
        #expect(WheelConfigurationCatalog.entries(category: .image, page: .tools).contains { $0.id.hasPrefix("group.") })
        #expect(WheelConfigurationCatalog.entries(category: .folder, page: .tools).isEmpty)
        #expect(WheelConfigurationCatalog.entries(category: .other, page: .actions).map(\.id)
            == WheelConfigurationCatalog.actionEntries.map(\.id))
        #expect(WheelConfigurationCatalog.actionEntries.map(\.id).contains("copy-path"))
    }

    @Test func everyPetalOfARealSelectionIsInTheSettingsList() {
        let samples: [(FileKind, WheelFileCategory)] = [
            (.image(.png), .image), (.video(.mp4), .video), (.audio(.mp3), .audio), (.pdf, .pdf),
            (.document(.docx), .document), (.archive(.zip), .archive), (.folder, .folder),
        ]
        for (kind, category) in samples {
            for page in [PageKind.convert, .tools] {
                let listed = Set(WheelConfigurationCatalog.entries(category: category, page: page).map(\.id))
                let real = OperationCatalog.offers(for: [kind], page: page, availability: everything).map(\.operation.id)
                #expect(listed.isSuperset(of: real), "\(category) / \(page) misses \(Set(real).subtracting(listed))")
            }
        }
    }

    @Test func theLiveWheelUsesTheConfiguration() throws {
        let kinds = [FileKind.image(.jpeg)]
        let defaults = WheelCatalog.pages(forKinds: kinds, availability: everything)
        let convert = try #require(defaults.first { $0.kind == .convert })
        let defaultIDs = convert.segments.map(\.id).filter { $0 != WheelAction.moreID }
        try #require(defaultIDs.count >= 3)
        let hiddenID = defaultIDs[0]

        var configuration = WheelConfiguration()
        let entryIDs = WheelConfigurationCatalog.entries(category: .image, page: .convert).map(\.id)
        let reordered = entryIDs.reversed().map { WheelSlot(id: $0, hidden: $0 == hiddenID) }
        configuration.setSlots(reordered, category: .image, page: .convert, defaultIDs: entryIDs)

        let custom = WheelCatalog.pages(forKinds: kinds, availability: everything, configuration: configuration)
        let customConvert = try #require(custom.first { $0.kind == .convert })
        let customIDs = customConvert.segments.map(\.id).filter { $0 != WheelAction.moreID }
        #expect(!customIDs.contains(hiddenID))
        let offered = Set(OperationCatalog.offers(for: kinds, page: .convert, availability: everything).map(\.operation.id))
        let expected = entryIDs.reversed().filter { $0 != hiddenID && offered.contains($0) }
        #expect(customIDs == Array(expected.prefix(customIDs.count)))
        // A file type without a layout is not affected.
        #expect(WheelCatalog.pages(forKinds: [.video(.mp4)], availability: everything, configuration: configuration).map(\.kind)
            == WheelCatalog.pages(forKinds: [.video(.mp4)], availability: everything).map(\.kind))
    }

    @Test func hiddenPetalsAreNotUnderMoreEither() throws {
        let kinds = [FileKind.image(.png)]
        let offers = OperationCatalog.offers(for: kinds, page: .convert, availability: everything)
        try #require(offers.count > OperationCatalog.maxSegments)
        let hiddenID = try #require(offers.last?.operation.id)
        var configuration = WheelConfiguration()
        let entryIDs = WheelConfigurationCatalog.entries(category: .image, page: .convert).map(\.id)
        configuration.setSlots(entryIDs.map { WheelSlot(id: $0, hidden: $0 == hiddenID) }, category: .image, page: .convert, defaultIDs: entryIDs)
        let page = try #require(WheelCatalog.pages(forKinds: kinds, availability: everything, configuration: configuration).first { $0.kind == .convert })
        var overflow: [OfferedOperation] = []
        for segment in page.segments {
            if case .more(let rest) = segment.action { overflow += rest }
        }
        #expect(!overflow.contains { $0.operation.id == hiddenID })
        #expect(!page.segments.contains { $0.id == hiddenID })
    }

    @Test func actionPageCanBeReorderedAndHidden() throws {
        let entryIDs = WheelConfigurationCatalog.actionEntries.map(\.id)
        var configuration = WheelConfiguration()
        let slots = entryIDs.reversed().map { WheelSlot(id: $0, hidden: $0 == "pin") }
        configuration.setSlots(slots, category: .folder, page: .actions, defaultIDs: entryIDs)
        let pages = WheelCatalog.pages(forKinds: [.folder], availability: everything, configuration: configuration)
        let actions = try #require(pages.first { $0.kind == .actions })
        #expect(actions.segments.map(\.id) == entryIDs.reversed().filter { $0 != "pin" })
    }

    @Test func hidingEverythingNeverLeavesTheWheelEmpty() {
        var configuration = WheelConfiguration()
        for category in WheelFileCategory.allCases {
            for page in PageKind.allCases {
                let ids = WheelConfigurationCatalog.entries(category: category, page: page).map(\.id)
                configuration.setSlots(ids.map { WheelSlot(id: $0, hidden: true) }, category: category, page: page, defaultIDs: ids)
            }
        }
        let pages = WheelCatalog.pages(forKinds: [.image(.png)], availability: everything, configuration: configuration)
        #expect(!pages.isEmpty)
        #expect(pages.allSatisfy { !$0.segments.isEmpty })
    }

    @Test func hidingAPageDropsItFromTheWheel() {
        var configuration = WheelConfiguration()
        let ids = WheelConfigurationCatalog.entries(category: .image, page: .tools).map(\.id)
        configuration.setSlots(ids.map { WheelSlot(id: $0, hidden: true) }, category: .image, page: .tools, defaultIDs: ids)
        let pages = WheelCatalog.pages(forKinds: [.image(.png)], availability: everything, configuration: configuration)
        #expect(pages.map(\.kind) == [.convert, .actions])
    }

    @Test func previewShowsAtMostEightPetalsWithMore() {
        let entries = (0..<12).map { WheelConfigEntry(id: "e\($0)", label: "E\($0)", hint: "", symbol: nil) }
        let slots = entries.map { WheelSlot(id: $0.id) }
        let items = WheelConfigurationCatalog.previewItems(entries: entries, slots: slots)
        #expect(items.count == OperationCatalog.maxSegments)
        #expect(items.last?.id == WheelAction.moreID)

        let hidden = entries.map { WheelSlot(id: $0.id, hidden: $0.id != "e3") }
        #expect(WheelConfigurationCatalog.previewItems(entries: entries, slots: hidden).map(\.id) == ["e3"])
    }
}

// MARK: - Engines honour the options

struct EngineOptionTests {
    private func noise(width: Int, height: Int) throws -> CGImage {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        var generator = SystemRandomNumberGenerator()
        for index in bytes.indices { bytes[index] = index % 4 == 3 ? 255 : UInt8.random(in: 0...255, using: &generator) }
        let provider = try #require(CGDataProvider(data: Data(bytes) as CFData))
        return try #require(CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider,
            decode: nil, shouldInterpolate: false, intent: .defaultIntent
        ))
    }

    private func fileSize(_ url: URL) throws -> Int {
        try #require(try FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))[.size] as? Int)
    }

    private func jpegSize(quality: Double, of image: CGImage, in folder: URL) async throws -> Int {
        let loaded = ImageEngine.LoadedImage(image: image, metadata: [:], dpi: 72)
        let output = folder.appendingPathComponent("q\(Int(quality * 100)).jpg")
        var options = ImageEngine.Options()
        options.jpegQuality = quality
        try await ImageEngine.convert(loaded, to: .jpeg, destination: output, options: options)
        return try fileSize(output)
    }

    @Test func jpegQualityChangesTheFileSize() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let image = try noise(width: 200, height: 200)
        let low = try await jpegSize(quality: 0.3, of: image, in: folder)
        let high = try await jpegSize(quality: 1.0, of: image, in: folder)
        #expect(low < high)
    }

    @Test func settingsReachTheImageOptions() {
        var quality = QualitySettings()
        quality.jpegQuality = 0.4
        quality.heicQuality = 0.5
        quality.avifQuality = 0.6
        quality.webpQuality = 33
        quality.pdfRenderDPI = 150
        let options = quality.imageOptions
        #expect(options.jpegQuality == 0.4)
        #expect(options.heicQuality == 0.5)
        #expect(options.avifQuality == 0.6)
        #expect(options.webpQuality == 33)
        #expect(options.pdfRenderDPI == 150)
    }

    @Test func pdfRenderDPIChangesThePixelSize() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("page.pdf")
        var box = CGRect(x: 0, y: 0, width: 200, height: 100)
        let pdf = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
        pdf.beginPage(mediaBox: &box)
        pdf.setFillColor(CGColor(gray: 0.5, alpha: 1))
        pdf.fill(box)
        pdf.endPage()
        pdf.closePDF()

        let low = try ImageEngine.load(url, pdfDPI: 72)
        let high = try ImageEngine.load(url, pdfDPI: 144)
        #expect(low.image.width == 200)
        #expect(high.image.width == 400)
        #expect(high.dpi == 144)
        let document = try ImageEngine.openPDF(url)
        #expect(try ImageEngine.renderPDFPage(document, number: 1, dpi: 216).image.width == 600)
    }

    @Test func ffmpegConversionUsesTheVideoPresetAndQuality() {
        var quality = QualitySettings()
        quality.h264CRF = 30
        quality.hevcCRF = 31
        quality.videoPreset = .slow
        quality.audioBitrateKbps = 128
        quality.gifFPS = 9
        quality.gifMaxWidth = 320
        quality.gifMaxSeconds = 12
        let input = URL(fileURLWithPath: "/tmp/in.mkv")
        let output = URL(fileURLWithPath: "/tmp/out.mp4")

        let mp4 = FFmpegArguments.build(input: input, output: output, target: .mp4, options: quality.mediaOptions).arguments
        #expect(argument(after: "-preset", in: mp4) == "slow")
        #expect(argument(after: "-crf", in: mp4) == "30")
        #expect(argument(after: "-b:a", in: mp4) == "128k")

        let hevc = FFmpegArguments.build(input: input, output: output, target: .mp4HEVC, options: quality.mediaOptions).arguments
        #expect(argument(after: "-preset", in: hevc) == "slow")
        #expect(argument(after: "-crf", in: hevc) == "31")

        let gif = FFmpegArguments.build(input: input, output: output, target: .gif, options: quality.mediaOptions)
        let joined = gif.arguments.joined(separator: " ")
        #expect(joined.contains("fps=9"))
        #expect(joined.contains("min(320,iw)"))
        #expect(gif.durationLimit == 12)
    }

    @Test func compressionPresetsReachTheFFmpegToolArguments() {
        var compression = CompressionSettings()
        compression.small.videoCRF = 40
        compression.small.audioKbps = 48
        var options = MediaEngine.Options()
        options.videoPreset = "veryfast"
        let command = FFmpegToolArguments.build(
            .compress(.small), input: URL(fileURLWithPath: "/tmp/in.mp4"), output: URL(fileURLWithPath: "/tmp/out.mp4"),
            isVideo: true, container: .mp4, options: options, compression: compression
        )
        #expect(argument(after: "-crf", in: command.arguments) == "40")
        #expect(argument(after: "-preset", in: command.arguments) == "veryfast")
        #expect(command.arguments.contains("48k"))

        let balanced = FFmpegToolArguments.build(
            .compress(.balanced), input: URL(fileURLWithPath: "/tmp/in.mp4"), output: URL(fileURLWithPath: "/tmp/out.mp4"),
            isVideo: true, container: .mp4, compression: compression
        )
        #expect(argument(after: "-crf", in: balanced.arguments) == "\(CompressPreset.balanced.videoCRF)")
    }

    @Test func compressionPresetsReachTheImageCompression() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("noise.jpg")
        let image = try noise(width: 200, height: 200)
        let destination = try #require(CGImageDestinationCreateWithURL(input as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 1.0] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))

        let availability = ToolAvailability(tools: [])
        var harsh = CompressionSettings()
        harsh.balanced.jpegQuality = 0.1
        var gentle = CompressionSettings()
        gentle.balanced.jpegQuality = 0.95
        let small = folder.appendingPathComponent("small.jpg")
        let large = folder.appendingPathComponent("large.jpg")
        try await ImageToolsEngine.compress(input, to: small, preset: .balanced, tools: ToolLocator(), availability: availability, compression: harsh)
        try await ImageToolsEngine.compress(input, to: large, preset: .balanced, tools: ToolLocator(), availability: availability, compression: gentle)
        #expect(try fileSize(small) < fileSize(large))
    }

    private func argument(after flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }
}

// MARK: - Output naming and folders

struct OutputSettingsTests {
    @Test func collisionStylesNumberNames() {
        func name(_ style: CollisionStyle, attempt: Int) -> String {
            OutputNamer.candidateName(stem: "foto", extension: "webp", attempt: attempt, collision: style)
        }
        #expect(name(.space, attempt: 1) == "foto.webp")
        #expect(name(.space, attempt: 2) == "foto 2.webp")
        #expect(name(.parentheses, attempt: 3) == "foto (3).webp")
        #expect(name(.dash, attempt: 2) == "foto-2.webp")
        #expect(name(.underscore, attempt: 4) == "foto_4.webp")
        #expect(CollisionStyle.parentheses.title == "foto (2).jpg")
    }

    @Test func suffixGoesBeforeTheCounterAndAfterTheLabel() {
        #expect(OutputNamer.candidateName(stem: "foto", extension: "webp", attempt: 1, suffix: "_web") == "foto_web.webp")
        #expect(OutputNamer.candidateName(stem: "foto", extension: "webp", attempt: 2, suffix: "_web", collision: .dash) == "foto_web-2.webp")
        #expect(OutputNamer.candidateName(stem: "foto", extension: "jpg", attempt: 1, label: "komprimováno", suffix: "_x") == "foto komprimováno_x.jpg")
    }

    @Test func aLongNameWithSuffixStillFits() {
        let name = OutputNamer.candidateName(
            stem: String(repeating: "ě", count: 200), extension: "jpg", attempt: 12, suffix: "_převedeno", collision: .parentheses
        )
        #expect(name.utf8.count <= OutputNamer.maxNameBytes)
        #expect(name.hasSuffix("_převedeno (12).jpg"))
    }

    @Test func destinationPreviewHonoursTheStyle() {
        let url = OutputNamer.destination(
            for: URL(fileURLWithPath: "/a/foto.png"), extension: "webp", suffix: "_w", collision: .parentheses,
            exists: { $0.lastPathComponent == "foto_w.webp" }
        )
        #expect(url.lastPathComponent == "foto_w (2).webp")
    }

    @Test func claimingUsesTheCollisionStyleOnDisk() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("foto.png")
        let first = try OutputNamer.claim(for: input, extension: "webp", suffix: "_w", collision: .underscore)
        let second = try OutputNamer.claim(for: input, extension: "webp", suffix: "_w", collision: .underscore)
        #expect(first.lastPathComponent == "foto_w.webp")
        #expect(second.lastPathComponent == "foto_w_2.webp")
        PartialOutputs.shared.discard(first)
        PartialOutputs.shared.discard(second)
    }

    // MARK: Resolver

    private func makeResolver(
        _ output: @escaping @Sendable () -> OutputSettings, asker: OutputFolderResolver.Asker? = nil
    ) -> OutputFolderResolver {
        OutputFolderResolver(chooser: { _ in nil }, settings: output, asker: asker)
    }

    private func finish(_ url: URL) {
        PartialOutputs.shared.discard(url)
    }

    @Test func nextToOriginalIsTheDefault() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let output = try await makeResolver { OutputSettings() }.claim(for: folder.appendingPathComponent("a.png"), extension: "webp")
        #expect(output.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL)
        #expect(output.lastPathComponent == "a.webp")
        finish(output)
    }

    @Test func fixedFolderReceivesTheResultsWithSuffixAndStyle() async throws {
        let source = try makeFolder()
        let target = try makeFolder("sw-target")
        defer {
            try? FileManager.default.removeItem(at: source)
            try? FileManager.default.removeItem(at: target)
        }
        var settings = OutputSettings()
        settings.mode = .fixedFolder
        settings.fixedFolderPath = target.path(percentEncoded: false)
        settings.suffix = "_web"
        settings.collisionStyle = .parentheses
        let frozen = settings
        let resolver = makeResolver { frozen }
        let input = source.appendingPathComponent("foto.png")
        let first = try await resolver.claim(for: input, extension: "webp")
        let second = try await resolver.claim(for: input, extension: "webp")
        #expect(first.deletingLastPathComponent().standardizedFileURL == target.standardizedFileURL)
        #expect(first.lastPathComponent == "foto_web.webp")
        #expect(second.lastPathComponent == "foto_web (2).webp")
        // Tools describe themselves, so the suffix stays out of their names.
        let labelled = try await resolver.claim(for: input, extension: "jpg", label: "komprimováno")
        #expect(labelled.lastPathComponent == "foto komprimováno.jpg")
        [first, second, labelled].forEach(finish)
    }

    @Test func aMissingFixedFolderFallsBackToNextToTheOriginal() async throws {
        let source = try makeFolder()
        defer { try? FileManager.default.removeItem(at: source) }
        var settings = OutputSettings()
        settings.mode = .fixedFolder
        settings.fixedFolderPath = "/definitely/not/here-\(UUID().uuidString)"
        let frozen = settings
        let output = try await makeResolver { frozen }.claim(for: source.appendingPathComponent("a.png"), extension: "jpg")
        #expect(output.deletingLastPathComponent().standardizedFileURL == source.standardizedFileURL)
        finish(output)
    }

    @Test func aFixedFolderModeWithoutAFolderFallsBack() async throws {
        let source = try makeFolder()
        defer { try? FileManager.default.removeItem(at: source) }
        var settings = OutputSettings()
        settings.mode = .fixedFolder
        let frozen = settings
        let output = try await makeResolver { frozen }.claim(for: source.appendingPathComponent("a.png"), extension: "jpg")
        #expect(output.deletingLastPathComponent().standardizedFileURL == source.standardizedFileURL)
        finish(output)
    }

    @Test func askModeAsksOncePerBatch() async throws {
        let source = try makeFolder()
        let target = try makeFolder("sw-asked")
        defer {
            try? FileManager.default.removeItem(at: source)
            try? FileManager.default.removeItem(at: target)
        }
        let calls = CallCounter()
        var settings = OutputSettings()
        settings.mode = .ask
        let frozen = settings
        let resolver = makeResolver({ frozen }, asker: {
            calls.increment()
            return target
        })
        var outputs: [URL] = []
        for name in ["a.png", "b.png", "c.png"] {
            outputs.append(try await resolver.claim(for: source.appendingPathComponent(name), extension: "jpg"))
        }
        #expect(calls.value == 1)
        #expect(outputs.allSatisfy { $0.deletingLastPathComponent().standardizedFileURL == target.standardizedFileURL })

        await resolver.endBatch()
        outputs.append(try await resolver.claim(for: source.appendingPathComponent("d.png"), extension: "jpg"))
        #expect(calls.value == 2)
        outputs.forEach(finish)
    }

    @Test func askModeCancelledStopsTheWholeBatchWithoutAskingAgain() async throws {
        let source = try makeFolder()
        defer { try? FileManager.default.removeItem(at: source) }
        let calls = CallCounter()
        var settings = OutputSettings()
        settings.mode = .ask
        let frozen = settings
        let resolver = makeResolver({ frozen }, asker: {
            calls.increment()
            return nil
        })
        for name in ["a.png", "b.png"] {
            await #expect(throws: JobError.cancelled) {
                _ = try await resolver.claim(for: source.appendingPathComponent(name), extension: "jpg")
            }
        }
        #expect(calls.value == 1)
        #expect(try FileManager.default.contentsOfDirectory(atPath: source.path(percentEncoded: false)).isEmpty)
    }

    // MARK: Queue

    @Test func theQueueReadsTheLiveSettingsForEveryJob() async throws {
        let (defaults, name) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = PreferencesStore(defaults: defaults)
        let capture = ContextCapture()
        let queue = JobQueue(
            maxConcurrent: 5, resolver: OutputFolderResolver(chooser: { _ in nil }),
            settings: { store.current }
        )
        let operation = CaptureOperation(capture: capture)
        let input = URL(fileURLWithPath: "/tmp/x.png")

        store.update {
            $0.quality.jpegQuality = 0.4
            $0.quality.h264CRF = 29
            $0.quality.compression.small.videoCRF = 41
            $0.output.collisionStyle = .dash
        }
        await queue.enqueue([JobSpec(operation: operation, inputs: [input])])
        try await waitForJobs(queue, count: 1)

        store.update { $0.quality.jpegQuality = 0.9 }
        await queue.enqueue([JobSpec(operation: operation, inputs: [input])])
        try await waitForJobs(queue, count: 1)

        let seen = capture.contexts
        #expect(seen.count == 2)
        #expect(seen.first?.imageOptions.jpegQuality == 0.4)
        #expect(seen.first?.mediaOptions.h264CRF == 29)
        #expect(seen.first?.compression.small.videoCRF == 41)
        #expect(seen.first?.output.collisionStyle == .dash)
        #expect(seen.last?.imageOptions.jpegQuality == 0.9)
    }

    @Test func theParallelJobsSettingLimitsTheQueue() async throws {
        let (defaults, name) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = PreferencesStore(defaults: defaults)
        store.update { $0.output.maxParallelJobs = 1 }
        let capture = ContextCapture()
        let queue = JobQueue(
            maxConcurrent: 6, resolver: OutputFolderResolver(chooser: { _ in nil }),
            settings: { store.current }
        )
        let operation = CaptureOperation(capture: capture, delay: .milliseconds(40))
        let input = URL(fileURLWithPath: "/tmp/x.png")
        await queue.enqueue((0..<4).map { _ in JobSpec(operation: operation, inputs: [input]) })
        try await waitForJobs(queue, count: 4)
        #expect(capture.peak == 1)
    }

    private func waitForJobs(_ queue: JobQueue, count: Int) async throws {
        var ended = 0
        for await event in queue.events {
            switch event {
            case .finished, .failed, .cancelled: ended += 1
            default: break
            }
            if ended == count { return }
        }
    }
}

// MARK: - Actions

struct ActionSettingsTests {
    @Test func theChosenTerminalIsUsedWhenInstalled() {
        #expect(TerminalAction.resolvedChoice(.iTerm, isInstalled: { _ in true }) == .iTerm)
        #expect(TerminalAction.resolvedChoice(.ghostty, isInstalled: { $0 == .ghostty }) == .ghostty)
    }

    @Test func aMissingTerminalFallsBackToTheSystemOne() {
        #expect(TerminalAction.resolvedChoice(.iTerm, isInstalled: { $0 == .terminal }) == .terminal)
        #expect(TerminalAction.resolvedChoice(.ghostty, isInstalled: { _ in false }) == .terminal)
    }

    @Test func terminalAlwaysAppearsAmongTheInstalledChoices() {
        #expect(TerminalAction.installedChoices.contains(.terminal))
        #expect(TerminalChoice.terminal.bundleIdentifier == "com.apple.Terminal")
        #expect(Set(TerminalChoice.allCases.map(\.bundleIdentifier)).count == TerminalChoice.allCases.count)
    }

    @MainActor
    @Test func favoriteFoldersListsOnlyExistingOnesInOrder() throws {
        let one = try makeFolder("sw-fav")
        let two = try makeFolder("sw-fav")
        defer {
            try? FileManager.default.removeItem(at: one)
            try? FileManager.default.removeItem(at: two)
        }
        var preferences = Preferences()
        preferences.actions.favoriteFolders = [two.path(percentEncoded: false), "/no/such/folder-\(UUID().uuidString)", one.path(percentEncoded: false)]
        let folders = FileActionRunner.favoriteFolders(preferences)
        #expect(folders.map { $0.standardizedFileURL.path } == [two, one].map { $0.standardizedFileURL.path })
    }

    @Test func transfersUseTheCollisionStyle() async throws {
        let folder = try makeFolder()
        let target = try makeFolder("sw-dest")
        defer {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.removeItem(at: target)
        }
        let source = folder.appendingPathComponent("foto.jpg")
        try Data("x".utf8).write(to: source)
        try Data("y".utf8).write(to: target.appendingPathComponent("foto.jpg"))
        let outcome = try await FileTransfer.perform(.copy, item: source, into: target, collision: .parentheses)
        guard case .transferred(let result) = outcome else {
            Issue.record("expected a transfer")
            return
        }
        #expect(result.lastPathComponent == "foto (2).jpg")
        #expect(FileManager.default.fileExists(atPath: source.path(percentEncoded: false)))
    }
}

// MARK: - Test doubles

private final class CallCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func increment() { lock.withLock { count += 1 } }
    var value: Int { lock.withLock { count } }
}

private final class ContextCapture: @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [JobContext] = []
    private var current = 0
    private var maxSeen = 0

    var contexts: [JobContext] { lock.withLock { seen } }
    var peak: Int { lock.withLock { maxSeen } }

    func enter(_ context: JobContext) {
        lock.withLock {
            seen.append(context)
            current += 1
            maxSeen = max(maxSeen, current)
        }
    }

    func leave() { lock.withLock { current -= 1 } }
}

private struct CaptureOperation: Shiftwheel.Operation {
    let capture: ContextCapture
    var delay: Duration = .zero

    var id: String { "test.capture" }
    var page: PageKind { .tools }
    var label: String { "CAPTURE" }
    var hint: String { "capture" }
    var progressTitle: String { "Capturing" }

    func offer(for kinds: [FileKind], availability: ToolAvailability) -> OperationOffer { .enabled }

    func perform(inputs: [URL], context: JobContext) async throws -> [URL] {
        capture.enter(context)
        defer { capture.leave() }
        if delay > .zero { try await Task.sleep(for: delay) }
        return []
    }
}
