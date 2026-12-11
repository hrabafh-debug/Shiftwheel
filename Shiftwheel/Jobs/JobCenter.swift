import AppKit

/// Glue between the wheel and the job queue: submits jobs, aggregates their progress into the HUD and, when the
/// last one finishes, plays the sound / haptics and posts the notification.
@MainActor
final class JobCenter {
    private struct Running {
        let spec: JobSpec
        var fraction: Double?
    }

    /// Results since the queue was last idle.
    private struct Session {
        var total = 0
        var finished = 0
        var outputs: [URL] = []
        var errors: [JobError] = []
        var notes: [String] = []
        var running: [Running] = []
        var savedElsewhere = false
    }

    private let queue: JobQueue
    private let resolver: OutputFolderResolver
    private let preferences: PreferencesStore
    private let hud = ProgressHUDController()
    private let notifications: NotificationService
    private var session = Session()
    private var eventTask: Task<Void, Never>?

    private static let successDuration: Duration = .seconds(4)
    private static let failureDuration: Duration = .seconds(8)

    init(
        maxConcurrent: Int = 2, preferences: PreferencesStore = .shared,
        notificationPermission: NotificationPermission = NotificationPermission()
    ) {
        self.preferences = preferences
        notifications = NotificationService(permission: notificationPermission)
        let resolver = OutputFolderResolver(
            chooser: { folder in await FolderPicker.choose(for: folder) },
            settings: { preferences.current.output },
            asker: { await FolderPicker.chooseOutputFolder() }
        )
        self.resolver = resolver
        queue = JobQueue(
            maxConcurrent: maxConcurrent, resolver: resolver,
            settings: { preferences.current }
        )
        let events = queue.events
        eventTask = Task { [weak self] in
            for await event in events {
                guard let self else { return }
                self.handle(event)
            }
        }
        hud.model.onCancel = { [weak self] in self?.cancelAll() }
        hud.model.onReveal = { url in NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }

    func configureNotifications() {
        notifications.configure()
    }

    /// Queues `operation` for `urls`: one job per file, or a single job when the operation combines files.
    func submit(_ operation: any Operation, urls: [URL]) {
        guard !urls.isEmpty else { return }
        let specs = operation.isCombining
            ? [JobSpec(operation: operation, inputs: urls)]
            : urls.map { JobSpec(operation: operation, inputs: [$0]) }
        session.total += specs.count
        session.savedElsewhere = session.savedElsewhere || !operation.savesNextToOriginals
        hud.model.phase = .working
        hud.model.title = operation.progressTitle
        hud.model.detail = specs.count == 1 ? specs[0].detail : "\(DragSummary.countText(specs.count)) ve frontě"
        hud.model.fraction = nil
        hud.show()
        Log.jobs.info("Queued \(specs.count) job(s): \(operation.id, privacy: .public)")
        Task { await queue.enqueue(specs) }
    }

    func cancelAll() {
        Task { await queue.cancelAll() }
    }

    /// A problem with an action that does not go through the queue (AirDrop, Terminal…). While jobs are running
    /// the HUD belongs to them, so only the notification is posted.
    func showFailure(_ message: String) {
        JobSounds.playFailure()
        AccessibilityAnnouncer.announce("Nepovedlo se. \(message)")
        Task { await notifications.post(title: "Nepovedlo se", body: message, revealing: nil) }
        guard session.total == 0 else { return }
        let model = hud.model
        model.phase = .failed
        model.title = "Nepovedlo se"
        model.detail = message
        model.revealURL = nil
        hud.show()
        hud.hide(after: Self.failureDuration)
    }

    /// App is quitting: stop external processes and remove half-written files.
    func shutdown() {
        eventTask?.cancel()
        ProcessRegistry.shared.terminateAll()
        PartialOutputs.shared.discardAll()
    }

    // MARK: - Events

    private func handle(_ event: JobEvent) {
        switch event {
        case .started(let spec):
            session.running.append(Running(spec: spec, fraction: nil))
            refreshWorkingHUD()
        case .progress(let id, let fraction):
            if let index = session.running.firstIndex(where: { $0.spec.id == id }) {
                session.running[index].fraction = fraction
            }
            refreshWorkingHUD()
        case .finished(let id, let urls):
            jobEnded(id)
            session.outputs.append(contentsOf: urls)
        case .failed(let id, let error):
            jobEnded(id)
            session.errors.append(error)
        case .cancelled(let id):
            jobEnded(id)
        case .note(_, let text):
            session.notes.append(text)
        }
        if session.total > 0, session.finished >= session.total {
            conclude()
        }
    }

    private func jobEnded(_ id: UUID) {
        session.running.removeAll { $0.spec.id == id }
        session.finished += 1
        refreshWorkingHUD()
    }

    private func refreshWorkingHUD() {
        guard session.finished < session.total else { return }
        let model = hud.model
        model.phase = .working
        guard let current = session.running.first else {
            model.title = "Čekám ve frontě…"
            return
        }
        model.title = current.spec.operation.progressTitle
        let position = session.total > 1 ? "\(session.finished + 1) z \(session.total) · " : ""
        model.detail = position + current.spec.detail
        if session.total == 1 {
            model.fraction = current.fraction
        } else {
            let partial = session.running.reduce(0) { $0 + ($1.fraction ?? 0) }
            model.fraction = (Double(session.finished) + partial) / Double(session.total)
        }
    }

    /// File name (or count) of the results plus the operations' result lines („Ušetřeno 42 %“), each said once.
    static func successDetail(outputs: [URL], notes: [String], nextToOriginals: Bool = true) -> String {
        var seen = Set<String>()
        let note = notes.filter { seen.insert($0).inserted }.joined(separator: " · ")
        guard !outputs.isEmpty else { return note }
        let count = DragSummary.countText(outputs.count)
        let name = outputs.count == 1
            ? (outputs.first?.lastPathComponent ?? "")
            : (nextToOriginals ? "\(count) uložených vedle originálů" : count)
        return note.isEmpty ? name : "\(name) · \(note)"
    }

    private func conclude() {
        let finished = session
        session = Session()
        let model = hud.model
        Task { await resolver.endBatch() }

        if finished.errors.isEmpty, finished.outputs.isEmpty, finished.notes.isEmpty {
            hud.hide()
            return
        }
        if finished.errors.isEmpty {
            let name = Self.successDetail(
                outputs: finished.outputs, notes: finished.notes, nextToOriginals: !finished.savedElsewhere
            )
            model.phase = .done
            model.title = "Hotovo"
            model.detail = name
            model.revealURL = finished.outputs.first
            hud.show()
            hud.hide(after: Self.successDuration)
            JobSounds.playSuccess()
            AccessibilityAnnouncer.announce("Hotovo. \(name)")
            let reveal = finished.outputs.first
            if preferences.current.output.revealInFinder, !finished.outputs.isEmpty {
                NSWorkspace.shared.activateFileViewerSelecting(finished.outputs)
            }
            Task { await notifications.post(title: "Hotovo", body: name, revealing: reveal) }
        } else {
            var message = finished.errors.first?.errorDescription ?? "Něco se nepovedlo."
            if finished.errors.count > 1 { message += " (a \(finished.errors.count - 1) dalších)" }
            if !finished.outputs.isEmpty { message += " Hotovo: \(finished.outputs.count) z \(finished.total)." }
            model.phase = .failed
            model.title = "Nepovedlo se"
            model.detail = message
            model.revealURL = nil
            hud.show()
            hud.hide(after: Self.failureDuration)
            JobSounds.playFailure()
            AccessibilityAnnouncer.announce("Nepovedlo se. \(message)")
            let reveal = finished.outputs.first
            Task { await notifications.post(title: "Nepovedlo se", body: message, revealing: reveal) }
        }
    }
}
