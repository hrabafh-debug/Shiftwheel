import AppKit
import CoreGraphics
import Foundation

struct AnnotationColor: Sendable, Equatable {
    var red: Double
    var green: Double
    var blue: Double

    static let red = AnnotationColor(red: 0.93, green: 0.2, blue: 0.2)
    static let orange = AnnotationColor(red: 0.96, green: 0.54, blue: 0.23)
    static let yellow = AnnotationColor(red: 1, green: 0.84, blue: 0.1)
    static let green = AnnotationColor(red: 0.2, green: 0.78, blue: 0.4)
    static let blue = AnnotationColor(red: 0.2, green: 0.5, blue: 0.95)
    static let black = AnnotationColor(red: 0, green: 0, blue: 0)
    static let white = AnnotationColor(red: 1, green: 1, blue: 1)

    static let palette: [AnnotationColor] = [.red, .orange, .yellow, .green, .blue, .white]

    var cgColor: CGColor { CGColor(srgbRed: red, green: green, blue: blue, alpha: 1) }
}

enum AnnotationKind: Sendable, Equatable {
    /// Solid black box; the pixels below are gone from the saved image.
    case redact
    case rectangle
    case arrow
    case text(String)
}

/// One mark on an image. Coordinates are normalised (0…1, origin top-left), so the same marks render at any resolution.
struct Annotation: Identifiable, Sendable, Equatable {
    let id: UUID
    var kind: AnnotationKind
    var start: CGPoint
    var end: CGPoint
    var color: AnnotationColor

    init(id: UUID = UUID(), kind: AnnotationKind, start: CGPoint, end: CGPoint, color: AnnotationColor = .red) {
        self.id = id
        self.kind = kind
        self.start = start
        self.end = end
        self.color = color
    }

    /// The box spanned by `start` and `end`, whatever the drag direction.
    var normalizedRect: CGRect {
        CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))
    }

    /// Too small to be a deliberate mark (a click without a drag).
    var isEmpty: Bool {
        switch kind {
        case .text(let string): string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .redact, .rectangle: normalizedRect.width < 0.004 || normalizedRect.height < 0.004
        case .arrow: hypot(end.x - start.x, end.y - start.y) < 0.01
        }
    }
}

/// Draws annotations into the pixels of an image. A redaction is painted over the bitmap, so nothing of what was
/// below is left in the saved file.
enum AnnotationRenderer {
    /// Stroke width: 0.6 % of the shorter side, at least 3 px.
    static func lineWidth(forImageSize size: CGSize) -> CGFloat {
        max(min(size.width, size.height) * 0.006, 3)
    }

    /// Text height: 4.5 % of the shorter side, at least 14 px.
    static func fontSize(forImageSize size: CGSize) -> CGFloat {
        max(min(size.width, size.height) * 0.045, 14)
    }

    static func render(_ image: CGImage, annotations: [Annotation]) throws -> CGImage {
        let width = image.width, height = image.height
        guard let context = ImageEngine.makeContext(width: width, height: height, space: image.colorSpace, alpha: .premultipliedLast) else {
            throw JobError.cannotEncode("bitmap")
        }
        let size = CGSize(width: width, height: height)
        context.draw(image, in: CGRect(origin: .zero, size: size))
        // From here on y points down, like the normalised coordinates of the annotations.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        for annotation in annotations where !annotation.isEmpty {
            draw(annotation, in: context, size: size)
        }
        guard let result = context.makeImage() else { throw JobError.cannotEncode("bitmap") }
        return result
    }

    private static func draw(_ annotation: Annotation, in context: CGContext, size: CGSize) {
        let lineWidth = lineWidth(forImageSize: size)
        let start = CGPoint(x: annotation.start.x * size.width, y: annotation.start.y * size.height)
        let end = CGPoint(x: annotation.end.x * size.width, y: annotation.end.y * size.height)
        let box = CGRect(
            x: annotation.normalizedRect.minX * size.width, y: annotation.normalizedRect.minY * size.height,
            width: annotation.normalizedRect.width * size.width, height: annotation.normalizedRect.height * size.height
        )
        context.saveGState()
        defer { context.restoreGState() }
        switch annotation.kind {
        case .redact:
            context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
            context.fill(box.integral)
        case .rectangle:
            context.setStrokeColor(annotation.color.cgColor)
            context.setLineWidth(lineWidth)
            context.stroke(box)
        case .arrow:
            drawArrow(from: start, to: end, color: annotation.color, lineWidth: lineWidth, in: context)
        case .text(let string):
            drawText(string, at: start, color: annotation.color, fontSize: fontSize(forImageSize: size), in: context)
        }
    }

    private static func drawArrow(from start: CGPoint, to end: CGPoint, color: AnnotationColor, lineWidth: CGFloat, in context: CGContext) {
        let angle = atan2(end.y - start.y, end.x - start.x)
        let headLength = lineWidth * 5
        let spread = CGFloat.pi / 7
        context.setStrokeColor(color.cgColor)
        context.setFillColor(color.cgColor)
        context.setLineWidth(lineWidth)
        context.setLineCap(.round)
        // The shaft stops inside the head so the tip stays sharp.
        let shaftEnd = CGPoint(x: end.x - cos(angle) * headLength * 0.6, y: end.y - sin(angle) * headLength * 0.6)
        context.move(to: start)
        context.addLine(to: shaftEnd)
        context.strokePath()
        context.move(to: end)
        context.addLine(to: CGPoint(x: end.x - headLength * cos(angle - spread), y: end.y - headLength * sin(angle - spread)))
        context.addLine(to: CGPoint(x: end.x - headLength * cos(angle + spread), y: end.y - headLength * sin(angle + spread)))
        context.closePath()
        context.fillPath()
    }

    private static func drawText(_ string: String, at point: CGPoint, color: AnnotationColor, fontSize: CGFloat, in context: CGContext) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .bold),
            .foregroundColor: NSColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1),
            // A negative stroke width fills and outlines, so the text stays readable on any background.
            .strokeColor: NSColor.black.withAlphaComponent(0.55),
            .strokeWidth: -3,
        ]
        let graphics = NSGraphicsContext(cgContext: context, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        NSAttributedString(string: string, attributes: attributes).draw(at: point)
        NSGraphicsContext.restoreGraphicsState()
    }
}
