# Shiftwheel – průběh

## Fáze 1: Kostra ✅ (9. 12. 2026)

Hotovo:
- XcodeGen projekt (`project.yml`), Swift 6 strict concurrency, macOS 14+, arm64, bez sandboxu, podpis lokální identitou „Shiftwheel Local Signing“ (fallback ad-hoc).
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
- Podpis: lokální self-signed identita „Shiftwheel Local Signing“ v login Klíčence (vytvořena `make signing-cert`).
  Designated requirement = bundle id + hash certifikátu, takže Zpřístupnění vydrží rebuildy. `make verify-signature` ověří.
  Bez identity Makefile padá na ad-hoc (`-`) → po každém rebuildu nutné Zpřístupnění odebrat a znovu přidat.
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

## Fáze 3: Převod obrázků + infrastruktura úloh ✅ (9. 12. 2026)

Hotovo:
- `Catalog/`: `FileKind` (UTType; RAW, SVG a PDF jako vstup obrázků, složka/balíček/ostatní), protokol `Operation`
  (`offer(for:availability:)` → nabídnout / šedě s nápovědou / skrýt, `perform`), `OperationCatalog` (pořadí, průnik
  nabídky pro více souborů, rozdělení na max. 8 dílků – 7 + „DALŠÍ…“ jen když se něco nevejde), `ConvertImageOperation`,
  `CombineImagesToPDFOperation` („→ jedno PDF“, od 2 obrázků). Pozor: protokol `Operation` stíní `Foundation.Operation`;
  v testech psát `Shiftwheel.Operation`.
- `WheelCatalog.pages(for:availability:)`: stránka Převést se při nepodporovaném typu úplně vynechá (Nástroje + Akce zůstanou),
  `lastUsedPage` se teď ukládá jako `PageKind` (ne index), protože se indexy stránek mění. Šedý dílek: `WheelDisplayItem.isEnabled`,
  nápověda ve středu, drop se nepřijme. „DALŠÍ…“ otevře po dropu `NSMenu` u kurzoru (`OverflowMenu`).
- `Engines/ImageEngine` (ImageIO/CoreGraphics): JPG, PNG, HEIC, TIFF, BMP, GIF, AVIF (jen když to ImageIO na tomhle Macu umí – jinak
  skryto), ICNS, ICO (≤256 px, čtvercové plátno), PDF (stránka = pixely při DPI obrázku, max A2), WebP přes `cwebp`
  (mezikrok lossless PNG, chybí-li cwebp → šedý dílek „Chybí cwebp – brew install webp“). Vstup: RAW (ImageIO), SVG (`NSImage`,
  min. 2048 px), PDF 1. strana (300 dpi, bílé pozadí). Orientace EXIF se promítne do pixelů (tag → 1), barevný profil i EXIF/GPS/IPTC
  se zachovají, průhlednost se pro JPG/BMP vyplní bílou. Kvalita: JPEG 0,85, HEIC 0,8, AVIF 0,7, WebP 85 (`ImageEngine.Options`,
  nastavení zatím není).
- `Jobs/`: `actor JobQueue` (max N paralelně, výchozí 2, `setMaxConcurrent`, zrušení jednoho/všech, události přes `AsyncStream`),
  `ProcessRunner` (`Process` svázaný s Taskem: zrušení = SIGTERM, `ProcessRegistry.terminateAll()` při ukončení appky),
  `OutputNamer` (`foto.png` → `foto.webp`, kolize `foto 2.webp`…, `O_EXCL` rezervace názvu → paralelní joby se nepřetnou,
  zkrácení na 255 B; originál se nikdy nepřepíše), `PartialOutputs` (rozdělané výstupy se při chybě/zrušení/ukončení smažou),
  `OutputFolderResolver` + `FolderPicker` (složka jen pro čtení → dialog „Uložit sem“, zapamatuje se pro další soubory),
  `ICloud` (nestažené soubory se stáhnou, timeout 2 min → srozumitelná chyba), `JobError` (česky pro lidi, detail do `Log.jobs`).
- Zpětná vazba: `JobCenter` + HUD v pravém dolním rohu (tmavý, progress, ✕ zrušit, po dokončení „Zobrazit ve Finderu“),
  zvuk Glass/Basso (`soundsEnabled`), haptika (`hapticsEnabled`), uživatelská notifikace s akcí „Zobrazit ve Finderu“
  (oprávnění se žádá při prvním výsledku). Jeden souhrn za dávku (víc souborů = jedna notifikace).
- Testy: 89 testů zelených – `OutputNamer` (kolize, diakritika, mezery, bez přípony, skryté, víc teček, dlouhé názvy, claim na disku,
  složka jen pro čtení), `FileKind`/`OperationCatalog` (typ → nabídka, průnik, šedý WebP, AVIF skrytý, přetečení na 8), `ImageEngine`
  (všechny formáty, bílé pozadí, orientace, P3 profil, SVG, PDF, víc obrázků → PDF, poškozený soubor, chybějící cwebp),
  `JobQueue` (limit paralelismu, zrušení), `ProcessRunner` (zrušení zabije proces). Fixtury se generují v testech do tmp.
- Nalezená chyba při testech: `CGPDFPage.getDrawingTransform` stránku nikdy nezvětšuje – render PDF se musí škálovat ručně.

Známá omezení:
- Animovaný GIF / vícestránkový TIFF se čte jen první snímek. 16bit obrázky se ukládají jako 8bit.
- Nastavení kvality, výstupní složky a počtu paralelních úloh zatím není v UI.
- Dílky Nástroje a Akce kromě „Kopírovat cestu“ jsou pořád placeholder.

## Další kroky

- Ruční ověření gesta a převodu (Finder, plocha, jiné aplikace; Shift před/po začátku tažení; Q/E/Esc; fullscreen Space;
  2. monitor) a doladění podle pocitu.
- **Fáze 4+** viz `PROMPT.md` sekce 7 (video/audio přes AVFoundation/ffmpeg, PDF, dokumenty, archivy, nástroje…).
