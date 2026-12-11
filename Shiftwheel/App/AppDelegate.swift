import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let permission = AccessibilityPermission()
    let toolLocator = ToolLocatorModel()
    let notificationPermission = NotificationPermission()
    private let onboarding = OnboardingWindowController()
    private var wheelController: WheelController?
    private(set) var jobCenter: JobCenter?

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppSettings.registerDefaults()
        Log.app.info("Shiftwheel launched, accessibility trusted: \(self.permission.isTrusted)")

        guard !Self.isRunningTests else { return }

        let jobCenter = JobCenter(notificationPermission: notificationPermission)
        jobCenter.configureNotifications()
        Task { await notificationPermission.requestIfNeeded() }
        self.jobCenter = jobCenter
        let controller = WheelController(permission: permission, jobCenter: jobCenter)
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
