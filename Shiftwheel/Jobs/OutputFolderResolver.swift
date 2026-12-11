import AppKit

/// Where results go and how they are named, according to the „Výstup“ settings. Normally next to the original;
/// a fixed folder, or a question per batch, are the alternatives. When the target is read-only the user picks
/// another folder (asked once per source folder, then remembered for the rest of the session).
actor OutputFolderResolver {
    typealias Chooser = @Sendable (_ unwritableFolder: URL) async -> URL?
    /// Asks where a whole batch should be saved (nil = the user cancelled).
    typealias Asker = @Sendable () async -> URL?

    private let chooser: Chooser
    private let settings: @Sendable () -> OutputSettings
    private let asker: Asker?
    private var redirects: [URL: URL] = [:]
    private var inFlight: [URL: Task<URL?, Never>] = [:]
    private var batchFolder: URL?
    private var batchAsk: Task<URL?, Never>?
    private var batchCancelled = false

    init(
        chooser: @escaping Chooser,
        settings: @escaping @Sendable () -> OutputSettings = { OutputSettings() },
        asker: Asker? = nil
    ) {
        self.chooser = chooser
        self.settings = settings
        self.asker = asker
    }

    func claim(for input: URL, extension ext: String, label: String = "") async throws -> URL {
        try await claim(for: input, extension: ext, isDirectory: false, label: label)
    }

    /// Creates an empty output folder named after `input` (`report.pdf` → `report`).
    func claimFolder(for input: URL, label: String = "") async throws -> URL {
        try await claim(for: input, extension: "", isDirectory: true, label: label)
    }

    /// The batch is over: the next job asks again („Zeptat se vždy“).
    func endBatch() {
        batchFolder = nil
        batchAsk = nil
        batchCancelled = false
    }

    private func claim(for input: URL, extension ext: String, isDirectory: Bool, label: String) async throws -> URL {
        let output = settings()
        // Tools describe themselves („komprimováno“); the suffix is for plain conversions.
        let suffix = label.isEmpty ? output.suffix : ""
        func place(in folder: URL) throws -> URL {
            try OutputNamer.claim(
                for: input, extension: ext, in: folder, isDirectory: isDirectory, label: label,
                suffix: suffix, collision: output.collisionStyle
            )
        }

        switch output.mode {
        case .nextToOriginal:
            break
        case .fixedFolder:
            if let folder = output.fixedFolder, Self.isWritableFolder(folder) {
                return try place(in: folder)
            }
            Log.jobs.error("Output folder is missing or read-only, saving next to the original")
        case .ask:
            if let folder = try await folderForBatch() { return try place(in: folder) }
        }

        let natural = input.deletingLastPathComponent()
        if redirects[natural] == nil, FileManager.default.isWritableFile(atPath: natural.path(percentEncoded: false)) {
            do {
                return try place(in: natural)
            } catch JobError.cannotWrite {
                Log.jobs.info("Folder is not writable, asking where to save")
            }
        }
        return try place(in: try await redirectFolder(for: natural))
    }

    static func isWritableFolder(_ folder: URL) -> Bool {
        var isDirectory: ObjCBool = false
        let path = folder.path(percentEncoded: false)
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
            && isDirectory.boolValue && FileManager.default.isWritableFile(atPath: path)
    }

    /// „Zeptat se vždy“: one question per batch, however many files it holds.
    private func folderForBatch() async throws -> URL? {
        guard let asker else { return nil }
        if batchCancelled { throw JobError.cancelled }
        if let batchFolder { return batchFolder }
        let task = batchAsk ?? Task { await asker() }
        batchAsk = task
        let chosen = await task.value
        guard let chosen else {
            batchCancelled = true
            batchAsk = nil
            throw JobError.cancelled
        }
        batchFolder = chosen
        batchAsk = nil
        return chosen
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

    /// „Výstup → Zeptat se vždy“: where this batch of results should go.
    static func chooseOutputFolder() -> URL? {
        choose(prompt: "Uložit sem", message: "Vyber, kam uložit výsledky.")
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
