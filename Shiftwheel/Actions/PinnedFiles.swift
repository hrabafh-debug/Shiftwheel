import AppKit
import SwiftUI

/// Size and position of a pinned window.
enum PinnedPanelGeometry {
    static let width: CGFloat = 220
    static let headerHeight: CGFloat = 34
    static let singleHeight: CGFloat = 124
    static let rowHeight: CGFloat = 34
    static let footerHeight: CGFloat = 44
    static let maxVisibleRows = 5
    private static let margin: CGFloat = 12
    private static let cascadeStep: CGFloat = 26

    static func size(itemCount: Int) -> CGSize {
        guard itemCount > 1 else { return CGSize(width: width, height: headerHeight + singleHeight) }
        let rows = CGFloat(min(itemCount, maxVisibleRows))
        return CGSize(width: width, height: headerHeight + rows * rowHeight + footerHeight + 8)
    }

    /// Next to the cursor, stepped down for every window already pinned, and always fully on the screen.
    /// Screen coordinates: origin bottom-left.
    static func frame(size: CGSize, near cursor: CGPoint, alreadyPinned: Int, within visible: CGRect) -> CGRect {
        let step = CGFloat(alreadyPinned % 8) * cascadeStep
        let x = cursor.x + margin + step
        let y = cursor.y - size.height - margin - step
        return CGRect(
            x: min(max(x, visible.minX + margin), max(visible.maxX - size.width - margin, visible.minX)),
            y: min(max(y, visible.minY + margin), max(visible.maxY - size.height - margin, visible.minY)),
            width: size.width, height: size.height
        )
    }
}

/// „Připnout“: small always-on-top windows holding the dropped items, from which they can be dragged out again.
/// They only reference the files – closing a window or dragging out of it never moves or deletes anything.
@MainActor
final class PinnedFilesController {
    private var panels: [PinnedPanel] = []

    func pin(_ urls: [URL], near cursor: CGPoint) {
        guard !urls.isEmpty else { return }
        let screen = NSScreen.screens.first { NSMouseInRect(cursor, $0.frame, false) } ?? NSScreen.main
        let size = PinnedPanelGeometry.size(itemCount: urls.count)
        let frame = PinnedPanelGeometry.frame(
            size: size, near: cursor, alreadyPinned: panels.count,
            within: screen?.visibleFrame ?? CGRect(origin: cursor, size: size)
        )
        let panel = PinnedPanel(frame: frame)
        let view = PinnedFilesView(urls: urls) { [weak self, weak panel] in
            guard let panel else { return }
            self?.close(panel)
        }
        panel.contentView = FirstClickHostingView(rootView: view)
        panels.append(panel)
        panel.orderFrontRegardless()
        Log.app.info("Pinned \(urls.count) item(s)")
    }

    private func close(_ panel: PinnedPanel) {
        panel.orderOut(nil)
        panels.removeAll { $0 === panel }
    }
}

private final class PinnedPanel: NSPanel {
    init(frame: CGRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .floating
        isFloatingPanel = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// The panel never becomes key, so the first click has to count.
private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct PinnedFilesView: View {
    let urls: [URL]
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            header
            if urls.count == 1, let url = urls.first {
                single(url)
            } else {
                list
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.disc.opacity(0.97))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
        .environment(\.colorScheme, .dark)
    }

    private var header: some View {
        ZStack {
            WindowMoveHandle()
            HStack(spacing: 6) {
                Image(systemName: "pin.fill")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Theme.accent)
                Text(urls.count == 1 ? "Připnuto" : DragSummary.countText(urls.count))
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.secondaryText)
            }
            .allowsHitTesting(false)
            HStack {
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Theme.secondaryText)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Zavřít")
            }
            .padding(.horizontal, 8)
        }
        .frame(height: PinnedPanelGeometry.headerHeight)
    }

    private func single(_ url: URL) -> some View {
        VStack(spacing: 8) {
            FileIcon(url: url, size: 64)
            Text(url.lastPathComponent)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(2)
                .truncationMode(.middle)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity)
        .frame(height: PinnedPanelGeometry.singleHeight)
        .overlay(FileDragSource(urls: [url]))
        .help("Přetáhni soubor, kam potřebuješ")
    }

    private var list: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(urls, id: \.self) { url in
                        HStack(spacing: 8) {
                            FileIcon(url: url, size: 22)
                            Text(url.lastPathComponent)
                                .font(.system(size: 12))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 12)
                        .frame(height: PinnedPanelGeometry.rowHeight)
                        .overlay(FileDragSource(urls: [url]))
                    }
                }
            }
            Label("Přetáhnout vše", systemImage: "square.stack.3d.up.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: PinnedPanelGeometry.footerHeight - 12)
                .background(Capsule(style: .continuous).fill(Theme.segment))
                .overlay(FileDragSource(urls: urls))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
        }
    }
}

private struct FileIcon: View {
    let url: URL
    let size: CGFloat

    var body: some View {
        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path(percentEncoded: false)))
            .resizable()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// Lets the borderless window be moved by its header.
private struct WindowMoveHandle: NSViewRepresentable {
    final class HandleView: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }

    func makeNSView(context: Context) -> HandleView { HandleView() }
    func updateNSView(_ view: HandleView, context: Context) {}
}

/// Transparent layer that starts a real file drag (several files at once, which SwiftUI's `onDrag` cannot do).
private struct FileDragSource: NSViewRepresentable {
    let urls: [URL]

    func makeNSView(context: Context) -> FileDragSourceView { FileDragSourceView() }

    func updateNSView(_ view: FileDragSourceView, context: Context) {
        view.urls = urls
    }
}

private final class FileDragSourceView: NSView, NSDraggingSource {
    var urls: [URL] = []
    private var mouseDownEvent: NSEvent?
    private static let dragThreshold: CGFloat = 3
    private static let iconSize: CGFloat = 48

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        mouseDownEvent = event
        if event.clickCount == 2 { reveal() }
    }

    override func mouseUp(with event: NSEvent) {
        mouseDownEvent = nil
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownEvent else { return }
        let dx = event.locationInWindow.x - start.locationInWindow.x
        let dy = event.locationInWindow.y - start.locationInWindow.y
        guard hypot(dx, dy) >= Self.dragThreshold else { return }
        mouseDownEvent = nil

        let existing = existingURLs
        guard !existing.isEmpty else {
            NSSound.beep()
            return
        }
        let origin = convert(start.locationInWindow, from: nil)
        let items = existing.enumerated().map { index, url in
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            // A small fan of icons when several files are dragged.
            let fan = CGFloat(min(index, 4)) * 4
            let frame = CGRect(
                x: origin.x - Self.iconSize / 2 + fan, y: origin.y - Self.iconSize / 2 - fan,
                width: Self.iconSize, height: Self.iconSize
            )
            item.setDraggingFrame(frame, contents: NSWorkspace.shared.icon(forFile: url.path(percentEncoded: false)))
            return item
        }
        beginDraggingSession(with: items, event: start, source: self)
    }

    /// Copy or link only: dragging out of a pinned window must never move the original away.
    func draggingSession(
        _ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        [.copy, .link]
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        menu.addItem(ClosureMenuItem(title: "Zobrazit ve Finderu") { [weak self] in self?.reveal() })
        menu.addItem(ClosureMenuItem(title: "Kopírovat cestu") { [weak self] in
            guard let self else { return }
            CopyPathAction.perform(urls: self.urls)
        })
        return menu
    }

    private var existingURLs: [URL] {
        urls.filter { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) }
    }

    private func reveal() {
        let existing = existingURLs
        guard !existing.isEmpty else {
            NSSound.beep()
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting(existing)
    }
}
