import SwiftUI

@main
struct ShiftwheelApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra("Shiftwheel", systemImage: "steeringwheel") {
            MenuBarContent(
                permission: appDelegate.permission,
                onShowOnboarding: { appDelegate.showOnboarding() }
            )
        }

        Settings {
            SettingsView()
                .environment(appDelegate.permission)
                .environment(appDelegate.toolLocator)
        }
    }
}
