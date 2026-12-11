import CoreGraphics
import Foundation

// Pure value types and math behind the „Nástroje“ page: presets, size / crop / speed arithmetic, page ordering.
// Nothing here touches the disk, so all of it is unit tested.

/// Quality preset of „Komprimovat“, shared by images, video, audio and PDF.
enum CompressPreset: String, CaseIterable, Sendable, Hashable {
    case small, balanced, high

    var label: String {
        switch self {
        case .small: "Malý soubor"
        case .balanced: "Vyvážená"
        case .high: "Vysoká kvalita"
        }
    }

    var jpegQuality: Double {
        switch self {
        case .small: 0.5
        case .balanced: 0.7
        case .high: 0.85
        }
    }

    var heicQuality: Double {
        switch self {
        case .small: 0.4
        case .balanced: 0.6
        case .high: 0.8
        }
    }

    var avifQuality: Double {
        switch self {
        case .small: 0.4
        case .balanced: 0.55
        case .high: 0.7
        }
    }

    var webpQuality: Int {
        switch self {
        case .small: 45
        case .balanced: 70
        case .high: 85
        }
    }

    /// H.264 constant rate factor (higher = smaller file).
    var videoCRF: Int {
        switch self {
        case .small: 32
        case .balanced: 27
        case .high: 23
        }
    }

    /// AAC / MP3 / Opus bitrate.
    var audioKbps: Int {
        switch self {
        case .small: 64
        case .balanced: 112
        case .high: 160
        }
    }

    var pdfLevel: PDFCompressionLevel {
        switch self {
        case .small: .strong
        case .balanced: .balanced
        case .high: .light
        }
    }
}

enum PDFCompressionLevel: Sendable, Hashable {
    /// Images re-encoded as JPEG.
    case light
    /// JPEG plus images shrunk for the screen.
    case balanced
    /// macOS „Reduce File Size“ filter (the strongest; may look soft).
    case strong
}

/// How much an image or video gets smaller.
enum ResizePreset: Sendable, Hashable {
    /// Percentage of both sides.
    case percent(Int)
    /// Longest side in pixels (images).
    case longSide(Int)
    /// Height in pixels (video: 1080p, 720p…).
    case videoHeight(Int)

    var label: String {
        switch self {
        case .percent(let value): "\(value) %"
        case .longSide(let value): "\(value) px"
        case .videoHeight(let value): "\(value) p"
        }
    }

    var hint: String {
        switch self {
        case .percent(let value): "Zmenšit na \(value) %"
        case .longSide(let value): "Delší strana \(value) px"
        case .videoHeight(let value): "Výška \(value) p"
        }
    }

    static let imagePresets: [ResizePreset] = [.percent(75), .percent(50), .percent(25), .longSide(3840), .longSide(1920), .longSide(1280), .longSide(800)]
    static let videoPresets: [ResizePreset] = [.videoHeight(1080), .videoHeight(720), .videoHeight(480), .videoHeight(360)]
}

enum ResizeMath {
    /// Pixel size after resizing, or nil when the preset would not make the image smaller (nothing is ever enlarged).
    static func targetSize(for size: CGSize, preset: ResizePreset) -> CGSize? {
        guard size.width >= 1, size.height >= 1 else { return nil }
        let scale: Double
        switch preset {
        case .percent(let value):
            scale = Double(value) / 100
        case .longSide(let side):
            scale = Double(side) / Double(max(size.width, size.height))
        case .videoHeight(let height):
            scale = Double(height) / Double(size.height)
        }
        guard scale > 0, scale < 1 else { return nil }
        return CGSize(width: max((size.width * scale).rounded(), 1), height: max((size.height * scale).rounded(), 1))
    }
}

/// Fixed crop ratios. A landscape preset applied to a portrait image becomes portrait („3:2“ → „2:3“).
enum CropAspect: Sendable, Hashable {
    case square
    case ratio(Int, Int)

    static let presets: [CropAspect] = [.square, .ratio(4, 3), .ratio(3, 2), .ratio(16, 9)]

    var label: String {
        switch self {
        case .square: "1:1"
        case .ratio(let width, let height): "\(width):\(height)"
        }
    }

    var hint: String {
        switch self {
        case .square: "Oříznout na čtverec (1:1)"
        case .ratio: "Oříznout na \(label)"
        }
    }

    /// width / height for a landscape image.
    var value: Double {
        switch self {
        case .square: 1
        case .ratio(let width, let height): Double(width) / Double(max(height, 1))
        }
    }

    /// The ratio that fits an image of this orientation.
    func ratio(forImageSize size: CGSize) -> Double {
        size.height > size.width && value != 1 ? 1 / value : value
    }
}

enum CropMath {
    /// Largest rectangle of `ratio` (width / height) that fits `size`, centred, in whole pixels. Origin is top-left.
    static func centeredRect(in size: CGSize, ratio: Double) -> CGRect {
        guard size.width >= 1, size.height >= 1, ratio > 0 else { return CGRect(origin: .zero, size: size) }
        var width = size.width
        var height = width / ratio
        if height > size.height {
            height = size.height
            width = height * ratio
        }
        width = min(max(width.rounded(.down), 1), size.width)
        height = min(max(height.rounded(.down), 1), size.height)
        return CGRect(
            x: ((size.width - width) / 2).rounded(.down), y: ((size.height - height) / 2).rounded(.down),
            width: width, height: height
        )
    }

    /// A normalised (0…1, origin top-left) rectangle in pixels, clamped to the image and at least 1 × 1.
    static func pixelRect(fromNormalized rect: CGRect, imageSize size: CGSize) -> CGRect {
        let x = min(max((rect.minX * size.width).rounded(), 0), size.width - 1)
        let y = min(max((rect.minY * size.height).rounded(), 0), size.height - 1)
        let width = min(max((rect.width * size.width).rounded(), 1), size.width - x)
        let height = min(max((rect.height * size.height).rounded(), 1), size.height - y)
        return CGRect(x: x, y: y, width: width, height: height)
    }
}

/// The crop rectangle of the crop editor, in image pixels (origin top-left), with the drag behaviour of its handles.
struct CropSelection: Equatable, Sendable {
    enum Handle: CaseIterable, Sendable {
        case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left

        var isCorner: Bool {
            switch self {
            case .topLeft, .topRight, .bottomRight, .bottomLeft: true
            default: false
            }
        }
    }

    static let minimumSide: CGFloat = 8

    private(set) var rect: CGRect
    let bounds: CGSize
    /// width / height when the ratio is locked.
    private(set) var lockedRatio: Double?

    init(bounds: CGSize, rect: CGRect? = nil, lockedRatio: Double? = nil) {
        self.bounds = bounds
        self.lockedRatio = lockedRatio
        self.rect = rect ?? CGRect(origin: .zero, size: bounds)
        if let lockedRatio { fit(toRatio: lockedRatio) }
    }

    /// Re-fits the current rectangle (around its centre) to a ratio, or releases the lock with nil.
    mutating func setRatio(_ ratio: Double?) {
        lockedRatio = ratio
        guard let ratio else { return }
        fit(toRatio: ratio)
    }

    private mutating func fit(toRatio ratio: Double) {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        var width = rect.width
        var height = width / ratio
        if height > rect.height {
            height = rect.height
            width = height * ratio
        }
        rect = Self.clamped(CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height), in: bounds)
    }

    mutating func move(by delta: CGSize) {
        var moved = rect.offsetBy(dx: delta.width, dy: delta.height)
        moved.origin.x = min(max(moved.origin.x, 0), bounds.width - moved.width)
        moved.origin.y = min(max(moved.origin.y, 0), bounds.height - moved.height)
        rect = moved
    }

    /// Drags `handle` to `point` (image pixels). With a locked ratio only corners keep the ratio; edges are ignored.
    mutating func drag(_ handle: Handle, to point: CGPoint) {
        let p = CGPoint(x: min(max(point.x, 0), bounds.width), y: min(max(point.y, 0), bounds.height))
        if let ratio = lockedRatio {
            guard handle.isCorner else { return }
            dragCornerLocked(handle, to: p, ratio: ratio)
            return
        }
        var minX = rect.minX, maxX = rect.maxX, minY = rect.minY, maxY = rect.maxY
        switch handle {
        case .topLeft: minX = p.x; minY = p.y
        case .top: minY = p.y
        case .topRight: maxX = p.x; minY = p.y
        case .right: maxX = p.x
        case .bottomRight: maxX = p.x; maxY = p.y
        case .bottom: maxY = p.y
        case .bottomLeft: minX = p.x; maxY = p.y
        case .left: minX = p.x
        }
        minX = min(minX, maxX - Self.minimumSide)
        minY = min(minY, maxY - Self.minimumSide)
        maxX = max(maxX, minX + Self.minimumSide)
        maxY = max(maxY, minY + Self.minimumSide)
        rect = Self.clamped(CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY), in: bounds)
    }

    private mutating func dragCornerLocked(_ handle: Handle, to p: CGPoint, ratio: Double) {
        let anchor: CGPoint
        let horizontalSign: CGFloat
        let verticalSign: CGFloat
        switch handle {
        case .topLeft: anchor = CGPoint(x: rect.maxX, y: rect.maxY); horizontalSign = -1; verticalSign = -1
        case .topRight: anchor = CGPoint(x: rect.minX, y: rect.maxY); horizontalSign = 1; verticalSign = -1
        case .bottomRight: anchor = CGPoint(x: rect.minX, y: rect.minY); horizontalSign = 1; verticalSign = 1
        default: anchor = CGPoint(x: rect.maxX, y: rect.minY); horizontalSign = -1; verticalSign = 1
        }
        // Room between the anchor and the image edge in the drag direction.
        let roomX = horizontalSign > 0 ? bounds.width - anchor.x : anchor.x
        let roomY = verticalSign > 0 ? bounds.height - anchor.y : anchor.y
        var width = max((p.x - anchor.x) * horizontalSign, Self.minimumSide)
        var height = width / ratio
        let wantedHeight = max((p.y - anchor.y) * verticalSign, Self.minimumSide)
        // Follow whichever axis the pointer moved further along.
        if wantedHeight * ratio > width {
            height = wantedHeight
            width = height * ratio
        }
        if width > roomX { width = roomX; height = width / ratio }
        if height > roomY { height = roomY; width = height * ratio }
        let x = horizontalSign > 0 ? anchor.x : anchor.x - width
        let y = verticalSign > 0 ? anchor.y : anchor.y - height
        rect = CGRect(x: x, y: y, width: width, height: height)
    }

    static func clamped(_ rect: CGRect, in bounds: CGSize) -> CGRect {
        let width = min(max(rect.width, 1), bounds.width)
        let height = min(max(rect.height, 1), bounds.height)
        return CGRect(
            x: min(max(rect.minX, 0), bounds.width - width), y: min(max(rect.minY, 0), bounds.height - height),
            width: width, height: height
        )
    }

    /// Whole-pixel rectangle for cropping.
    var pixelRect: CGRect {
        let x = rect.minX.rounded(), y = rect.minY.rounded()
        return CGRect(
            x: x, y: y,
            width: min(max(rect.width.rounded(), 1), bounds.width - x), height: min(max(rect.height.rounded(), 1), bounds.height - y)
        )
    }
}

/// Rotations and flips for images, video and PDF pages.
enum Orientation: String, CaseIterable, Sendable, Hashable {
    case clockwise, counterClockwise, upsideDown, flipHorizontal, flipVertical

    var label: String {
        switch self {
        case .clockwise: "O 90° doprava"
        case .counterClockwise: "O 90° doleva"
        case .upsideDown: "O 180°"
        case .flipHorizontal: "Zrcadlit vodorovně"
        case .flipVertical: "Zrcadlit svisle"
        }
    }

    var nameLabel: String {
        switch self {
        case .clockwise, .counterClockwise, .upsideDown: "otočeno"
        case .flipHorizontal, .flipVertical: "zrcadleno"
        }
    }

    var isFlip: Bool { self == .flipHorizontal || self == .flipVertical }

    /// Added to a PDF page's rotation; nil for flips (a PDF page cannot be mirrored losslessly).
    var pdfRotationDelta: Int? {
        switch self {
        case .clockwise: 90
        case .counterClockwise: 270
        case .upsideDown: 180
        case .flipHorizontal, .flipVertical: nil
        }
    }

    /// ffmpeg video filter.
    var ffmpegFilter: String {
        switch self {
        case .clockwise: "transpose=1"
        case .counterClockwise: "transpose=2"
        case .upsideDown: "hflip,vflip"
        case .flipHorizontal: "hflip"
        case .flipVertical: "vflip"
        }
    }
}

/// Playback speed of a video / audio file.
struct SpeedPreset: Sendable, Hashable {
    let factor: Double

    static let all: [SpeedPreset] = [0.5, 0.75, 1.5, 2, 4].map(SpeedPreset.init(factor:))

    var label: String { "\(Self.format(factor))×" }
    var hint: String { factor < 1 ? "Zpomalit na \(label)" : "Zrychlit na \(label)" }

    static func format(_ value: Double) -> String {
        let text = value == value.rounded() ? String(Int(value)) : String(value)
        return text.replacingOccurrences(of: ".", with: ",")
    }

    /// `atempo` accepts 0.5…2 only, so bigger changes are chained (4× = 2 × 2).
    static func atempoChain(for factor: Double) -> [Double] {
        guard factor > 0, factor != 1 else { return [] }
        var remaining = factor
        var chain: [Double] = []
        while remaining > 2 { chain.append(2); remaining /= 2 }
        while remaining < 0.5 { chain.append(0.5); remaining /= 0.5 }
        chain.append(remaining)
        return chain
    }
}

/// One page of the page-reorder editor: which page of the source it shows, with its extra rotation.
struct PageEntry: Sendable, Hashable, Identifiable {
    let id: Int
    /// 0-based index in the source PDF.
    let sourceIndex: Int
    var extraRotation = 0
}

/// The result of the reorder editor: pages in output order. Pure so the ordering rules can be tested.
struct PagePlan: Sendable, Equatable {
    var entries: [PageEntry]

    init(entries: [PageEntry]) {
        self.entries = entries
    }

    init(pageCount: Int) {
        entries = (0..<max(pageCount, 0)).map { PageEntry(id: $0, sourceIndex: $0) }
    }

    var isIdentity: Bool {
        entries.enumerated().allSatisfy { $0.element.sourceIndex == $0.offset && $0.element.extraRotation % 360 == 0 }
    }

    mutating func move(from source: Int, to destination: Int) {
        guard entries.indices.contains(source) else { return }
        let entry = entries.remove(at: source)
        entries.insert(entry, at: min(max(destination, 0), entries.count))
    }

    mutating func remove(at index: Int) {
        guard entries.indices.contains(index) else { return }
        entries.remove(at: index)
    }

    mutating func rotate(at index: Int, by degrees: Int) {
        guard entries.indices.contains(index) else { return }
        entries[index].extraRotation = (((entries[index].extraRotation + degrees) % 360) + 360) % 360
    }

    mutating func reverse() { entries.reverse() }

    /// „1–3, 5, 8–10“ → 0-based page indices; nil for nonsense. Pages out of range are rejected.
    static func parseRanges(_ text: String, pageCount: Int) -> [Int]? {
        var result: [Int] = []
        let parts = text.split(whereSeparator: { $0 == "," || $0 == ";" })
        guard !parts.isEmpty, pageCount > 0 else { return nil }
        for part in parts {
            let bounds = part.split(whereSeparator: { $0 == "-" || $0 == "–" }).map { Int($0.trimmingCharacters(in: .whitespaces)) }
            switch bounds.count {
            case 1:
                guard let page = bounds[0], (1...pageCount).contains(page) else { return nil }
                result.append(page - 1)
            case 2:
                guard let first = bounds[0], let last = bounds[1], first <= last, first >= 1, last <= pageCount else { return nil }
                result.append(contentsOf: (first - 1)..<last)
            default:
                return nil
            }
        }
        return result
    }
}
