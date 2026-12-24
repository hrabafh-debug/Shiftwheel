import AppKit
import SwiftUI

/// Receives drag events from the wheel panel. Points are in the panel's content view coordinates (y up).
@MainActor
protocol WheelDropDelegate: AnyObject {
    /// Returns true when the point is over a segment (the drop would run an action).
    func wheelDragMoved(to point: CGPoint) -> Bool
    func wheelDragExited()
    func wheelPerformDrop(at point: CGPoint, urls: [URL]) -> Bool
    func wheelDragEnded()
}

/// Transparent, non-activating panel hosting the wheel. Never becomes key, so the app under it keeps focus.
final class WheelPanel: NSPanel {
    private let dropView: WheelDropView

    init(model: WheelModel, dropDelegate: any WheelDropDelegate) {
        let initialSize = WheelPanelGeometry(scale: 1).size
        let rect = NSRect(origin: .zero, size: initialSize)
        dropView = WheelDropView(frame: rect)
        super.init(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)

        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isFloatingPanel = true
        hidesOnDeactivate = false
        // Hiding the app (⌘H in the settings) must not take the wheel with it.
        canHide = false
        becomesKeyOnlyIfNeeded = true
        isReleasedWhenClosed = false
        isMovable = false
        animationBehavior = .none
        ignoresMouseEvents = true

        let container = NSView(frame: rect)
        let hostingView = NSHostingView(rootView: WheelView(model: model))
        hostingView.sizingOptions = []
        hostingView.frame = container.bounds
        hostingView.autoresizingMask = [.width, .height]
        // The drop view sits on top so it – not the hosting view – is the drag destination.
        dropView.autoresizingMask = [.width, .height]
        dropView.dropDelegate = dropDelegate
        container.addSubview(hostingView)
        container.addSubview(dropView)
        contentView = container
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func present(frame: CGRect) {
        setFrame(frame, display: true)
        ignoresMouseEvents = false
        orderFrontRegardless()
    }

    /// Stops accepting drags right away; the caller orders the panel out after the fade.
    func beginDismiss() {
        ignoresMouseEvents = true
    }

    /// Renders the SwiftUI content once off-screen so the first real open is instant.
    func prewarm() {
        alphaValue = 0
        setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        orderFrontRegardless()
        contentView?.layoutSubtreeIfNeeded()
        contentView?.displayIfNeeded()
        orderOut(nil)
        alphaValue = 1
    }
}

/// Transparent overlay that accepts file drags and forwards them to the delegate.
final class WheelDropView: NSView {
    weak var dropDelegate: (any WheelDropDelegate)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) {
        return nil
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        operation(for: sender)
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        operation(for: sender)
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        dropDelegate?.wheelDragExited()
    }

    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        true
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let point = convert(sender.draggingLocation, from: nil)
        let urls = DragPasteboardClassifier.fileURLs(in: sender.draggingPasteboard)
        return dropDelegate?.wheelPerformDrop(at: point, urls: urls) ?? false
    }

    override func draggingEnded(_ sender: any NSDraggingInfo) {
        dropDelegate?.wheelDragEnded()
    }

    /// Copy (green plus in Finder) so the file never moves; fall back to what the source allows.
    private func operation(for sender: any NSDraggingInfo) -> NSDragOperation {
        let point = convert(sender.draggingLocation, from: nil)
        guard dropDelegate?.wheelDragMoved(to: point) == true else { return [] }
        let allowed = sender.draggingSourceOperationMask
        for operation in [NSDragOperation.copy, .generic, .link] where allowed.contains(operation) {
            return operation
        }
        return []
    }
}
