import Foundation
import ServiceManagement

@MainActor
enum LaunchAtLogin {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    /// Czech hint shown under the toggle, or nil when everything is fine.
    static var hint: String? {
        hint(status: SMAppService.mainApp.status, bundleURL: Bundle.main.bundleURL)
    }

    static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }

    /// True for apps installed in a global or per-user Applications folder (login items work reliably only there).
    nonisolated static func isInstalled(at bundleURL: URL) -> Bool {
        let path = bundleURL.standardizedFileURL.path(percentEncoded: false)
        var home = FileManager.default.homeDirectoryForCurrentUser.path(percentEncoded: false)
        if home.hasSuffix("/") { home.removeLast() }
        return path.hasPrefix("/Applications/") || path.hasPrefix(home + "/Applications/")
    }

    nonisolated static func hint(status: SMAppService.Status, bundleURL: URL) -> String? {
        if status == .requiresApproval {
            return "Povol Shiftwheel v Nastavení systému → Obecné → Položky přihlášení."
        }
        if !isInstalled(at: bundleURL) {
            return "Aplikace neběží z /Applications, takže se po přihlášení nemusí spustit. Nainstaluj ji příkazem make install."
        }
        return nil
    }
}
