import AppKit
import Observation
import SwiftUI

/// What the progress HUD shows. Driven by `JobCenter`.
@MainActor
@Observable
final class ProgressHUDModel {
    enum Phase { case working, done, failed }

    var phase: Phase = .working
    var title = ""
    var detail = ""
    /// nil = indeterminate.
    var fraction: Double?
    var revealURL: URL?

    @ObservationIgnored var onCancel: () -> Void = {}
    @ObservationIgnored var onReveal: (URL) -> Void = { _ in }
}

private struct ProgressHUDView: View {
    let model: ProgressHUDModel

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            icon
                .frame(width: 24, height: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(model.title)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if !model.detail.isEmpty {
                    Text(model.detail)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if model.phase == .working {
                    bar.padding(.top, 4)
                }
                if model.phase == .done, let url = model.revealURL {
                    Button("Zobrazit ve Finderu") { model.onReveal(url) }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                        .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
            if model.phase == .working {
                Button(action: model.onCancel) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Theme.secondaryText)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Zrušit")
            }
        }
        .padding(14)
        .frame(width: 320, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Theme.disc.opacity(0.96))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
                .shadow(color: .black.opacity(0.4), radius: 12, y: 5)
        )
        .padding(16)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private var icon: some View {
        switch model.phase {
        case .working:
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Theme.accent)
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 20))
                .foregroundStyle(Theme.success)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 18))
                .foregroundStyle(Theme.accent)
        }
    }

    @ViewBuilder private var bar: some View {
        if let fraction = model.fraction {
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.1))
                GeometryReader { proxy in
                    Capsule().fill(Theme.accent).frame(width: proxy.size.width * fraction)
                }
            }
            .frame(height: 4)
            .animation(.easeOut(duration: 0.2), value: fraction)
            .accessibilityElement()
            .accessibilityLabel("Průběh")
            .accessibilityValue("\(Int((fraction * 100).rounded())) %")
        } else {
            ProgressView().progressViewStyle(.linear).tint(Theme.accent)
                .accessibilityLabel("Průběh")
        }
    }
}

/// Speaks a message through VoiceOver; the HUD never takes focus, so nothing else would announce it.
@MainActor
enum AccessibilityAnnouncer {
    static func announce(_ message: String) {
        guard NSWorkspace.shared.isVoiceOverEnabled else { return }
        NSAccessibility.post(
            element: NSApp as Any,
            notification: .announcementRequested,
            userInfo: [
                .announcement: message,
                .priority: NSAccessibilityPriorityLevel.high.rawValue,
            ]
        )
    }
}

private final class HUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Small dark HUD in the bottom-right corner of the screen under the cursor; never takes focus.
@MainActor
final class ProgressHUDController {
    let model = ProgressHUDModel()
    private var panel: NSPanel?
    private var hideGeneration = 0

    private static let size = CGSize(width: 352, height: 150)

    func show() {
        hideGeneration += 1
        let panel = panel ?? makePanel()
        self.panel = panel
        place(panel)
        if !panel.isVisible {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
        }
        NSAnimationContext.runAnimationGroup { $0.duration = 0.15; panel.animator().alphaValue = 1 }
    }

    func hide(after delay: Duration = .zero) {
        hideGeneration += 1
        let expected = hideGeneration
        Task { [weak self] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard let self, self.hideGeneration == expected, let panel = self.panel else { return }
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.25
                panel.animator().alphaValue = 0
            }, completionHandler: {
                MainActor.assumeIsolated {
                    if self.hideGeneration == expected { panel.orderOut(nil) }
                }
            })
        }
    }

    private func makePanel() -> NSPanel {
        let panel = HUDPanel(
            contentRect: CGRect(origin: .zero, size: Self.size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.canHide = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let host = NSHostingView(rootView: ProgressHUDView(model: model))
        host.frame = CGRect(origin: .zero, size: Self.size)
        panel.contentView = host
        return panel
    }

    private func place(_ panel: NSPanel) {
        let cursor = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(cursor, $0.frame, false) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? CGRect(origin: .zero, size: Self.size)
        panel.setFrame(
            CGRect(x: visible.maxX - Self.size.width, y: visible.minY, width: Self.size.width, height: Self.size.height),
            display: true
        )
    }
}
