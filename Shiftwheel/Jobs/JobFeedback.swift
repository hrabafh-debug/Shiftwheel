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

/// User notifications with a „Zobrazit ve Finderu“ button. Authorization is requested on the first job result.
@MainActor
final class NotificationService {
    private let delegate = NotificationCenterDelegate()
    private var isAuthorized: Bool?

    func configure() {
        let center = UNUserNotificationCenter.current()
        center.delegate = delegate
        let reveal = UNNotificationAction(identifier: NotificationCenterDelegate.revealActionID, title: "Zobrazit ve Finderu")
        center.setNotificationCategories([
            UNNotificationCategory(identifier: NotificationCenterDelegate.categoryID, actions: [reveal], intentIdentifiers: []),
        ])
    }

    func post(title: String, body: String, revealing url: URL?) async {
        let center = UNUserNotificationCenter.current()
        if isAuthorized == nil {
            do {
                isAuthorized = try await center.requestAuthorization(options: [.alert])
            } catch {
                Log.jobs.error("Notification authorization failed: \(error.localizedDescription, privacy: .public)")
                isAuthorized = false
            }
        }
        guard isAuthorized == true else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        if let url {
            content.categoryIdentifier = NotificationCenterDelegate.categoryID
            content.userInfo = [NotificationCenterDelegate.pathKey: url.path(percentEncoded: false)]
        }
        do {
            try await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        } catch {
            Log.jobs.error("Could not post notification: \(error.localizedDescription, privacy: .public)")
        }
    }
}
