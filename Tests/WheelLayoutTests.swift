import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import Shiftwheel

struct WheelLayoutTests {
    private func offset(degrees: Double, radius: CGFloat) -> CGVector {
        let radians = degrees * .pi / 180
        return CGVector(dx: cos(radians) * radius, dy: sin(radians) * radius)
    }

    @Test("Segments go clockwise from 12 o'clock", arguments: [
        (0.0, -80.0, 0), (80.0, 0.0, 2), (0.0, 80.0, 4), (-80.0, 0.0, 6), (60.0, -60.0, 1), (-60.0, -60.0, 7),
    ])
    func clockwiseOrder(dx: Double, dy: Double, expected: Int) {
        let layout = WheelLayout.standard(segmentCount: 8)
        #expect(layout.segmentIndex(at: CGVector(dx: dx, dy: dy)) == expected)
    }

    @Test func centreIsDeadZone() {
        let layout = WheelLayout.standard(segmentCount: 7)
        #expect(layout.segmentIndex(at: .zero) == nil)
        #expect(layout.segmentIndex(at: CGVector(dx: 0, dy: -(layout.innerRadius - 1))) == nil)
    }

    @Test func outsideDiscSelectsNothing() {
        let layout = WheelLayout.standard(segmentCount: 6)
        #expect(layout.segmentIndex(at: CGVector(dx: 0, dy: -(layout.hitOuterRadius + 1))) == nil)
        #expect(layout.segmentIndex(at: CGVector(dx: 0, dy: -layout.hitOuterRadius)) == 0)
    }

    @Test func boundaryBetweenSegments() {
        let layout = WheelLayout.standard(segmentCount: 6)
        // Segment 0 spans -120°...-60°; segment 1 starts at -60°.
        #expect(layout.segmentIndex(at: offset(degrees: -60.5, radius: 80)) == 0)
        #expect(layout.segmentIndex(at: offset(degrees: -59.5, radius: 80)) == 1)
        // Wrap-around between the last and first segment.
        #expect(layout.segmentIndex(at: offset(degrees: -120.5, radius: 80)) == 5)
        #expect(layout.segmentIndex(at: offset(degrees: -119.5, radius: 80)) == 0)
    }

    @Test("Every segment centre maps back to its own index", arguments: 1...8)
    func centresRoundTrip(count: Int) {
        let layout = WheelLayout.standard(segmentCount: count)
        for index in 0..<count {
            let point = offset(degrees: layout.centerDegrees(of: index), radius: layout.labelRadius)
            #expect(layout.segmentIndex(at: point) == index)
        }
    }

    @Test func noSegmentsNoSelection() {
        let layout = WheelLayout.standard(segmentCount: 0)
        #expect(layout.segmentIndex(at: CGVector(dx: 0, dy: -80)) == nil)
    }

    @Test func scaleIsLinear() {
        let base = WheelLayout.standard(segmentCount: 8)
        let large = WheelLayout.standard(segmentCount: 8, scale: 1.4)
        #expect(abs(large.discRadius - base.discRadius * 1.4) < 0.001)
        #expect(abs(large.innerRadius - base.innerRadius * 1.4) < 0.001)
        #expect(base.discRadius * 2 == WheelLayout.baseDiameter)
    }

    @Test func segmentShapeCoversLabelButNotCentre() {
        let layout = WheelLayout.standard(segmentCount: 7)
        let rect = CGRect(x: 0, y: 0, width: layout.discRadius * 2, height: layout.discRadius * 2)
        let centre = CGPoint(x: rect.midX, y: rect.midY)

        for index in 0..<layout.segmentCount {
            let range = layout.degreesRange(of: index)
            let path = WheelSegmentShape(
                startDegrees: range.lowerBound, endDegrees: range.upperBound,
                innerRadius: layout.innerRadius, outerRadius: layout.outerRadius,
                gap: layout.gap, cornerRadius: layout.cornerRadius
            ).path(in: rect)
            let label = layout.labelOffset(of: index)

            #expect(!path.isEmpty)
            #expect(path.contains(CGPoint(x: centre.x + label.dx, y: centre.y + label.dy)))
            #expect(!path.contains(centre))
            // Exactly on the boundary to the next segment lies in the gap.
            let edge = offset(degrees: range.upperBound, radius: layout.labelRadius)
            #expect(!path.contains(CGPoint(x: centre.x + edge.dx, y: centre.y + edge.dy)))
        }
    }
}
