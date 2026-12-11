import AppKit
import SwiftUI

/// A small dark window hosting one SwiftUI editor (trim, crop, annotate, pages). Retained until it is closed.
@MainActor
final class ToolWindow: NSObject, NSWindowDelegate {
    private static var open: [ObjectIdentifier: ToolWindow] = [:]

    private let window: NSWindow
    private var onClose: (() -> Void)?

    /// `content` receives a closure that closes the window.
    static func show<Content: View>(
        title: String,
        size: CGSize,
        minSize: CGSize,
        onClose: (() -> Void)? = nil,
        @ViewBuilder content: (_ close: @escaping @MainActor () -> Void) -> Content
    ) {
        let controller = ToolWindow(title: title, size: size, minSize: minSize)
        controller.onClose = onClose
        let hosting = NSHostingView(rootView: content { [weak controller] in controller?.window.close() })
        controller.window.contentView = hosting
        open[ObjectIdentifier(controller.window)] = controller
        controller.window.center()
        NSApp.activate()
        controller.window.makeKeyAndOrderFront(nil)
        Log.app.info("Opened tool window: \(title, privacy: .public)")
    }

    private init(title: String, size: CGSize, minSize: CGSize) {
        window = NSWindow(
            contentRect: CGRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        super.init()
        window.title = title
        window.minSize = minSize
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(Theme.windowBackground)
        window.delegate = self
    }

    func windowWillClose(_ notification: Notification) {
        onClose?()
        onClose = nil
        Self.open[ObjectIdentifier(window)] = nil
    }
}

/// The footer shared by all editors: a quiet „Zrušit“ and the orange confirm button.
struct EditorFooter: View {
    let confirmTitle: String
    var isConfirmEnabled = true
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        HStack {
            Spacer()
            Button("Zrušit", action: onCancel)
                .buttonStyle(QuietButtonStyle())
                .keyboardShortcut(.cancelAction)
            Button(confirmTitle, action: onConfirm)
                .buttonStyle(PrimaryPillButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(!isConfirmEnabled)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(Theme.windowBackground)
        .overlay(alignment: .top) { Theme.hairline.frame(height: 1) }
    }
}

/// Shown instead of an editor when the file cannot be opened.
struct EditorMessageView: View {
    let message: String
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Text(message)
                .font(.system(size: 14))
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
            Button("Zavřít", action: onClose)
                .buttonStyle(PrimaryPillButtonStyle())
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.windowBackground)
    }
}
