import AppKit
import Foundation
import Testing
@testable import Shiftwheel

/// Replays the event sequences of real drags against a private pasteboard.
@MainActor
@Suite(.serialized)
struct DragMonitorTests {
    private final class Rig {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("shiftwheel-test-\(UUID().uuidString)"))
        let monitor: DragMonitor
        let file: URL
        var began: [[URL]] = []
        var ended = 0
        var clock: TimeInterval = 100

        @MainActor init() throws {
            file = FileManager.default.temporaryDirectory.appendingPathComponent("drag-\(UUID().uuidString).txt")
            try Data("x".utf8).write(to: file)
            monitor = DragMonitor(pasteboard: pasteboard)
            monitor.onFileDragBegan = { [unowned self] in self.began.append($0) }
            monitor.onDragEnded = { [unowned self] in self.ended += 1 }
        }

        @MainActor func send(_ type: NSEvent.EventType, late: TimeInterval = 0) {
            clock += 0.03
            monitor.handle(type, timestamp: clock, now: clock + late)
        }

        func putFile() {
            pasteboard.clearContents()
            pasteboard.writeObjects([file as NSURL])
        }

        func cleanUp() {
            pasteboard.releaseGlobally()
            try? FileManager.default.removeItem(at: file)
        }
    }

    @Test func everyDragInARowIsDetected() throws {
        let rig = try Rig()
        defer { rig.cleanUp() }
        for round in 1...20 {
            rig.send(.leftMouseDown)
            rig.send(.leftMouseDragged)
            rig.putFile()
            rig.send(.leftMouseDragged)
            #expect(rig.began.count == round)
            rig.send(.leftMouseUp)
            #expect(rig.ended == round)
        }
    }

    /// Finder clears the pasteboard first and fills it a moment later. Looking in between used to write the whole
    /// drag off as „not a file“.
    @Test func pasteboardFilledLateIsStillAFileDrag() throws {
        let rig = try Rig()
        defer { rig.cleanUp() }
        rig.send(.leftMouseDown)
        rig.pasteboard.clearContents()
        rig.send(.leftMouseDragged)
        #expect(rig.began.isEmpty)
        rig.pasteboard.writeObjects([rig.file as NSURL])
        rig.send(.leftMouseDragged)
        #expect(rig.began.count == 1)
    }

    /// While the app is busy the mouse-down is handled only after the drag has already filled the pasteboard.
    @Test func mouseDownHandledLateDoesNotHideTheDrag() throws {
        let rig = try Rig()
        defer { rig.cleanUp() }
        rig.putFile()
        rig.send(.leftMouseDown, late: 0.4)
        rig.send(.leftMouseDragged)
        #expect(rig.began.count == 1)
    }

    /// Moving a window after some earlier drag we did not see must not count as dragging that old file.
    @Test func windowDragIsIgnored() throws {
        let rig = try Rig()
        defer { rig.cleanUp() }
        rig.putFile()
        rig.send(.leftMouseDown)
        rig.send(.leftMouseDragged)
        rig.send(.leftMouseDragged)
        #expect(rig.began.isEmpty)
    }

    @Test func textDragIsIgnored() throws {
        let rig = try Rig()
        defer { rig.cleanUp() }
        rig.send(.leftMouseDown)
        rig.pasteboard.clearContents()
        rig.pasteboard.setString("ahoj", forType: .string)
        for _ in 0..<40 { rig.send(.leftMouseDragged) }
        #expect(rig.began.isEmpty)
        rig.send(.leftMouseUp)
        #expect(rig.ended == 0)
    }
}

struct ShiftLatchTests {
    @Test func pressOpensOncePerPress() {
        var latch = ShiftLatch()
        #expect(latch.update(isDown: true) == .pressed)
        #expect(latch.update(isDown: true) == nil)
        #expect(latch.update(isDown: false) == .released)
        #expect(latch.update(isDown: true) == .pressed)
    }

    /// A single „up“ reading from polling can lag behind the key event; only a repeated one counts.
    @Test func polledReleaseNeedsConfirmation() {
        var latch = ShiftLatch()
        _ = latch.update(isDown: true)
        #expect(latch.poll(isDown: false) == nil)
        #expect(latch.poll(isDown: true) == nil)
        #expect(latch.poll(isDown: false) == nil)
        #expect(latch.poll(isDown: false) == .released)
        #expect(latch.poll(isDown: true) == .pressed)
    }

    /// The key tap missed the release (secure input, tap switched off): polling recovers, the next press works.
    @Test func missedReleaseDoesNotBlockTheNextPress() {
        var latch = ShiftLatch()
        _ = latch.update(isDown: true)
        _ = latch.poll(isDown: false)
        _ = latch.poll(isDown: false)
        #expect(latch.update(isDown: true) == .pressed)
    }
}
