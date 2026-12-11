import SwiftUI

@main
struct ShiftwheelApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuBarContent(
                permission: appDelegate.permission,
                onShowOnboarding: { appDelegate.showOnboarding() }
            )
        } label: {
            Image("MenuBarIcon")
                .accessibilityLabel("Shiftwheel")
        }

        Settings {
            SettingsView()
                .environment(appDelegate.permission)
                .environment(appDelegate.toolLocator)
                .environment(appDelegate.notificationPermission)
        }
    }
}
