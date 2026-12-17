import SwiftUI

struct MenuBarContent: View {
    let permission: AccessibilityPermission
    let status: MonitorStatus
    let onShowSettings: () -> Void
    let onShowOnboarding: () -> Void

    var body: some View {
        if !permission.isTrusted {
            Label("Nefunguje: chybí oprávnění Zpřístupnění", systemImage: "exclamationmark.triangle")
            Button("Povolit Zpřístupnění…") { permission.requestAccess() }
        } else if status.state.isActive {
            Label(status.state.title, systemImage: "checkmark.circle")
        } else {
            Label(status.state.title, systemImage: "exclamationmark.triangle")
        }
        Button("Restartovat sledování") { status.restart?() }

        Divider()

        Button("Průvodce…", action: onShowOnboarding)
        Button("Nastavení…", action: onShowSettings)
            .keyboardShortcut(",")

        Divider()

        Button("Ukončit Shiftwheel") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
