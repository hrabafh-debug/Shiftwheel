import CoreGraphics
import Observation
import SwiftUI

// MARK: - Model

@MainActor
@Observable
final class AnnotateModel {
    enum Tool: CaseIterable, Hashable {
        case redact, rectangle, arrow, text

        var label: String {
            switch self {
            case .redact: "Začernit"
            case .rectangle: "Rámeček"
            case .arrow: "Šipka"
            case .text: "Text"
            }
        }

        var symbol: String {
            switch self {
            case .redact: "eye.slash.fill"
            case .rectangle: "rectangle"
            case .arrow: "arrow.up.right"
            case .text: "textformat"
            }
        }
    }

    enum State { case loading, ready, failed }

    let url: URL
    private(set) var state = State.loading
    private(set) var image: CGImage?
    private(set) var annotations: [Annotation] = []
    private(set) var draft: Annotation?
    var tool: Tool
    var color = AnnotationColor.red

    init(url: URL, tool: Tool = .redact) {
        self.url = url
        self.tool = tool
    }

    var imageSize: CGSize {
        image.map { CGSize(width: $0.width, height: $0.height) } ?? .zero
    }

    func load() async {
        do {
            image = try await EditorImage.load(url).image
            state = .ready
        } catch {
            Log.engine.error("Annotate editor could not load the image: \(error.localizedDescription, privacy: .public)")
            state = .failed
        }
    }

    func beginDrag(at point: CGPoint) {
        let kind: AnnotationKind
        switch tool {
        case .redact: kind = .redact
        case .rectangle: kind = .rectangle
        case .arrow: kind = .arrow
        case .text: return
        }
        draft = Annotation(kind: kind, start: point, end: point, color: color)
    }

    func updateDrag(to point: CGPoint) {
        draft?.end = point
    }

    func endDrag() {
        defer { draft = nil }
        guard let draft, !draft.isEmpty else { return }
        annotations.append(draft)
    }

    func addText(_ text: String, at point: CGPoint) {
        let annotation = Annotation(kind: .text(text), start: point, end: point, color: color)
        guard !annotation.isEmpty else { return }
        annotations.append(annotation)
    }

    func undo() {
        _ = annotations.popLast()
    }

    func clear() {
        annotations.removeAll()
    }
}

// MARK: - Window

enum AnnotateEditorWindow {
    @MainActor
    static func show(for url: URL, onConfirm: @escaping @MainActor ([Annotation]) -> Void) {
        let model = AnnotateModel(url: url)
        ToolWindow.show(
            title: "Anotace – \(url.lastPathComponent)",
            size: CGSize(width: 900, height: 700), minSize: CGSize(width: 640, height: 480)
        ) { close in
            AnnotateEditorView(model: model, onCancel: close, onConfirm: { annotations in
                close()
                onConfirm(annotations)
            })
        }
    }
}

// MARK: - Views

struct AnnotateEditorView: View {
    @Bindable var model: AnnotateModel
    let onCancel: () -> Void
    let onConfirm: ([Annotation]) -> Void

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
                    AnnotateCanvas(model: model, image: image)
                        .padding(20)
                }
                hint
                EditorFooter(
                    confirmTitle: "Uložit", isConfirmEnabled: !model.annotations.isEmpty, onCancel: onCancel,
                    onConfirm: { onConfirm(model.annotations) }
                )
            }
            .background(Theme.windowBackground)
        }
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            ForEach(AnnotateModel.Tool.allCases, id: \.self) { tool in
                Button {
                    model.tool = tool
                } label: {
                    Label(tool.label, systemImage: tool.symbol)
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(model.tool == tool ? Theme.accent : Color.white.opacity(0.09)))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }
            if model.tool != .redact {
                Divider().frame(height: 18)
                ForEach(Array(AnnotationColor.palette.enumerated()), id: \.offset) { _, color in
                    Button {
                        model.color = color
                    } label: {
                        Circle().fill(Color(cgColor: color.cgColor))
                            .frame(width: 18, height: 18)
                            .overlay(Circle().strokeBorder(Color.white.opacity(model.color == color ? 1 : 0.25), lineWidth: model.color == color ? 2 : 1))
                    }
                    .buttonStyle(.plain)
                }
            }
            Spacer()
            Button {
                model.undo()
            } label: {
                Image(systemName: "arrow.uturn.backward")
            }
            .buttonStyle(QuietButtonStyle())
            .keyboardShortcut("z", modifiers: .command)
            .disabled(model.annotations.isEmpty)
            .accessibilityLabel("Zpět")
            Button("Smazat vše") { model.clear() }
                .buttonStyle(QuietButtonStyle())
                .disabled(model.annotations.isEmpty)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) { Theme.hairline.frame(height: 1) }
    }

    private var hint: some View {
        Text(model.tool == .redact
             ? "Začernění se vypálí do pixelů: pod černým obdélníkem nezůstane v uloženém souboru nic. Metadata (GPS, EXIF) se neukládají."
             : model.tool == .text ? "Klikni, kam má text přijít, napiš ho a potvrď Enterem." : "Táhni myší přes obrázek.")
            .font(.system(size: 11.5))
            .foregroundStyle(Theme.tertiaryText)
            .padding(.bottom, 12)
            .padding(.horizontal, 20)
    }
}

private struct AnnotateCanvas: View {
    @Bindable var model: AnnotateModel
    let image: CGImage

    @State private var pendingText: CGPoint?
    @State private var textValue = ""
    @FocusState private var textFocused: Bool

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
                    for annotation in model.annotations + (model.draft.map { [$0] } ?? []) {
                        draw(annotation, in: &context, layout: layout)
                    }
                }
                .allowsHitTesting(false)
                if let pending = pendingText {
                    textField(at: pending, layout: layout)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard layout.fitted.contains(value.startLocation) else { return }
                        if model.draft == nil, model.tool != .text {
                            model.beginDrag(at: layout.normalizedPoint(fromView: value.startLocation))
                        }
                        model.updateDrag(to: layout.normalizedPoint(fromView: value.location))
                    }
                    .onEnded { value in
                        guard layout.fitted.contains(value.startLocation) else { return }
                        if model.tool == .text {
                            commitText()
                            pendingText = layout.normalizedPoint(fromView: value.startLocation)
                            textValue = ""
                            textFocused = true
                        } else {
                            model.endDrag()
                        }
                    }
            )
        }
    }

    private func commitText() {
        if let pending = pendingText {
            model.addText(textValue, at: pending)
        }
        pendingText = nil
        textValue = ""
    }

    private func textField(at point: CGPoint, layout: FitLayout) -> some View {
        let fontSize = AnnotationRenderer.fontSize(forImageSize: model.imageSize) * layout.scale
        return TextField("Text", text: $textValue)
            .textFieldStyle(.plain)
            .font(.system(size: fontSize, weight: .bold))
            .foregroundStyle(Color(cgColor: model.color.cgColor))
            .focused($textFocused)
            .onSubmit { commitText() }
            .onExitCommand {
                pendingText = nil
                textValue = ""
            }
            .frame(width: 320, alignment: .leading)
            .offset(
                x: layout.fitted.minX + point.x * layout.fitted.width,
                y: layout.fitted.minY + point.y * layout.fitted.height
            )
    }

    // MARK: Drawing (a preview of what `AnnotationRenderer` paints into the pixels)

    private func draw(_ annotation: Annotation, in context: inout GraphicsContext, layout: FitLayout) {
        let fitted = layout.fitted
        func point(_ normalized: CGPoint) -> CGPoint {
            CGPoint(x: fitted.minX + normalized.x * fitted.width, y: fitted.minY + normalized.y * fitted.height)
        }
        let box = CGRect(
            x: fitted.minX + annotation.normalizedRect.minX * fitted.width,
            y: fitted.minY + annotation.normalizedRect.minY * fitted.height,
            width: annotation.normalizedRect.width * fitted.width,
            height: annotation.normalizedRect.height * fitted.height
        )
        let color = Color(cgColor: annotation.color.cgColor)
        let lineWidth = AnnotationRenderer.lineWidth(forImageSize: model.imageSize) * layout.scale
        switch annotation.kind {
        case .redact:
            context.fill(Path(box), with: .color(.black))
        case .rectangle:
            context.stroke(Path(box), with: .color(color), lineWidth: lineWidth)
        case .arrow:
            let start = point(annotation.start), end = point(annotation.end)
            let angle = atan2(end.y - start.y, end.x - start.x)
            let head = lineWidth * 5
            let spread = CGFloat.pi / 7
            var shaft = Path()
            shaft.move(to: start)
            shaft.addLine(to: CGPoint(x: end.x - cos(angle) * head * 0.6, y: end.y - sin(angle) * head * 0.6))
            context.stroke(shaft, with: .color(color), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            var tip = Path()
            tip.move(to: end)
            tip.addLine(to: CGPoint(x: end.x - head * cos(angle - spread), y: end.y - head * sin(angle - spread)))
            tip.addLine(to: CGPoint(x: end.x - head * cos(angle + spread), y: end.y - head * sin(angle + spread)))
            tip.closeSubpath()
            context.fill(tip, with: .color(color))
        case .text(let string):
            let size = AnnotationRenderer.fontSize(forImageSize: model.imageSize) * layout.scale
            context.draw(
                Text(string).font(.system(size: size, weight: .bold)).foregroundColor(color),
                at: point(annotation.start), anchor: .topLeading
            )
        }
    }
}
