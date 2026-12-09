import Foundation
import os

struct ProcessResult: Sendable {
    let status: Int32
    /// Last few KB of stderr, for logs and error details.
    let stderrTail: String
}

/// One external process whose lifetime is bound to a task: terminated on cancellation, never touched before launch.
final class ManagedProcess: @unchecked Sendable {
    private struct State {
        var cancelled = false
        var started = false
        var finished = false
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let process = Process()

    init(executable: URL, arguments: [String], stderr: FileHandle?) {
        process.executableURL = executable
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = stderr ?? FileHandle.nullDevice
    }

    func runToCompletion() async throws -> Int32 {
        try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { [state] finished in
                state.withLock { $0.finished = true }
                continuation.resume(returning: finished.terminationStatus)
            }
            do {
                try state.withLockUnchecked { current in
                    if current.cancelled { throw CancellationError() }
                    try process.run()
                    current.started = true
                }
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }

    func cancel() {
        state.withLockUnchecked { current in
            current.cancelled = true
            if current.started, !current.finished, process.isRunning {
                process.terminate()
            }
        }
    }
}

/// All running external processes, so they can be stopped when the app quits.
final class ProcessRegistry: Sendable {
    static let shared = ProcessRegistry()

    private let running = OSAllocatedUnfairLock(initialState: [ObjectIdentifier: ManagedProcess]())

    func register(_ process: ManagedProcess) {
        running.withLock { $0[ObjectIdentifier(process)] = process }
    }

    func unregister(_ process: ManagedProcess) {
        running.withLock { _ = $0.removeValue(forKey: ObjectIdentifier(process)) }
    }

    func terminateAll() {
        let all = running.withLock { Array($0.values) }
        all.forEach { $0.cancel() }
    }
}

enum ProcessRunner {
    /// Runs `executable` and waits for it. Cancelling the surrounding task terminates the process and throws
    /// `CancellationError`. stdout is discarded; stderr is captured (tail only).
    static func run(executable: URL, arguments: [String]) async throws -> ProcessResult {
        try Task.checkCancellation()
        let errorFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("shiftwheel-\(UUID().uuidString).stderr")
        guard FileManager.default.createFile(atPath: errorFile.path(percentEncoded: false), contents: nil) else {
            throw JobError.writeFailed(code: errno)
        }
        let errorHandle = try FileHandle(forWritingTo: errorFile)
        defer {
            do { try errorHandle.close() } catch { Log.jobs.debug("stderr handle already closed") }
            do { try FileManager.default.removeItem(at: errorFile) } catch {
                Log.jobs.error("Could not remove stderr log: \(error.localizedDescription, privacy: .public)")
            }
        }

        let managed = ManagedProcess(executable: executable, arguments: arguments, stderr: errorHandle)
        ProcessRegistry.shared.register(managed)
        defer { ProcessRegistry.shared.unregister(managed) }

        let status = try await withTaskCancellationHandler {
            try await managed.runToCompletion()
        } onCancel: {
            managed.cancel()
        }
        try Task.checkCancellation()
        return ProcessResult(status: status, stderrTail: tail(of: errorFile))
    }

    private static func tail(of file: URL, maxBytes: Int = 4096) -> String {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return "" }
        return String(decoding: data.suffix(maxBytes), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
