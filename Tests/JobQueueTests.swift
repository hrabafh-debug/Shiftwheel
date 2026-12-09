import Foundation
import Testing
@testable import Shiftwheel

/// Counts how many instances run at the same time.
private final class Gauge: @unchecked Sendable {
    private let lock = NSLock()
    private var current = 0
    private(set) var peak = 0

    func enter() { lock.withLock { current += 1; peak = max(peak, current) } }
    func leave() { lock.withLock { current -= 1 } }
}

private struct SleepOperation: Shiftwheel.Operation {
    var id: String { "test.sleep" }
    var page: PageKind { .tools }
    var label: String { "SLEEP" }
    var hint: String { "sleep" }
    var progressTitle: String { "Sleeping" }
    let gauge: Gauge
    let duration: Duration

    func offer(for kinds: [FileKind], availability: ToolAvailability) -> OperationOffer { .enabled }

    func perform(inputs: [URL], context: JobContext) async throws -> [URL] {
        gauge.enter()
        defer { gauge.leave() }
        try await Task.sleep(for: duration)
        return inputs
    }
}

private struct FailingOperation: Shiftwheel.Operation {
    var id: String { "test.fail" }
    var page: PageKind { .tools }
    var label: String { "FAIL" }
    var hint: String { "fail" }
    var progressTitle: String { "Failing" }
    func offer(for kinds: [FileKind], availability: ToolAvailability) -> OperationOffer { .enabled }
    func perform(inputs: [URL], context: JobContext) async throws -> [URL] { throw JobError.corrupt }
}

struct JobQueueTests {
    private func makeQueue(limit: Int) -> JobQueue {
        JobQueue(maxConcurrent: limit, resolver: OutputFolderResolver { _ in nil })
    }

    private func spec(_ operation: any Shiftwheel.Operation) -> JobSpec {
        JobSpec(operation: operation, inputs: [URL(fileURLWithPath: "/tmp/x.png")])
    }

    /// Reads events until `count` jobs have ended.
    private func collectEnds(_ queue: JobQueue, count: Int) async -> [JobEvent] {
        var ends: [JobEvent] = []
        for await event in queue.events {
            switch event {
            case .finished, .failed, .cancelled: ends.append(event)
            default: break
            }
            if ends.count == count { break }
        }
        return ends
    }

    @Test func neverRunsMoreThanTheLimitInParallel() async {
        let gauge = Gauge()
        let queue = makeQueue(limit: 2)
        let operation = SleepOperation(gauge: gauge, duration: .milliseconds(80))
        await queue.enqueue((0..<6).map { _ in spec(operation) })
        let ends = await collectEnds(queue, count: 6)
        #expect(ends.count == 6)
        #expect(gauge.peak == 2)
    }

    @Test func limitOfOneRunsSequentially() async {
        let gauge = Gauge()
        let queue = makeQueue(limit: 1)
        let operation = SleepOperation(gauge: gauge, duration: .milliseconds(30))
        await queue.enqueue((0..<3).map { _ in spec(operation) })
        _ = await collectEnds(queue, count: 3)
        #expect(gauge.peak == 1)
    }

    @Test func cancellingRunningAndPendingJobs() async {
        let gauge = Gauge()
        let queue = makeQueue(limit: 1)
        let operation = SleepOperation(gauge: gauge, duration: .seconds(30))
        let specs = (0..<3).map { _ in spec(operation) }
        await queue.enqueue(specs)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(await queue.runningCount == 1)
        #expect(await queue.pendingCount == 2)

        let started = ContinuousClock.now
        await queue.cancelAll()
        let ends = await collectEnds(queue, count: 3)
        #expect(ends.allSatisfy { if case .cancelled = $0 { true } else { false } })
        #expect(ContinuousClock.now - started < .seconds(5))
    }

    @Test func failureIsReportedWithItsError() async {
        let queue = makeQueue(limit: 2)
        await queue.enqueue([spec(FailingOperation())])
        let ends = await collectEnds(queue, count: 1)
        guard case .failed(_, let error) = ends.first else {
            Issue.record("Expected a failure, got \(ends)")
            return
        }
        #expect(error == .corrupt)
    }
}

struct ProcessRunnerTests {
    @Test func reportsExitStatusAndStderr() async throws {
        let ok = try await ProcessRunner.run(executable: URL(fileURLWithPath: "/usr/bin/true"), arguments: [])
        #expect(ok.status == 0)
        let failed = try await ProcessRunner.run(
            executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", "echo oops >&2; exit 3"]
        )
        #expect(failed.status == 3)
        #expect(failed.stderrTail == "oops")
    }

    @Test func cancellationTerminatesTheProcess() async {
        let started = ContinuousClock.now
        let task = Task {
            try await ProcessRunner.run(executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["30"])
        }
        try? await Task.sleep(for: .milliseconds(200))
        task.cancel()
        let result = await task.result
        #expect(throws: CancellationError.self) { try result.get() }
        #expect(ContinuousClock.now - started < .seconds(5))
    }

    @Test func registryTerminatesRunningProcesses() async throws {
        let started = ContinuousClock.now
        let task = Task {
            try await ProcessRunner.run(executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["30"])
        }
        try await Task.sleep(for: .milliseconds(200))
        ProcessRegistry.shared.terminateAll()
        _ = await task.result
        #expect(ContinuousClock.now - started < .seconds(5))
    }
}
