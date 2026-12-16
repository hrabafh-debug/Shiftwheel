import SwiftUI

/// A rounded "petal": an annular sector with parallel-sided gaps to its neighbours and rounded corners.
/// Corners are produced by insetting the sector by `cornerRadius` and stroking it with a round join.
struct WheelSegmentShape: Shape {
    var startDegrees: Double
    var endDegrees: Double
    var innerRadius: CGFloat
    var outerRadius: CGFloat
    var gap: CGFloat
    var cornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = max(0, min(cornerRadius, (outerRadius - innerRadius) / 2 - 0.5))
        let coreInner = innerRadius + radius
        let coreOuter = outerRadius - radius
        let halfSide = gap / 2 + radius
        guard coreInner > 0, coreInner < coreOuter else { return Path() }

        func angularInset(atRadius r: CGFloat) -> Double {
            asin(min(1, Double(halfSide / r))) * 180 / .pi
        }

        let outerStart = startDegrees + angularInset(atRadius: coreOuter)
        let outerEnd = endDegrees - angularInset(atRadius: coreOuter)
        let innerStart = startDegrees + angularInset(atRadius: coreInner)
        let innerEnd = endDegrees - angularInset(atRadius: coreInner)
        guard outerStart < outerEnd, innerStart < innerEnd else { return Path() }

        var core = Path()
        core.addArc(center: center, radius: coreOuter,
                    startAngle: .degrees(outerStart), endAngle: .degrees(outerEnd), clockwise: false)
        core.addArc(center: center, radius: coreInner,
                    startAngle: .degrees(innerEnd), endAngle: .degrees(innerStart), clockwise: true)
        core.closeSubpath()

        guard radius > 0 else { return core }
        let rounding = core.strokedPath(StrokeStyle(lineWidth: radius * 2, lineJoin: .round))
        return core.union(rounding)
    }
}

/// Petal `index` of `layout` in the chosen `PetalShape`: a rounded or sharp sector, or a round bubble.
struct WheelPetalShape: Shape {
    var layout: WheelLayout
    var index: Int
    var style: PetalShape

    func path(in rect: CGRect) -> Path {
        switch style {
        case .petal, .sharp:
            let range = layout.degreesRange(of: index)
            return WheelSegmentShape(
                startDegrees: range.lowerBound,
                endDegrees: range.upperBound,
                innerRadius: layout.innerRadius,
                outerRadius: layout.outerRadius,
                gap: layout.gap,
                cornerRadius: layout.cornerRadius
            )
            .path(in: rect)
        case .bubble:
            let radius = layout.bubbleRadius
            guard radius > 0 else { return Path() }
            let offset = layout.labelOffset(of: index)
            let center = CGPoint(x: rect.midX + offset.dx, y: rect.midY + offset.dy)
            return Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        }
    }
}
