import AppKit

/// „Otevřít v Terminálu“: a Terminal window in the dropped folder, or in the folder holding the dropped file.
enum TerminalAction {
    static let bundleIdentifier = "com.apple.Terminal"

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
    static func perform(urls: [URL], onFailure: @escaping @MainActor (String) -> Void) {
        let folders = folders(for: urls).filter(FileTransfer.isDirectory)
        guard !folders.isEmpty else {
            onFailure("Tahle složka už neexistuje.")
            return
        }
        guard let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else {
            onFailure("Nenašel jsem aplikaci Terminál.")
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.open(folders, withApplicationAt: terminal, configuration: configuration) { _, error in
            guard let error else { return }
            Log.app.error("Could not open Terminal: \(error.localizedDescription, privacy: .public)")
            Task { @MainActor in onFailure("Terminál se nepodařilo otevřít.") }
        }
    }
}
