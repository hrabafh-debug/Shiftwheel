import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let permission = AccessibilityPermission()
    let toolLocator = ToolLocatorModel()
    let notificationPermission = NotificationPermission()
    let monitorStatus = MonitorStatus()
    private let onboarding = OnboardingWindowController()
    private lazy var settingsWindow = SettingsWindowController { [unowned self] in
        AnyView(
            SettingsView()
                .environment(self.permission)
                .environment(self.toolLocator)
                .environment(self.notificationPermission)
        )
    }
    private var wheelController: WheelController?
    private(set) var jobCenter: JobCenter?

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppSettings.registerDefaults()
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        Log.app.notice("Shiftwheel \(version, privacy: .public) launched, accessibility trusted: \(self.permission.isTrusted)")

        guard !Self.isRunningTests else { return }

        let jobCenter = JobCenter(notificationPermission: notificationPermission)
        jobCenter.configureNotifications()
        Task { await notificationPermission.requestIfNeeded() }
        self.jobCenter = jobCenter
        let controller = WheelController(permission: permission, jobCenter: jobCenter, status: monitorStatus)
        controller.start()
        wheelController = controller

        let completed = UserDefaults.standard.bool(forKey: SettingsKey.hasCompletedOnboarding.rawValue)
        if !completed || !permission.isTrusted {
            showOnboarding()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        jobCenter?.shutdown()
    }

    func showSettings() {
        settingsWindow.show()
    }

    /// Opening the app again (Finder, Launchpad, Spotlight, `open -a Shiftwheel`) shows the settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard !Self.isRunningTests else { return false }
        showSettings()
        return false
    }

    func showOnboarding() {
        onboarding.show(permission: permission) {
            UserDefaults.standard.set(true, forKey: SettingsKey.hasCompletedOnboarding.rawValue)
        }
    }

    /// True when the app is hosting a unit-test bundle; UI must not pop up then.
    private static var isRunningTests: Bool {
        let env = ProcessInfo.processInfo.environment
        return env["XCTestConfigurationFilePath"] != nil || env["XCTestBundlePath"] != nil
    }
}
