import Testing
@testable import Shiftwheel

struct MonitorStatusTests {
    @Test func everythingRunningIsActive() {
        #expect(MonitorState.evaluate(trusted: true, keyTap: .healthy, dragMonitorRunning: true) == .active)
    }

    @Test func missingPermissionWinsOverEverythingElse() {
        #expect(MonitorState.evaluate(trusted: false, keyTap: .healthy, dragMonitorRunning: true) == .noPermission)
        #expect(MonitorState.evaluate(trusted: false, keyTap: .invalid, dragMonitorRunning: false) == .noPermission)
    }

    @Test(arguments: [KeyTapHealth.missing, .disabled, .invalid])
    func brokenKeyTapIsReported(health: KeyTapHealth) {
        let state = MonitorState.evaluate(trusted: true, keyTap: health, dragMonitorRunning: true)
        #expect(state == .keyTapBroken(health))
        #expect(!state.isActive)
        #expect(state.title.hasPrefix("Nefunguje"))
    }

    @Test func stoppedDragMonitorIsReported() {
        #expect(MonitorState.evaluate(trusted: true, keyTap: .healthy, dragMonitorRunning: false) == .dragMonitorStopped)
    }

    @Test func titlesAreDistinct() {
        let states: [MonitorState] = [.active, .noPermission, .keyTapBroken(.disabled), .keyTapBroken(.invalid),
                                      .keyTapBroken(.missing), .dragMonitorStopped]
        #expect(Set(states.map(\.title)).count == states.count)
    }

    @Test @MainActor func statusUpdatesOnlyOnChange() {
        let status = MonitorStatus()
        #expect(status.state == .active)
        status.update(.dragMonitorStopped)
        #expect(status.state == .dragMonitorStopped)
        status.update(.active)
        #expect(status.state == .active)
    }

    @Test @MainActor func unstartedKeyMonitorReportsMissingTap() {
        let monitor = KeyMonitor()
        #expect(monitor.health == .missing)
        #expect(!monitor.isRunning)
    }
}
