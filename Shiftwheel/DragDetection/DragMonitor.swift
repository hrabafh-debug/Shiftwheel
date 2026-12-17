import AppKit

/// Detects file drags anywhere in the system: global mouse monitors plus the drag pasteboard's change count.
/// Window drags (pasteboard unchanged) and text / web drags (no existing files) are ignored.
@MainActor
final class DragMonitor {
    var onFileDragBegan: (@MainActor ([URL]) -> Void)?
    var onDragEnded: (@MainActor () -> Void)?

    private enum Phase {
        case idle
        case pressed
        case ignoredDrag
        case fileDrag
    }

    private static let pasteboardCheckInterval: TimeInterval = 0.02
    private static let releasePollInterval: Duration = .milliseconds(100)

    private let pasteboard = NSPasteboard(name: .drag)
    private var monitor: Any?
    private var phase: Phase = .idle
    private var baselineChangeCount: Int
    private var lastPasteboardCheck: TimeInterval = 0
    private var releasePoll: Task<Void, Never>?

    init() {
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

    private func handle(_ type: NSEvent.EventType, timestamp: TimeInterval) {
        switch type {
        case .leftMouseDown:
            finishDrag()
            phase = .pressed
            baselineChangeCount = pasteboard.changeCount
        case .leftMouseDragged:
            detectDragContent(timestamp: timestamp)
        case .leftMouseUp:
            finishDrag()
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
            Log.drag.info("File drag began with \(urls.count) item(s)")
            startReleasePoll()
            onFileDragBegan?(urls)
        case .other, .nothing:
            phase = .ignoredDrag
            Log.drag.debug("Ignoring non-file drag")
        }
    }

    /// Ends the current drag. Safe to call repeatedly.
    private func finishDrag() {
        let wasFileDrag = phase == .fileDrag
        phase = .idle
        releasePoll?.cancel()
        releasePoll = nil
        baselineChangeCount = pasteboard.changeCount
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
            }
        }
    }
}
