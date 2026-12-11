import CoreGraphics
import Observation
import SwiftUI

/// Decodes an image off the main thread for an editor (the same pixels the job will process).
struct EditorImage: @unchecked Sendable {
    let image: CGImage

    static func load(_ url: URL) async throws -> EditorImage {
        try await Task.detached(priority: .userInitiated) {
            EditorImage(image: try ImageEngine.load(url).image)
        }.value
    }
}

// MARK: - Model

@MainActor
@Observable
final class CropModel {
    enum Lock: Hashable {
        case free, original
        case aspect(CropAspect)

        var label: String {
            switch self {
            case .free: "Volný"
            case .original: "Původní"
            case .aspect(let aspect): aspect.label
            }
        }

        static let all: [Lock] = [.free, .original] + CropAspect.presets.map { .aspect($0) }
    }

    enum State { case loading, ready, failed }

    let url: URL
    private(set) var state = State.loading
    private(set) var image: CGImage?
    private(set) var selection = CropSelection(bounds: CGSize(width: 1, height: 1))
    var lock = Lock.free {
        didSet { applyLock() }
    }

    init(url: URL) {
        self.url = url
    }

    var imageSize: CGSize {
        image.map { CGSize(width: $0.width, height: $0.height) } ?? .zero
    }

    var isChanged: Bool {
        selection.pixelRect.size != imageSize || selection.pixelRect.origin != .zero
    }

    func load() async {
        do {
            let loaded = try await EditorImage.load(url)
            image = loaded.image
            selection = CropSelection(bounds: CGSize(width: loaded.image.width, height: loaded.image.height))
            state = .ready
        } catch {
            Log.engine.error("Crop editor could not load the image: \(error.localizedDescription, privacy: .public)")
            state = .failed
        }
    }

    func drag(_ handle: CropSelection.Handle, to point: CGPoint) {
        selection.drag(handle, to: point)
    }

    func move(by delta: CGSize) {
        selection.move(by: delta)
    }

    private func applyLock() {
        switch lock {
        case .free: selection.setRatio(nil)
        case .original: selection.setRatio(Double(imageSize.width / max(imageSize.height, 1)))
        case .aspect(let aspect): selection.setRatio(aspect.ratio(forImageSize: imageSize))
        }
    }
}

// MARK: - Window

enum CropEditorWindow {
    @MainActor
    static func show(for url: URL, onConfirm: @escaping @MainActor (CGRect) -> Void) {
        let model = CropModel(url: url)
        ToolWindow.show(
            title: "Oříznout – \(url.lastPathComponent)",
            size: CGSize(width: 860, height: 680), minSize: CGSize(width: 560, height: 460)
        ) { close in
            CropEditorView(model: model, onCancel: close, onConfirm: { rect in
                close()
                onConfirm(rect)
            })
        }
    }
}

// MARK: - Views

struct CropEditorView: View {
    @Bindable var model: CropModel
    let onCancel: () -> Void
    let onConfirm: (CGRect) -> Void

    var body: some View {
        switch model.state {
        case .loading:
            ProgressView().controlSize(.large)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.windowBackground)
                .task { await model.load() }
        case .failed:
            EditorMessageView(message: "Tenhle obrázek se nepodařilo otevřít.", onClose: onCancel)
        case .ready:
            VStack(spacing: 0) {
                toolbar
                if let image = model.image {
                    CropCanvas(model: model, image: image)
                        .padding(20)
                }
                EditorFooter(
                    confirmTitle: "Oříznout", isConfirmEnabled: model.isChanged, onCancel: onCancel,
                    onConfirm: { onConfirm(model.selection.pixelRect) }
                )
            }
            .background(Theme.windowBackground)
        }
    }

    private var toolbar: some View {
        HStack(spacing: 14) {
            Picker("Poměr stran", selection: $model.lock) {
                ForEach(CropModel.Lock.all, id: \.self) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 380)
            Spacer()
            let rect = model.selection.pixelRect
            Text("\(Int(rect.width)) × \(Int(rect.height)) px")
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(Theme.accent)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) { Theme.hairline.frame(height: 1) }
    }
}

/// The image with a draggable crop frame. Drag inside to move, drag a handle to resize.
private struct CropCanvas: View {
    @Bindable var model: CropModel
    let image: CGImage

    private enum Grab {
        case handle(CropSelection.Handle)
        case move
    }

    @State private var grab: Grab?
    @State private var lastTranslation = CGSize.zero
    private let hitRadius: CGFloat = 16

    var body: some View {
        GeometryReader { proxy in
            let layout = FitLayout(container: proxy.size, content: model.imageSize)
            ZStack(alignment: .topLeading) {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: layout.fitted.width, height: layout.fitted.height)
                    .offset(x: layout.fitted.minX, y: layout.fitted.minY)
                Canvas { context, _ in
                    draw(into: &context, layout: layout)
                }
                .allowsHitTesting(false)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in change(value, layout: layout) }
                    .onEnded { _ in
                        grab = nil
                        lastTranslation = .zero
                    }
            )
        }
    }

    // MARK: Drawing

    private func viewRect(layout: FitLayout) -> CGRect {
        let rect = model.selection.rect
        return CGRect(
            x: layout.fitted.minX + rect.minX * layout.scale, y: layout.fitted.minY + rect.minY * layout.scale,
            width: rect.width * layout.scale, height: rect.height * layout.scale
        )
    }

    private func handles(for rect: CGRect) -> [(CropSelection.Handle, CGPoint)] {
        let locked = model.selection.lockedRatio != nil
        return CropSelection.Handle.allCases.compactMap { handle in
            if locked, !handle.isCorner { return nil }
            let point: CGPoint
            switch handle {
            case .topLeft: point = CGPoint(x: rect.minX, y: rect.minY)
            case .top: point = CGPoint(x: rect.midX, y: rect.minY)
            case .topRight: point = CGPoint(x: rect.maxX, y: rect.minY)
            case .right: point = CGPoint(x: rect.maxX, y: rect.midY)
            case .bottomRight: point = CGPoint(x: rect.maxX, y: rect.maxY)
            case .bottom: point = CGPoint(x: rect.midX, y: rect.maxY)
            case .bottomLeft: point = CGPoint(x: rect.minX, y: rect.maxY)
            case .left: point = CGPoint(x: rect.minX, y: rect.midY)
            }
            return (handle, point)
        }
    }

    private func draw(into context: inout GraphicsContext, layout: FitLayout) {
        let crop = viewRect(layout: layout)
        var dim = Path()
        dim.addRect(layout.fitted)
        dim.addRect(crop)
        context.fill(dim, with: .color(.black.opacity(0.6)), style: FillStyle(eoFill: true))
        context.stroke(Path(crop), with: .color(.white), lineWidth: 1.5)
        var thirds = Path()
        for step in 1...2 {
            let fraction = CGFloat(step) / 3
            thirds.move(to: CGPoint(x: crop.minX + crop.width * fraction, y: crop.minY))
            thirds.addLine(to: CGPoint(x: crop.minX + crop.width * fraction, y: crop.maxY))
            thirds.move(to: CGPoint(x: crop.minX, y: crop.minY + crop.height * fraction))
            thirds.addLine(to: CGPoint(x: crop.maxX, y: crop.minY + crop.height * fraction))
        }
        context.stroke(thirds, with: .color(.white.opacity(0.35)), lineWidth: 0.75)
        for (_, point) in handles(for: crop) {
            let square = CGRect(x: point.x - 5, y: point.y - 5, width: 10, height: 10)
            context.fill(Path(roundedRect: square, cornerRadius: 2), with: .color(Theme.accent))
            context.stroke(Path(roundedRect: square, cornerRadius: 2), with: .color(.white), lineWidth: 1)
        }
    }

    // MARK: Gestures

    private func change(_ value: DragGesture.Value, layout: FitLayout) {
        if grab == nil {
            let crop = viewRect(layout: layout)
            if let hit = handles(for: crop).first(where: { hypot($0.1.x - value.startLocation.x, $0.1.y - value.startLocation.y) <= hitRadius }) {
                grab = .handle(hit.0)
            } else if crop.contains(value.startLocation) {
                grab = .move
            }
            lastTranslation = .zero
        }
        switch grab {
        case .handle(let handle):
            model.drag(handle, to: layout.imagePoint(fromView: value.location))
        case .move:
            let delta = CGSize(
                width: (value.translation.width - lastTranslation.width) / layout.scale,
                height: (value.translation.height - lastTranslation.height) / layout.scale
            )
            model.move(by: delta)
            lastTranslation = value.translation
        case nil:
            break
        }
    }
}

/// Aspect-fit of an image in a container: where it sits in view coordinates and the view-per-pixel scale.
struct FitLayout {
    let fitted: CGRect
    let scale: CGFloat

    init(container: CGSize, content: CGSize) {
        guard content.width > 0, content.height > 0, container.width > 0, container.height > 0 else {
            fitted = .zero
            scale = 1
            return
        }
        scale = min(container.width / content.width, container.height / content.height)
        let size = CGSize(width: content.width * scale, height: content.height * scale)
        fitted = CGRect(
            x: (container.width - size.width) / 2, y: (container.height - size.height) / 2,
            width: size.width, height: size.height
        )
    }

    func imagePoint(fromView point: CGPoint) -> CGPoint {
        CGPoint(x: (point.x - fitted.minX) / scale, y: (point.y - fitted.minY) / scale)
    }

    func normalizedPoint(fromView point: CGPoint) -> CGPoint {
        guard fitted.width > 0, fitted.height > 0 else { return .zero }
        return CGPoint(
            x: min(max((point.x - fitted.minX) / fitted.width, 0), 1),
            y: min(max((point.y - fitted.minY) / fitted.height, 0), 1)
        )
    }
}
