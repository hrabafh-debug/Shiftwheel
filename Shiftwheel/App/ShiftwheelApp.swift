import SwiftUI

@main
struct ShiftwheelApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuBarContent(
                permission: appDelegate.permission,
                status: appDelegate.monitorStatus,
                onShowSettings: { appDelegate.showSettings() },
                onShowOnboarding: { appDelegate.showOnboarding() }
            )
        } label: {
            Image("MenuBarIcon")
                .accessibilityLabel("Shiftwheel")
        }
        // The settings window is our own (`SettingsWindowController`); ⌘, in the app menu opens it too.
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Nastavení…") { appDelegate.showSettings() }
                    .keyboardShortcut(",")
            }
        }
    }
}
