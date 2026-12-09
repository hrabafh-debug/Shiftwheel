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

## Fáze 2: Gesto + kolečko ✅ (9. 12. 2026)

Hotovo:
- `DragDetection/DragMonitor`: globální monitory `.leftMouseDown/.leftMouseDragged/.leftMouseUp`, sleduje
  `NSPasteboard(name: .drag).changeCount` (baseline při stisku myši, kontrola max. každých 20 ms). Pojistka: když
  mouse-up nedorazí, polling `NSEvent.pressedMouseButtons` (100 ms) tažení ukončí.
- `DragPasteboardClassifier`: kolečko jen pro existující soubory/složky (file reference URL z Finderu se převedou
  na cesty). Text, odkazy, obrázky z prohlížeče (pasteboard nese http(s) URL), promised files a tažení oken → ne.
- `DragDetection/KeyMonitor`: aktivní `CGEventTap` (session, head insert) na hlavním run loopu. Shift = otevřít
  (i když byl držen už před začátkem tažení). Q/E/Esc se polykají jen při otevřeném kolečku (i jejich key-up),
  autorepeat se ignoruje, tap se po `tapDisabledByTimeout` sám znovu zapne. Startuje/zastavuje se podle
  Zpřístupnění (`AccessibilityPermission.onTrustChange`).
- `Wheel/WheelPanel`: borderless non-activating `NSPanel`, `.popUpMenu`, průhledný, `[.canJoinAllSpaces,
  .fullScreenAuxiliary, .stationary, .ignoresCycle]`, nikdy key/main; předehřátý při startu (rychlé otevření).
  Nad `NSHostingView` leží průhledný `WheelDropView` (drop cíl pro `.fileURL`).
- `WheelPanelGeometry`: střed disku na kurzoru, panel celý ve `visibleFrame` obrazovky pod kurzorem (více monitorů,
  záporné souřadnice); velikost podle `wheelScale`; převod bodu panelu → offset pro `WheelLayout.segmentIndex`.
- Drop: `draggingUpdated` → zvýraznění dílku + haptika při změně, mimo dílky operace `[]` (drop = zrušení,
  soubor se vrátí). `performDragOperation` vrací `.copy` (zelené plus, soubor se nehýbe). Mimo panel → běžné
  chování systému. Puštění nad kolečkem: čeká se max. 400 ms na drop callback, pak se zavře.
- Stránky Převést / Nástroje / Akce (`WheelCatalog` z `WheelDemoData`), `WheelPager` s wrap-around, otevírací
  stránka podle `openingPage` (+ nový klíč `lastUsedPage`, ukládá se při akci). Přepnutí = otočení kruhu lístků
  ve směru Q/E s pružinou, staré lístky se rozplynou.
- Animace: otevření scale 0.85→1 + fade (spring 0.25 s), lístky se rozvinou postupně po 15 ms, zavření 0,1 s;
  „Omezit pohyb“ = jen prolnutí. `WheelDiscView` rozšířen (`pageID`, `pageDirection`, `isRevealed`), onboarding
  demo používá stejný přechod stránek.
- Střed: velikost souboru / „Složka“ / „3 soubory“; nad dílkem nápověda („→ WEBP“, „Kopírovat cestu“).
- Jediná skutečná akce: **Akce → CESTA = Kopírovat cestu** (cesty do schránky, jedna na řádek). Ostatní dílky jsou
  zatím placeholder (drop se odmítne, zapíše se do logu).
- Testy: 38 testů (pager, klávesy, pozice panelu u okrajů/rohů/2. monitoru, klasifikace pasteboardu, kopírování
  cesty, české tvary počtu, katalog). Vizuál kolečka ověřen renderem (ImageRenderer).

Ověření ručně:
- Build bez varování, testy zelené, aplikace startuje, drag monitor běží (log `app.shiftwheel:drag`).
- **Živé gesto zatím neověřeno** – po rebuildu (ad-hoc podpis) chybí Zpřístupnění, bez něj se event tap nespustí.
  Postup: Nastavení systému → Soukromí → Zpřístupnění → Shiftwheel odebrat (−) a znovu přidat, pak `make run`.
  Logy: `log stream --predicate 'subsystem == "app.shiftwheel"' --level debug`.

## Další kroky

- Ruční ověření gesta (Finder, plocha, jiné aplikace; Shift před/po začátku tažení; Q/E/Esc; fullscreen Space;
  2. monitor) a doladění podle pocitu.
- **Fáze 3 – Obrázky** (ImageIO/CoreImage/cwebp) + JobQueue, HUD, notifikace, OutputNamer. Fáze 4–9 viz `PROMPT.md` sekce 7.
