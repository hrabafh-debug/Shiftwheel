import AppKit

/// A menu item that runs a closure; used by every pop-up menu of the app.
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    @objc private func fire() { handler() }
}

/// „Další…“: the operations that did not fit on the wheel, as a pop-up menu at the cursor.
@MainActor
enum OverflowMenu {
    static func present(_ offers: [OfferedOperation], onSelect: @escaping (any Operation) -> Void) {
        let menu = NSMenu(title: "Další možnosti")
        menu.autoenablesItems = false
        for offered in offers {
            menu.addItem(item(for: offered, onSelect: onSelect))
        }
        NSApp.activate()
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    private static func item(for offered: OfferedOperation, onSelect: @escaping (any Operation) -> Void) -> NSMenuItem {
        let operation = offered.operation
        // A group inside „Další…“ becomes a submenu of its presets.
        if !offered.children.isEmpty {
            let parent = NSMenuItem(title: operation.hint, action: nil, keyEquivalent: "")
            let submenu = NSMenu(title: operation.hint)
            submenu.autoenablesItems = false
            offered.children.forEach { submenu.addItem(item(for: $0, onSelect: onSelect)) }
            parent.submenu = submenu
            return parent
        }
        let title = offered.isEnabled ? operation.hint : "\(operation.hint) – \(offered.disabledHint ?? "nedostupné")"
        let item = ClosureMenuItem(title: title) { onSelect(operation) }
        item.isEnabled = offered.isEnabled
        return item
    }
}
