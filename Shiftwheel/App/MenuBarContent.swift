import SwiftUI

struct MenuBarContent: View {
    let permission: AccessibilityPermission
    let onShowOnboarding: () -> Void

    var body: some View {
        if permission.isTrusted {
            Text("Připraveno – táhni soubor a podrž Shift")
        } else {
            Text("Chybí oprávnění Zpřístupnění")
            Button("Povolit Zpřístupnění…") { permission.requestAccess() }
        }

        Divider()

        Button("Průvodce…", action: onShowOnboarding)
        SettingsLink { Text("Nastavení…") }
            .keyboardShortcut(",")

        Divider()

        Button("Ukončit Shiftwheel") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
