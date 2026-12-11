import Foundation

/// Folders recently picked for „Kopírovat do…“ / „Přesunout do…“, newest first. Stored as an array of paths.
struct RecentDestinations {
    static let limit = 6

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private var storedPaths: [String] {
        defaults.stringArray(forKey: SettingsKey.recentDestinations.rawValue) ?? []
    }

    /// The stored folders that exist right now. Missing ones stay stored – an external disk may come back.
    func folders() -> [URL] {
        storedPaths.map { URL(fileURLWithPath: $0, isDirectory: true) }.filter(FileTransfer.isDirectory)
    }

    /// Moves `folder` to the top of the list.
    func record(_ folder: URL) {
        let path = Self.normalizedPath(folder)
        let updated = [path] + storedPaths.filter { $0 != path }
        defaults.set(Array(updated.prefix(Self.limit)), forKey: SettingsKey.recentDestinations.rawValue)
    }

    func clear() {
        defaults.removeObject(forKey: SettingsKey.recentDestinations.rawValue)
    }

    static func normalizedPath(_ folder: URL) -> String {
        var path = folder.standardizedFileURL.path(percentEncoded: false)
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return path
    }

    /// The name Finder shows („Stažené soubory“).
    static func displayName(of folder: URL) -> String {
        FileManager.default.displayName(atPath: normalizedPath(folder))
    }

    /// Menu titles; folders that share a name also say which folder they are in: „Fotky – Dovolená“.
    static func menuTitles(for folders: [URL], name: (URL) -> String = displayName) -> [String] {
        let names = folders.map(name)
        return zip(folders, names).map { folder, own in
            guard names.filter({ $0 == own }).count > 1 else { return own }
            return "\(own) – \(name(folder.deletingLastPathComponent()))"
        }
    }

    /// The usual folders that are not already among the recent ones.
    static func suggestions(_ usual: [URL], excluding recent: [URL]) -> [URL] {
        let taken = Set(recent.map(normalizedPath))
        return usual.filter { !taken.contains(normalizedPath($0)) }
    }
}
