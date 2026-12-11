import Foundation

/// „Akce“ → „Kopírovat do…“ / „Přesunout do…“, one job per dropped item. Created after the destination is picked.
struct TransferOperation: Operation {
    let mode: FileTransfer.Mode
    let destination: URL

    var id: String { "transfer.\(mode.rawValue)" }
    var page: PageKind { .actions }
    var label: String { mode == .copy ? "KOPÍROVAT" : "PŘESUNOUT" }
    var hint: String { mode == .copy ? "Kopírovat do…" : "Přesunout do…" }
    var progressTitle: String { mode == .copy ? "Kopíruju" : "Přesouvám" }
    var savesNextToOriginals: Bool { false }

    func offer(for kinds: [FileKind], availability: ToolAvailability) -> OperationOffer {
        kinds.isEmpty ? .unavailable : .enabled
    }

    func perform(inputs: [URL], context: JobContext) async throws -> [URL] {
        guard let input = inputs.first else { return [] }
        try await ICloud.ensureAvailable(input)
        let folder = "„\(RecentDestinations.displayName(of: destination))“"
        switch try await FileTransfer.perform(
            mode, item: input, into: destination, collision: context.output.collisionStyle
        ) {
        case .transferred(let result):
            context.reportNote("\(mode == .copy ? "Zkopírováno" : "Přesunuto") do \(folder)")
            return [result]
        case .alreadyThere:
            context.reportNote("Už je ve složce \(folder)")
            return []
        }
    }
}
