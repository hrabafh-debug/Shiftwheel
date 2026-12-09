import Foundation

/// Archive formats recognised on input. Everything except single-file GZIP is read by `bsdtar` (libarchive).
enum ArchiveFormat: String, CaseIterable, Sendable, Hashable {
    case zip, tar, tarGz, tarBz2, tarXz, gz, sevenZip, rar

    /// Recognises an archive from its whole file name (`.tar.gz` needs more than the last extension).
    init?(fileName: String) {
        let name = fileName.lowercased()
        let suffixes: [(String, ArchiveFormat)] = [
            (".tar.gz", .tarGz), (".tgz", .tarGz), (".tar.bz2", .tarBz2), (".tbz2", .tarBz2), (".tbz", .tarBz2),
            (".tar.xz", .tarXz), (".txz", .tarXz), (".tar", .tar), (".zip", .zip), (".gz", .gz),
            (".7z", .sevenZip), (".rar", .rar),
        ]
        guard let match = suffixes.first(where: { name.hasSuffix($0.0) && name.count > $0.0.count }) else { return nil }
        self = match.1
    }

    init?(url: URL) {
        self.init(fileName: url.lastPathComponent)
    }

    var isSingleFileCompression: Bool { self == .gz }

    /// URL whose last extension, when removed, leaves the archive's base name (`foo.tar.gz` → `foo.tar` → `foo`).
    func namingURL(for url: URL) -> URL {
        switch self {
        case .tarGz, .tarBz2, .tarXz:
            url.lastPathComponent.lowercased().contains(".tar.") ? url.deletingPathExtension() : url
        default: url
        }
    }
}

/// Archives Shiftwheel can create.
enum ArchiveTarget: String, CaseIterable, Sendable, Hashable {
    case zip, tarGz, tar, gz

    var label: String {
        switch self {
        case .zip: "ZIP"
        case .tarGz: "TAR.GZ"
        case .tar: "TAR"
        case .gz: "GZ"
        }
    }

    var fileExtension: String {
        switch self {
        case .zip: "zip"
        case .tarGz: "tar.gz"
        case .tar: "tar"
        case .gz: "gz"
        }
    }
}
