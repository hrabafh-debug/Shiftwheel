import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import Shiftwheel

private func decode(_ json: String) -> Preferences {
    PreferencesStore.decode(Data(json.utf8))
}

// MARK: - Model, storage and migration

struct WheelAppearanceModelTests {
    @Test func defaultsMatchTheOriginalLook() {
        let appearance = WheelAppearance()
        #expect(appearance.theme == .dark)
        #expect(appearance.accent.hex == ThemeHex.accent)
        #expect(appearance.shape == .petal)
        #expect(appearance.gap == 4 && appearance.cornerRadius == 10)
        #expect(appearance.content == .iconAndText && appearance.uppercaseLabels)
        #expect(appearance.center == .summary && appearance.motion == .normal && !appearance.hoverSound)
        // Same geometry as before the appearance settings existed.
        #expect(appearance.layout(segmentCount: 8, scale: 1.2) == WheelLayout.standard(segmentCount: 8, scale: 1.2))
    }

    @Test func roundTripsThroughTheStore() throws {
        let name = "shiftwheel-appearance-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }

        let store = PreferencesStore(defaults: defaults)
        store.update {
            $0.appearance.theme = .glass
            $0.appearance.accent = AccentSetting(preset: .custom, customHex: 0x12AB34)
            $0.appearance.usesPageAccents = true
            $0.appearance.toolsAccent = AccentSetting(preset: .pink)
            $0.appearance.shape = .bubble
            $0.appearance.gap = 7
            $0.appearance.content = .iconOnly
            $0.appearance.uppercaseLabels = false
            $0.appearance.center = .fileCount
            $0.appearance.motion = .fast
            $0.appearance.hoverSound = true
        }
        let reloaded = PreferencesStore(defaults: defaults).current.appearance
        #expect(reloaded == store.current.appearance)
        #expect(reloaded.theme == .glass && reloaded.accent.hex == 0x12AB34 && reloaded.toolsAccent.preset == .pink)
    }

    /// Data saved before „Vzhled kolečka“ existed keeps every other setting and gets the default look.
    @Test func olderDataWithoutAppearanceKeepsOtherSettings() {
        let preferences = decode(#"{"version":1,"quality":{"jpegQuality":0.5}}"#)
        #expect(preferences.quality.jpegQuality == 0.5)
        #expect(preferences.appearance == WheelAppearance())
    }

    @Test func unknownOrMistypedFieldsFallBackOneByOne() {
        let preferences = decode(#"""
        {"version":1,"appearance":{"theme":"neon","shape":"bubble","gap":"wide","accent":{"preset":"teal","customHex":255},
         "motion":"off","fontScale":1.2}}
        """#)
        let appearance = preferences.appearance
        #expect(appearance.theme == .dark)
        #expect(appearance.shape == .bubble)
        #expect(appearance.gap == 4)
        #expect(appearance.accent.preset == .orange && appearance.accent.customHex == 255)
        #expect(appearance.motion == .off)
        #expect(appearance.fontScale == 1.2)
    }

    @Test func sanitizeClampsNumbers() {
        var appearance = WheelAppearance()
        appearance.gap = 99
        appearance.cornerRadius = -5
        appearance.fontScale = .nan
        appearance.discOpacity = 0.1
        appearance.petalOpacity = -3
        appearance.accent.customHex = 0xFF12_3456
        let clean = appearance.sanitized()
        #expect(clean.gap == 12)
        #expect(clean.cornerRadius == 0)
        #expect(clean.fontScale == 1)
        #expect(clean.discOpacity == 0.1)
        #expect(clean.petalOpacity == WheelAppearance.petalOpacityRange.lowerBound)
        #expect(clean.accent.customHex == 0x123456)
    }

    @Test func pageAccentsApplyOnlyWhenEnabled() {
        var appearance = WheelAppearance()
        appearance.accent = AccentSetting(preset: .red)
        appearance.toolsAccent = AccentSetting(preset: .blue)
        #expect(appearance.accentSetting(for: .tools).preset == .red)
        appearance.usesPageAccents = true
        #expect(appearance.accentSetting(for: .tools).preset == .blue)
        #expect(appearance.palette(for: .tools, systemIsDark: true).accentHex == AccentPreset.blue.hex)
        #expect(appearance.palette(for: nil, systemIsDark: true).accentHex == AccentPreset.red.hex)
    }

    @Test func systemThemeFollowsTheMac() {
        var appearance = WheelAppearance()
        appearance.theme = .system
        #expect(appearance.palette(for: nil, systemIsDark: true).isDark)
        #expect(!appearance.palette(for: nil, systemIsDark: false).isDark)
        appearance.theme = .light
        #expect(!appearance.palette(for: nil, systemIsDark: true).isDark)
    }

    @Test(arguments: [
        ("KOPÍROVAT", true, "Kopírovat"), ("DALŠÍ…", true, "Další…"), ("OŘEZ", true, "Ořez"),
        ("AIRDROP", true, "AirDrop"), ("PNG", false, "PNG"), ("MP4", false, "MP4"),
    ])
    func labelsInSentenceCase(label: String, hasSymbol: Bool, expected: String) {
        var appearance = WheelAppearance()
        #expect(appearance.displayLabel(label, hasSymbol: hasSymbol) == label)
        appearance.uppercaseLabels = false
        #expect(appearance.displayLabel(label, hasSymbol: hasSymbol) == expected)
    }

    @Test func petalContentKeepsTextWhereThereIsNoIcon() {
        #expect(PetalContent.iconOnly.showsText(hasSymbol: false))
        #expect(!PetalContent.iconOnly.showsText(hasSymbol: true))
        #expect(PetalContent.iconOnly.showsSymbol(hasSymbol: true))
        #expect(!PetalContent.textOnly.showsSymbol(hasSymbol: true))
        #expect(PetalContent.iconAndText.showsSymbol(hasSymbol: true) && PetalContent.iconAndText.showsText(hasSymbol: true))
    }

    @Test func centreContent() {
        #expect(WheelCenterContent.summary.text(hint: nil, summary: "2 MB", count: "1 soubor") == "2 MB")
        #expect(WheelCenterContent.summary.text(hint: "Převést na PNG", summary: "2 MB", count: "1 soubor") == "Převést na PNG")
        #expect(WheelCenterContent.fileCount.text(hint: nil, summary: "2 MB", count: "1 soubor") == "1 soubor")
        #expect(WheelCenterContent.targetOnly.text(hint: nil, summary: "2 MB", count: "1 soubor") == nil)
        #expect(WheelCenterContent.targetOnly.text(hint: "Převést na PNG", summary: "2 MB", count: "") == "Převést na PNG")
        #expect(WheelCenterContent.none.text(hint: "Převést na PNG", summary: "2 MB", count: "") == nil)
    }

    @Test func motionRespectsReduceMotion() {
        #expect(WheelMotion.normal.effective(reduceMotion: false) == .normal)
        #expect(WheelMotion.fast.effective(reduceMotion: false) == .fast)
        #expect(WheelMotion.normal.effective(reduceMotion: true) == .reduced)
        #expect(WheelMotion.fast.effective(reduceMotion: true) == .reduced)
        #expect(WheelMotion.off.effective(reduceMotion: true) == .off)
        #expect(WheelMotion.off.effective(reduceMotion: false) == .off)

        #expect(WheelMotionLevel.normal.spring(duration: 0.4, bounce: 0.2) == .spring(duration: 0.4, bounce: 0.2))
        #expect(WheelMotionLevel.fast.spring(duration: 0.4) == .spring(duration: 0.4 * 0.55, bounce: 0))
        #expect(WheelMotionLevel.reduced.spring(duration: 0.4) == .easeOut(duration: 0.15))
        #expect(WheelMotionLevel.off.spring(duration: 0.4) == nil)
        #expect(!WheelMotionLevel.reduced.allowsMovement && !WheelMotionLevel.off.allowsMovement)
    }

    @Test(arguments: [0x3D8BFF, 0xF5893A, 0x000000, 0xFFFFFF] as [UInt32])
    @MainActor
    func customColourConvertsBackToHex(hex: UInt32) {
        #expect(Color(hex: hex).sRGBHex == hex)
    }
}

// MARK: - Geometry of the petal shapes

struct WheelPetalGeometryTests {
    @Test func gapAndCornerScaleWithTheWheel() {
        let layout = WheelLayout.standard(segmentCount: 6, scale: 1.4, gap: 8, cornerRadius: 3)
        #expect(abs(layout.gap - 11.2) < 0.0001)
        #expect(abs(layout.cornerRadius - 4.2) < 0.0001)
        #expect(WheelLayout.standard(segmentCount: 6, gap: -3, cornerRadius: -1).gap == 0)
    }

    @Test func shapeDecidesTheCornerRadius() {
        var appearance = WheelAppearance()
        appearance.cornerRadius = 18
        #expect(appearance.effectiveCornerRadius == 18)
        appearance.shape = .sharp
        #expect(appearance.effectiveCornerRadius == 1.5)
        #expect(appearance.layout(segmentCount: 8, scale: 1).cornerRadius == 1.5)
        appearance.shape = .bubble
        #expect(appearance.effectiveCornerRadius == 0)
    }

    @Test(arguments: 1...12)
    func bubblesFitTheRingAndKeepTheirGap(count: Int) {
        for scale in [0.8, 1.0, 1.4] as [CGFloat] {
            for gap in [0, 4, 12] as [CGFloat] {
                let layout = WheelLayout.standard(segmentCount: count, scale: scale, gap: gap)
                let radius = layout.bubbleRadius
                #expect(radius > 0)
                #expect(radius <= (layout.outerRadius - layout.innerRadius) / 2 + 0.0001)
                guard count > 1 else { continue }
                let a = layout.labelOffset(of: 0), b = layout.labelOffset(of: 1)
                let distance = hypot(a.dx - b.dx, a.dy - b.dy)
                #expect(distance + 0.0001 >= 2 * radius + layout.gap, "count \(count) scale \(scale) gap \(gap)")
            }
        }
    }

    @Test(arguments: PetalShape.allCases)
    func everyShapeCoversItsLabelInsideTheRing(style: PetalShape) {
        for count in [3, 6, 8] {
            for (gap, corner) in [(0.0, 0.0), (4.0, 10.0), (12.0, 20.0)] as [(CGFloat, CGFloat)] {
                let layout = WheelLayout.standard(segmentCount: count, gap: gap, cornerRadius: corner)
                let rect = CGRect(x: 0, y: 0, width: layout.discRadius * 2, height: layout.discRadius * 2)
                let centre = CGPoint(x: rect.midX, y: rect.midY)
                for index in 0..<count {
                    let path = WheelPetalShape(layout: layout, index: index, style: style).path(in: rect)
                    let label = layout.labelOffset(of: index)
                    #expect(!path.isEmpty)
                    #expect(path.contains(CGPoint(x: centre.x + label.dx, y: centre.y + label.dy)))
                    #expect(!path.contains(centre))
                    // Nothing sticks out past the outer radius.
                    for step in 0..<72 {
                        let outside = CGFloat(step) * 5 * .pi / 180
                        let point = CGPoint(x: centre.x + cos(outside) * (layout.outerRadius + 1),
                                            y: centre.y + sin(outside) * (layout.outerRadius + 1))
                        #expect(!path.contains(point))
                    }
                }
            }
        }
    }
}

// MARK: - Contrast of every theme and accent (WCAG AA, 4.5 : 1)

struct WheelAppearanceContrastTests {
    /// What can be behind the panel: the glass theme sees it through the blur, so test black, grey and white.
    private static let backdrops: [UInt32] = [0x000000, 0x808080, 0xFFFFFF]

    private static var accents: [UInt32] {
        var generator = SystemRandomNumberGenerator()
        let random = (0..<200).map { _ in UInt32.random(in: 0...0xFFFFFF, using: &generator) }
        let edgeCases: [UInt32] = [0x777777, 0x808080, 0x00FF00, 0xFFFF00, 0x0000FF, 0xFF0000, 0x00FFFF, 0x7F7F00]
        return AccentPreset.swatches.compactMap(\.hex) + edgeCases + random
    }

    private static func palettes(accent: UInt32) -> [WheelPalette] {
        WheelTheme.allCases.flatMap { theme in
            [true, false].flatMap { systemIsDark in
                [WheelAppearance.discOpacityRange.lowerBound, 1].map { opacity in
                    WheelPalette.resolve(theme: theme, accentHex: accent, discOpacity: opacity, systemIsDark: systemIsDark)
                }
            }
        }
    }

    @Test func textOnHighlightedPetalIsReadableForAnyAccent() {
        for accent in Self.accents {
            for palette in Self.palettes(accent: accent) {
                #expect(Contrast.ratio(palette.onAccentHex, palette.accentHex) >= 4.5, "accent \(String(accent, radix: 16))")
            }
        }
    }

    @Test(arguments: WheelTheme.allCases)
    func petalCentreAndHintTextIsReadable(theme: WheelTheme) {
        for systemIsDark in [true, false] {
            for opacity in [WheelAppearance.discOpacityRange.lowerBound, 0.75, 1] {
                let palette = WheelPalette.resolve(theme: theme, accentHex: ThemeHex.accent, discOpacity: opacity, systemIsDark: systemIsDark)
                // Whatever is behind the panel: text always sits on a petal, the centre pill or the hint plate.
                for backdrop in Self.backdrops {
                    let context = "\(theme) dark:\(systemIsDark) opacity:\(opacity) backdrop:\(String(backdrop, radix: 16))"
                    let segment = palette.segmentColor(over: backdrop)
                    // A surface that lets the desktop through gets a halo around the text instead.
                    if !palette.needsTextHalo {
                        #expect(Contrast.ratio(palette.labelColor(over: backdrop), segment) >= 4.5, "petal \(context)")
                        #expect(Contrast.ratio(palette.textHex, palette.pillColor(over: backdrop)) >= 4.5, "centre \(context)")
                    }
                    let plate = palette.hintPlateColor(over: backdrop)
                    let arrows = Contrast.blend(palette.textHex, opacity: palette.secondaryTextOpacity, over: plate)
                    #expect(Contrast.ratio(palette.textHex, plate) >= 4.5, "hint \(context)")
                    #expect(Contrast.ratio(arrows, plate) >= 4.5, "hint arrows \(context)")
                }
            }
        }
    }

    @Test func opacityReachesFullTransparencyAndTextGetsAHalo() {
        #expect(WheelAppearance.discOpacityRange.lowerBound == 0)
        #expect(WheelPalette.glassTint(for: 0) == 0)
        for theme in WheelTheme.allCases {
            let palette = WheelPalette.resolve(
                theme: theme, accentHex: ThemeHex.accent, discOpacity: 0, petalOpacity: 0, systemIsDark: true
            )
            #expect(palette.needsTextHalo, "\(theme)")
        }
        #expect(!WheelPalette.resolve(theme: .dark, accentHex: ThemeHex.accent, discOpacity: 1, systemIsDark: true).needsTextHalo)
    }
}
