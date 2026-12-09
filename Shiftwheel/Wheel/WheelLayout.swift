import CoreGraphics
import Foundation

/// Pure geometry of the radial wheel. Segment 0 is centred at 12 o'clock and indices grow clockwise.
/// Offsets are measured from the wheel centre in a y-down coordinate space (SwiftUI / flipped views).
struct WheelLayout: Sendable, Equatable {
    var segmentCount: Int
    var innerRadius: CGFloat
    var outerRadius: CGFloat
    var discRadius: CGFloat
    var gap: CGFloat
    var cornerRadius: CGFloat
    /// Pointer farther than this from the centre selects nothing (drop = cancel).
    var hitOuterRadius: CGFloat

    static let baseDiameter: CGFloat = 260

    static func standard(segmentCount: Int, scale: CGFloat = 1) -> WheelLayout {
        let discRadius = baseDiameter / 2 * scale
        return WheelLayout(
            segmentCount: segmentCount,
            innerRadius: 50 * scale,
            outerRadius: 120 * scale,
            discRadius: discRadius,
            gap: 4 * scale,
            cornerRadius: 10 * scale,
            hitOuterRadius: discRadius + 10 * scale
        )
    }

    var stepDegrees: Double {
        segmentCount > 0 ? 360 / Double(segmentCount) : 0
    }

    var labelRadius: CGFloat {
        (innerRadius + outerRadius) / 2
    }

    func centerDegrees(of index: Int) -> Double {
        -90 + Double(index) * stepDegrees
    }

    func degreesRange(of index: Int) -> ClosedRange<Double> {
        let center = centerDegrees(of: index)
        return (center - stepDegrees / 2)...(center + stepDegrees / 2)
    }

    func labelOffset(of index: Int) -> CGVector {
        let radians = centerDegrees(of: index) * .pi / 180
        return CGVector(dx: cos(radians) * labelRadius, dy: sin(radians) * labelRadius)
    }

    /// Segment under the pointer, or nil inside the centre dead zone / outside the disc.
    func segmentIndex(at offset: CGVector) -> Int? {
        guard segmentCount > 0 else { return nil }
        let distance = hypot(offset.dx, offset.dy)
        guard distance >= innerRadius, distance <= hitOuterRadius else { return nil }

        let degrees = atan2(offset.dy, offset.dx) * 180 / .pi
        var relative = (degrees + 90 + stepDegrees / 2).truncatingRemainder(dividingBy: 360)
        if relative < 0 { relative += 360 }
        return min(Int(relative / stepDegrees), segmentCount - 1)
    }
}
