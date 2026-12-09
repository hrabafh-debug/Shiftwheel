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
        case .toolMissing(let tool): "Chybí nástroj \(tool.executableName). Nainstaluj ho přes Homebrew: brew install \(tool.brewFormula)."
        case .toolFailed(let tool, _): "Nástroj \(tool.executableName) skončil chybou."
        case .encoderMissing(let encoder): "Tvůj ffmpeg neumí kódovat \(encoder). Přeinstaluj ho přes Homebrew: brew reinstall ffmpeg."
        case .noAudioTrack: "V tomhle souboru není žádná zvuková stopa."
        case .iCloudNotDownloaded: "Soubor je jen v iCloudu a nepodařilo se ho stáhnout. Zkontroluj připojení a zkus to znovu."
        case .cannotWrite: "Do téhle složky nejde ukládat."
        case .diskFull: "Na disku není dost místa."
        case .writeFailed: "Výsledek se nepodařilo uložit."
        case .unknown: "Něco se nepovedlo."
        }
    }

    var logDetail: String {
        switch self {
        case .toolFailed(let tool, let detail): "\(tool.executableName): \(detail)"
        case .writeFailed(let code): "write failed, errno \(code)"
        case .unknown(let detail), .cannotEncode(let detail), .encoderMissing(let detail): detail
        default: String(describing: self)
        }
    }
}
