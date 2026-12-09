# Shiftwheel – průběh

## Fáze 1: Kostra ✅ (9. 12. 2026)

Hotovo:
- XcodeGen projekt (`project.yml`), Swift 6 strict concurrency, macOS 14+, arm64, bez sandboxu, ad-hoc podpis.
- `Makefile`: `make build`, `make test`, `make run`, `make clean`.
- Menu bar app (`LSUIElement`, ikona volantu `steeringwheel`), menu: stav oprávnění, Průvodce…, Nastavení…, Ukončit.
- Onboarding: borderless „stadion“ okno, vlevo živé demo kolečka (lístky, zvýraznění dokola, přepínání stránek
  Převést/Nástroje/Akce s nápovědou `Q ‹ … › E`), vpravo 4 kroky (Vítej, Gesto, Oprávnění, Hotovo), oranžové tlačítko,
  tečky stránek. Esc / červená tečka zavře. Respektuje „Omezit pohyb“.
- Accessibility: `AccessibilityPermission` – kontrola `AXIsProcessTrusted`, prompt + otevření Nastavení systému,
  polling 1 s → UI se samo obnoví po udělení (bez restartu), onboarding pak sám přejde na „Hotovo“.
- Nastavení (SwiftUI `Settings`, sidebar): Obecné (spuštění po přihlášení přes `SMAppService`, Shift otevře:
  Převést/poslední, nechat kolečko po puštění Shiftu, velikost 80–140 % s živým náhledem, zvuk, haptika),
  Nástroje (stav ffmpeg/ffprobe/cwebp/exiftool/pandoc/avifenc), Oprávnění, O aplikaci. Kolečka/Kvalita/Výstup = placeholder.
- Sdílené stavební kameny pro fázi 2: `WheelLayout` (geometrie, úhel → dílek, mrtvá zóna, hranice disku),
  `WheelSegmentShape` (zaoblený lístek s paralelními mezerami), `WheelDiscView` (vykreslení disku), `Theme`, `KeyCap`, `PageDots`.
- Testy (Swift Testing, 14 testů / 27 případů, zelené): geometrie kolečka a tvar lístku, `ToolLocator`.
- Ověřeno ručně: aplikace se spustí, onboarding se vykreslí správně (screenshot).

Známá omezení:
- Ad-hoc podpis → po každém rebuildu macOS zapomene oprávnění Zpřístupnění (záznam v seznamu zůstane, ale neplatí).
  Řešení při vývoji: v Nastavení systému → Soukromí → Zpřístupnění Shiftwheel odebrat (−) a znovu přidat/povolit.
  Trvalé řešení: stálý podpisový certifikát (Apple Development z Xcode s Apple ID, nebo self-signed „code signing“ cert v Klíčence).
- Spuštění po přihlášení spolehlivě funguje až z `/Applications` (fáze 9).

## Další kroky

- **Fáze 2 – gesto + kolečko** (srdce aplikace, doporučeno Opus): `DragMonitor` (globální `.leftMouseDragged`/`.leftMouseUp`,
  `NSPasteboard(name: .drag)` changeCount + fileURL), `KeyMonitor` (CGEventTap pro Shift/Q/E/Esc, Q/E/Esc během
  otevřeného kolečka spolknout), `WheelPanel` (`NSPanel` nonactivating, `.popUpMenu`, na kurzoru, v rámci `visibleFrame`),
  drop cíl s hit-testem přes `WheelLayout`, animace otevření/přepnutí, haptika, testovací akce „Kopírovat cestu“.
- Fáze 3–9 viz `PROMPT.md` sekce 7.
