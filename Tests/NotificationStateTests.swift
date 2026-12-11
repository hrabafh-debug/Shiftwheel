import Testing
import UserNotifications
@testable import Shiftwheel

struct NotificationStateTests {
    @Test(arguments: [
        (UNAuthorizationStatus.notDetermined, NotificationState.notDetermined),
        (.denied, .denied),
        (.authorized, .authorized),
        (.provisional, .authorized),
    ])
    func mapsSystemStatus(status: UNAuthorizationStatus, expected: NotificationState) {
        #expect(NotificationState.from(status) == expected)
    }

    @Test func onlyAuthorizedCanPost() {
        #expect(NotificationState.authorized.canPost)
        for state in [NotificationState.unknown, .notDetermined, .denied] {
            #expect(!state.canPost)
        }
    }

    @Test func everyStateHasSummary() {
        for state in [NotificationState.unknown, .notDetermined, .authorized, .denied] {
            #expect(!state.summary.isEmpty)
        }
    }
}
