import AppKit

/// What the system drag pasteboard carries for the current drag.
enum DragContent: Equatable, Sendable {
    /// Empty pasteboard.
    case nothing
    /// Files or folders that exist on disk.
    case files([URL])
    /// Anything else: text, web links, images from a browser, promised files…
    case other
}

enum DragPasteboardClassifier {
    static func classify(
        _ pasteboard: NSPasteboard,
        fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) }
    ) -> DragContent {
        guard let types = pasteboard.types, !types.isEmpty else { return .nothing }
        // Browsers put the web address next to (sometimes temporary) file data – never treat that as a file drag.
        if carriesWebURL(pasteboard) { return .other }
        let urls = fileURLs(in: pasteboard)
        guard !urls.isEmpty, urls.allSatisfy(fileExists) else { return .other }
        return .files(urls)
    }

    /// File URLs on the pasteboard, with Finder's file reference URLs (`file:///.file/id=…`) resolved to paths.
    static func fileURLs(in pasteboard: NSPasteboard) -> [URL] {
        let objects = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) ?? []
        return objects.compactMap { object in
            guard let url = object as? NSURL else { return nil }
            return (url.filePathURL ?? url as URL).standardizedFileURL
        }
    }

    private static func carriesWebURL(_ pasteboard: NSPasteboard) -> Bool {
        guard let string = pasteboard.string(forType: .URL),
              let scheme = URL(string: string)?.scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }
}
