import AppKit

/// „AirDrop“: hands the dropped items to the system AirDrop window.
@MainActor
final class AirDropAction: NSObject, NSSharingServiceDelegate {
    var onFailure: (String) -> Void = { _ in }
    /// Services must stay alive until their window is done.
    private var active: [NSSharingService] = []

    func send(_ urls: [URL]) {
        guard let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: urls) else {
            onFailure("AirDrop teď není k dispozici. Zkontroluj, že máš zapnuté Wi-Fi a Bluetooth.")
            return
        }
        service.delegate = self
        active.append(service)
        NSApp.activate()
        service.perform(withItems: urls)
    }

    func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
        active.removeAll { $0 === sharingService }
    }

    func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: any Error) {
        active.removeAll { $0 === sharingService }
        let nsError = error as NSError
        // Closing the AirDrop window is not a failure.
        guard !(nsError.domain == NSCocoaErrorDomain && nsError.code == NSUserCancelledError) else { return }
        Log.app.error("AirDrop failed: \(error.localizedDescription, privacy: .public)")
        onFailure("Přes AirDrop se to nepodařilo odeslat.")
    }
}
