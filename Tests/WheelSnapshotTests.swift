import AppKit
import SwiftUI
import Testing
@testable import Shiftwheel

/// Renders a grid of the wheel in every theme and a few variants to a PNG, for checking the look by eye.
/// Only runs when `SNAPSHOT_DIR` is set (`make snapshots`); a normal `make test` skips it.
private let snapshotDirectory = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"]

@MainActor
struct WheelSnapshotTests {
    @Test(.enabled(if: snapshotDirectory != nil))
    func renderAppearanceGrid() throws {
        let folder = URL(fileURLWithPath: try #require(snapshotDirectory), isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        for (name, scheme) in [("dark-system", NSAppearance.Name.darkAqua), ("light-system", .aqua)] {
            let view = SnapshotGrid().frame(width: 1240, height: 1490)
            let data = try render(view, size: CGSize(width: 1240, height: 1490), appearance: scheme)
            try data.write(to: folder.appendingPathComponent("wheel-appearance-\(name).png"))
        }
    }

    private func render(_ view: some View, size: CGSize, appearance: NSAppearance.Name) throws -> Data {
        let window = NSWindow(
            contentRect: CGRect(origin: CGPoint(x: -5000, y: -5000), size: size),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        window.appearance = NSAppearance(named: appearance)
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(origin: .zero, size: size)
        window.contentView = host
        window.orderFrontRegardless()
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        window.orderOut(nil)
        return try #require(rep.representation(using: .png, properties: [:]))
    }
}

private struct SnapshotGrid: View {
    private struct Variant {
        let title: String
        let page: Int
        let highlight: Int?
        let change: (inout WheelAppearance) -> Void
    }

    private let variants: [Variant] = [
        Variant(title: "Výchozí", page: 0, highlight: 1) { _ in },
        Variant(title: "Nástroje, jen ikona", page: 1, highlight: 2) { $0.content = .iconOnly },
        Variant(title: "Bubliny, žlutá vlastní", page: 2, highlight: 0) {
            $0.shape = .bubble
            $0.accent = AccentSetting(preset: .custom, customHex: 0xFFE14D)
        },
        Variant(title: "Ostré, malá písmena, počet", page: 2, highlight: 3) {
            $0.shape = .sharp
            $0.gap = 8
            $0.uppercaseLabels = false
            $0.center = .fileCount
            $0.accent = AccentSetting(preset: .blue)
        },
        Variant(title: "Šedá vlastní, disk 50 %", page: 1, highlight: 4) {
            $0.accent = AccentSetting(preset: .custom, customHex: 0x777777)
            $0.discOpacity = 0.5
            $0.fontScale = 1.25
        },
    ]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(WheelTheme.allCases) { theme in
                HStack(spacing: 0) {
                    Text(theme.title)
                        .font(.headline)
                        .rotationEffect(.degrees(-90))
                        .frame(width: 40)
                    ForEach(Array(variants.enumerated()), id: \.offset) { _, variant in
                        cell(theme: theme, variant: variant)
                    }
                }
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func cell(theme: WheelTheme, variant: Variant) -> some View {
        var appearance = WheelAppearance()
        appearance.theme = theme
        variant.change(&appearance)
        let page = WheelDemoData.pages[variant.page]
        let kind = PageKind(rawValue: variant.page)
        let hint = variant.highlight.map { page.items[$0].label }
        return SnapshotCell(appearance: appearance, page: page, kind: kind, highlight: variant.highlight,
                            centre: appearance.center.text(hint: hint, summary: "2,4 MB", count: "3 soubory"),
                            title: variant.title, pageIndex: variant.page)
    }
}

private struct SnapshotCell: View {
    let appearance: WheelAppearance
    let page: WheelDemoData.Page
    let kind: PageKind?
    let highlight: Int?
    let centre: String?
    let title: String
    let pageIndex: Int

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = appearance.palette(for: kind, systemIsDark: scheme == .dark)
        VStack(spacing: 6) {
            Text(title).font(.caption)
            ZStack {
                LinearGradient(colors: [Color(hex: 0xFFFFFF), Color(hex: 0x9DB4D3), Color(hex: 0x2E3A59)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                VStack(spacing: 8) {
                    WheelDiscView(items: page.items, highlightedIndex: highlight, centerText: centre, scale: 0.78,
                                  appearance: appearance, page: kind, blursBehindWindow: false)
                    PageHint(title: page.title, pageIndex: pageIndex, pageCount: 3, palette: palette)
                        .scaleEffect(0.8)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(PageHintBackground(palette: palette))
                }
            }
            .frame(width: 236, height: 270)
        }
        .padding(.vertical, 4)
    }
}
