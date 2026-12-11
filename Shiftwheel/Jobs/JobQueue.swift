import Foundation

/// Everything an operation needs while it runs.
struct JobContext: Sendable {
    let resolver: OutputFolderResolver
    let tools: ToolLocator
    let imageOptions: ImageEngine.Options
    let mediaOptions: MediaEngine.Options
    /// 0…1; call it from any thread.
    let reportProgress: @Sendable (Double) -> Void
    /// A short result line for the HUD („Ušetřeno 42 %“, „Text zkopírován do schránky“); call it from any thread.
    var reportNote: @Sendable (String) -> Void = { _ in }
    /// The three levels of „Komprimovat“.
    var compression = CompressionSettings()
    /// Naming and location choices of „Výstup“ (the resolver applies them; copies use the collision style).
    var output = OutputSettings()

    /// `label` says what was done and lands in the file name (`foto komprimováno.jpg`).
    func claimOutput(for input: URL, extension ext: String, label: String = "") async throws -> URL {
        try await resolver.claim(for: input, extension: ext, label: label)
    }

    /// Empty folder for results made of several files (PDF pages, an extracted archive).
    func claimFolder(for input: URL, label: String = "") async throws -> URL {
        try await resolver.claimFolder(for: input, label: label)
    }

    func completeOutput(_ url: URL) { PartialOutputs.shared.complete(url) }
    func discardOutput(_ url: URL) { PartialOutputs.shared.discard(url) }
}

struct JobSpec: Sendable, Identifiable {
    let id = UUID()
    let operation: any Operation
    let inputs: [URL]

    /// File name, or „3 soubory“ for a combining job.
    var detail: String {
        inputs.count == 1 ? (inputs.first?.lastPathComponent ?? "") : DragSummary.countText(inputs.count)
    }
}

enum JobEvent: Sendable {
    case started(JobSpec)
    case progress(UUID, Double)
    case finished(UUID, [URL])
    case failed(UUID, JobError)
    case cancelled(UUID)
    /// A result line from an operation (see `JobContext.reportNote`).
    case note(UUID, String)
}

/// Runs jobs with at most `maxConcurrent` in parallel. Every job can be cancelled; events are delivered on `events`.
actor JobQueue {
    nonisolated let events: AsyncStream<JobEvent>
    private nonisolated let continuation: AsyncStream<JobEvent>.Continuation

    private let resolver: OutputFolderResolver
    private let tools: ToolLocator
    private let imageOptions: ImageEngine.Options
    private let mediaOptions: MediaEngine.Options
    /// Live settings; read for every job so a change applies to the next one. Nil = the fixed options above.
    private let settings: (@Sendable () -> Preferences)?
    private var maxConcurrent: Int
    private var pending: [JobSpec] = []
    private var running: [UUID: Task<Void, Never>] = [:]

    init(
        maxConcurrent: Int = 2,
        resolver: OutputFolderResolver,
        tools: ToolLocator = ToolLocator(),
        imageOptions: ImageEngine.Options = .init(),
        mediaOptions: MediaEngine.Options = .init(),
        settings: (@Sendable () -> Preferences)? = nil
    ) {
        (events, continuation) = AsyncStream.makeStream(of: JobEvent.self)
        self.maxConcurrent = max(maxConcurrent, 1)
        self.resolver = resolver
        self.tools = tools
        self.imageOptions = imageOptions
        self.mediaOptions = mediaOptions
        self.settings = settings
    }

    deinit {
        continuation.finish()
    }

    /// Parallel jobs allowed right now: the user's setting, or what the queue was created with.
    private var concurrencyLimit: Int {
        settings.map { max($0().output.maxParallelJobs, 1) } ?? maxConcurrent
    }

    var runningCount: Int { running.count }
    var pendingCount: Int { pending.count }

    func enqueue(_ specs: [JobSpec]) {
        pending.append(contentsOf: specs)
        pump()
    }

    func setMaxConcurrent(_ limit: Int) {
        maxConcurrent = max(limit, 1)
        pump()
    }

    func cancel(_ id: UUID) {
        if let index = pending.firstIndex(where: { $0.id == id }) {
            pending.remove(at: index)
            continuation.yield(.cancelled(id))
        } else {
            running[id]?.cancel()
        }
    }

    func cancelAll() {
        for spec in pending {
            continuation.yield(.cancelled(spec.id))
        }
        pending.removeAll()
        running.values.forEach { $0.cancel() }
    }

    private func pump() {
        while running.count < concurrencyLimit, !pending.isEmpty {
            let spec = pending.removeFirst()
            continuation.yield(.started(spec))
            let continuation = continuation
            let preferences = settings?()
            let context = JobContext(
                resolver: resolver, tools: tools,
                imageOptions: preferences?.quality.imageOptions ?? imageOptions,
                mediaOptions: preferences?.quality.mediaOptions ?? mediaOptions,
                reportProgress: { continuation.yield(.progress(spec.id, min(max($0, 0), 1))) },
                reportNote: { continuation.yield(.note(spec.id, $0)) },
                compression: preferences?.quality.compression ?? CompressionSettings(),
                output: preferences?.output ?? OutputSettings()
            )
            running[spec.id] = Task.detached(priority: .userInitiated) { [weak self] in
                let event = await Self.execute(spec, context: context)
                await self?.finish(spec.id, event: event)
            }
        }
    }

    private func finish(_ id: UUID, event: JobEvent) {
        running[id] = nil
        continuation.yield(event)
        pump()
    }

    private static func execute(_ spec: JobSpec, context: JobContext) async -> JobEvent {
        do {
            try Task.checkCancellation()
            let outputs = try await spec.operation.perform(inputs: spec.inputs, context: context)
            return .finished(spec.id, outputs)
        } catch is CancellationError {
            return .cancelled(spec.id)
        } catch let error as JobError {
            if error == .cancelled { return .cancelled(spec.id) }
            Log.jobs.error("Job failed: \(error.logDetail, privacy: .public)")
            return .failed(spec.id, error)
        } catch {
            Log.jobs.error("Job failed unexpectedly: \(error.localizedDescription, privacy: .public)")
            return .failed(spec.id, .unknown(error.localizedDescription))
        }
    }
}
