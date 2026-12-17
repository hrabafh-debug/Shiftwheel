import Observation

/// State of the key event tap.
enum KeyTapHealth: Equatable, Sendable {
    /// No tap was created (or creating it failed).
    case missing
    /// The tap exists but the system switched it off (timeout / user input) and it did not come back.
    case disabled
    /// The tap's mach port died (e.g. after the permission was toggled or the session changed).
    case invalid
    case healthy
}

/// Whether the gesture can work right now, shown in the menu bar.
enum MonitorState: Equatable, Sendable {
    case active
    case noPermission
    case keyTapBroken(KeyTapHealth)
    case dragMonitorStopped

    static func evaluate(trusted: Bool, keyTap: KeyTapHealth, dragMonitorRunning: Bool) -> MonitorState {
        guard trusted else { return .noPermission }
        guard keyTap == .healthy else { return .keyTapBroken(keyTap) }
        guard dragMonitorRunning else { return .dragMonitorStopped }
        return .active
    }

    var isActive: Bool { self == .active }

    /// One line for the menu bar menu.
    var title: String {
        switch self {
        case .active: "Sledování aktivní – táhni soubor a podrž Shift"
        case .noPermission: "Nefunguje: chybí oprávnění Zpřístupnění"
        case .keyTapBroken(.disabled): "Nefunguje: systém vypnul sledování kláves"
        case .keyTapBroken(.invalid): "Nefunguje: sledování kláves se přerušilo"
        case .keyTapBroken: "Nefunguje: nelze sledovat klávesy"
        case .dragMonitorStopped: "Nefunguje: neběží sledování tažení"
        }
    }

    /// Short reason for logs.
    var logDescription: String {
        switch self {
        case .active: "active"
        case .noPermission: "no accessibility permission"
        case .keyTapBroken(let health): "key tap \(health)"
        case .dragMonitorStopped: "drag monitor stopped"
        }
    }
}

/// Observable face of the monitor state for the menu bar; written by `WheelController`.
@MainActor
@Observable
final class MonitorStatus {
    private(set) var state: MonitorState = .active
    /// Set by `WheelController`; the menu item „Restartovat sledování“ calls it.
    @ObservationIgnored var restart: (@MainActor () -> Void)?

    func update(_ state: MonitorState) {
        guard state != self.state else { return }
        if state.isActive {
            Log.app.notice("Gesture monitoring active again (was: \(self.state.logDescription, privacy: .public))")
        } else {
            Log.app.error("Gesture monitoring not working: \(state.logDescription, privacy: .public)")
        }
        self.state = state
    }
}
