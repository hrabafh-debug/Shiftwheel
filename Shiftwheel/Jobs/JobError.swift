import Foundation

/// Everything that can go wrong in a job. `errorDescription` is the human Czech text shown to the user;
/// `logDetail` is for `Log.*` only.
enum JobError: Error, LocalizedError, Sendable, Equatable {
    /// The user (or app quit) stopped the job – never shown as an error.
    case cancelled
    case inputMissing
    case unreadable
    case corrupt
    case passwordProtected
    case unsupportedInput
    case cannotEncode(String)
    case toolMissing(ExternalTool)
    case toolFailed(ExternalTool, detail: String)
    case encoderMissing(String)
    case noAudioTrack
    case iCloudNotDownloaded
    case cannotWrite
    case diskFull
    case writeFailed(code: Int32)
    /// A built-in tool (textutil, bsdtar, gzip…) failed; `detail` is for the log.
    case conversionFailed(tool: String, detail: String)
    case noText
    case cannotExtract
    case unsafeArchive
    case notAFile
    /// Nothing to do for this file; the associated text is the (Czech) explanation shown to the user.
    case notApplicable(String)
    case noSubject
    case noRecognizedText
    case noQRCode
    /// The folder picked for a copy or move is gone.
    case destinationMissing
    /// A move whose copy does not match the original – the original was kept.
    case copyIncomplete
    /// A move whose copy is complete, but the original could not be removed.
    case originalNotRemoved
    case unknown(String)

    var errorDescription: String? {
        switch self {
        case .cancelled: "Zrušeno."
        case .inputMissing: "Tenhle soubor už neexistuje."
        case .unreadable: "Tenhle soubor se nepodařilo otevřít. Zkontroluj oprávnění."
        case .corrupt: "Tenhle soubor je poškozený."
        case .passwordProtected: "Tenhle soubor je chráněný heslem."
        case .unsupportedInput: "Tenhle typ souboru zatím neumím převést."
        case .cannotEncode(let format): "Obrázek se nepodařilo uložit jako \(format)."
        case .toolMissing(let tool): "Chybí nástroj \(tool.executableName). Nainstaluj ho přes Homebrew: \(tool.brewInstallCommand)."
        case .toolFailed(let tool, _): "Nástroj \(tool.executableName) skončil chybou."
        case .encoderMissing(let encoder): "Tvůj ffmpeg neumí kódovat \(encoder). Přeinstaluj ho přes Homebrew: brew reinstall ffmpeg."
        case .noAudioTrack: "V tomhle souboru není žádná zvuková stopa."
        case .iCloudNotDownloaded: "Soubor je jen v iCloudu a nepodařilo se ho stáhnout. Zkontroluj připojení a zkus to znovu."
        case .cannotWrite: "Do téhle složky nejde ukládat."
        case .diskFull: "Na disku není dost místa."
        case .writeFailed: "Výsledek se nepodařilo uložit."
        case .conversionFailed: "Soubor se nepodařilo převést. Možná je poškozený."
        case .noText: "V tomhle PDF není žádný text (možná jde o sken)."
        case .cannotExtract: "Archiv se nepodařilo rozbalit. Je poškozený nebo ve formátu, který systém neumí."
        case .unsafeArchive: "Archiv obsahuje cesty mimo cílovou složku, proto ho nerozbaluju."
        case .notAFile: "Tohle jde zabalit jen jako ZIP nebo TAR – GZ umí jen jednotlivé soubory."
        case .notApplicable(let reason): reason
        case .noSubject: "Nenašel jsem na obrázku žádný předmět v popředí."
        case .noRecognizedText: "Na obrázku jsem nenašel žádný text."
        case .noQRCode: "Na obrázku jsem nenašel žádný QR kód."
        case .destinationMissing: "Cílová složka už neexistuje."
        case .copyIncomplete: "Kopie neodpovídá originálu (možná se mezitím změnil). Originál zůstal na místě."
        case .originalNotRemoved: "Zkopírováno, ale originál se nepodařilo smazat. Zkontroluj, že na původním místě nic nechybí."
        case .unknown: "Něco se nepovedlo."
        }
    }

    var logDetail: String {
        switch self {
        case .toolFailed(let tool, let detail): "\(tool.executableName): \(detail)"
        case .writeFailed(let code): "write failed, errno \(code)"
        case .conversionFailed(let tool, let detail): "\(tool): \(detail)"
        case .unknown(let detail), .cannotEncode(let detail), .encoderMissing(let detail), .notApplicable(let detail): detail
        default: String(describing: self)
        }
    }
}
