import AppKit
import SwiftUI

/// „Vzhled kolečka“: theme, colours, size and shape, petal content, centre, motion – with a live preview on top.
struct AppearanceSettingsPane: View {
    private let model = PreferencesModel.shared

    @AppStorage(SettingsKey.wheelScale.rawValue) private var wheelScale = 1.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var appearance: WheelAppearance { model.value.appearance }

    var body: some View {
        VStack(spacing: 0) {
            AppearancePreview(appearance: appearance, wheelScale: wheelScale)
                .frame(height: 290)
            Divider()
            form
        }
    }

    private var form: some View {
        Form {
            Section("Motiv") {
                Picker("Motiv", selection: model.binding(\.appearance.theme)) {
                    ForEach(WheelTheme.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                percentSlider(
                    appearance.theme == .glass ? "Sytost skla" : "Neprůhlednost podkladu",
                    value: model.binding(\.appearance.discOpacity), range: WheelAppearance.discOpacityRange
                )
                .disabled(appearance.theme == .clear)
                percentSlider(
                    "Neprůhlednost dílků",
                    value: model.binding(\.appearance.petalOpacity), range: WheelAppearance.petalOpacityRange
                )
            }

            Section {
                LabeledContent("Barva zvýraznění") {
                    AccentSwatchPicker(setting: model.binding(\.appearance.accent))
                }
                .disabled(appearance.usesPageAccents)
                Toggle("Jiná barva pro každou stránku", isOn: model.binding(\.appearance.usesPageAccents))
                if appearance.usesPageAccents {
                    ForEach(PageKind.allCases, id: \.self) { page in
                        LabeledContent(page.title) {
                            AccentSwatchPicker(setting: model.binding(Self.accentPath(for: page)))
                        }
                    }
                }
            } header: {
                Text("Barvy")
            } footer: {
                Text("Text na zvýrazněném dílku se sám přepne na černý nebo bílý, aby byl čitelný i s vlastní barvou.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Velikost a tvar") {
                LabeledContent("Velikost") {
                    HStack {
                        Slider(value: $wheelScale, in: AppSettings.wheelScaleRange, step: 0.05)
                            .frame(maxWidth: 220)
                            .accessibilityLabel("Velikost kolečka")
                        percentText(wheelScale)
                    }
                }
                Picker("Tvar dílků", selection: model.binding(\.appearance.shape)) {
                    ForEach(PetalShape.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                pointSlider("Mezery mezi dílky", value: model.binding(\.appearance.gap), range: WheelAppearance.gapRange)
                pointSlider("Zaoblení", value: model.binding(\.appearance.cornerRadius), range: WheelAppearance.cornerRadiusRange)
                    .disabled(appearance.shape != .petal)
            }

            Section("Obsah dílků") {
                Picker("Zobrazit", selection: model.binding(\.appearance.content)) {
                    ForEach(PetalContent.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                percentSlider("Velikost písma", value: model.binding(\.appearance.fontScale), range: WheelAppearance.fontScaleRange)
                Toggle("Popisky verzálkami", isOn: model.binding(\.appearance.uppercaseLabels))
            }

            Section {
                Picker("Uprostřed ukázat", selection: model.binding(\.appearance.center)) {
                    ForEach(WheelCenterContent.allCases) { Text($0.title).tag($0) }
                }
            } header: {
                Text("Střed kolečka")
            } footer: {
                Text("Při najetí na dílek ukáže střed, co se stane (např. „Převést na PNG“) – kromě volby Nic.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Picker("Animace", selection: model.binding(\.appearance.motion)) {
                    ForEach(WheelMotion.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Toggle("Zvuk při najetí na dílek", isOn: model.binding(\.appearance.hoverSound))
            } header: {
                Text("Animace a zvuk")
            } footer: {
                Text(reduceMotion
                     ? "V systému je zapnuté Omezit pohyb – kolečko jen jemně prolíná. Haptiku nastavíš v Obecné."
                     : "Haptiku trackpadu nastavíš v Obecné.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                HStack {
                    Spacer()
                    Button("Obnovit výchozí vzhled", action: reset)
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Controls

    private func percentSlider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        LabeledContent(title) {
            HStack {
                Slider(value: value, in: range, step: 0.05)
                    .frame(maxWidth: 220)
                    .accessibilityLabel(title)
                percentText(value.wrappedValue)
            }
        }
    }

    private func pointSlider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        LabeledContent(title) {
            HStack {
                Slider(value: value, in: range, step: 1)
                    .frame(maxWidth: 220)
                    .accessibilityLabel(title)
                Text("\(Int(value.wrappedValue.rounded())) pt")
                    .monospacedDigit()
                    .frame(width: 48, alignment: .trailing)
            }
        }
    }

    private func percentText(_ value: Double) -> some View {
        Text("\(Int((value * 100).rounded())) %")
            .monospacedDigit()
            .frame(width: 48, alignment: .trailing)
    }

    private static func accentPath(for page: PageKind) -> WritableKeyPath<Preferences, AccentSetting> {
        switch page {
        case .convert: \.appearance.convertAccent
        case .tools: \.appearance.toolsAccent
        case .actions: \.appearance.actionsAccent
        }
    }

    private func reset() {
        model.update { $0.appearance = WheelAppearance() }
        wheelScale = 1
    }
}

// MARK: - Preview

/// Interactive preview: hover the petals, switch pages with Q/E (keys or buttons). Always reflects the current settings.
private struct AppearancePreview: View {
    let appearance: WheelAppearance
    let wheelScale: Double

    @State private var pageIndex = 0
    @State private var direction = 1
    @State private var highlighted: Int?
    @FocusState private var isFocused: Bool
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let pages = WheelDemoData.pages

    private var scale: CGFloat { CGFloat(wheelScale) * 0.62 }
    private var page: WheelDemoData.Page { pages[pageIndex] }
    private var kind: PageKind? { PageKind(rawValue: pageIndex) }

    var body: some View {
        let palette = appearance.palette(for: kind, systemIsDark: systemScheme == .dark)
        let layout = appearance.layout(segmentCount: page.items.count, scale: scale)
        let motion = appearance.motion.effective(reduceMotion: reduceMotion)

        ZStack {
            PreviewBackdrop()

            VStack(spacing: 10) {
                HStack(spacing: 18) {
                    pageButton("Q", step: -1)
                    WheelDiscView(
                        items: page.items, highlightedIndex: highlighted,
                        centerText: appearance.center.text(hint: hint, summary: "2,4 MB", count: "1 soubor"),
                        scale: scale, pageID: pageIndex, pageDirection: direction,
                        appearance: appearance, page: kind, blursBehindWindow: false
                    )
                    .contentShape(Circle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let point):
                            let offset = CGVector(dx: point.x - layout.discRadius, dy: point.y - layout.discRadius)
                            highlighted = layout.segmentIndex(at: offset)
                        case .ended:
                            highlighted = nil
                        }
                    }
                    pageButton("E", step: 1)
                }
                PageHint(title: page.title, pageIndex: pageIndex, pageCount: pages.count, palette: palette)
                    .scaleEffect(0.85)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(PageHintBackground(palette: palette))
            }
            .animation(motion.animation(duration: 0.3, bounce: 0.2), value: appearance)
            .animation(motion.animation(duration: 0.25), value: wheelScale)
        }
        .clipped()
        .focusable()
        .focused($isFocused)
        .focusEffectDisabled()
        .onKeyPress(characters: CharacterSet(charactersIn: "qQeE")) { press in
            turn(press.characters.lowercased() == "q" ? -1 : 1)
            return .handled
        }
        .onTapGesture { isFocused = true }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Náhled kolečka")
        .accessibilityHint("Najeď myší na dílky, stránky přepneš klávesami Q a E.")
    }

    private var hint: String? {
        guard let highlighted, page.items.indices.contains(highlighted) else { return nil }
        let item = page.items[highlighted]
        return kind == .convert ? "Převést na \(item.label)" : appearance.displayLabel(item.label, hasSymbol: item.symbol != nil)
    }

    private func pageButton(_ key: String, step: Int) -> some View {
        Button { turn(step) } label: {
            KeyCap(key)
        }
        .buttonStyle(.plain)
        .help(step < 0 ? "Předchozí stránka (Q)" : "Další stránka (E)")
        .accessibilityLabel(step < 0 ? "Předchozí stránka" : "Další stránka")
    }

    private func turn(_ step: Int) {
        let motion = appearance.motion.effective(reduceMotion: reduceMotion)
        withAnimation(motion.animation(duration: 0.34, bounce: 0.22)) {
            direction = step
            pageIndex = (pageIndex + step + pages.count) % pages.count
            highlighted = nil
        }
    }
}

/// Colourful backdrop so the glass theme and the disc opacity are visible in the preview.
private struct PreviewBackdrop: View {
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(hex: 0x2E3A59), Color(hex: 0x6B4E71), Color(hex: 0xC9A27E)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            Circle()
                .fill(Color(hex: 0x4FB3BF).opacity(0.7))
                .frame(width: 160)
                .offset(x: -150, y: -60)
                .blur(radius: 8)
            RoundedRectangle(cornerRadius: 24)
                .fill(Color(hex: 0xF2E8CF).opacity(0.85))
                .frame(width: 150, height: 90)
                .offset(x: 160, y: 70)
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Accent picker

/// Preset swatches plus a colour well for a custom colour.
struct AccentSwatchPicker: View {
    @Binding var setting: AccentSetting

    var body: some View {
        HStack(spacing: 7) {
            ForEach(AccentPreset.swatches) { preset in
                let isSelected = setting.preset == preset
                Button {
                    setting.preset = preset
                } label: {
                    Circle()
                        .fill(Color(hex: preset.hex ?? 0))
                        .frame(width: 20, height: 20)
                        .overlay(Circle().strokeBorder(Color.primary.opacity(isSelected ? 0.9 : 0.15), lineWidth: isSelected ? 2 : 1))
                        .padding(2)
                }
                .buttonStyle(.plain)
                .help(preset.title)
                .accessibilityLabel(preset.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
            ColorPicker("Vlastní barva", selection: customColor, supportsOpacity: false)
                .labelsHidden()
                .help("Vlastní barva")
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(Color.primary.opacity(setting.preset == .custom ? 0.9 : 0), lineWidth: 2)
                        .padding(-3)
                        .allowsHitTesting(false)
                )
        }
    }

    private var customColor: Binding<Color> {
        Binding(
            get: { Color(hex: setting.customHex) },
            set: { color in
                guard let hex = color.sRGBHex else { return }
                setting = AccentSetting(preset: .custom, customHex: hex)
            }
        )
    }
}

extension Color {
    /// 0xRRGGBB of the colour in sRGB, or nil when it cannot be converted.
    var sRGBHex: UInt32? {
        guard let srgb = NSColor(self).usingColorSpace(.sRGB) else { return nil }
        func channel(_ value: CGFloat) -> UInt32 { UInt32((min(max(value, 0), 1) * 255).rounded()) }
        return channel(srgb.redComponent) << 16 | channel(srgb.greenComponent) << 8 | channel(srgb.blueComponent)
    }
}
