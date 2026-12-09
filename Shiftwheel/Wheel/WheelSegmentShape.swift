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
