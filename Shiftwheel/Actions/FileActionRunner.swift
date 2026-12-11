import AppKit

/// The petals of the „Akce“ page (besides „Cesta“). Raw values are the petal ids – phase 8 may persist them.
enum FileAction: String, CaseIterable, Sendable {
    case airDrop = "airdrop"
    case pin
    case copyTo = "copy-to"
    case moveTo = "move-to"
    case terminal

    /// Text in the centre of the wheel while the petal is highlighted.
    var hint: String {
        switch self {
        case .airDrop: "Poslat AirDropem"
        case .pin: "Připnout nad okna"
        case .copyTo: "Kopírovat do…"
        case .moveTo: "Přesunout do…"
        case .terminal: "Otevřít v Terminálu"
        }
    }
}

/// Runs the actions dropped on the „Akce“ page. They work for any file or folder.
@MainActor
final class FileActionRunner {
    private let jobCenter: JobCenter
    private let airDrop = AirDropAction()
    private let pinnedFiles = PinnedFilesController()

    init(jobCenter: JobCenter) {
        self.jobCenter = jobCenter
        airDrop.onFailure = { [weak jobCenter] message in jobCenter?.showFailure(message) }
    }

    func perform(_ action: FileAction, urls: [URL]) {
        guard !urls.isEmpty else { return }
        Log.wheel.info("Action \(action.rawValue, privacy: .public) for \(urls.count) item(s)")
        switch action {
        case .airDrop:
            airDrop.send(urls)
        case .pin:
            pinnedFiles.pin(urls, near: NSEvent.mouseLocation)
        case .copyTo:
            transfer(.copy, urls: urls)
        case .moveTo:
            transfer(.move, urls: urls)
        case .terminal:
            TerminalAction.perform(urls: urls, choice: PreferencesStore.shared.current.actions.terminal) { [weak jobCenter] message in jobCenter?.showFailure(message) }
        }
    }

    /// Favourite folders from the settings that exist right now.
    static func favoriteFolders(_ preferences: Preferences = PreferencesStore.shared.current) -> [URL] {
        preferences.actions.favoriteFolders
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
            .filter(FileTransfer.isDirectory)
    }

    private func transfer(_ mode: FileTransfer.Mode, urls: [URL]) {
        DestinationMenu.present(mode: mode, favorites: Self.favoriteFolders()) { [weak jobCenter] folder in
            jobCenter?.submit(TransferOperation(mode: mode, destination: folder), urls: urls)
        }
    }
}
