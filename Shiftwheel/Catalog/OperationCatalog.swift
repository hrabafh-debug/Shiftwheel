import Foundation

/// An operation together with how it is shown for the current selection.
struct OfferedOperation: Sendable {
    let operation: any Operation
    let offer: OperationOffer
    /// For an `OperationGroup`: the presets that apply to the selection (the petal opens them as a menu).
    var children: [OfferedOperation] = []

    var isEnabled: Bool { offer == .enabled }

    var disabledHint: String? {
        if case .disabled(let hint) = offer { hint } else { nil }
    }
}

/// Decides what is offered for which kinds of files.
enum OperationCatalog {
    static let maxSegments = 8

    /// Display order. Common formats first; whatever does not fit lands under „Další…“.
    static let all: [any Operation] = [
        ConvertImageOperation(format: .png),
        ConvertImageOperation(format: .jpeg),
        ConvertPDFToTextOperation(),
        ConvertImageOperation(format: .webp),
        ConvertImageOperation(format: .heic),
        ConvertImageOperation(format: .pdf),
        CombineImagesToPDFOperation(),
        ConvertImageOperation(format: .tiff),
        ConvertImageOperation(format: .gif),
        ConvertImageOperation(format: .bmp),
        ConvertImageOperation(format: .avif),
        ConvertImageOperation(format: .icns),
        ConvertImageOperation(format: .ico),
    ] + mediaOperations + documentOperations + archiveOperations + toolOperations

    /// Video first (MP4 … MP3), then audio; whichever kind is dragged, only the matching ones are offered.
    static let mediaOperations: [any Operation] = [
        MediaTarget.mp4, .mp4HEVC, .mov, .mkv, .webm, .gif, .mp3, .m4a, .avi,
        .wav, .flac, .ogg, .opus, .aiff,
    ].map { ConvertMediaOperation(target: $0) }

    /// Documents, spreadsheets and presentations: only the targets that fit the dragged format are offered.
    static let documentOperations: [any Operation] = [
        DocumentTarget.pdf, .docx, .txt, .html, .rtf, .md, .epub, .odt, .doc,
        .csv, .xlsx, .ods, .tsv, .png, .jpg, .pptx, .odp,
    ].map { ConvertDocumentOperation(target: $0) }

    /// Unpacking first, then packing: one item per archive, a whole selection into one archive.
    static let archiveOperations: [any Operation] = [ExtractArchiveOperation()]
        + [ArchiveTarget.zip, .tarGz, .tar, .gz].map { CreateArchiveOperation(target: $0, combine: false) }
        + [ArchiveTarget.zip, .tarGz, .tar].map { CreateArchiveOperation(target: $0, combine: true) }

    /// The offer for a selection is the intersection of what each file supports: an operation shows up only when
    /// it is applicable to every kind.
    static func offers(
        for kinds: [FileKind],
        page: PageKind,
        availability: ToolAvailability,
        operations: [any Operation] = all
    ) -> [OfferedOperation] {
        guard !kinds.isEmpty else { return [] }
        return operations.compactMap { operation in
            guard operation.page == page else { return nil }
            let offer = operation.offer(for: kinds, availability: availability)
            guard offer != .unavailable else { return nil }
            let children = (operation as? OperationGroup)?.offeredChildren(for: kinds, availability: availability) ?? []
            return OfferedOperation(operation: operation, offer: offer, children: children)
        }
    }

    /// Splits offers into petals: up to 8 in total, the last one becoming „Další…“ only when something does not fit.
    static func split(_ offers: [OfferedOperation], maxSegments: Int = maxSegments)
        -> (visible: [OfferedOperation], overflow: [OfferedOperation]) {
        guard offers.count > maxSegments else { return (offers, []) }
        let visibleCount = maxSegments - 1
        return (Array(offers.prefix(visibleCount)), Array(offers.dropFirst(visibleCount)))
    }
}
