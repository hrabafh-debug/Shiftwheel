import AppKit
import SwiftUI
import Testing
@testable import Shiftwheel

/// Opens the real settings window and selects every pane. Set `SNAPSHOT_DIR` to also write a
/// picture of every pane.
@MainActor
@Suite(.serialized)
struct SettingsWindowTests {
    private func open() async throws -> (SettingsWindowController, NSWindow) {
        AppSettings.registerDefaults()
        let controller = SettingsWindowController {
            AnyView(SettingsView()
                .environment(AccessibilityPermission())
                .environment(ToolLocatorModel())
                .environment(NotificationPermission()))
        }
        controller.show()
        try await Task.sleep(for: .milliseconds(900))
        let window = try #require(NSApp.windows.first { $0.title.isEmpty == false && $0.isVisible && $0.styleMask.contains(.titled) })
        return (controller, window)
    }

    private func snapshot(_ window: NSWindow, _ name: String) throws {
        guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"], let view = window.contentView?.superview,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("settings-\(name).png"))
    }

    private func table(in view: NSView?) -> NSTableView? {
        guard let view else { return nil }
        if let table = view as? NSTableView { return table }
        return view.subviews.lazy.compactMap { self.table(in: $0) }.first
    }

    /// Everything the panes lay out has to stay inside the window: a pane taller than the window used to push the
    /// sidebar and its own header out of sight („Kolečka“).
    @Test func everyPaneFitsTheWindow() async throws {
        let (_, window) = try await open()
        defer { window.close() }
        let frame = window.frame
        let before = PreferencesStore.shared.current
        let sidebar = try #require(table(in: window.contentView))
        for (row, pane) in SettingsPane.allCases.enumerated() {
            sidebar.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            try await Task.sleep(for: .milliseconds(350))
            let content = try #require(window.contentView)
            let firstRow = sidebar.convert(sidebar.rect(ofRow: 0), to: nil)
            try snapshot(window, "\(row)-\(pane.rawValue)")
            #expect(window.title == pane.title)
            #expect(window.frame == frame)
            #expect(content.bounds.height <= window.frame.height)
            #expect(PreferencesStore.shared.current == before, "\(pane.rawValue) changed the settings just by being shown")
            #expect(firstRow.maxY <= window.frame.height && firstRow.minY >= 0, "sidebar pushed out by \(pane.rawValue)")
        }
    }
}
