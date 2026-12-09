import Foundation
import Observation

enum ExternalTool: String, CaseIterable, Identifiable, Sendable {
    case ffmpeg
    case ffprobe
    case cwebp
    case exiftool
    case pandoc
    case avifenc

    var id: String { rawValue }
    var executableName: String { rawValue }

    /// Homebrew formula that provides the executable.
    var brewFormula: String {
        switch self {
        case .ffmpeg, .ffprobe: "ffmpeg"
        case .cwebp: "webp"
        case .exiftool: "exiftool"
        case .pandoc: "pandoc"
        case .avifenc: "libavif"
        }
    }

    var purpose: String {
        switch self {
        case .ffmpeg: "Převod videa a zvuku"
        case .ffprobe: "Čtení informací o videu a zvuku"
        case .cwebp: "Rychlý a kvalitní WebP"
        case .exiftool: "Metadata (zobrazení a mazání)"
        case .pandoc: "Převod dokumentů (DOCX, EPUB, Markdown…)"
        case .avifenc: "Export do AVIF"
        }
    }

    var isRequired: Bool {
        switch self {
        case .ffmpeg, .ffprobe, .cwebp: true
        case .exiftool, .pandoc, .avifenc: false
        }
    }
}

/// Finds external command-line tools. Pure value type so it can be used from any isolation domain.
struct ToolLocator: Sendable {
    static let defaultSearchDirectories: [URL] = [
        "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin",
    ].map { URL(fileURLWithPath: $0, isDirectory: true) }

    var searchDirectories: [URL] = ToolLocator.defaultSearchDirectories
    /// User-configured explicit paths; used when they point to an executable file.
    var overrides: [ExternalTool: URL] = [:]

    func locate(_ tool: ExternalTool) -> URL? {
        if let override = overrides[tool], Self.isExecutableFile(override) {
            return override
        }
        return locate(executableNamed: tool.executableName)
    }

    func locate(executableNamed name: String) -> URL? {
        guard !name.isEmpty, !name.contains("/") else { return nil }
        for directory in searchDirectories {
            let candidate = directory.appendingPathComponent(name, isDirectory: false)
            if Self.isExecutableFile(candidate) {
                return candidate
            }
        }
        return nil
    }

    static func isExecutableFile(_ url: URL) -> Bool {
        let path = url.path(percentEncoded: false)
        var isDirectory: ObjCBool = false
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: path, isDirectory: &isDirectory), !isDirectory.boolValue else {
            return false
        }
        return fileManager.isExecutableFile(atPath: path)
    }
}

/// Observable snapshot of tool availability for the UI.
@MainActor
@Observable
final class ToolLocatorModel {
    private(set) var locations: [ExternalTool: URL] = [:]
    @ObservationIgnored private let locator: ToolLocator

    init(locator: ToolLocator = ToolLocator()) {
        self.locator = locator
        refresh()
    }

    func refresh() {
        var found: [ExternalTool: URL] = [:]
        for tool in ExternalTool.allCases {
            if let url = locator.locate(tool) {
                found[tool] = url
            }
        }
        locations = found
        Log.tools.info("Located \(found.count) of \(ExternalTool.allCases.count) external tools")
    }

    func url(for tool: ExternalTool) -> URL? {
        locations[tool]
    }
}
