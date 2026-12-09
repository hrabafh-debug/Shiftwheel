import AppKit
import ApplicationServices
import Observation

/// Tracks the Accessibility (AX) trust state. Polls once per second so the UI refreshes
/// on its own as soon as the user flips the switch in System Settings – no relaunch needed.
@MainActor
@Observable
final class AccessibilityPermission {
    private(set) var isTrusted: Bool
    @ObservationIgnored private var pollTask: Task<Void, Never>?

    private static let settingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    )

    init() {
        isTrusted = AXIsProcessTrusted()
        startPolling()
    }

    /// Shows the system prompt (first time only) and opens the Accessibility pane.
    func requestAccess() {
        // Literal value of kAXTrustedCheckOptionPrompt; the global is not concurrency-safe in Swift 6.
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        isTrusted = AXIsProcessTrustedWithOptions(options)
        if !isTrusted {
            openSystemSettings()
        }
    }

    func openSystemSettings() {
        guard let url = Self.settingsURL else { return }
        NSWorkspace.shared.open(url)
    }

    func refresh() {
        let trusted = AXIsProcessTrusted()
        guard trusted != isTrusted else { return }
        isTrusted = trusted
        Log.permissions.info("Accessibility trust changed: \(trusted)")
    }

    private func startPolling() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self else { return }
                self.refresh()
            }
        }
    }
}
