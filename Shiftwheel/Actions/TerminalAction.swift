import AppKit

/// „Otevřít v Terminálu“: a terminal window in the dropped folder, or in the folder holding the dropped file.
/// Which terminal is a setting (Terminál, iTerm, Ghostty); one that is not installed falls back to Terminál.
enum TerminalAction {
    static let bundleIdentifier = TerminalChoice.terminal.bundleIdentifier

    /// The terminal that will really open: the chosen one when `isInstalled` says so, otherwise Terminál.
    static func resolvedChoice(_ choice: TerminalChoice, isInstalled: (TerminalChoice) -> Bool) -> TerminalChoice {
        isInstalled(choice) ? choice : .terminal
    }

    static func isInstalled(_ choice: TerminalChoice) -> Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: choice.bundleIdentifier) != nil
    }

    /// The terminals that can be picked on this Mac (Terminál is always there).
    static var installedChoices: [TerminalChoice] {
        TerminalChoice.allCases.filter { $0 == .terminal || isInstalled($0) }
    }

    /// Folders to open, in drop order and each only once. A folder opens itself; a file – including a bundle such
    /// as an app, which Finder shows as a file – opens the folder it is in.
    static func folders(for urls: [URL], isFolder: (URL) -> Bool = isBrowsableFolder) -> [URL] {
        var seen = Set<String>()
        return urls.compactMap { url in
            let folder = isFolder(url) ? url : url.deletingLastPathComponent()
            let path = RecentDestinations.normalizedPath(folder)
            guard seen.insert(path).inserted else { return nil }
            return URL(fileURLWithPath: path, isDirectory: true)
        }
    }

    /// A directory (or a link to one) that is not a bundle.
    static func isBrowsableFolder(_ url: URL) -> Bool {
        let values = try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        return values?.isDirectory == true && values?.isPackage != true
    }

    @MainActor
    static func perform(
        urls: [URL], choice: TerminalChoice = .terminal, onFailure: @escaping @MainActor (String) -> Void
    ) {
        let folders = folders(for: urls).filter(FileTransfer.isDirectory)
        guard !folders.isEmpty else {
            onFailure("Tahle složka už neexistuje.")
            return
        }
        let resolved = resolvedChoice(choice, isInstalled: isInstalled)
        if resolved != choice { Log.app.info("\(choice.title, privacy: .public) is not installed, using Terminál") }
        guard let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: resolved.bundleIdentifier) else {
            onFailure("Nenašel jsem aplikaci Terminál.")
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.open(folders, withApplicationAt: terminal, configuration: configuration) { _, error in
            guard let error else { return }
            Log.app.error("Could not open \(resolved.title, privacy: .public): \(error.localizedDescription, privacy: .public)")
            Task { @MainActor in onFailure("\(resolved.title) se nepodařilo otevřít.") }
        }
    }
}
