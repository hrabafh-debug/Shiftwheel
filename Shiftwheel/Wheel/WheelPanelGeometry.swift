import CoreGraphics

/// Size of the wheel panel and where it goes on screen. The disc sits at the top with the page hint below it;
/// the panel is placed so the disc centre is under the cursor, then shifted to stay inside the visible frame.
struct WheelPanelGeometry: Equatable, Sendable {
    /// Room around the disc for its shadow and the hover scale.
    static let margin: CGFloat = 26
    static let hintGap: CGFloat = 8
    static let hintHeight: CGFloat = 62
    static let bottomMargin: CGFloat = 10
    /// The page hint is not scaled; the panel must stay wide enough for it.
    static let minimumWidth: CGFloat = 250

    let scale: CGFloat

    var discDiameter: CGFloat { WheelLayout.baseDiameter * scale }

    var size: CGSize {
        CGSize(
            width: max(discDiameter + 2 * Self.margin, Self.minimumWidth),
            height: Self.margin + discDiameter + Self.hintGap + Self.hintHeight + Self.bottomMargin
        )
    }

    /// Disc centre measured from the panel's top-left corner (SwiftUI, y down).
    var discCenterFromTop: CGPoint {
        CGPoint(x: size.width / 2, y: Self.margin + discDiameter / 2)
    }

    /// Page hint centre measured from the panel's top-left corner (SwiftUI, y down).
    var hintCenterFromTop: CGPoint {
        CGPoint(x: size.width / 2, y: Self.margin + discDiameter + Self.hintGap + Self.hintHeight / 2)
    }

    /// Disc centre in AppKit view coordinates (y up).
    var discCenterInView: CGPoint {
        CGPoint(x: size.width / 2, y: size.height - discCenterFromTop.y)
    }

    /// Offset of an AppKit view point from the disc centre, in `WheelLayout`'s y-down space.
    func discOffset(ofViewPoint point: CGPoint) -> CGVector {
        let center = discCenterInView
        return CGVector(dx: point.x - center.x, dy: center.y - point.y)
    }

    /// Panel frame in screen coordinates (y up). If the panel cannot fit, it is pinned to the left and top edges.
    func frame(centeredOn cursor: CGPoint, within visibleFrame: CGRect) -> CGRect {
        let size = self.size
        let center = discCenterInView
        let x = max(visibleFrame.minX, min(cursor.x - center.x, visibleFrame.maxX - size.width))
        let y = min(visibleFrame.maxY - size.height, max(cursor.y - center.y, visibleFrame.minY))
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }
}
