import AppKit

/// Text for the centre pill: size of a single file, „Složka“, or the item count.
enum DragSummary {
    static func text(for urls: [URL]) -> String {
        guard urls.count == 1, let url = urls.first else { return countText(urls.count) }
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .fileSizeKey])
        if values?.isDirectory == true, values?.isPackage != true {
            return "Složka"
        }
        if let size = values?.fileSize {
            return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
        }
        return countText(1)
    }

    /// Czech plural: 1 soubor, 2–4 soubory, 5+ souborů.
    static func countText(_ count: Int) -> String {
        switch count {
        case 1: "1 soubor"
        case 2...4: "\(count) soubory"
        default: "\(count) souborů"
        }
    }
}

/// „Kopírovat cestu“: puts the POSIX paths of the dropped items on the clipboard, one per line.
enum CopyPathAction {
    static func text(for urls: [URL]) -> String {
        urls.map { url in
            var path = url.path(percentEncoded: false)
            if path.count > 1, path.hasSuffix("/") {
                path.removeLast()
            }
            return path
        }
        .joined(separator: "\n")
    }

    @MainActor
    @discardableResult
    static func perform(urls: [URL], pasteboard: NSPasteboard = .general) -> Bool {
        guard !urls.isEmpty else { return false }
        pasteboard.clearContents()
        return pasteboard.setString(text(for: urls), forType: .string)
    }
}
