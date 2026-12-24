import AppKit
import SwiftUI

/// Runs the gesture: a file drag is detected → Shift opens the wheel at the cursor → Q/E switch pages →
/// dropping on a petal runs its action. Esc, a drop outside the petals or the end of the drag closes it.
@MainActor
final class WheelController {
    private let permission: AccessibilityPermission
    private let jobCenter: JobCenter
    private let status: MonitorStatus
    private let fileActions: FileActionRunner
    private let dragMonitor = DragMonitor()
    private let keyMonitor = KeyMonitor()
    private let model = WheelModel(pages: WheelCatalog.placeholderPages)
    private var panel: WheelPanel?
    private var pager: WheelPager

    /// Items of the file drag in progress (nil when no file is being dragged).
    private var draggedURLs: [URL]?
    private var shift = ShiftLatch()
    private var dragSummary = ""
    private var openURLs: [URL] = []
    private var isOpen = false
    private var lastDragPoint: CGPoint?
    /// Bumped on every open/close so delayed work can tell whether it is stale.
    private var generation = 0

    private static let closeDuration: Duration = .milliseconds(110)
    private static let dropGracePeriod: Duration = .milliseconds(400)
    /// How often the watchdog checks that the key tap and the drag monitor still work.
    private static let watchdogInterval: Duration = .seconds(3)
    /// After wake / session switch the system needs a moment before a new tap works reliably.
    private static let wakeRestartDelay: Duration = .seconds(1)

    private var watchdog: Task<Void, Never>?

    init(permission: AccessibilityPermission, jobCenter: JobCenter, status: MonitorStatus) {
        self.permission = permission
        self.jobCenter = jobCenter
        self.status = status
        fileActions = FileActionRunner(jobCenter: jobCenter)
        pager = WheelPager(pageCount: model.pages.count)
    }

    func start() {
        let panel = WheelPanel(model: model, dropDelegate: self)
        panel.prewarm()
        self.panel = panel

        dragMonitor.onFileDragBegan = { [weak self] urls in self?.fileDragBegan(urls) }
        dragMonitor.onDragEnded = { [weak self] in self?.dragEnded() }
        dragMonitor.onFileDragTick = { [weak self] in self?.dragTick() }
        dragMonitor.start()

        keyMonitor.onShiftChange = { [weak self] isDown in self?.shiftChanged(isDown) }
        keyMonitor.onWheelKey = { [weak self] key in self?.handle(key) }
        permission.onTrustChange = { [weak self] trusted in self?.updateKeyMonitor(trusted: trusted) }
        updateKeyMonitor(trusted: permission.isTrusted)
        observeSystemChanges()
        status.restart = { [weak self] in self?.restartMonitors(reason: "menu „Restartovat sledování“") }
        startWatchdog()
        refreshStatus()
    }

    // MARK: - Watchdog

    /// Every few seconds: if the key tap was switched off or died, or the drag monitor is gone, bring them back.
    /// The menu bar shows the result (✓ active / ⚠ reason).
    private func startWatchdog() {
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.watchdogInterval)
                guard let self, !Task.isCancelled else { return }
                self.checkMonitors()
            }
        }
    }

    private func checkMonitors() {
        permission.refresh()
        // Never rebuild the tap under an open wheel – it would drop the Shift / Q / E state mid-gesture.
        guard !isOpen, permission.isTrusted else {
            refreshStatus()
            return
        }
        let before = keyMonitor.health
        if before != .healthy {
            let after = keyMonitor.repair()
            Log.keys.notice("Watchdog: key tap was \(String(describing: before), privacy: .public), now \(String(describing: after), privacy: .public)")
        }
        if !dragMonitor.isRunning {
            dragMonitor.start()
            Log.drag.notice("Watchdog: drag monitor restarted")
        }
        refreshStatus()
    }

    /// Stops and recreates both monitors (menu item, wake from sleep, session switch).
    func restartMonitors(reason: String) {
        Log.app.notice("Restarting gesture monitoring: \(reason, privacy: .public)")
        close(reason: "monitors restarting")
        dragMonitor.stop()
        dragMonitor.start()
        keyMonitor.stop()
        permission.refresh()
        if permission.isTrusted {
            keyMonitor.start()
        }
        refreshStatus()
    }

    private func refreshStatus() {
        status.update(MonitorState.evaluate(
            trusted: permission.isTrusted, keyTap: keyMonitor.health, dragMonitorRunning: dragMonitor.isRunning
        ))
    }

    /// A display being plugged in / out or the Mac going to sleep invalidates the wheel's position – close it.
    private func observeSystemChanges() {
        let close: @Sendable (Notification) -> Void = { [weak self] note in
            let reason = note.name.rawValue
            Task { @MainActor in self?.close(reason: reason) }
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main, using: close
        )
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main, using: close)
        }
        // After waking up or switching back to this user, event taps can be dead without telling us – rebuild them.
        let restart: @Sendable (Notification) -> Void = { [weak self] note in
            let reason = note.name.rawValue
            Task { @MainActor in
                try? await Task.sleep(for: Self.wakeRestartDelay)
                self?.restartMonitors(reason: reason)
            }
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main, using: restart)
        }
    }

    private func updateKeyMonitor(trusted: Bool) {
        if trusted {
            keyMonitor.start()
        } else {
            close(reason: "accessibility revoked")
            keyMonitor.stop()
        }
        refreshStatus()
    }

    // MARK: - Gesture

    private func fileDragBegan(_ urls: [URL]) {
        draggedURLs = urls
        dragSummary = DragSummary.text(for: urls)
        if !keyMonitor.isRunning, permission.isTrusted {
            keyMonitor.start()
        }
        // Shift may already be held when the drag starts – any earlier press counts for this drag again.
        shift = ShiftLatch()
        if NSEvent.modifierFlags.contains(.shift) {
            _ = shift.update(isDown: true)
            open()
        }
    }

    /// Runs with every mouse move of a file drag. Reads Shift directly, in case the key tap missed it, and follows
    /// the pointer itself, in case the drag events do not reach the panel.
    private func dragTick() {
        apply(shift.poll(isDown: NSEvent.modifierFlags.contains(.shift)))
        guard isOpen, let panel else { return }
        let mouse = NSEvent.mouseLocation
        if panel.frame.contains(mouse) {
            _ = wheelDragMoved(to: panel.convertPoint(fromScreen: mouse))
        } else {
            wheelDragExited()
        }
    }

    private func dragEnded() {
        draggedURLs = nil
        guard isOpen, let panel else { return }
        let mouse = NSEvent.mouseLocation
        guard panel.frame.contains(mouse) else {
            close(reason: "drag ended outside the wheel")
            return
        }
        // Released over the wheel: the drop callbacks may still be on their way – give them a moment.
        let expected = generation
        let point = panel.convertPoint(fromScreen: mouse)
        Task { [weak self] in
            try? await Task.sleep(for: Self.dropGracePeriod)
            guard let self, self.isOpen, self.generation == expected else { return }
            // The system did not deliver the drop, but the files were released over a petal: run it anyway.
            if self.segmentIndex(at: point, pageIndex: self.pager.index) != nil {
                Log.wheel.notice("No drop callback arrived; running the petal under the pointer")
                _ = self.wheelPerformDrop(at: point, urls: self.openURLs)
            } else {
                self.close(reason: "released outside the petals")
            }
        }
    }

    private func shiftChanged(_ isDown: Bool) {
        apply(shift.update(isDown: isDown))
    }

    private func apply(_ change: ShiftLatch.Change?) {
        switch change {
        case .pressed:
            if draggedURLs != nil { open() }
        case .released:
            if isOpen, !UserDefaults.standard.bool(forKey: SettingsKey.keepWheelOnShiftRelease.rawValue) {
                close(reason: "Shift released")
            }
        case nil:
            break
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
        guard !isOpen else { return }
        guard let urls = draggedURLs, let panel else {
            Log.wheel.notice("Wheel not opened: no file drag in progress")
            return
        }
        if keyMonitor.health != .healthy {
            // The wheel itself works without the tap (Shift is read during the drag); only Q / E / Esc need it.
            let health = keyMonitor.repair()
            Log.wheel.notice("Key tap was not working when the wheel opened, now \(String(describing: health), privacy: .public)")
            refreshStatus()
        }
        isOpen = true
        generation += 1
        openURLs = urls
        lastDragPoint = nil
        keyMonitor.isWheelOpen = true

        let scale = Self.wheelScale
        let defaults = UserDefaults.standard
        let setting = defaults.string(forKey: SettingsKey.openingPage.rawValue).flatMap(OpeningPage.init) ?? .convert
        // „Převést“ is left out when nothing can be converted, so the stored page is resolved by kind, not by index.
        let preferences = PreferencesStore.shared.current
        let pages = WheelCatalog.pages(for: urls, availability: .current(), configuration: preferences.wheels)
        let lastUsedID = defaults.object(forKey: SettingsKey.lastUsedPage.rawValue) as? Int
        let lastUsed = lastUsedID.flatMap { id in pages.firstIndex { $0.persistentID == id } }
        pager = WheelPager(
            pageCount: pages.count,
            index: WheelPager.openingIndex(for: setting, lastUsed: lastUsed, pageCount: pages.count)
        )

        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) {
            model.scale = scale
            model.pages = pages
            model.pageDirection = 1
            model.pageIndex = pager.index
            model.highlightedIndex = nil
            model.summary = dragSummary
            model.countSummary = DragSummary.countText(urls.count)
            model.appearance = preferences.appearance
        }

        let cursor = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(cursor, $0.frame, false) } ?? NSScreen.main
        let visibleFrame = screen?.visibleFrame ?? CGRect(origin: .zero, size: WheelPanelGeometry(scale: scale).size)
        panel.present(frame: WheelPanelGeometry(scale: scale).frame(centeredOn: cursor, within: visibleFrame))

        withAnimation(motion.animation(duration: 0.25, bounce: 0.2)) {
            model.isPresented = true
        }
        Log.wheel.notice("Wheel opened on page \(self.pager.index) for \(urls.count) item(s)")
    }

    private func close(reason: String) {
        guard isOpen else { return }
        isOpen = false
        generation += 1
        lastDragPoint = nil
        keyMonitor.isWheelOpen = false
        panel?.beginDismiss()

        withAnimation(motion == .off ? nil : .easeOut(duration: 0.1)) {
            model.isPresented = false
            model.highlightedIndex = nil
        }
        let expected = generation
        Task { [weak self] in
            try? await Task.sleep(for: Self.closeDuration)
            guard let self, self.generation == expected else { return }
            self.panel?.orderOut(nil)
        }
        Log.wheel.notice("Wheel closed: \(reason, privacy: .public)")
    }

    private func switchPage(_ step: (inout WheelPager) -> Void) {
        step(&pager)
        let highlight = lastDragPoint.flatMap { segmentIndex(at: $0, pageIndex: pager.index) }
        withAnimation(motion.animation(duration: 0.34, bounce: 0.22)) {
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
        case .file(let action):
            Haptics.perform(.levelChange)
            // Menus and system windows open after the drop callback has returned.
            Task { @MainActor [weak self] in self?.fileActions.perform(action, urls: urls) }
            return true
        case .run(let operation):
            launch(operation, urls: urls)
            Haptics.perform(.levelChange)
            return true
        case .more(let offers):
            // The menu is modal – show it after the drop callback has returned.
            Task { @MainActor [weak self] in
                OverflowMenu.present(offers) { operation in self?.launch(operation, urls: urls) }
            }
            return true
        case .placeholder:
            // Rejecting the drop makes the file icon slide back – nothing happened yet.
            Log.wheel.info("Action \(segment.item.label, privacy: .public) is not implemented yet")
            return false
        }
    }

    /// Runs an operation: tools with a window open it (and queue the job when it is confirmed), the rest go straight to the queue.
    private func launch(_ operation: any Operation, urls: [URL]) {
        if let interactive = operation as? any InteractiveOperation {
            // The wheel closes right after the drop; the editor window opens once that has settled.
            Task { @MainActor [weak self] in
                interactive.openEditor(for: urls) { job, jobURLs in self?.launch(job, urls: jobURLs) }
            }
        } else {
            jobCenter.submit(operation, urls: urls)
        }
    }

    private static var wheelScale: CGFloat {
        let range = AppSettings.wheelScaleRange
        let stored = UserDefaults.standard.double(forKey: SettingsKey.wheelScale.rawValue)
        return CGFloat(min(max(stored, range.lowerBound), range.upperBound))
    }

    private var motion: WheelMotionLevel {
        model.appearance.motion.effective(reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }
}

extension WheelController: WheelDropDelegate {
    func wheelDragMoved(to point: CGPoint) -> Bool {
        guard isOpen else { return false }
        lastDragPoint = point
        let index = segmentIndex(at: point, pageIndex: pager.index)
        if index != model.highlightedIndex {
            model.highlightedIndex = index
            if let index, model.currentPage.segments.indices.contains(index) {
                Haptics.perform(.alignment)
                if model.appearance.hoverSound, model.currentPage.segments[index].isEnabled {
                    HoverSound.play()
                }
            }
        }
        // A greyed-out petal shows its hint but does not accept the drop.
        return index.map { model.currentPage.segments.indices.contains($0) && model.currentPage.segments[$0].isEnabled } ?? false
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
        let segment = model.currentPage.segments[index]
        guard segment.isEnabled else { return false }
        UserDefaults.standard.set(model.currentPage.persistentID, forKey: SettingsKey.lastUsedPage.rawValue)
        return run(segment, urls: urls.isEmpty ? openURLs : urls)
    }

    func wheelDragEnded() {
        close(reason: "drag session ended")
    }
}
