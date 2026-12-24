import AppKit

/// Detects file drags anywhere in the system: global mouse monitors plus the drag pasteboard's change count.
/// Window drags (pasteboard unchanged) and text / web drags (no existing files) are ignored.
@MainActor
final class DragMonitor {
    var onFileDragBegan: (@MainActor ([URL]) -> Void)?
    var onDragEnded: (@MainActor () -> Void)?
    /// Called for every mouse move and a few times a second while a file is being dragged, so the wheel can follow
    /// the pointer and the Shift key without depending on anything else being delivered.
    var onFileDragTick: (@MainActor () -> Void)?

    private enum Phase {
        case idle
        case pressed
        case ignoredDrag
        case fileDrag
    }

    private static let pasteboardCheckInterval: TimeInterval = 0.02
    private static let releasePollInterval: Duration = .milliseconds(30)
    /// A mouse-down handled later than this may already be looking at the pasteboard of the drag it started.
    private static let lateEventThreshold: TimeInterval = 0.05
    /// How long a drag without files is looked at again: sources fill the pasteboard in several steps.
    private static let contentGracePeriod: TimeInterval = 0.6

    private let pasteboard: NSPasteboard
    private var monitor: Any?
    private var phase: Phase = .idle
    private var baselineChangeCount: Int
    private var lastPasteboardCheck: TimeInterval = 0
    private var firstUnclearCheck: TimeInterval?
    private var releasePoll: Task<Void, Never>?

    init(pasteboard: NSPasteboard = NSPasteboard(name: .drag)) {
        self.pasteboard = pasteboard
        baselineChangeCount = pasteboard.changeCount
    }

    var isRunning: Bool { monitor != nil }

    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
        ) { [weak self] event in
            let type = event.type
            let timestamp = event.timestamp
            MainActor.assumeIsolated {
                self?.handle(type, timestamp: timestamp)
            }
        }
        if monitor == nil {
            Log.drag.error("Drag monitor could not start")
        } else {
            Log.drag.notice("Drag monitor started")
        }
    }

    func stop() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
        finishDrag()
        Log.drag.notice("Drag monitor stopped")
    }

    /// `now` is when the event is handled, `timestamp` when it happened (both system uptime).
    func handle(
        _ type: NSEvent.EventType, timestamp: TimeInterval, now: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) {
        switch type {
        case .leftMouseDown:
            finishDrag(updatesBaseline: false)
            phase = .pressed
            // Handled in time, whatever is on the pasteboard is older than this press. Handled late (the app was
            // busy), it may belong to this very drag – then keep the count known from before.
            if now - timestamp < Self.lateEventThreshold {
                baselineChangeCount = pasteboard.changeCount
            }
        case .leftMouseDragged:
            if phase == .fileDrag {
                onFileDragTick?()
            } else {
                detectDragContent(timestamp: timestamp)
            }
        case .leftMouseUp:
            finishDrag(updatesBaseline: true)
        default:
            break
        }
    }

    private func detectDragContent(timestamp: TimeInterval) {
        // .idle covers a missed mouse-down (e.g. pressed inside our own app); the baseline is then from the last release.
        guard phase == .pressed || phase == .idle else { return }
        guard timestamp - lastPasteboardCheck >= Self.pasteboardCheckInterval else { return }
        lastPasteboardCheck = timestamp

        let changeCount = pasteboard.changeCount
        guard changeCount != baselineChangeCount else { return }

        switch DragPasteboardClassifier.classify(pasteboard) {
        case .files(let urls):
            phase = .fileDrag
            Log.drag.notice("File drag began with \(urls.count) item(s)")
            startReleasePoll()
            onFileDragBegan?(urls)
        case .other, .nothing:
            // The source may still be writing: look again for a moment before giving this drag up.
            let first = firstUnclearCheck ?? timestamp
            firstUnclearCheck = first
            if timestamp - first > Self.contentGracePeriod {
                phase = .ignoredDrag
                Log.drag.debug("Ignoring non-file drag")
            }
        }
    }

    /// Ends the current drag. Safe to call repeatedly.
    private func finishDrag(updatesBaseline: Bool = true) {
        let wasFileDrag = phase == .fileDrag
        phase = .idle
        firstUnclearCheck = nil
        releasePoll?.cancel()
        releasePoll = nil
        if updatesBaseline {
            baselineChangeCount = pasteboard.changeCount
        }
        if wasFileDrag {
            onDragEnded?()
        }
    }

    /// Safety net: a drag can end without a global mouse-up reaching us (e.g. cancelled by the source app).
    private func startReleasePoll() {
        releasePoll?.cancel()
        releasePoll = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.releasePollInterval)
                guard let self, !Task.isCancelled else { return }
                if NSEvent.pressedMouseButtons & 1 == 0 {
                    self.finishDrag()
                    return
                }
                self.onFileDragTick?()
            }
        }
    }
}

/// Turns Shift readings from two sources – key events and polling during a drag – into presses and releases.
/// If one source misses a change the other one supplies it, so a lost event never blocks the next press.
struct ShiftLatch: Equatable, Sendable {
    enum Change: Equatable, Sendable { case pressed, released }

    private(set) var isDown = false
    private var pendingRelease = false

    /// A key event: always right.
    mutating func update(isDown newValue: Bool) -> Change? {
        pendingRelease = false
        guard newValue != isDown else { return nil }
        isDown = newValue
        return newValue ? .pressed : .released
    }

    /// A polled state. It can lag behind the key event by a moment, so a release counts only when read twice.
    mutating func poll(isDown newValue: Bool) -> Change? {
        if !newValue, isDown, !pendingRelease {
            pendingRelease = true
            return nil
        }
        return update(isDown: newValue)
    }
}
