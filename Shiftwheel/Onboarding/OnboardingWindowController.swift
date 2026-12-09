import AppKit
import SwiftUI

/// Borderless "stadium" window hosting the onboarding flow.
@MainActor
final class OnboardingWindowController {
    private var window: NSWindow?

    func show(permission: AccessibilityPermission, onComplete: @escaping @MainActor () -> Void) {
        if let window {
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            return
        }

        let view = OnboardingView(permission: permission) { [weak self] completed in
            if completed {
                onComplete()
            }
            self?.close()
        }

        let window = StadiumWindow(
            contentRect: NSRect(origin: .zero, size: OnboardingView.size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = NSHostingView(rootView: view)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.center()
        self.window = window

        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        window.invalidateShadow()
    }

    private func close() {
        window?.close()
        window = nil
    }
}

/// Borderless windows refuse key status by default; the onboarding needs keyboard input.
final class StadiumWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}
