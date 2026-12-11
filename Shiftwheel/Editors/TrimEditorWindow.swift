import AVFoundation
import AVKit
import Observation
import SwiftUI

// MARK: - Pure logic

/// Start / end of the part to keep, in seconds. Always inside the file and at least `minimumLength` long.
struct TrimRange: Equatable, Sendable {
    static let minimumLength = 0.1

    let duration: Double
    private(set) var start: Double
    private(set) var end: Double

    init(duration: Double) {
        self.duration = max(duration, 0)
        start = 0
        end = self.duration
    }

    var length: Double { end - start }
    var isFullRange: Bool { start <= 0.0005 && end >= duration - 0.0005 }
    private var gap: Double { min(Self.minimumLength, duration) }

    mutating func setStart(_ value: Double) {
        start = min(max(value, 0), end - gap)
    }

    mutating func setEnd(_ value: Double) {
        end = max(min(value, duration), start + gap)
    }
}

enum TimeFormat {
    /// `1:05.3` – minutes, seconds and tenths (hours when needed: `1:02:05.3`).
    static func string(_ seconds: Double) -> String {
        let total = max(seconds, 0)
        let tenths = Int((total * 10).rounded())
        let whole = tenths / 10
        let hours = whole / 3600
        let minutes = (whole % 3600) / 60
        let secs = whole % 60
        let fraction = tenths % 10
        return hours > 0
            ? String(format: "%d:%02d:%02d.%d", hours, minutes, secs, fraction)
            : String(format: "%d:%02d.%d", minutes, secs, fraction)
    }

    /// `1:05.3`, `65,3` or `65` → seconds; nil for anything else.
    static func parse(_ text: String) -> Double? {
        let cleaned = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard !cleaned.isEmpty else { return nil }
        let parts = cleaned.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count <= 3 else { return nil }
        var total = 0.0
        for part in parts {
            guard let value = Double(part), value >= 0, value.isFinite else { return nil }
            total = total * 60 + value
        }
        return total
    }
}

// MARK: - Model

@MainActor
@Observable
final class TrimModel {
    enum State { case loading, ready, failed }

    let url: URL
    let isVideo: Bool
    private(set) var state = State.loading
    private(set) var range = TrimRange(duration: 0)
    private(set) var playhead = 0.0
    private(set) var isPlaying = false
    private(set) var canPreview = false
    var fastCopy = false

    @ObservationIgnored let player = AVPlayer()
    @ObservationIgnored private var timeObserver: Any?

    init(url: URL) {
        self.url = url
        isVideo = ToolInput.isVideo(FileKind(url: url))
    }

    func load() async {
        let asset = AVURLAsset(url: url)
        var seconds = 0.0
        var playable = false
        do {
            seconds = try await asset.load(.duration).seconds
            playable = try await asset.load(.isPlayable)
        } catch {
            Log.engine.info("AVFoundation cannot open the file for trimming: \(error.localizedDescription, privacy: .public)")
        }
        if !(seconds.isFinite && seconds > 0) {
            seconds = await FFmpegEngine.probeDuration(of: url, tools: ToolLocator()) ?? 0
        }
        guard seconds > 0 else {
            state = .failed
            return
        }
        range = TrimRange(duration: seconds)
        if playable {
            player.replaceCurrentItem(with: AVPlayerItem(asset: asset))
            player.isMuted = false
            timeObserver = player.addPeriodicTimeObserver(
                forInterval: CMTime(seconds: 0.04, preferredTimescale: 600), queue: .main
            ) { [weak self] time in
                MainActor.assumeIsolated { self?.tick(time.seconds) }
            }
            canPreview = true
        }
        state = .ready
    }

    func stop() {
        player.pause()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        player.replaceCurrentItem(with: nil)
    }

    func setStart(_ value: Double) {
        range.setStart(value)
        seek(to: range.start)
    }

    func setEnd(_ value: Double) {
        range.setEnd(value)
        seek(to: range.end)
    }

    func seek(to seconds: Double) {
        let target = min(max(seconds, 0), range.duration)
        playhead = target
        guard canPreview else { return }
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func togglePlay() {
        guard canPreview else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
            return
        }
        if playhead < range.start || playhead >= range.end - 0.05 { seek(to: range.start) }
        player.play()
        isPlaying = true
    }

    private func tick(_ seconds: Double) {
        guard seconds.isFinite else { return }
        if isPlaying {
            playhead = seconds
            // Plays only the part that is kept, then stops at its end.
            if seconds >= range.end {
                player.pause()
                isPlaying = false
                seek(to: range.end)
            }
        }
    }
}

// MARK: - Window

enum TrimEditorWindow {
    @MainActor
    static func show(for url: URL, onConfirm: @escaping @MainActor (_ start: Double, _ end: Double, _ fastCopy: Bool) -> Void) {
        let model = TrimModel(url: url)
        ToolWindow.show(
            title: "Zkrátit – \(url.lastPathComponent)",
            size: CGSize(width: 720, height: 640), minSize: CGSize(width: 560, height: 520),
            onClose: { model.stop() }
        ) { close in
            TrimEditorView(
                model: model, onCancel: close,
                onConfirm: { start, end, fast in
                    close()
                    onConfirm(start, end, fast)
                }
            )
        }
    }
}

// MARK: - Views

private struct PlayerSurface: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .none
        view.player = player
        view.videoGravity = .resizeAspect
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        view.player = player
    }
}

struct TrimEditorView: View {
    @Bindable var model: TrimModel
    let onCancel: () -> Void
    let onConfirm: (Double, Double, Bool) -> Void

    var body: some View {
        switch model.state {
        case .loading:
            ProgressView()
                .controlSize(.large)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.windowBackground)
                .task { await model.load() }
        case .failed:
            EditorMessageView(message: "Tenhle soubor se nepodařilo otevřít, nebo v něm není video ani zvuk.", onClose: onCancel)
        case .ready:
            editor
        }
    }

    private var editor: some View {
        VStack(spacing: 0) {
            preview
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding([.horizontal, .top], 20)
            VStack(spacing: 14) {
                transport
                TrimSlider(range: model.range, playhead: model.playhead, onStart: model.setStart, onEnd: model.setEnd, onSeek: model.seek)
                timeFields
                Toggle(isOn: $model.fastCopy) {
                    Text("Rychle, bez překódování (řez jen na klíčových snímcích)")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondaryText)
                }
                .toggleStyle(.checkbox)
            }
            .padding(20)
            EditorFooter(
                confirmTitle: "Uložit výstřižek",
                isConfirmEnabled: !model.range.isFullRange,
                onCancel: onCancel,
                onConfirm: { onConfirm(model.range.start, model.range.end, model.fastCopy) }
            )
        }
        .background(Theme.windowBackground)
    }

    @ViewBuilder
    private var preview: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.black)
            if model.isVideo, model.canPreview {
                PlayerSurface(player: model.player)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                VStack(spacing: 10) {
                    Image(systemName: model.isVideo ? "film" : "waveform")
                        .font(.system(size: 40, weight: .light))
                        .foregroundStyle(Theme.tertiaryText)
                    Text(model.canPreview ? model.url.lastPathComponent : "Náhled není pro tenhle formát k dispozici – úsek nastav časy.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondaryText)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
            }
        }
    }

    private var transport: some View {
        HStack(spacing: 12) {
            Button {
                model.togglePlay()
            } label: {
                Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 14, weight: .bold))
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Color.white.opacity(0.1)))
            }
            .buttonStyle(.plain)
            .disabled(!model.canPreview)
            .accessibilityLabel(model.isPlaying ? "Pozastavit" : "Přehrát")
            Text("\(TimeFormat.string(model.playhead)) / \(TimeFormat.string(model.range.duration))")
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(Theme.secondaryText)
            Spacer()
            Text("Zůstane \(TimeFormat.string(model.range.length))")
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(Theme.accent)
        }
    }

    private var timeFields: some View {
        HStack(spacing: 16) {
            TimeField(title: "Začátek", value: model.range.start, onCommit: model.setStart)
            Button("Začátek sem") { model.setStart(model.playhead) }
                .buttonStyle(QuietButtonStyle())
                .disabled(!model.canPreview)
            Spacer()
            Button("Konec sem") { model.setEnd(model.playhead) }
                .buttonStyle(QuietButtonStyle())
                .disabled(!model.canPreview)
            TimeField(title: "Konec", value: model.range.end, onCommit: model.setEnd)
        }
    }
}

private struct TimeField: View {
    let title: String
    let value: Double
    let onCommit: (Double) -> Void
    @State private var text = ""

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(Theme.tertiaryText)
            TextField("", text: $text)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12).monospacedDigit())
                .frame(width: 84)
                .onSubmit { commit() }
        }
        .onAppear { text = TimeFormat.string(value) }
        .onChange(of: value) { _, newValue in text = TimeFormat.string(newValue) }
    }

    private func commit() {
        if let seconds = TimeFormat.parse(text) {
            onCommit(seconds)
        }
        text = TimeFormat.string(value)
    }
}

/// Timeline with two handles (start / end of the kept part) and a playhead; clicking it seeks.
private struct TrimSlider: View {
    let range: TrimRange
    let playhead: Double
    let onStart: (Double) -> Void
    let onEnd: (Double) -> Void
    let onSeek: (Double) -> Void

    private let handleWidth: CGFloat = 14
    private static let space = "trim-slider"

    var body: some View {
        GeometryReader { proxy in
            let track = max(proxy.size.width - handleWidth, 1)
            let position = { (time: Double) in self.position(of: time, track: track) }
            let seconds = { (x: CGFloat) in self.time(at: x, track: track) }

            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.1)).frame(height: 8)
                Capsule().fill(Theme.accent.opacity(0.45))
                    .frame(width: max(position(range.end) - position(range.start), 0), height: 8)
                    .offset(x: position(range.start))
                Rectangle().fill(Color.white).frame(width: 2, height: 30)
                    .offset(x: position(playhead) - 1)
                    .allowsHitTesting(false)
                handle.offset(x: position(range.start) - handleWidth / 2)
                    .highPriorityGesture(DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
                        .onChanged { onStart(seconds($0.location.x)) })
                    .accessibilityLabel("Začátek")
                handle.offset(x: position(range.end) - handleWidth / 2)
                    .highPriorityGesture(DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
                        .onChanged { onEnd(seconds($0.location.x)) })
                    .accessibilityLabel("Konec")
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
                .onChanged { onSeek(seconds($0.location.x)) })
            .coordinateSpace(name: Self.space)
        }
        .frame(height: 40)
    }

    private func position(of time: Double, track: CGFloat) -> CGFloat {
        CGFloat(time / max(range.duration, 0.001)) * track + handleWidth / 2
    }

    private func time(at x: CGFloat, track: CGFloat) -> Double {
        Double((x - handleWidth / 2) / track) * max(range.duration, 0.001)
    }

    private var handle: some View {
        RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(Theme.accent)
            .frame(width: handleWidth, height: 32)
            .overlay(Capsule().fill(Color.white.opacity(0.7)).frame(width: 2, height: 12))
            .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
    }
}
