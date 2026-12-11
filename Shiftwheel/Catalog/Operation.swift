import Foundation
import ImageIO

/// The three wheel pages. Raw values are persisted (`lastUsedPage`) – never renumber them.
enum PageKind: Int, CaseIterable, Sendable {
    case convert = 0
    case tools = 1
    case actions = 2

    var title: String {
        switch self {
        case .convert: "Převést"
        case .tools: "Nástroje"
        case .actions: "Akce"
        }
    }
}

/// What the machine can do right now: which external tools exist and which formats ImageIO can write.
struct ToolAvailability: Sendable, Equatable {
    var tools: Set<ExternalTool>
    var imageIOWritableTypes: Set<String>

    init(tools: Set<ExternalTool>, imageIOWritableTypes: Set<String> = ImageFormat.imageIOWritableTypeIdentifiers) {
        self.tools = tools
        self.imageIOWritableTypes = imageIOWritableTypes
    }

    static func current(locator: ToolLocator = ToolLocator()) -> ToolAvailability {
        ToolAvailability(tools: Set(ExternalTool.allCases.filter { locator.locate($0) != nil }))
    }

    func has(_ tool: ExternalTool) -> Bool { tools.contains(tool) }

    func imageIOCanWrite(_ format: ImageFormat) -> Bool {
        format.utType.map { imageIOWritableTypes.contains($0.identifier) } ?? false
    }
}

/// How an operation presents itself for a given selection.
enum OperationOffer: Equatable, Sendable {
    /// Not shown at all.
    case unavailable
    case enabled
    /// Shown greyed out with a hint (e.g. a missing tool).
    case disabled(hint: String)
}

/// One thing the wheel can do with files. Implementations live next to the engine they use.
protocol Operation: Sendable {
    var id: String { get }
    var page: PageKind { get }
    /// Text on the petal.
    var label: String { get }
    var symbol: String? { get }
    /// Text in the centre while the petal is highlighted.
    var hint: String { get }
    /// Title in the progress HUD.
    var progressTitle: String { get }
    /// True when all files go into one job (e.g. „→ jedno PDF“); otherwise one job per file.
    var isCombining: Bool { get }
    /// False when the results go somewhere else than next to the originals (copy / move).
    var savesNextToOriginals: Bool { get }

    func offer(for kinds: [FileKind], availability: ToolAvailability) -> OperationOffer
    /// Does the work. Must be cancellable (check `Task.isCancelled` / use `ProcessRunner`) and returns the created files.
    func perform(inputs: [URL], context: JobContext) async throws -> [URL]
}

extension Operation {
    var isCombining: Bool { false }
    var savesNextToOriginals: Bool { true }
    var symbol: String? { nil }
}
