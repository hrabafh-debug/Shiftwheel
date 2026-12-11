import AppKit

/// The menu after dropping on „Kopírovat“ / „Přesunout“: recent folders, the usual ones and a folder picker.
@MainActor
enum DestinationMenu {
    static func present(
        mode: FileTransfer.Mode,
        favorites: [URL] = [],
        recents: RecentDestinations = RecentDestinations(),
        onSelect: @escaping (URL) -> Void
    ) {
        let verb = mode == .copy ? "Kopírovat" : "Přesunout"
        let menu = NSMenu(title: "\(verb) do")
        menu.autoenablesItems = false

        let pick: (URL) -> Void = { folder in
            recents.record(folder)
            onSelect(folder)
        }

        if !favorites.isEmpty {
            menu.addItem(header("\(verb) do – oblíbené"))
            favorites.forEach { folder in
                menu.addItem(item(for: folder, title: RecentDestinations.displayName(of: folder), symbol: "star.fill", pick: pick))
            }
            menu.addItem(.separator())
        }

        let recent = RecentDestinations.suggestions(recents.folders(), excluding: favorites)
        if !recent.isEmpty {
            menu.addItem(header("\(verb) do – naposledy"))
            zip(recent, RecentDestinations.menuTitles(for: recent)).forEach { folder, title in
                menu.addItem(item(for: folder, title: title, pick: pick))
            }
            menu.addItem(.separator())
        }

        let usual = RecentDestinations.suggestions(usualFolders(), excluding: favorites + recent)
        if !usual.isEmpty {
            menu.addItem(header(recent.isEmpty && favorites.isEmpty ? "\(verb) do" : "Další složky"))
            usual.forEach { folder in
                menu.addItem(item(for: folder, title: RecentDestinations.displayName(of: folder), pick: pick))
            }
            menu.addItem(.separator())
        }

        menu.addItem(ClosureMenuItem(title: "Vybrat složku…") {
            let message = "Vyber složku, kam \(mode == .copy ? "zkopírovat" : "přesunout") přetažené položky."
            guard let folder = FolderPicker.choose(prompt: "\(verb) sem", message: message) else { return }
            pick(folder)
        })
        if !recents.folders().isEmpty {
            menu.addItem(ClosureMenuItem(title: "Vymazat naposledy použité") { recents.clear() })
        }

        NSApp.activate()
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    private static func usualFolders() -> [URL] {
        [FileManager.SearchPathDirectory.desktopDirectory, .documentDirectory, .downloadsDirectory].compactMap {
            FileManager.default.urls(for: $0, in: .userDomainMask).first
        }
    }

    private static func header(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private static func item(
        for folder: URL, title: String, symbol: String = "folder", pick: @escaping (URL) -> Void
    ) -> NSMenuItem {
        let item = ClosureMenuItem(title: title) { pick(folder) }
        let icon = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        item.image = icon
        item.toolTip = RecentDestinations.normalizedPath(folder)
        return item
    }
}
