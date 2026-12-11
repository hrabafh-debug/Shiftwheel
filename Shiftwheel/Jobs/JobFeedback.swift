import AppKit
import UserNotifications

/// Sound and haptics at the end of a job, honouring the settings.
@MainActor
enum JobSounds {
    static func playSuccess() {
        guard UserDefaults.standard.bool(forKey: SettingsKey.soundsEnabled.rawValue) else { return }
        NSSound(named: "Glass")?.play()
        Haptics.perform(.levelChange)
    }

    static func playFailure() {
        guard UserDefaults.standard.bool(forKey: SettingsKey.soundsEnabled.rawValue) else { return }
        NSSound(named: "Basso")?.play()
        Haptics.perform(.generic)
    }
}

/// Banner delegate: shows banners even though the app is an agent, and reveals the result when one is clicked.
final class NotificationCenterDelegate: NSObject, UNUserNotificationCenterDelegate, Sendable {
    static let revealActionID = "reveal-in-finder"
    static let categoryID = "job-done"
    static let pathKey = "path"

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner]
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        guard let path = response.notification.request.content.userInfo[Self.pathKey] as? String else { return }
        let url = URL(fileURLWithPath: path)
        await MainActor.run { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }
}

/// User notifications with a „Zobrazit ve Finderu“ button. The permission itself lives in `NotificationPermission`;
/// when it is missing the notification is skipped and the HUD (always shown) is the only feedback.
@MainActor
final class NotificationService {
    private let delegate = NotificationCenterDelegate()
    let permission: NotificationPermission

    init(permission: NotificationPermission = NotificationPermission()) {
        self.permission = permission
    }

    func configure() {
        let center = UNUserNotificationCenter.current()
        center.delegate = delegate
        let reveal = UNNotificationAction(identifier: NotificationCenterDelegate.revealActionID, title: "Zobrazit ve Finderu")
        center.setNotificationCategories([
            UNNotificationCategory(identifier: NotificationCenterDelegate.categoryID, actions: [reveal], intentIdentifiers: []),
        ])
    }

    func post(title: String, body: String, revealing url: URL?) async {
        await permission.post(title: title, body: body, revealing: url)
    }
}
