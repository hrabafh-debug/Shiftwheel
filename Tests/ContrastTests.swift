import Testing
@testable import Shiftwheel

struct ContrastTests {
    @Test func knownRatios() {
        #expect(abs(Contrast.ratio(0x000000, 0xFFFFFF) - 21) < 0.01)
        #expect(abs(Contrast.ratio(0x777777, 0x777777) - 1) < 0.001)
    }

    @Test func blendMixesChannels() {
        #expect(Contrast.blend(0xFFFFFF, opacity: 0.5, over: 0x000000) == 0x808080)
        #expect(Contrast.blend(0xFFFFFF, opacity: 1, over: 0x123456) == 0xFFFFFF)
        #expect(Contrast.blend(0xFFFFFF, opacity: 0, over: 0x123456) == 0x123456)
    }

    /// WCAG AA: 4.5:1 for normal text.
    @Test(arguments: [ThemeHex.disc, ThemeHex.windowBackground])
    func textOnDarkSurfacesIsReadable(background: UInt32) {
        for opacity in [ThemeHex.secondaryTextOpacity, ThemeHex.tertiaryTextOpacity] {
            let text = Contrast.blend(0xFFFFFF, opacity: opacity, over: background)
            #expect(Contrast.ratio(text, background) >= 4.5, "opacity \(opacity) on \(String(background, radix: 16))")
        }
        #expect(Contrast.ratio(ThemeHex.accent, background) >= 4.5)
    }

    @Test func labelOnAccentButtonIsReadable() {
        #expect(Contrast.ratio(ThemeHex.onAccent, ThemeHex.accent) >= 4.5)
        #expect(Contrast.ratio(ThemeHex.onAccent, ThemeHex.accentPressed) >= 4.5)
    }
}
