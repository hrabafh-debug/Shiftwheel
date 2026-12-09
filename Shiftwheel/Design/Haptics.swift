import AppKit

/// Trackpad haptics, honouring the „Haptika“ setting.
@MainActor
enum Haptics {
    static func perform(_ pattern: NSHapticFeedbackManager.FeedbackPattern) {
        guard UserDefaults.standard.bool(forKey: SettingsKey.hapticsEnabled.rawValue) else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }
}
