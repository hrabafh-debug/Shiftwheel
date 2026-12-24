import CoreGraphics
import Foundation

// How the wheel looks: theme, accent colours, petal shape, petal content, the centre and the motion.
// Stored inside `Preferences` (JSON). Every field decodes leniently, so data written before this existed – or a
// value this version does not know – falls back to the default instead of dropping the other settings.
// The wheel size stays in `SettingsKey.wheelScale`, where it has always been.

enum WheelTheme: String, Codable, CaseIterable, Sendable, Identifiable {
    case dark, light, system, glass, clear

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dark: "Tmavý"
        case .light: "Světlý"
        case .system: "Podle systému"
        case .glass: "Sklo"
        case .clear: "Průhledný"
        }
    }
}

enum AccentPreset: String, Codable, CaseIterable, Sendable, Identifiable {
    case orange, blue, green, pink, purple, red, graphite, custom

    var id: String { rawValue }

    static let swatches: [AccentPreset] = allCases.filter { $0 != .custom }

    var title: String {
        switch self {
        case .orange: "Oranžová"
        case .blue: "Modrá"
        case .green: "Zelená"
        case .pink: "Růžová"
        case .purple: "Fialová"
        case .red: "Červená"
        case .graphite: "Grafit"
        case .custom: "Vlastní"
        }
    }

    /// nil for `.custom`, whose colour is stored next to the preset.
    var hex: UInt32? {
        switch self {
        case .orange: ThemeHex.accent
        case .blue: 0x3D8BFF
        case .green: 0x34C26B
        case .pink: 0xF2559B
        case .purple: 0xA36BF2
        case .red: 0xF0524A
        case .graphite: 0x8E8E96
        case .custom: nil
        }
    }
}

/// One accent colour: a preset, or `.custom` with its own sRGB value.
struct AccentSetting: Codable, Equatable, Sendable {
    var preset: AccentPreset = .orange
    var customHex: UInt32 = ThemeHex.accent

    init(preset: AccentPreset = .orange, customHex: UInt32 = ThemeHex.accent) {
        self.preset = preset
        self.customHex = customHex
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        preset = container.lenient(.preset, .orange)
        customHex = container.lenient(.customHex, ThemeHex.accent)
    }

    var hex: UInt32 { preset.hex ?? (customHex & 0xFFFFFF) }
}

enum PetalShape: String, Codable, CaseIterable, Sendable, Identifiable {
    /// Rounded petals (the original look).
    case petal
    /// Annular sectors with nearly square corners.
    case sharp
    /// Round "bubbles" on the ring.
    case bubble

    var id: String { rawValue }

    var title: String {
        switch self {
        case .petal: "Zaoblené lístky"
        case .sharp: "Ostré segmenty"
        case .bubble: "Bubliny"
        }
    }
}

enum PetalContent: String, Codable, CaseIterable, Sendable, Identifiable {
    case iconAndText, textOnly, iconOnly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .iconAndText: "Ikona a text"
        case .textOnly: "Jen text"
        case .iconOnly: "Jen ikona"
        }
    }

    func showsSymbol(hasSymbol: Bool) -> Bool {
        hasSymbol && self != .textOnly
    }

    /// Petals without an icon (format names like PNG) keep their text even in „Jen ikona“.
    func showsText(hasSymbol: Bool) -> Bool {
        self != .iconOnly || !hasSymbol
    }
}

/// What the centre of the wheel shows. A petal's hint (e.g. „Převést na PNG“) replaces it while hovering,
/// except for `.none`, which hides the centre completely.
enum WheelCenterContent: String, Codable, CaseIterable, Sendable, Identifiable {
    case summary, fileCount, targetOnly, none

    var id: String { rawValue }

    var title: String {
        switch self {
        case .summary: "Velikost souboru"
        case .fileCount: "Počet souborů"
        case .targetOnly: "Jen cíl při najetí"
        case .none: "Nic"
        }
    }

    /// Text for the centre pill, or nil to leave the centre empty.
    func text(hint: String?, summary: String, count: String) -> String? {
        switch self {
        case .summary: hint ?? summary
        case .fileCount: hint ?? count
        case .targetOnly: hint
        case .none: nil
        }
    }
}

enum WheelMotion: String, Codable, CaseIterable, Sendable, Identifiable {
    case normal, fast, off

    var id: String { rawValue }

    var title: String {
        switch self {
        case .normal: "Normální"
        case .fast: "Rychlé"
        case .off: "Vypnuté"
        }
    }

    /// „Omezit pohyb“ in macOS wins over normal/fast; „Vypnuté“ stays off.
    func effective(reduceMotion: Bool) -> WheelMotionLevel {
        switch self {
        case .off: .off
        case _ where reduceMotion: .reduced
        case .normal: .normal
        case .fast: .fast
        }
    }
}

/// The motion the wheel actually uses after applying the system „Omezit pohyb“ setting.
enum WheelMotionLevel: Sendable, Equatable {
    case normal, fast, reduced, off

    /// Multiplier for durations and delays of the full (spring) animations.
    var timeFactor: Double {
        switch self {
        case .normal: 1
        case .fast: 0.55
        case .reduced, .off: 0
        }
    }

    /// True when petals may move, turn and scale (not only fade).
    var allowsMovement: Bool { self == .normal || self == .fast }

    /// A spring scaled to the level; a short fade for `.reduced`; nil (instant) for `.off`.
    func spring(duration: Double, bounce: Double = 0) -> SwiftUIAnimationSpec? {
        switch self {
        case .normal, .fast: .spring(duration: duration * timeFactor, bounce: bounce)
        case .reduced: .easeOut(duration: min(duration, 0.15))
        case .off: nil
        }
    }
}

/// Framework-free description of an animation, so the motion rules can be unit-tested.
enum SwiftUIAnimationSpec: Equatable, Sendable {
    case spring(duration: Double, bounce: Double)
    case easeOut(duration: Double)
}

struct WheelAppearance: Codable, Equatable, Sendable {
    static let gapRange: ClosedRange<Double> = 0...12
    static let cornerRadiusRange: ClosedRange<Double> = 0...20
    static let fontScaleRange: ClosedRange<Double> = 0.8...1.3
    static let discOpacityRange: ClosedRange<Double> = 0...1
    static let petalOpacityRange: ClosedRange<Double> = 0...1

    var theme = WheelTheme.dark
    var accent = AccentSetting()
    var usesPageAccents = false
    var convertAccent = AccentSetting(preset: .orange)
    var toolsAccent = AccentSetting(preset: .blue)
    var actionsAccent = AccentSetting(preset: .green)
    /// Opacity of the disc behind the petals – only the gaps show it, text never sits on it
    /// (for „Sklo“: how strongly the blur is tinted).
    var discOpacity = 1.0
    /// Opacity of the petals themselves; below `WheelPalette.haloThreshold` their text gets a halo to stay readable.
    var petalOpacity = 1.0
    var shape = PetalShape.petal
    /// Gap between petals in points at 100 % size.
    var gap = 4.0
    /// Corner radius of „Zaoblené lístky“ in points at 100 % size.
    var cornerRadius = 10.0
    var content = PetalContent.iconAndText
    var fontScale = 1.0
    var uppercaseLabels = true
    var center = WheelCenterContent.summary
    var motion = WheelMotion.normal
    /// A soft tick when the pointer moves onto a petal. Haptics are in „Obecné“.
    var hoverSound = false

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = WheelAppearance()
        theme = container.lenient(.theme, fallback.theme)
        accent = container.lenient(.accent, fallback.accent)
        usesPageAccents = container.lenient(.usesPageAccents, fallback.usesPageAccents)
        convertAccent = container.lenient(.convertAccent, fallback.convertAccent)
        toolsAccent = container.lenient(.toolsAccent, fallback.toolsAccent)
        actionsAccent = container.lenient(.actionsAccent, fallback.actionsAccent)
        discOpacity = container.lenient(.discOpacity, fallback.discOpacity)
        petalOpacity = container.lenient(.petalOpacity, fallback.petalOpacity)
        shape = container.lenient(.shape, fallback.shape)
        gap = container.lenient(.gap, fallback.gap)
        cornerRadius = container.lenient(.cornerRadius, fallback.cornerRadius)
        content = container.lenient(.content, fallback.content)
        fontScale = container.lenient(.fontScale, fallback.fontScale)
        uppercaseLabels = container.lenient(.uppercaseLabels, fallback.uppercaseLabels)
        center = container.lenient(.center, fallback.center)
        motion = container.lenient(.motion, fallback.motion)
        hoverSound = container.lenient(.hoverSound, fallback.hoverSound)
    }

    func sanitized() -> WheelAppearance {
        var copy = self
        copy.discOpacity = (discOpacity.isFinite ? discOpacity : 1).clamped(to: Self.discOpacityRange)
        copy.petalOpacity = (petalOpacity.isFinite ? petalOpacity : 1).clamped(to: Self.petalOpacityRange)
        copy.gap = (gap.isFinite ? gap : 4).clamped(to: Self.gapRange)
        copy.cornerRadius = (cornerRadius.isFinite ? cornerRadius : 10).clamped(to: Self.cornerRadiusRange)
        copy.fontScale = (fontScale.isFinite ? fontScale : 1).clamped(to: Self.fontScaleRange)
        for keyPath in [\WheelAppearance.accent, \.convertAccent, \.toolsAccent, \.actionsAccent] {
            copy[keyPath: keyPath].customHex &= 0xFFFFFF
        }
        return copy
    }

    // MARK: Accent

    func accentSetting(for page: PageKind) -> AccentSetting {
        guard usesPageAccents else { return accent }
        switch page {
        case .convert: return convertAccent
        case .tools: return toolsAccent
        case .actions: return actionsAccent
        }
    }

    // MARK: Geometry

    /// Corner radius actually used by the petal shape, in points at 100 % size.
    var effectiveCornerRadius: Double {
        switch shape {
        case .petal: cornerRadius
        case .sharp: 1.5
        case .bubble: 0
        }
    }

    func layout(segmentCount: Int, scale: CGFloat) -> WheelLayout {
        WheelLayout.standard(
            segmentCount: segmentCount, scale: scale,
            gap: CGFloat(gap), cornerRadius: CGFloat(effectiveCornerRadius)
        )
    }

    // MARK: Labels

    func displayLabel(_ label: String, hasSymbol: Bool) -> String {
        uppercaseLabels ? label : Self.sentenceCase(label, hasSymbol: hasSymbol)
    }

    /// „KOPÍROVAT“ → „Kopírovat“. Petals without an icon are format names (PNG, MP4) and stay as they are.
    static func sentenceCase(_ label: String, hasSymbol: Bool) -> String {
        guard hasSymbol else { return label }
        if let special = properNames[label] { return special }
        let lower = label.lowercased(with: Locale(identifier: "cs_CZ"))
        guard let first = lower.first else { return label }
        return first.uppercased(with: Locale(identifier: "cs_CZ")) + lower.dropFirst()
    }

    private static let properNames = ["AIRDROP": "AirDrop", "PDF": "PDF", "QR": "QR", "OCR": "OCR"]
}

private extension Character {
    func uppercased(with locale: Locale) -> String {
        String(self).uppercased(with: locale)
    }
}

// MARK: - Palette

/// Resolved colours of the wheel for one theme, page and system appearance. Pure values (hex + opacity) so
/// the contrast of every combination can be checked in tests.
struct WheelPalette: Equatable, Sendable {
    /// Disc fill and its opacity; for glass this is the tint over the blur.
    var discHex: UInt32
    var discOpacity: Double
    var segmentHex: UInt32
    var segmentOpacity: Double
    /// Hairlines and petal edges: white on dark themes, black on the light one.
    var lineHex: UInt32
    var lineOpacity: Double
    var edgeOpacity: Double
    var textHex: UInt32
    var textOpacity: Double
    var disabledTextOpacity: Double
    var shadowOpacity: Double
    var accentHex: UInt32
    var onAccentHex: UInt32
    var usesBlur: Bool
    var isDark: Bool
    /// The surface under the text is too thin to guarantee contrast on its own.
    var needsTextHalo = false

    static let haloThreshold = 0.8

    static let dark = WheelPalette.resolve(theme: .dark, accentHex: ThemeHex.accent, discOpacity: 1, systemIsDark: true)

    static func resolve(
        theme: WheelTheme, accentHex: UInt32, discOpacity: Double, petalOpacity: Double = 1, systemIsDark: Bool
    ) -> WheelPalette {
        var palette = base(theme: theme, accentHex: accentHex, discOpacity: discOpacity, systemIsDark: systemIsDark)
        palette.segmentOpacity *= petalOpacity
        let surface = 1 - (1 - palette.discOpacity) * (1 - palette.segmentOpacity)
        palette.needsTextHalo = surface < haloThreshold
        // A hard shadow around a disc that is not there would look like dirt.
        palette.shadowOpacity *= surface
        return palette
    }

    private static func base(theme: WheelTheme, accentHex: UInt32, discOpacity: Double, systemIsDark: Bool) -> WheelPalette {
        let resolved: WheelTheme = theme == .system ? (systemIsDark ? .dark : .light) : theme
        let onAccent = Contrast.readableText(on: accentHex)
        switch resolved {
        case .light:
            return WheelPalette(
                discHex: 0xF5F5F7, discOpacity: discOpacity, segmentHex: 0xE2E2E7, segmentOpacity: 1,
                lineHex: 0x000000, lineOpacity: 0.10, edgeOpacity: 0.08,
                textHex: 0x1C1C1E, textOpacity: 0.88, disabledTextOpacity: 0.32, shadowOpacity: 0.22,
                accentHex: accentHex, onAccentHex: onAccent, usesBlur: false, isDark: false
            )
        case .glass:
            return WheelPalette(
                discHex: ThemeHex.disc, discOpacity: glassTint(for: discOpacity), segmentHex: 0x000000, segmentOpacity: 0.24,
                lineHex: 0xFFFFFF, lineOpacity: 0.14, edgeOpacity: 0.12,
                textHex: 0xFFFFFF, textOpacity: 0.92, disabledTextOpacity: 0.36, shadowOpacity: 0.35,
                accentHex: accentHex, onAccentHex: onAccent, usesBlur: true, isDark: true
            )
        case .clear:
            return WheelPalette(
                discHex: 0x000000, discOpacity: 0, segmentHex: 0x000000, segmentOpacity: 0.45,
                lineHex: 0xFFFFFF, lineOpacity: 0.22, edgeOpacity: 0.3,
                textHex: 0xFFFFFF, textOpacity: 1, disabledTextOpacity: 0.45, shadowOpacity: 0,
                accentHex: accentHex, onAccentHex: onAccent, usesBlur: false, isDark: true
            )
        case .dark, .system:
            return WheelPalette(
                discHex: ThemeHex.disc, discOpacity: discOpacity, segmentHex: 0x2B2B30, segmentOpacity: 1,
                lineHex: 0xFFFFFF, lineOpacity: 0.08, edgeOpacity: 0.07,
                textHex: 0xFFFFFF, textOpacity: 0.86, disabledTextOpacity: 0.32, shadowOpacity: 0.45,
                accentHex: accentHex, onAccentHex: onAccent, usesBlur: false, isDark: true
            )
        }
    }

    /// How strongly the blur is tinted. At the default the tint alone keeps white text readable over a white window;
    /// thinner glass relies on the text halo.
    static func glassTint(for discOpacity: Double) -> Double {
        discOpacity * 0.8
    }

    // MARK: Effective (opaque) colours for contrast checks

    /// The disc as seen over `backdrop` (what is behind the panel; irrelevant for opaque discs).
    func discColor(over backdrop: UInt32) -> UInt32 {
        Contrast.blend(discHex, opacity: discOpacity, over: backdrop)
    }

    func segmentColor(over backdrop: UInt32) -> UInt32 {
        Contrast.blend(segmentHex, opacity: segmentOpacity, over: discColor(over: backdrop))
    }

    func labelColor(over backdrop: UInt32) -> UInt32 {
        Contrast.blend(textHex, opacity: textOpacity, over: segmentColor(over: backdrop))
    }

    /// Opacity of the ‹ › arrows in the page hint, chosen so they stay ≥ 4.5 : 1 on every theme and backdrop.
    var secondaryTextOpacity: Double {
        if usesBlur { return 0.9 }
        return isDark ? ThemeHex.tertiaryTextOpacity : 0.68
    }

    /// Opacity of the page hint plate. Text sits on it, so „Neprůhlednost disku“ does not thin it out
    /// (only the glass tint follows the setting, and never below 0.62).
    var hintPlateOpacity: Double { usesBlur ? max(0.62, discOpacity) : 0.94 }

    func hintPlateColor(over backdrop: UInt32) -> UInt32 {
        Contrast.blend(discHex, opacity: hintPlateOpacity, over: backdrop)
    }

    /// The centre pill uses the petal surface, so its text never depends on the disc opacity.
    func pillColor(over backdrop: UInt32) -> UInt32 {
        segmentColor(over: backdrop)
    }
}

extension WheelAppearance {
    func palette(for page: PageKind?, systemIsDark: Bool) -> WheelPalette {
        let accent = page.map { accentSetting(for: $0) } ?? accent
        return WheelPalette.resolve(theme: theme, accentHex: accent.hex, discOpacity: discOpacity, petalOpacity: petalOpacity, systemIsDark: systemIsDark)
    }
}
