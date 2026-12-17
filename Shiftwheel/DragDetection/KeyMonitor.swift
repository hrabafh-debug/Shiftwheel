import AppKit
import CoreGraphics

/// Keys that control the open wheel. Matched by physical key position (same on QWERTY and QWERTZ).
enum WheelKey: Equatable, Sendable {
    case previousPage
    case nextPage
    case cancel

    private static let keyCodeQ: Int64 = 12
    private static let keyCodeE: Int64 = 14
    private static let keyCodeEscape: Int64 = 53

    init?(keyCode: Int64) {
        switch keyCode {
        case Self.keyCodeQ: self = .previousPage
        case Self.keyCodeE: self = .nextPage
        case Self.keyCodeEscape: self = .cancel
        default: return nil
        }
    }
}

/// Active session event tap: reports Shift changes and, only while the wheel is open, swallows Q/E/Esc so they
/// never reach the app under the cursor. Requires the Accessibility permission. Runs on the main run loop.
@MainActor
final class KeyMonitor {
    var onShiftChange: (@MainActor (Bool) -> Void)?
    var onWheelKey: (@MainActor (WheelKey) -> Void)?

    /// While true, Q/E/Esc key events are consumed.
    var isWheelOpen = false
    private(set) var isShiftDown = false

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    /// Key codes whose key-down we swallowed; their key-up is swallowed too, even if the wheel closed meanwhile.
    private var swallowedKeyCodes: Set<Int64> = []

    var isRunning: Bool { tap != nil }
    /// Logged once per failure streak so a watchdog retry does not flood the log.
    private var hasLoggedFailure = false

    /// Whether the tap still delivers events. A tap can exist but be switched off by the system, or its port can die.
    var health: KeyTapHealth {
        guard let tap else { return .missing }
        guard CFMachPortIsValid(tap) else { return .invalid }
        return CGEvent.tapIsEnabled(tap: tap) ? .healthy : .disabled
    }

    /// Re-enables a disabled tap, or recreates a missing / dead one. Returns the health afterwards.
    @discardableResult
    func repair() -> KeyTapHealth {
        switch health {
        case .healthy:
            return .healthy
        case .disabled:
            if let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            if health == .healthy {
                Log.keys.notice("Key event tap was disabled; re-enabled by the watchdog")
                return .healthy
            }
            stop()
            start()
        case .invalid, .missing:
            stop()
            start()
        }
        return health
    }

    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }
        let mask = (CGEventMask(1) << CGEventType.keyDown.rawValue)
            | (CGEventMask(1) << CGEventType.keyUp.rawValue)
            | (CGEventMask(1) << CGEventType.flagsChanged.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: keyEventTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            if !hasLoggedFailure {
                hasLoggedFailure = true
                Log.keys.error("Could not create the key event tap (Accessibility not granted?)")
            }
            return false
        }
        hasLoggedFailure = false
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        runLoopSource = source
        isShiftDown = NSEvent.modifierFlags.contains(.shift)
        Log.keys.notice("Key event tap started")
        return true
    }

    func stop() {
        guard let tap else { return }
        if CFMachPortIsValid(tap) {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        CFMachPortInvalidate(tap)
        self.tap = nil
        runLoopSource = nil
        swallowedKeyCodes.removeAll()
        isShiftDown = false
        Log.keys.notice("Key event tap stopped")
    }

    /// Returns true when the event must be swallowed.
    fileprivate func handle(_ type: CGEventType, keyCode: Int64, flags: CGEventFlags, isRepeat: Bool) -> Bool {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            Log.keys.notice("Key event tap was disabled by the system; re-enabled")
            return false
        case .flagsChanged:
            let shift = flags.contains(.maskShift)
            if shift != isShiftDown {
                isShiftDown = shift
                onShiftChange?(shift)
            }
            return false
        case .keyDown:
            guard isWheelOpen, let key = WheelKey(keyCode: keyCode) else { return false }
            swallowedKeyCodes.insert(keyCode)
            if !isRepeat {
                onWheelKey?(key)
            }
            return true
        case .keyUp:
            return swallowedKeyCodes.remove(keyCode) != nil
        default:
            return false
        }
    }
}

/// C callback of the event tap. The tap's run loop source lives on the main run loop, so this runs on the main thread.
private func keyEventTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let monitor = Unmanaged<KeyMonitor>.fromOpaque(userInfo).takeUnretainedValue()
    let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
    let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
    let flags = event.flags
    let swallow = MainActor.assumeIsolated {
        monitor.handle(type, keyCode: keyCode, flags: flags, isRepeat: isRepeat)
    }
    return swallow ? nil : Unmanaged.passUnretained(event)
}
