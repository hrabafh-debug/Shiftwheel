import Foundation
import ServiceManagement
import Testing
@testable import Shiftwheel

struct LaunchAtLoginTests {
    @Test func recognisesApplicationsFolders() {
        #expect(LaunchAtLogin.isInstalled(at: URL(fileURLWithPath: "/Applications/Shiftwheel.app")))
        let home = FileManager.default.homeDirectoryForCurrentUser
        #expect(LaunchAtLogin.isInstalled(at: home.appendingPathComponent("Applications/Shiftwheel.app")))
        #expect(!LaunchAtLogin.isInstalled(at: home.appendingPathComponent("Projekty/Shiftwheel/build/Shiftwheel.app")))
        #expect(!LaunchAtLogin.isInstalled(at: URL(fileURLWithPath: "/Applications2/Shiftwheel.app")))
    }

    @Test func hintsOnlyWhenNeeded() {
        let installed = URL(fileURLWithPath: "/Applications/Shiftwheel.app")
        let build = URL(fileURLWithPath: "/tmp/build/Shiftwheel.app")
        #expect(LaunchAtLogin.hint(status: .enabled, bundleURL: installed) == nil)
        #expect(LaunchAtLogin.hint(status: .notRegistered, bundleURL: installed) == nil)
        #expect(LaunchAtLogin.hint(status: .enabled, bundleURL: build)?.contains("make install") == true)
        #expect(LaunchAtLogin.hint(status: .requiresApproval, bundleURL: installed)?.contains("Položky přihlášení") == true)
    }
}
