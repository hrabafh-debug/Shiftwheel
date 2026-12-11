import AppKit
import Observation
import PDFKit
import SwiftUI

// MARK: - Model

@MainActor
@Observable
final class PageEditorModel {
    enum State { case loading, ready, failed(String) }

    let url: URL
    private(set) var state = State.loading
    private(set) var plan = PagePlan(pageCount: 0)
    private(set) var pageCount = 0
    private(set) var thumbnails: [Int: NSImage] = [:]
    @ObservationIgnored private var document: PDFDocument?

    init(url: URL) {
        self.url = url
    }

    func load() {
        do {
            let opened = try PDFToolsEngine.open(url)
            document = opened
            pageCount = opened.pageCount
            plan = PagePlan(pageCount: opened.pageCount)
            state = .ready
        } catch let error as JobError {
            state = .failed(error.errorDescription ?? "Tohle PDF se nepodařilo otevřít.")
        } catch {
            state = .failed("Tohle PDF se nepodařilo otevřít.")
        }
    }

    /// Thumbnails are made when a cell first appears, so a long document opens at once.
    func loadThumbnail(for sourceIndex: Int) {
        guard thumbnails[sourceIndex] == nil, let page = document?.page(at: sourceIndex) else { return }
        thumbnails[sourceIndex] = page.thumbnail(of: CGSize(width: 240, height: 320), for: .mediaBox)
    }

    private func index(of id: Int) -> Int? {
        plan.entries.firstIndex { $0.id == id }
    }

    func move(_ id: Int, onto targetID: Int) {
        guard let from = index(of: id), let to = index(of: targetID), from != to else { return }
        plan.move(from: from, to: to)
    }

    func shift(_ id: Int, by step: Int) {
        guard let from = index(of: id) else { return }
        plan.move(from: from, to: from + step)
    }

    func rotate(_ id: Int, by degrees: Int) {
        guard let index = index(of: id) else { return }
        plan.rotate(at: index, by: degrees)
    }

    func remove(_ id: Int) {
        guard let index = index(of: id) else { return }
        plan.remove(at: index)
    }

    func reverse() { plan.reverse() }
    func reset() { plan = PagePlan(pageCount: pageCount) }
}

// MARK: - Window

enum PageEditorWindow {
    @MainActor
    static func show(for url: URL, onConfirm: @escaping @MainActor (PagePlan) -> Void) {
        let model = PageEditorModel(url: url)
        ToolWindow.show(
            title: "Stránky – \(url.lastPathComponent)",
            size: CGSize(width: 860, height: 660), minSize: CGSize(width: 520, height: 420)
        ) { close in
            PageEditorView(model: model, onCancel: close, onConfirm: { plan in
                close()
                onConfirm(plan)
            })
        }
    }
}

// MARK: - Views

struct PageEditorView: View {
    @Bindable var model: PageEditorModel
    let onCancel: () -> Void
    let onConfirm: (PagePlan) -> Void

    var body: some View {
        switch model.state {
        case .loading:
            ProgressView().controlSize(.large)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.windowBackground)
                .task { model.load() }
        case .failed(let message):
            EditorMessageView(message: message, onClose: onCancel)
        case .ready:
            VStack(spacing: 0) {
                toolbar
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 190), spacing: 16)], spacing: 16) {
                        ForEach(Array(model.plan.entries.enumerated()), id: \.element.id) { position, entry in
                            PageCell(model: model, entry: entry, position: position, isLast: position == model.plan.entries.count - 1)
                        }
                    }
                    .padding(20)
                }
                EditorFooter(
                    confirmTitle: "Uložit PDF",
                    isConfirmEnabled: !model.plan.entries.isEmpty && !model.plan.isIdentity,
                    onCancel: onCancel,
                    onConfirm: { onConfirm(model.plan) }
                )
            }
            .background(Theme.windowBackground)
        }
    }

    private var toolbar: some View {
        HStack(spacing: 14) {
            Text("\(model.plan.entries.count) z \(model.pageCount) stránek")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.accent)
            Text("Přetahuj stránky myší, nebo je posouvej šipkami.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.tertiaryText)
            Spacer()
            Button("Obrátit pořadí") { model.reverse() }
                .buttonStyle(QuietButtonStyle())
            Button("Vrátit původní") { model.reset() }
                .buttonStyle(QuietButtonStyle())
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) { Theme.hairline.frame(height: 1) }
    }
}

private struct PageCell: View {
    let model: PageEditorModel
    let entry: PageEntry
    let position: Int
    let isLast: Bool
    @State private var isTargeted = false

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.06))
                if let image = model.thumbnails[entry.sourceIndex] {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .padding(8)
                        .rotationEffect(.degrees(Double(entry.extraRotation)))
                        .animation(.spring(duration: 0.25), value: entry.extraRotation)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(width: 150, height: 150)
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(isTargeted ? Theme.accent : Theme.hairline, lineWidth: isTargeted ? 2 : 1)
            )
            .onAppear { model.loadThumbnail(for: entry.sourceIndex) }

            HStack(spacing: 10) {
                cellButton("chevron.left", label: "Posunout dřív", disabled: position == 0) { model.shift(entry.id, by: -1) }
                cellButton("rotate.left", label: "Otočit doleva") { model.rotate(entry.id, by: -90) }
                Text("\(position + 1)")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Theme.secondaryText)
                    .frame(minWidth: 22)
                cellButton("rotate.right", label: "Otočit doprava") { model.rotate(entry.id, by: 90) }
                cellButton("chevron.right", label: "Posunout později", disabled: isLast) { model.shift(entry.id, by: 1) }
                cellButton("trash", label: "Smazat stránku") { model.remove(entry.id) }
            }
        }
        .draggable("\(entry.id)")
        .dropDestination(for: String.self) { items, _ in
            guard let first = items.first, let id = Int(first) else { return false }
            model.move(id, onto: entry.id)
            return true
        } isTargeted: { isTargeted = $0 }
    }

    private func cellButton(_ symbol: String, label: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(disabled ? Theme.tertiaryText : Theme.secondaryText)
                .frame(width: 18, height: 18)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel(label)
    }
}
