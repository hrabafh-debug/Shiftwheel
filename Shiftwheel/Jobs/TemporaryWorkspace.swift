import Foundation

/// A scratch folder in the system temp directory, removed with `cleanup()` (call it in a `defer`).
struct TemporaryWorkspace: Sendable {
    let url: URL

    static func make() throws -> TemporaryWorkspace {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("shiftwheel-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return TemporaryWorkspace(url: url)
    }

    func subdirectory(_ name: String) throws -> URL {
        let folder = url.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    func cleanup() {
        do {
            try FileManager.default.removeItem(at: url)
        } catch {
            Log.engine.error("Could not remove temp dir: \(error.localizedDescription, privacy: .public)")
        }
    }
}
