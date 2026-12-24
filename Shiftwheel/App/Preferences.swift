import Foundation
import os

// The detailed settings of phase 8 (quality, output, wheel layout, actions) live in one Codable value that is
// stored as JSON under a single UserDefaults key. Simple switches from earlier phases (sound, haptics, wheel size…)
// stay in their own `SettingsKey`s.
//
// Rules: every field has a safe default, a missing or mistyped field falls back to it (never fails the whole
// decode), numbers are clamped into their valid range, and data that is unreadable or comes from a newer app
// version is replaced by the defaults instead of crashing.

extension KeyedDecodingContainer {
    /// The stored value, or `fallback` when the key is missing or holds something of the wrong type.
    func lenient<T: Decodable>(_ key: Key, _ fallback: T) -> T {
        (try? decodeIfPresent(T.self, forKey: key)) ?? fallback
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}

private extension Double {
    func finiteOr(_ fallback: Double) -> Double { isFinite ? self : fallback }
}

// MARK: - Quality

/// x264 / x265 speed preset: slower = smaller file at the same quality.
enum VideoEncoderPreset: String, Codable, CaseIterable, Sendable, Identifiable {
    case ultrafast, veryfast, fast, medium, slow, slower

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ultrafast: "Nejrychlejší"
        case .veryfast: "Velmi rychlé"
        case .fast: "Rychlé"
        case .medium: "Vyvážené"
        case .slow: "Pomalé (menší soubor)"
        case .slower: "Nejpomalejší (nejmenší soubor)"
        }
    }
}

/// What „Komprimovat“ does at one level (Malý soubor / Vyvážená / Vysoká kvalita).
struct CompressionPresetValues: Codable, Equatable, Sendable {
    var jpegQuality: Double
    var heicQuality: Double
    var avifQuality: Double
    var webpQuality: Int
    var videoCRF: Int
    var audioKbps: Int

    static func defaults(for preset: CompressPreset) -> CompressionPresetValues {
        CompressionPresetValues(
            jpegQuality: preset.jpegQuality, heicQuality: preset.heicQuality, avifQuality: preset.avifQuality,
            webpQuality: preset.webpQuality, videoCRF: preset.videoCRF, audioKbps: preset.audioKbps
        )
    }

    init(jpegQuality: Double, heicQuality: Double, avifQuality: Double, webpQuality: Int, videoCRF: Int, audioKbps: Int) {
        self.jpegQuality = jpegQuality
        self.heicQuality = heicQuality
        self.avifQuality = avifQuality
        self.webpQuality = webpQuality
        self.videoCRF = videoCRF
        self.audioKbps = audioKbps
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = Self.defaults(for: .balanced)
        jpegQuality = container.lenient(.jpegQuality, fallback.jpegQuality)
        heicQuality = container.lenient(.heicQuality, fallback.heicQuality)
        avifQuality = container.lenient(.avifQuality, fallback.avifQuality)
        webpQuality = container.lenient(.webpQuality, fallback.webpQuality)
        videoCRF = container.lenient(.videoCRF, fallback.videoCRF)
        audioKbps = container.lenient(.audioKbps, fallback.audioKbps)
    }

    func sanitized() -> CompressionPresetValues {
        CompressionPresetValues(
            jpegQuality: jpegQuality.finiteOr(0.7).clamped(to: 0.1...1),
            heicQuality: heicQuality.finiteOr(0.6).clamped(to: 0.1...1),
            avifQuality: avifQuality.finiteOr(0.55).clamped(to: 0.1...1),
            webpQuality: webpQuality.clamped(to: 1...100),
            videoCRF: videoCRF.clamped(to: 14...45),
            audioKbps: audioKbps.clamped(to: 32...320)
        )
    }
}

/// The three levels of „Komprimovat“, editable in the settings.
struct CompressionSettings: Codable, Equatable, Sendable {
    var small = CompressionPresetValues.defaults(for: .small)
    var balanced = CompressionPresetValues.defaults(for: .balanced)
    var high = CompressionPresetValues.defaults(for: .high)

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        small = container.lenient(.small, CompressionPresetValues.defaults(for: .small))
        balanced = container.lenient(.balanced, CompressionPresetValues.defaults(for: .balanced))
        high = container.lenient(.high, CompressionPresetValues.defaults(for: .high))
    }

    subscript(preset: CompressPreset) -> CompressionPresetValues {
        get {
            switch preset {
            case .small: small
            case .balanced: balanced
            case .high: high
            }
        }
        set {
            switch preset {
            case .small: small = newValue
            case .balanced: balanced = newValue
            case .high: high = newValue
            }
        }
    }

    func sanitized() -> CompressionSettings {
        var copy = self
        copy.small = small.sanitized()
        copy.balanced = balanced.sanitized()
        copy.high = high.sanitized()
        return copy
    }
}

/// Quality per format. Defaults equal what the engines used before there were settings.
struct QualitySettings: Codable, Equatable, Sendable {
    var jpegQuality = 0.85
    var heicQuality = 0.8
    var avifQuality = 0.7
    var webpQuality = 85
    var h264CRF = 20
    var hevcCRF = 24
    var vp9CRF = 32
    var videoPreset = VideoEncoderPreset.medium
    var audioBitrateKbps = 192
    var opusBitrateKbps = 128
    var mp3VBRQuality = 2
    var gifFPS = 15
    var gifMaxWidth = 640
    var gifMaxSeconds = 60
    var pdfRenderDPI = 300
    var pdfPage = PDFPageStyle.image
    var pdfKeepsTransparency = true
    var compression = CompressionSettings()

    static let imageQualityRange = 0.3...1.0
    static let crfRange = 14...40
    static let vp9CRFRange = 20...50
    static let audioKbpsRange = 64...320
    static let opusKbpsRange = 32...256
    static let gifFPSRange = 5...30
    static let gifWidthRange = 160...1280
    static let gifSecondsRange = 5...300
    static let dpiRange = 72...600

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = QualitySettings()
        jpegQuality = container.lenient(.jpegQuality, fallback.jpegQuality)
        heicQuality = container.lenient(.heicQuality, fallback.heicQuality)
        avifQuality = container.lenient(.avifQuality, fallback.avifQuality)
        webpQuality = container.lenient(.webpQuality, fallback.webpQuality)
        h264CRF = container.lenient(.h264CRF, fallback.h264CRF)
        hevcCRF = container.lenient(.hevcCRF, fallback.hevcCRF)
        vp9CRF = container.lenient(.vp9CRF, fallback.vp9CRF)
        videoPreset = container.lenient(.videoPreset, fallback.videoPreset)
        audioBitrateKbps = container.lenient(.audioBitrateKbps, fallback.audioBitrateKbps)
        opusBitrateKbps = container.lenient(.opusBitrateKbps, fallback.opusBitrateKbps)
        mp3VBRQuality = container.lenient(.mp3VBRQuality, fallback.mp3VBRQuality)
        gifFPS = container.lenient(.gifFPS, fallback.gifFPS)
        gifMaxWidth = container.lenient(.gifMaxWidth, fallback.gifMaxWidth)
        gifMaxSeconds = container.lenient(.gifMaxSeconds, fallback.gifMaxSeconds)
        pdfRenderDPI = container.lenient(.pdfRenderDPI, fallback.pdfRenderDPI)
        pdfPage = container.lenient(.pdfPage, fallback.pdfPage)
        pdfKeepsTransparency = container.lenient(.pdfKeepsTransparency, fallback.pdfKeepsTransparency)
        compression = container.lenient(.compression, fallback.compression)
    }

    func sanitized() -> QualitySettings {
        var copy = self
        copy.jpegQuality = jpegQuality.finiteOr(0.85).clamped(to: Self.imageQualityRange)
        copy.heicQuality = heicQuality.finiteOr(0.8).clamped(to: Self.imageQualityRange)
        copy.avifQuality = avifQuality.finiteOr(0.7).clamped(to: Self.imageQualityRange)
        copy.webpQuality = webpQuality.clamped(to: 1...100)
        copy.h264CRF = h264CRF.clamped(to: Self.crfRange)
        copy.hevcCRF = hevcCRF.clamped(to: Self.crfRange)
        copy.vp9CRF = vp9CRF.clamped(to: Self.vp9CRFRange)
        copy.audioBitrateKbps = audioBitrateKbps.clamped(to: Self.audioKbpsRange)
        copy.opusBitrateKbps = opusBitrateKbps.clamped(to: Self.opusKbpsRange)
        copy.mp3VBRQuality = mp3VBRQuality.clamped(to: 0...9)
        copy.gifFPS = gifFPS.clamped(to: Self.gifFPSRange)
        copy.gifMaxWidth = gifMaxWidth.clamped(to: Self.gifWidthRange)
        copy.gifMaxSeconds = gifMaxSeconds.clamped(to: Self.gifSecondsRange)
        copy.pdfRenderDPI = pdfRenderDPI.clamped(to: Self.dpiRange)
        copy.compression = compression.sanitized()
        return copy
    }

    /// Options for the image engine (and the tools built on it).
    var imageOptions: ImageEngine.Options {
        ImageEngine.Options(
            jpegQuality: jpegQuality, heicQuality: heicQuality, avifQuality: avifQuality,
            webpQuality: webpQuality, pdfRenderDPI: Double(pdfRenderDPI),
            pdfPage: pdfPage, pdfKeepsTransparency: pdfKeepsTransparency
        )
    }

    var mediaOptions: MediaEngine.Options {
        MediaEngine.Options(
            h264CRF: h264CRF, hevcCRF: hevcCRF, vp9CRF: vp9CRF, videoPreset: videoPreset.rawValue,
            audioBitrateKbps: audioBitrateKbps, opusBitrateKbps: opusBitrateKbps, mp3VBRQuality: mp3VBRQuality,
            gifFPS: gifFPS, gifMaxWidth: gifMaxWidth, gifMaxSeconds: Double(gifMaxSeconds)
        )
    }
}

// MARK: - Output

/// Where results are written.
enum OutputMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case nextToOriginal
    case fixedFolder
    case ask

    var id: String { rawValue }

    var title: String {
        switch self {
        case .nextToOriginal: "Vedle originálu"
        case .fixedFolder: "Pevná složka"
        case .ask: "Zeptat se vždy"
        }
    }
}

/// How a name that is already taken gets numbered.
enum CollisionStyle: String, Codable, CaseIterable, Sendable, Identifiable {
    case space
    case parentheses
    case dash
    case underscore

    var id: String { rawValue }

    /// Text added to the name for attempt `n` (2, 3…).
    func counter(_ attempt: Int) -> String {
        switch self {
        case .space: " \(attempt)"
        case .parentheses: " (\(attempt))"
        case .dash: "-\(attempt)"
        case .underscore: "_\(attempt)"
        }
    }

    var title: String { "foto\(counter(2)).jpg" }
}

struct OutputSettings: Codable, Equatable, Sendable {
    var mode = OutputMode.nextToOriginal
    /// Used when `mode` is `.fixedFolder`.
    var fixedFolderPath = ""
    /// Appended to the name of every conversion result (`foto.png` → `foto_web.webp`). Tools describe themselves
    /// („komprimováno“) and ignore it.
    var suffix = ""
    var collisionStyle = CollisionStyle.space
    /// Show the first result in Finder when a batch is done.
    var revealInFinder = false
    /// How many jobs run at once.
    var maxParallelJobs = 2

    static let parallelJobsRange = 1...8
    static let maxSuffixLength = 40

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = OutputSettings()
        mode = container.lenient(.mode, fallback.mode)
        fixedFolderPath = container.lenient(.fixedFolderPath, fallback.fixedFolderPath)
        suffix = container.lenient(.suffix, fallback.suffix)
        collisionStyle = container.lenient(.collisionStyle, fallback.collisionStyle)
        revealInFinder = container.lenient(.revealInFinder, fallback.revealInFinder)
        maxParallelJobs = container.lenient(.maxParallelJobs, fallback.maxParallelJobs)
    }

    var fixedFolder: URL? {
        fixedFolderPath.isEmpty ? nil : URL(fileURLWithPath: fixedFolderPath, isDirectory: true)
    }

    func sanitized() -> OutputSettings {
        var copy = self
        copy.suffix = Self.cleanSuffix(suffix)
        copy.maxParallelJobs = maxParallelJobs.clamped(to: Self.parallelJobsRange)
        return copy
    }

    /// A suffix becomes part of a file name: no path separators or control characters, bounded length.
    static func cleanSuffix(_ raw: String) -> String {
        let allowed = raw.unicodeScalars.filter { $0 != "/" && $0 != ":" && !CharacterSet.controlCharacters.contains($0) }
        return String(String.UnicodeScalarView(allowed.prefix(maxSuffixLength)))
    }
}

// MARK: - Actions

enum TerminalChoice: String, Codable, CaseIterable, Sendable, Identifiable {
    case terminal
    case iTerm
    case ghostty

    var id: String { rawValue }

    var title: String {
        switch self {
        case .terminal: "Terminál"
        case .iTerm: "iTerm"
        case .ghostty: "Ghostty"
        }
    }

    var bundleIdentifier: String {
        switch self {
        case .terminal: "com.apple.Terminal"
        case .iTerm: "com.googlecode.iterm2"
        case .ghostty: "com.mitchellh.ghostty"
        }
    }
}

struct ActionSettings: Codable, Equatable, Sendable {
    /// Folders shown first in „Kopírovat do…“ / „Přesunout do…“.
    var favoriteFolders: [String] = []
    var terminal = TerminalChoice.terminal

    static let maxFavorites = 12

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        favoriteFolders = container.lenient(.favoriteFolders, [])
        terminal = container.lenient(.terminal, .terminal)
    }

    func sanitized() -> ActionSettings {
        var copy = self
        var seen = Set<String>()
        let valid = favoriteFolders.filter { $0.hasPrefix("/") && seen.insert($0).inserted }
        copy.favoriteFolders = Array(valid.prefix(Self.maxFavorites))
        return copy
    }
}

// MARK: - Everything together

struct Preferences: Codable, Equatable, Sendable {
    /// Bumped whenever the stored shape changes in a way `init(from:)` cannot absorb on its own.
    static let currentVersion = 1

    var version = Preferences.currentVersion
    var wheels = WheelConfiguration()
    var quality = QualitySettings()
    var output = OutputSettings()
    var actions = ActionSettings()
    var appearance = WheelAppearance()

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Data written before versions existed has no `version`: treat it as version 0.
        version = container.lenient(.version, 0)
        wheels = container.lenient(.wheels, WheelConfiguration())
        quality = container.lenient(.quality, QualitySettings())
        output = container.lenient(.output, OutputSettings())
        actions = container.lenient(.actions, ActionSettings())
        // Added after version 1 shipped: older data has no `appearance` and simply gets the defaults.
        appearance = container.lenient(.appearance, WheelAppearance())
    }

    func sanitized() -> Preferences {
        var copy = self
        copy.version = Self.currentVersion
        copy.wheels = wheels.sanitized()
        copy.quality = quality.sanitized()
        copy.output = output.sanitized()
        copy.actions = actions.sanitized()
        copy.appearance = appearance.sanitized()
        return copy
    }
}

// MARK: - Store

/// Thread-safe holder of the current `Preferences`, persisted as JSON in UserDefaults. Safe to read from the job queue.
/// `@unchecked`: the state is behind a lock and `UserDefaults` is documented as thread-safe.
final class PreferencesStore: @unchecked Sendable {
    /// A test run hosts this app under its own bundle id – it gets separate storage, so it never touches the
    /// settings of the person running it.
    static let shared = PreferencesStore(defaults: isRunningTests ? UserDefaults(suiteName: testSuiteName) ?? .standard : .standard)
    static let testSuiteName = "app.shiftwheel.Shiftwheel.tests"

    private static var isRunningTests: Bool {
        let environment = ProcessInfo.processInfo.environment
        return environment["XCTestConfigurationFilePath"] != nil || environment["XCTestBundlePath"] != nil
    }

    static let storageKey = "preferences"

    private let defaults: UserDefaults
    private let state: OSAllocatedUnfairLock<Preferences>

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        state = OSAllocatedUnfairLock(initialState: Self.load(from: defaults))
    }

    var current: Preferences { state.withLock { $0 } }

    /// Applies `change`, clamps the result, remembers it and writes it to disk.
    @discardableResult
    func update(_ change: (inout Preferences) -> Void) -> Preferences {
        let updated = state.withLockUnchecked { preferences -> Preferences in
            var copy = preferences
            change(&copy)
            preferences = copy.sanitized()
            return preferences
        }
        Self.save(updated, to: defaults)
        return updated
    }

    func replace(with preferences: Preferences) {
        update { $0 = preferences }
    }

    func resetAll() {
        replace(with: Preferences())
    }

    // MARK: Encoding

    static func load(from defaults: UserDefaults) -> Preferences {
        guard let data = defaults.data(forKey: storageKey) else { return Preferences() }
        return decode(data)
    }

    /// Reads stored data. Anything unreadable, or written by a newer version, gives the defaults.
    static func decode(_ data: Data) -> Preferences {
        let decoded: Preferences
        do {
            decoded = try JSONDecoder().decode(Preferences.self, from: data)
        } catch {
            Log.app.error("Stored preferences are unreadable, using defaults: \(error.localizedDescription, privacy: .public)")
            return Preferences()
        }
        guard decoded.version <= Preferences.currentVersion else {
            Log.app.error("Stored preferences are from a newer version (\(decoded.version)), using defaults")
            return Preferences()
        }
        return migrate(decoded).sanitized()
    }

    /// Brings older shapes up to `currentVersion`. Version 0 is data from before the version field existed;
    /// its fields are a subset of version 1, so there is nothing to convert yet – new steps go into the switch.
    static func migrate(_ preferences: Preferences) -> Preferences {
        var result = preferences
        while result.version < Preferences.currentVersion {
            switch result.version {
            default: result.version += 1
            }
        }
        return result
    }

    static func encode(_ preferences: Preferences) -> Data? {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            return try encoder.encode(preferences)
        } catch {
            Log.app.error("Could not encode preferences: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private static func save(_ preferences: Preferences, to defaults: UserDefaults) {
        guard let data = encode(preferences) else { return }
        defaults.set(data, forKey: storageKey)
    }
}
