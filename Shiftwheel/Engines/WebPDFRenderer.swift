import AppKit
import WebKit

/// HTML (and Markdown turned into HTML) → a paginated A4 PDF laid out by WebKit: styles, tables, images and web fonts
/// look as they do in Safari, and text stays selectable. Scripts are off – a converted file must not run code.
@MainActor
final class WebPDFRenderer: NSObject, WKNavigationDelegate {
    private static let paper = NSSize(width: 595.276, height: 841.89)
    private static let margin: CGFloat = 40
    private static let loadTimeout: Duration = .seconds(20)

    private let webView: WKWebView
    private let window: NSWindow
    private var loading: CheckedContinuation<Void, any Error>?
    private var printing: CheckedContinuation<Bool, Never>?

    private override init() {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.websiteDataStore = .nonPersistent()
        let frame = NSRect(origin: .zero, size: NSSize(width: Self.paper.width - 2 * Self.margin, height: Self.paper.height))
        webView = WKWebView(frame: frame, configuration: configuration)
        window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
        super.init()
        window.isReleasedWhenClosed = false
        // Paper is white: a page with a dark-mode stylesheet must not come out dark.
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = webView
        webView.navigationDelegate = self
    }

    /// `readAccess` is the folder relative images and styles are loaded from.
    static func render(html: URL, readAccess: URL, to destination: URL) async throws {
        let renderer = WebPDFRenderer()
        try await renderer.load(html, readAccess: readAccess)
        try Task.checkCancellation()
        guard await renderer.printPDF(to: destination) else { throw JobError.cannotEncode("PDF") }
    }

    private func load(_ html: URL, readAccess: URL) async throws {
        let timeout = Task { [weak self] in
            try await Task.sleep(for: Self.loadTimeout)
            // A remote picture that never arrives must not hang the job; print what is there.
            self?.webView.stopLoading()
            self?.finishLoading(.success(()))
        }
        defer { timeout.cancel() }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                guard !Task.isCancelled else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                loading = continuation
                webView.loadFileURL(html, allowingReadAccessTo: readAccess)
            }
        } onCancel: {
            Task { @MainActor in
                self.finishLoading(.failure(CancellationError()))
                self.webView.stopLoading()
            }
        }
    }

    private func finishLoading(_ result: Result<Void, any Error>) {
        loading?.resume(with: result)
        loading = nil
    }

    private func printPDF(to destination: URL) async -> Bool {
        let info = NSPrintInfo()
        info.paperSize = Self.paper
        info.topMargin = Self.margin
        info.bottomMargin = Self.margin
        info.leftMargin = Self.margin
        info.rightMargin = Self.margin
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = destination

        let operation = webView.printOperation(with: info)
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        operation.canSpawnSeparateThread = true
        // Without a frame WebKit's print view is empty and the result has blank pages.
        operation.view?.frame = NSRect(origin: .zero, size: Self.paper)
        return await withCheckedContinuation { continuation in
            printing = continuation
            operation.runModal(
                for: window, delegate: self,
                didRun: #selector(printOperationDidRun(_:success:contextInfo:)), contextInfo: nil
            )
        }
    }

    // AppKit may call this from the printing thread.
    @objc nonisolated private func printOperationDidRun(
        _ operation: NSPrintOperation, success: Bool, contextInfo: UnsafeMutableRawPointer?
    ) {
        Task { @MainActor in
            self.printing?.resume(returning: success)
            self.printing = nil
        }
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation?) {
        finishLoading(.success(()))
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation?, withError error: any Error) {
        finishLoading(.failure(error))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation?, withError error: any Error) {
        finishLoading(.failure(error))
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        finishLoading(.failure(JobError.corrupt))
    }
}
