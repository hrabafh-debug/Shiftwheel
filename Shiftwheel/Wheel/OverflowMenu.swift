import AppKit

private final class ClosureMenuItem: NSMenuItem {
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
            let operation = offered.operation
            let title = offered.isEnabled ? operation.hint : "\(operation.hint) – \(offered.disabledHint ?? "nedostupné")"
            let item = ClosureMenuItem(title: title) { onSelect(operation) }
            item.isEnabled = offered.isEnabled
            menu.addItem(item)
        }
        NSApp.activate()
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }
}
