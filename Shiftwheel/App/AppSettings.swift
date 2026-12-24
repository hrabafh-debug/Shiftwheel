import Foundation

/// UserDefaults keys. Raw values are persisted – never rename them.
enum SettingsKey: String {
    case hasCompletedOnboarding
    case soundsEnabled
    case hapticsEnabled
    case wheelScale
    case openingPage
    case keepWheelOnShiftRelease
    /// `WheelPage.persistentID` of the page where the last action ran (for OpeningPage.lastUsed).
    case lastUsedPage
    /// Paths of the folders last picked for „Kopírovat do…“ / „Přesunout do…“, newest first.
    case recentDestinations
}

/// Which wheel page Shift opens.
enum OpeningPage: String, CaseIterable, Identifiable {
    case convert
    case lastUsed

    var id: String { rawValue }

    var title: String {
        switch self {
        case .convert: "Vždy první stránku"
        case .lastUsed: "Naposledy použitou stránku"
        }
    }
}

enum AppSettings {
    static let wheelScaleRange: ClosedRange<Double> = 0.8...1.4

    static var defaults: [String: Any] {
        [
            SettingsKey.soundsEnabled.rawValue: true,
            SettingsKey.hapticsEnabled.rawValue: true,
            SettingsKey.wheelScale.rawValue: 1.0,
            SettingsKey.openingPage.rawValue: OpeningPage.convert.rawValue,
            SettingsKey.keepWheelOnShiftRelease.rawValue: true,
        ]
    }

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: defaults)
    }
}
