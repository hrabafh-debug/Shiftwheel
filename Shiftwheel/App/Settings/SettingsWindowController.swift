import AppKit
import SwiftUI

/// Our own settings window. SwiftUI's `Settings` scene opened from a menu bar (`LSUIElement`) app does not activate
/// the app, so on a second open the window stayed behind other apps or on another Space and "did not open".
/// Here the app becomes a regular app while the window is open (Dock icon, ⌘-Tab, keyboard focus), the window
/// moves to the current Space and comes to the front every time; closing it returns to a menu-bar-only app.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let makeContent: @MainActor () -> AnyView

    init(content: @escaping @MainActor () -> AnyView) {
        makeContent = content
    }

    var isVisible: Bool { window?.isVisible ?? false }

    func show() {
        let window = self.window ?? makeWindow()
        self.window = window
        NSApp.setActivationPolicy(.regular)
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        // The policy switch takes effect on the next run loop turn; bring the window forward once more then.
        Task { @MainActor in
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            window.orderFrontRegardless()
        }
        Log.app.notice("Settings window shown")
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 880, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Nastavení Shiftwheel"
        let hosting = NSHostingController(rootView: makeContent())
        // The window decides the size, not the pane that happens to be shown.
        hosting.sizingOptions = []
        window.contentViewController = hosting
        window.contentMinSize = NSSize(width: 760, height: 560)
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.collectionBehavior.insert(.moveToActiveSpace)
        window.delegate = self
        window.setContentSize(NSSize(width: 880, height: 680))
        window.center()
        window.setFrameAutosaveName("ShiftwheelSettings")
        // A frame saved on a display that is gone, or by an older layout, must not leave the window off-screen.
        if !NSScreen.screens.contains(where: { $0.visibleFrame.intersection(window.frame).height > 200 }) {
            window.center()
        }
        return window
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        Log.app.notice("Settings window closed")
    }
}
