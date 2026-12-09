import SwiftUI

enum OnboardingStep: Int, CaseIterable {
    case welcome
    case gesture
    case permission
    case done
}

struct OnboardingView: View {
    static let size = CGSize(width: 880, height: 520)
    private static let cornerRadius: CGFloat = 72

    let permission: AccessibilityPermission
    /// Called with `true` when the user finished the flow, `false` when dismissed early.
    let onClose: @MainActor (Bool) -> Void

    @State private var step: OnboardingStep = .welcome
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                .fill(Theme.windowBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                        .strokeBorder(Theme.hairline, lineWidth: 1)
                )

            HStack(spacing: 0) {
                WheelDemoView()
                    .frame(width: 400)
                    .frame(maxHeight: .infinity)
                    .background(
                        RadialGradient(
                            colors: [Theme.accent.opacity(0.12), .clear],
                            center: .center, startRadius: 0, endRadius: 240
                        )
                    )

                stepContent
                    .id(step)
                    .transition(reduceMotion ? .opacity : .asymmetric(
                        insertion: .opacity.combined(with: .offset(x: 24)),
                        removal: .opacity
                    ))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .padding(.trailing, 64)
                    .padding(.vertical, 64)
            }

            topBar
                .padding(.top, 30)
                .padding(.leading, 40)

            PageDots(count: OnboardingStep.allCases.count, current: step.rawValue)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 28)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .clipShape(RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))
        .environment(\.colorScheme, .dark)
        .onExitCommand { onClose(false) }
        .onChange(of: permission.isTrusted) { _, trusted in
            guard trusted, step == .permission else { return }
            Task {
                try? await Task.sleep(for: .milliseconds(700))
                go(to: .done)
            }
        }
    }

    // MARK: - Chrome

    private var topBar: some View {
        HStack(spacing: 18) {
            Button { onClose(false) } label: {
                Circle()
                    .fill(Color(hex: 0xFF5F57))
                    .frame(width: 13, height: 13)
                    .overlay(Circle().strokeBorder(Color.black.opacity(0.15), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Zavřít průvodce")

            if step != .welcome {
                Button {
                    if let previous = OnboardingStep(rawValue: step.rawValue - 1) { go(to: previous) }
                } label: {
                    Label("Zpět", systemImage: "chevron.left")
                }
                .buttonStyle(QuietButtonStyle())
            }
        }
    }

    // MARK: - Steps

    @ViewBuilder
    private var stepContent: some View {
        switch step {
        case .welcome:
            StepLayout(
                eyebrow: "SHIFTWHEEL",
                title: "Soubory převádíš jedním gestem",
                message: "Chyť soubor, podrž Shift a pusť ho na dílek kolečka. Výsledek se uloží vedle originálu – originál zůstane nedotčený. Vše běží jen na tvém Macu."
            ) {
                Button("Pokračovat") { go(to: .gesture) }
                    .buttonStyle(PrimaryPillButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }

        case .gesture:
            StepLayout(eyebrow: "JAK NA TO", title: "Tři pohyby, žádné okno") {
                VStack(alignment: .leading, spacing: 16) {
                    GestureRow(number: 1, title: "Chyť soubor", detail: "ve Finderu, na ploše nebo v jiné aplikaci")
                    GestureRow(number: 2, title: "Podrž", keys: ["⇧ Shift"], detail: "u kurzoru se objeví kolečko")
                    GestureRow(number: 3, title: "Přepínej", keys: ["Q", "E"], detail: "Převést · Nástroje · Akce")
                    GestureRow(number: 4, title: "Zrušíš", keys: ["Esc"], detail: "nebo pustíš soubor mimo kolečko")
                }
            } actions: {
                Button("Pokračovat") { go(to: .permission) }
                    .buttonStyle(PrimaryPillButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }

        case .permission:
            StepLayout(
                eyebrow: "OPRÁVNĚNÍ",
                title: "Povol Zpřístupnění",
                message: "Aby Shiftwheel poznal Shift, Q, E a Esc i během tažení v jiné aplikaci, potřebuje oprávnění Zpřístupnění. Nic nenahrává ani neodesílá."
            ) {
                permissionStatus
            } actions: {
                if permission.isTrusted {
                    Button("Pokračovat") { go(to: .done) }
                        .buttonStyle(PrimaryPillButtonStyle())
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Otevřít Nastavení systému") { permission.requestAccess() }
                        .buttonStyle(PrimaryPillButtonStyle())
                        .keyboardShortcut(.defaultAction)
                    Button("Později") { go(to: .done) }
                        .buttonStyle(QuietButtonStyle())
                }
            }

        case .done:
            StepLayout(
                eyebrow: "HOTOVO",
                title: "Shiftwheel je připravený",
                message: permission.isTrusted
                    ? "Najdeš ho v menu baru pod ikonou volantu. Zkus to: chyť libovolný soubor a podrž Shift."
                    : "Bez Zpřístupnění kolečko nepůjde otevřít. Povolit ho můžeš kdykoli z menu baru (ikona volantu)."
            ) {
                Button("Začít") { onClose(true) }
                    .buttonStyle(PrimaryPillButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    private var permissionStatus: some View {
        HStack(spacing: 12) {
            Image(systemName: permission.isTrusted ? "checkmark.circle.fill" : "hand.raised.circle")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(permission.isTrusted ? Theme.success : Theme.accent)
                .contentTransition(.symbolEffect(.replace))
            VStack(alignment: .leading, spacing: 2) {
                Text(permission.isTrusted ? "Zpřístupnění je povolené" : "Čekám na povolení…")
                    .font(.system(size: 14, weight: .semibold))
                Text(permission.isTrusted
                     ? "Můžeš pokračovat."
                     : "V Nastavení systému zapni Shiftwheel. Tohle okno se samo aktualizuje.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.hairline))
        .animation(.spring(duration: 0.3), value: permission.isTrusted)
    }

    private func go(to target: OnboardingStep) {
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(duration: 0.35, bounce: 0.15)) {
            step = target
        }
    }
}

// MARK: - Building blocks

private struct StepLayout<Body: View, Actions: View>: View {
    let eyebrow: String
    let title: String
    var message: String?
    @ViewBuilder let content: Body
    @ViewBuilder let actions: Actions

    init(
        eyebrow: String,
        title: String,
        message: String? = nil,
        @ViewBuilder content: () -> Body = { EmptyView() },
        @ViewBuilder actions: () -> Actions
    ) {
        self.eyebrow = eyebrow
        self.title = title
        self.message = message
        self.content = content()
        self.actions = actions()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Spacer(minLength: 0)
            Text(eyebrow)
                .font(.system(size: 11, weight: .bold))
                .tracking(1.6)
                .foregroundStyle(Theme.accent)
            Text(title)
                .font(.system(size: 30, weight: .bold))
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
            if let message {
                Text(message)
                    .font(.system(size: 14))
                    .lineSpacing(3)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            content
            Spacer(minLength: 0)
            HStack(spacing: 20) { actions }
        }
    }
}

private struct GestureRow: View {
    let number: Int
    let title: String
    var keys: [String] = []
    let detail: String

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Text("\(number)")
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.accent)
                .frame(width: 24, height: 24)
                .background(Circle().fill(Theme.accent.opacity(0.14)))
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
            ForEach(keys, id: \.self) { KeyCap($0) }
            Text(detail)
                .font(.system(size: 13))
                .foregroundStyle(Theme.tertiaryText)
                .lineLimit(1)
        }
    }
}
