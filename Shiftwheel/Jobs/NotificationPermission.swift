import AppKit
import Observation
import UserNotifications

/// What we know about the system's notification permission for this app.
enum NotificationState: Equatable, Sendable {
    /// Not asked yet / status not read yet.
    case unknown
    /// The system has not been asked; the next request shows the prompt.
    case notDetermined
    case authorized
    /// The user denied it (or the system refuses without a prompt) – only System Settings can change that.
    case denied

    var canPost: Bool { self == .authorized }

    /// Maps the system status. `provisional` delivers quietly, which is good enough for banners.
    static func from(_ status: UNAuthorizationStatus) -> NotificationState {
        switch status {
        case .notDetermined: .notDetermined
        case .denied: .denied
        case .authorized, .provisional: .authorized
        @unknown default: .unknown
        }
    }

    /// Czech text for the settings pane.
    var summary: String {
        switch self {
        case .unknown: "Zjišťuji…"
        case .notDetermined: "Zatím nepovoleno"
        case .authorized: "Povoleno"
        case .denied: "Zakázáno v Nastavení systému"
        }
    }
}

/// Tracks and requests the notification permission. Without it the app falls back to the progress HUD (always shown).
@MainActor
@Observable
final class NotificationPermission {
    private(set) var state: NotificationState = .unknown
    @ObservationIgnored private var requested = false

    private static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")

    /// Reads the current status without prompting.
    func refresh() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        Log.jobs.info("Notification settings: status=\(settings.authorizationStatus.rawValue) alert=\(settings.alertSetting.rawValue) style=\(settings.alertStyle.rawValue)")
        apply(NotificationState.from(settings.authorizationStatus))
    }

    /// Asks the system once per launch while the status is still undetermined. An accessory (LSUIElement) app has
    /// no key window, so it is activated first – otherwise the permission prompt can stay hidden behind other apps.
    func requestIfNeeded() async {
        await refresh()
        guard state == .notDetermined, !requested else { return }
        requested = true
        NSApp.activate()
        do {
            let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            Log.jobs.info("Notification authorization answered: granted=\(granted)")
        } catch {
            Log.jobs.error("Notification authorization failed: \(error.localizedDescription, privacy: .public)")
        }
        await refresh()
    }

    /// Posts a banner when allowed; otherwise does nothing and the HUD is the only feedback.
    func post(title: String, body: String, revealing url: URL?) async {
        await requestIfNeeded()
        guard state.canPost else {
            Log.jobs.info("Notification skipped (\(String(describing: self.state), privacy: .public)); HUD only")
            return
        }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        if let url {
            content.categoryIdentifier = NotificationCenterDelegate.categoryID
            content.userInfo = [NotificationCenterDelegate.pathKey: url.path(percentEncoded: false)]
        }
        do {
            try await UNUserNotificationCenter.current().add(
                UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            )
        } catch {
            Log.jobs.error("Could not post notification: \(error.localizedDescription, privacy: .public)")
        }
    }

    func sendTest() async {
        await post(title: "Shiftwheel", body: "Takhle vypadá oznámení po dokončení úlohy.", revealing: nil)
    }

    func openSystemSettings() {
        guard let url = Self.settingsURL else { return }
        NSWorkspace.shared.open(url)
    }

    private func apply(_ new: NotificationState) {
        guard new != state else { return }
        state = new
        Log.jobs.info("Notification state: \(String(describing: new), privacy: .public)")
    }
}
