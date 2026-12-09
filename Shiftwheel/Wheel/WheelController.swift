import AppKit
import SwiftUI

/// Runs the gesture: a file drag is detected → Shift opens the wheel at the cursor → Q/E switch pages →
/// dropping on a petal runs its action. Esc, a drop outside the petals or the end of the drag closes it.
@MainActor
final class WheelController {
    private let permission: AccessibilityPermission
    private let dragMonitor = DragMonitor()
    private let keyMonitor = KeyMonitor()
    private let model = WheelModel(pages: WheelCatalog.placeholderPages)
    private var panel: WheelPanel?
    private var pager: WheelPager

    /// Items of the file drag in progress (nil when no file is being dragged).
    private var draggedURLs: [URL]?
    private var dragSummary = ""
    private var openURLs: [URL] = []
    private var isOpen = false
    private var lastDragPoint: CGPoint?
    /// Bumped on every open/close so delayed work can tell whether it is stale.
    private var generation = 0

    private static let closeDuration: Duration = .milliseconds(110)
    private static let dropGracePeriod: Duration = .milliseconds(400)

    init(permission: AccessibilityPermission) {
        self.permission = permission
        pager = WheelPager(pageCount: model.pages.count)
    }

    func start() {
        let panel = WheelPanel(model: model, dropDelegate: self)
        panel.prewarm()
        self.panel = panel

        dragMonitor.onFileDragBegan = { [weak self] urls in self?.fileDragBegan(urls) }
        dragMonitor.onDragEnded = { [weak self] in self?.dragEnded() }
        dragMonitor.start()

        keyMonitor.onShiftChange = { [weak self] isDown in self?.shiftChanged(isDown) }
        keyMonitor.onWheelKey = { [weak self] key in self?.handle(key) }
        permission.onTrustChange = { [weak self] trusted in self?.updateKeyMonitor(trusted: trusted) }
        updateKeyMonitor(trusted: permission.isTrusted)
    }

    private func updateKeyMonitor(trusted: Bool) {
        if trusted {
            keyMonitor.start()
        } else {
            close(reason: "accessibility revoked")
            keyMonitor.stop()
        }
    }

    // MARK: - Gesture

    private func fileDragBegan(_ urls: [URL]) {
        draggedURLs = urls
        dragSummary = DragSummary.text(for: urls)
        if !keyMonitor.isRunning, permission.isTrusted {
            keyMonitor.start()
        }
        // Shift may already be held when the drag starts.
        if keyMonitor.isShiftDown || NSEvent.modifierFlags.contains(.shift) {
            open()
        }
    }

    private func dragEnded() {
        draggedURLs = nil
        guard isOpen, let panel else { return }
        guard panel.frame.contains(NSEvent.mouseLocation) else {
            close(reason: "drag ended outside the wheel")
            return
        }
        // Released over the wheel: the drop callbacks may still be on their way – give them a moment.
        let expected = generation
        Task { [weak self] in
            try? await Task.sleep(for: Self.dropGracePeriod)
            guard let self, self.isOpen, self.generation == expected else { return }
            self.close(reason: "no drop arrived")
        }
    }

    private func shiftChanged(_ isDown: Bool) {
        if isDown {
            if draggedURLs != nil { open() }
        } else if isOpen, !UserDefaults.standard.bool(forKey: SettingsKey.keepWheelOnShiftRelease.rawValue) {
            close(reason: "Shift released")
        }
    }

    private func handle(_ key: WheelKey) {
        guard isOpen else { return }
        switch key {
        case .previousPage: switchPage { $0.previous() }
        case .nextPage: switchPage { $0.next() }
        case .cancel: close(reason: "Esc")
        }
    }

    // MARK: - Open / close

    private func open() {
        guard !isOpen, let urls = draggedURLs, let panel, keyMonitor.isRunning else { return }
        isOpen = true
        generation += 1
        openURLs = urls
        lastDragPoint = nil
        keyMonitor.isWheelOpen = true

        let scale = Self.wheelScale
        let defaults = UserDefaults.standard
        let setting = defaults.string(forKey: SettingsKey.openingPage.rawValue).flatMap(OpeningPage.init) ?? .convert
        let lastUsed = defaults.object(forKey: SettingsKey.lastUsedPage.rawValue) as? Int
        pager = WheelPager(
            pageCount: model.pages.count,
            index: WheelPager.openingIndex(for: setting, lastUsed: lastUsed, pageCount: model.pages.count)
        )

        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) {
            model.scale = scale
            model.pageDirection = 1
            model.pageIndex = pager.index
            model.highlightedIndex = nil
            model.summary = dragSummary
        }

        let cursor = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(cursor, $0.frame, false) } ?? NSScreen.main
        let visibleFrame = screen?.visibleFrame ?? CGRect(origin: .zero, size: WheelPanelGeometry(scale: scale).size)
        panel.present(frame: WheelPanelGeometry(scale: scale).frame(centeredOn: cursor, within: visibleFrame))

        withAnimation(Self.reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.25, bounce: 0.2)) {
            model.isPresented = true
        }
        Log.wheel.debug("Wheel opened on page \(self.pager.index)")
    }

    private func close(reason: String) {
        guard isOpen else { return }
        isOpen = false
        generation += 1
        lastDragPoint = nil
        keyMonitor.isWheelOpen = false
        panel?.beginDismiss()

        withAnimation(.easeOut(duration: 0.1)) {
            model.isPresented = false
            model.highlightedIndex = nil
        }
        let expected = generation
        Task { [weak self] in
            try? await Task.sleep(for: Self.closeDuration)
            guard let self, self.generation == expected else { return }
            self.panel?.orderOut(nil)
        }
        Log.wheel.debug("Wheel closed: \(reason, privacy: .public)")
    }

    private func switchPage(_ step: (inout WheelPager) -> Void) {
        step(&pager)
        let highlight = lastDragPoint.flatMap { segmentIndex(at: $0, pageIndex: pager.index) }
        withAnimation(Self.reduceMotion ? .easeInOut(duration: 0.18) : .spring(duration: 0.34, bounce: 0.22)) {
            model.pageDirection = pager.lastStep
            model.pageIndex = pager.index
            model.highlightedIndex = highlight
        }
        Haptics.perform(.generic)
    }

    // MARK: - Helpers

    private func segmentIndex(at point: CGPoint, pageIndex: Int) -> Int? {
        guard model.pages.indices.contains(pageIndex) else { return nil }
        let count = model.pages[pageIndex].segments.count
        let offset = WheelPanelGeometry(scale: model.scale).discOffset(ofViewPoint: point)
        return WheelLayout.standard(segmentCount: count, scale: model.scale).segmentIndex(at: offset)
    }

    private func run(_ segment: WheelSegment, urls: [URL]) -> Bool {
        switch segment.action {
        case .copyPath:
            let copied = CopyPathAction.perform(urls: urls)
            if copied {
                Haptics.perform(.levelChange)
            }
            Log.wheel.info("Copy path for \(urls.count) item(s): \(copied)")
            return copied
        case .placeholder:
            // Rejecting the drop makes the file icon slide back – nothing happened yet.
            Log.wheel.info("Action \(segment.item.label, privacy: .public) is not implemented yet")
            return false
        }
    }

    private static var wheelScale: CGFloat {
        let range = AppSettings.wheelScaleRange
        let stored = UserDefaults.standard.double(forKey: SettingsKey.wheelScale.rawValue)
        return CGFloat(min(max(stored, range.lowerBound), range.upperBound))
    }

    private static var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
}

extension WheelController: WheelDropDelegate {
    func wheelDragMoved(to point: CGPoint) -> Bool {
        guard isOpen else { return false }
        lastDragPoint = point
        let index = segmentIndex(at: point, pageIndex: pager.index)
        if index != model.highlightedIndex {
            model.highlightedIndex = index
            if index != nil {
                Haptics.perform(.alignment)
            }
        }
        return index != nil
    }

    func wheelDragExited() {
        lastDragPoint = nil
        if model.highlightedIndex != nil {
            model.highlightedIndex = nil
        }
    }

    func wheelPerformDrop(at point: CGPoint, urls: [URL]) -> Bool {
        guard isOpen else { return false }
        defer { close(reason: "drop") }
        guard let index = segmentIndex(at: point, pageIndex: pager.index),
              model.currentPage.segments.indices.contains(index) else { return false }
        UserDefaults.standard.set(pager.index, forKey: SettingsKey.lastUsedPage.rawValue)
        return run(model.currentPage.segments[index], urls: urls.isEmpty ? openURLs : urls)
    }

    func wheelDragEnded() {
        close(reason: "drag session ended")
    }
}
