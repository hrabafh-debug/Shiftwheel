import AppKit

/// Where results go. Normally next to the original; when that folder is read-only the user picks another one
/// (asked once per source folder, then remembered for the rest of the session).
actor OutputFolderResolver {
    typealias Chooser = @Sendable (_ unwritableFolder: URL) async -> URL?

    private let chooser: Chooser
    private var redirects: [URL: URL] = [:]
    private var inFlight: [URL: Task<URL?, Never>] = [:]

    init(chooser: @escaping Chooser) {
        self.chooser = chooser
    }

    func claim(for input: URL, extension ext: String, label: String = "") async throws -> URL {
        try await claim(for: input, extension: ext, isDirectory: false, label: label)
    }

    /// Creates an empty output folder named after `input` (`report.pdf` → `report`).
    func claimFolder(for input: URL, label: String = "") async throws -> URL {
        try await claim(for: input, extension: "", isDirectory: true, label: label)
    }

    private func claim(for input: URL, extension ext: String, isDirectory: Bool, label: String) async throws -> URL {
        let natural = input.deletingLastPathComponent()
        if redirects[natural] == nil, FileManager.default.isWritableFile(atPath: natural.path(percentEncoded: false)) {
            do {
                return try OutputNamer.claim(for: input, extension: ext, in: natural, isDirectory: isDirectory, label: label)
            } catch JobError.cannotWrite {
                Log.jobs.info("Folder is not writable, asking where to save")
            }
        }
        let folder = try await redirectFolder(for: natural)
        return try OutputNamer.claim(for: input, extension: ext, in: folder, isDirectory: isDirectory, label: label)
    }

    private func redirectFolder(for natural: URL) async throws -> URL {
        if let known = redirects[natural] { return known }
        let task = inFlight[natural] ?? Task { await chooser(natural) }
        inFlight[natural] = task
        let chosen = await task.value
        inFlight[natural] = nil
        guard let chosen else { throw JobError.cancelled }
        redirects[natural] = chosen
        return chosen
    }
}

/// „Uložit do…“ dialog for read-only source folders.
@MainActor
enum FolderPicker {
    static func choose(for readOnlyFolder: URL) async -> URL? {
        choose(
            prompt: "Uložit sem",
            message: "Do složky „\(readOnlyFolder.lastPathComponent)“ nejde ukládat. Vyber, kam uložit výsledek."
        )
    }

    static func choose(prompt: String, message: String) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = prompt
        panel.message = message
        NSApp.activate()
        return panel.runModal() == .OK ? panel.url : nil
    }
}
