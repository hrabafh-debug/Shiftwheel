import AppKit

/// Trackpad haptics, honouring the „Haptika“ setting.
@MainActor
enum Haptics {
    static func perform(_ pattern: NSHapticFeedbackManager.FeedbackPattern) {
        guard UserDefaults.standard.bool(forKey: SettingsKey.hapticsEnabled.rawValue) else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }
}

/// Soft tick when the pointer moves onto a petal („Zvuk při najetí na dílek“ in Vzhled kolečka).
@MainActor
enum HoverSound {
    private static let sound: NSSound? = {
        let sound = NSSound(named: "Tink")
        sound?.volume = 0.25
        return sound
    }()

    static func play() {
        guard let sound else { return }
        sound.stop()
        sound.play()
    }
}
