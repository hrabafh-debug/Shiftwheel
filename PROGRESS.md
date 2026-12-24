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

Ověřeno živě (9. 12. 2026, skriptovaný reálný drag přes CGEvent: stisk na souboru ve Finderu → pomalé tažení → tap Shiftu → najetí na dílek → puštění):
- tažení se pozná, Shift otevře kolečko, kolečko zůstane po puštění Shiftu, drop na WEBP a JPG vytvořil `ukazka foto.webp` / `.jpg`
  vedle originálu (správné rozměry, JPG bez alfy, WebP s alfou), originál nedotčen, v logu `Queued 1 job(s)`.
- Neověřeno očima: vzhled kolečka/HUD (screenshoty nástroje Shiftwheel nezachytí) a Esc / Q / E / šedý dílek / „DALŠÍ…“ živě.
- Notifikace: `requestAuthorization` vrací „Notifications are not allowed for this application“ (ad-hoc podpis / nepovolené v Nastavení
  systému → Oznámení) – chyba se jen zaloguje, HUD a zvuk fungují. Zkontrolovat po stálém podpisu.
- Poznámka k testování: syntetický `left_click_drag` s modifikátorem Shift kolečko neotevře (neposílá `flagsChanged`) a otevře se
  uprostřed cíle (kurzor je při otevření už na konci tahu) – pro ruční testy použít pomalý drag se skutečným tapem Shiftu.

Známá omezení:
- Animovaný GIF / vícestránkový TIFF se čte jen první snímek. 16bit obrázky se ukládají jako 8bit.
- Nastavení kvality, výstupní složky a počtu paralelních úloh zatím není v UI.
- Dílky Nástroje a Akce kromě „Kopírovat cestu“ jsou pořád placeholder.

## Fáze 4: Převod videa a audia ✅ (9. 12. 2026)

Hotovo:
- `FileKind` rozšířen o `.video(MediaFormat?)` a `.audio(MediaFormat?)` (UTType `.movie`/`.audio`, pro MKV a další dynamické typy rozhoduje
  přípona). `Engines/MediaFormat.swift`: `MediaFormat` (vstupní kontejnery/kodeky podle přípony), `MediaTarget` (výstupy), `MediaPlan`
  (čistá funkce: který engine zpracuje dvojici vstup → výstup).
- Nabídka na stránce Převést (`ConvertMediaOperation`, jedna operace na cíl, řazení v `OperationCatalog.mediaOperations`):
  video → MP4 (H.264), HEVC (MP4), MOV, MKV, WEBM, GIF, MP3, M4A, AVI; audio → MP3, M4A, WAV, FLAC, OGG, OPUS, AIFF.
  Z videa se zvuk tahá jen do MP3/M4A. Vlastní formát se skrývá (u MP4 zůstane HEVC); video + audio dohromady → jen MP3/M4A.
  U MP4/MOV vstupu se vejdou všechny dílky bez „DALŠÍ…“, jinak se poslední dva přelijí.
- **AVFoundation** (`AVExportEngine`, `AVAssetExportSession`, hardware): MP4/MOV (H.264 `HighestQuality`, HEVC `HEVCHighestQuality`) a M4A,
  když umí AVFoundation číst vstup (MP4, M4V, MOV, MP3, M4A, AAC, WAV, AIFF, CAF). Funguje **bez ffmpeg**. Exportér nepřepisuje existující
  soubor, proto zapisuje do skrytého `.shiftwheel-<uuid>.<ext>` vedle cíle a ten pak atomicky nahradí rezervovaný (prázdný) výstup
  (`replaceItemAt`); dočasný soubor je v `PartialOutputs`. Když AVFoundation export nejde spustit (neobvyklý kodek, DRM…), zkusí se ffmpeg.
- **ffmpeg** (`FFmpegEngine`, `FFmpegArguments`): vše ostatní. H.264 `libx264 -crf 20` + AAC 192k, HEVC `libx265 -crf 24 -tag:v hvc1`,
  WebM `libvpx-vp9 -crf 32` + Opus, AVI `mpeg4` + MP3, GIF (15 fps, max 640 px, paleta, **max. 60 s**), MP3 `-q:a 2`, FLAC, WAV (16 bit),
  AIFF, Opus 128k, OGG `libvorbis` (když chybí, nativní `vorbis -strict -2` – na tomhle Macu libvorbis není). Video: první video stopa +
  všechny audio stopy, sudé rozměry (yuv420p), titulky se zahazují. Kvalita je v `MediaEngine.Options` (UI zatím nemá, fáze 8).
  Před spuštěním se přes `ffmpeg -encoders` zkontroluje, že potřebný encoder existuje (`JobError.encoderMissing`).
- **Průběh**: `-progress pipe:1` → `FFmpegProgressParser` (`out_time_us` / celková délka z `ffprobe`, nikdy neklesá, `progress=end` = 100 %);
  AVFoundation: `session.progress` po 200 ms. Obojí jde přes `JobContext.reportProgress` do existujícího HUD. Bez ffprobe zůstává
  neurčitý průběh až do konce.
- **Zrušení**: ffmpeg → `ProcessRunner` pošle SIGTERM (task cancel i ukončení appky), AVFoundation → `cancelExport()`; rozdělané soubory
  (rezervovaný výstup i dočasný) se smažou. `ProcessRunner.run` umí navíc `onOutputLine` (stdout po řádcích, doběhne celý před návratem).
- **Chyby česky**: chybí ffmpeg → šedý dílek „Chybí ffmpeg – brew install ffmpeg“ (jen tam, kde AVFoundation nestačí) a při pokusu
  `JobError.toolMissing` ještě **před** vytvořením výstupu; video bez zvuku → „V tomhle souboru není žádná zvuková stopa.“; poškozený
  soubor, plný disk a chybějící encoder se z stderr ffmpeg mapují na srozumitelné hlášky (`FFmpegFailure`), detail jde do `Log.engine`.
- Výstup, kolize (`clip 2.mp4`), nepřepisování a nemazání originálů: sdílený `OutputNamer`/`OutputFolderResolver` z fáze 3.
- Testy: 139 celkem zelených. Nové (`Tests/MediaTests.swift`): mapování přípon a `FileKind`, volba enginu, nabídky (s/bez ffmpeg, mix,
  8 dílků), argumenty ffmpeg pro každý cíl, parser průběhu + `LineBuffer` + seznam encoderů + mapování chyb, pojmenování, streamování
  `ProcessRunner`, a konverze naostro na krátkých klipech generovaných ffmpegem do tmp (AVFoundation bez ffmpeg: MOV→MP4, HEVC, M4A;
  ffmpeg: MKV→MP4/HEVC/MOV/WEBM/AVI/GIF s monotónním průběhem, audio→MP3/FLAC/OGG/OPUS/AIFF, video bez zvuku, poškozený soubor,
  chybějící ffmpeg, kolize jmen, zrušení ffmpeg i AVFoundation). Konverzní sada se přeskočí, když ffmpeg není nainstalovaný.

Známá omezení:
- GIF jako vstup (obrázek) se na video nepřevádí; animovaný GIF se čte jen jako obrázek.
- MKV/AVI/WebM se vždy překódují (žádný remux bez ztráty); titulky a kapitoly se nepřenášejí; víc audio stop se kóduje všechny, ale
  u audio cílů se bere jen první.
- WAV/AIFF/FLAC/MP3/OGG/OPUS výstup jde vždy přes ffmpeg (AVFoundation jen M4A).
- Nastavení kvality, bitrate a limit GIF zatím není v UI. Ruční ověření živým gestem čeká na uživatele.

## Fáze 5: PDF, dokumenty, tabulky, archivy ✅ (9. 12. 2026)

Hotovo:
- `FileKind` rozšířen o `.document(DocumentFormat)` (TXT, MD, HTML, RTF, RTFD, DOC, DOCX, ODT, EPUB, Pages; XLSX, XLS, ODS, CSV, TSV, Numbers;
  PPTX, PPT, ODP, Keynote – rozhoduje přípona, protože DOCX/XLSX/EPUB mají UTType „zip“) a `.archive(ArchiveFormat)` (ZIP, TAR, TAR.GZ/TGZ,
  TAR.BZ2, TAR.XZ, GZ, 7Z, RAR – podle celého názvu, kvůli `.tar.gz`). Balíčky RTFD/Pages/Keynote/Numbers se berou jako dokumenty.
- **PDF** (vše nativně, bez nástrojů): PNG/JPG/WEBP/HEIC/TIFF/GIF/BMP/AVIF → **každá stránka** (`PDFPagesExport`): 1 stránka = `název.png` vedle
  originálu, víc stránek = složka `název/` se soubory `název 01.png`, `název 02.png`… (průběh po stránkách, zrušení smaže rozdělanou složku);
  ICO/ICNS zůstává první stránka. Nové **PDF → TXT** (`PDFEngine`, PDFKit; sken bez textové vrstvy → „V tomhle PDF není žádný text“).
  Obrázky → PDF už bylo z fáze 3. PDF chráněné heslem → srozumitelná chyba.
- **Dokumenty** (`DocumentPlan` = čistá funkce zdroj → cíl → pořadí enginů, `DocumentEngine` je provádí):
  - *Nativně (vždy)*: TXT/RTF/RTFD/HTML/DOC/DOCX/ODT ↔ TXT/RTF/HTML/DOC/DOCX/ODT přes `/usr/bin/textutil` (bez blokování main threadu, jde
    přes `ProcessRunner`, takže jde zrušit); vše → **PDF** vlastním TextKit zapisovačem (`PDFTextRenderer`: stránkování přes `NSLayoutManager`,
    A4 + okraje 2,2 cm, u RTF/DOC/DOCX/ODT velikost papíru a okraje z dokumentu, text je vybratelný); **Markdown** → HTML/PDF/DOCX/RTF/ODT/TXT
    vlastním rendererem (`MarkdownRenderer`: nadpisy, odstavce, tučné/kurzíva/přeškrtnuté, kód, citace, vnořené seznamy, tabulky, odkazy,
    obrázky; HTML se escapuje, `javascript:` odkazy se zahodí); **CSV ↔ TSV** (`SeparatedValues`: RFC 4180, středníkové CSV z české Excelu se pozná samo).
  - *pandoc (jen když už je nainstalovaný)*: → **MD** (z HTML/DOCX/ODT/RTF/EPUB), → **EPUB** (z MD/HTML/DOCX/ODT/RTF/TXT), EPUB → DOCX/HTML/TXT/RTF/ODT.
  - *LibreOffice `soffice` (jen když už je nainstalovaný)*: **XLSX/XLS/ODS/CSV/TSV/Numbers → PDF/CSV/TSV/XLSX/ODS**, **PPTX/PPT/ODP/Keynote →
    PDF/PNG/JPG/PPTX/ODP** (obrázky: LibreOffice → PDF ve scratch složce → stránky přes `PDFPagesExport`), Pages → PDF/DOCX (best effort),
    a navíc DOC/DOCX/ODT/RTF → PDF má přednost LibreOffice (věrnější sazba), při jeho selhání se použije nativní zapisovač.
  - HTML bez deklarovaného charsetu se čte jako UTF-8 (textutil jinak hádá Latin-1 a rozbije češtinu); rozbitý DOCX/DOC/ODT/RTF textutil
    jinak „převede“ jako prostý text, proto se mu vynutí vstupní formát a jeho „Error reading“ se přeloží na „Tenhle soubor je poškozený“.
- **Archivy** (`ArchiveEngine`, vše z macOS: `bsdtar` + `gzip`, nic se neinstaluje): vytvořit **ZIP, TAR.GZ, TAR, GZ** (GZ jen jeden soubor,
  `zprava.txt` → `zprava.txt.gz`); jedna položka = jeden archiv pojmenovaný podle ní, výběr víc položek = jeden **„Archiv.zip“** (symlinky v
  dočasné složce → nic se nekopíruje, stejně pojmenované soubory z různých složek se přečíslují); `--no-mac-metadata`, takže v ZIPu nejsou `._` soubory.
  **Rozbalit** ZIP/TAR/TAR.GZ/BZ2/XZ/7Z/RAR (libarchive 3.7 umí číst i 7z a RAR; RAR s heslem ne) do složky vedle archivu (`foo.zip` → `foo/`,
  kolize `foo 2/`); jediná kořenová složka v archivu se nezanořuje podruhé; před rozbalením se projdou záznamy a cesty s `..` nebo absolutní se
  odmítnou („Archiv obsahuje cesty mimo cílovou složku“); heslo/poškozený archiv → česky; GZ jednoho souboru → `foo.txt`.
  Balení se nabízí jen pro složky, ostatní/dokumentové soubory a pro výběr víc souborů (u samostatného obrázku/videa/PDF by ZIP jen zabíral dílek).
- Výstup vždy vedle originálu přes `OutputNamer` (nikdy nepřepíše ani nesmaže originál), složky přes nové `claimFolder` (atomický `mkdir`,
  `OutputFolderResolver` umí i přesměrování z read-only složky). `ProcessRunner.run` umí `outputFile:` (stdout do souboru – `gzip -c`).
- `ExternalTool.soffice` přidán (hledá se v Homebrew cestách i v `/Applications/LibreOffice.app/Contents/MacOS` a `~/Applications/…`),
  `brewInstallCommand` (`brew install --cask libreoffice`) se používá v chybách i v Nastavení → Nástroje.
- Šedé dílky s nápovědou, když chybí nástroj: „Chybí pandoc – brew install pandoc“, „Chybí LibreOffice – brew install --cask libreoffice“;
  při výběru víc souborů zešedne dílek, když chybí nástroj aspoň jednomu z nich. Akce bez nástroje selže **před** vytvořením výstupu.
- Testy: 225 celkem zelených. Nové (`Tests/DocumentTests.swift`, `Tests/PDFAndArchiveTests.swift`): mapování přípon a `FileKind`, tabulka
  tras zdroj → cíl, nabídky s/bez pandoc a LibreOffice, sestavení argumentů (textutil, pandoc, soffice, bsdtar), Markdown, CSV/TSV, názvy,
  reálné převody na vygenerovaných fixturách v tmp (HTML/TXT/MD ↔ DOCX/DOC/ODT/RTF/HTML/TXT s češtinou, PDF s vybratelným textem a správnou
  orientací, vícestránkový text → víc stránek PDF, PDF → obrázky/TXT, ZIP/TAR/TAR.GZ/GZ tam a zpět, diakritika v názvech, kolize názvů, `..` v tar
  záznamu, poškozený archiv/dokument, prázdné 7z, zrušení). Sady pro pandoc a LibreOffice se přeskakují, když nejsou nainstalované.

- 9. 12. 2026 doinstalováno se souhlasem uživatele: pandoc 3.14 (`brew install pandoc`) a LibreOffice 26.8 (`brew install --cask libreoffice`, wrapper `/opt/homebrew/bin/soffice`). `make test` s nimi: 225 testů zelených, sady pandoc/LibreOffice už se nepřeskakují.
Co je omezené bez pandoc / LibreOffice (na tomhle Macu ani jedno není, takže jejich cesty jsou jen pokryté testy argumentů, ne spuštěné):
- Bez **LibreOffice**: tabulky (XLSX/XLS/ODS/Numbers → cokoli kromě CSV ↔ TSV), prezentace (PPTX/PPT/ODP/Keynote → cokoli), Pages, CSV → XLSX/ODS/PDF
  jsou šedé. DOC/DOCX/ODT/RTF → PDF funguje nativně, ale sazba je jednodušší (TextKit: žádné záhlaví/zápatí, složité tabulky a plovoucí obrázky
  mohou vypadat jinak).
- Bez **pandoc**: MD jako cíl a EPUB (vstup i výstup) jsou šedé. Markdown → HTML/PDF/DOCX/… funguje nativně.
- Nikde nejsou: PDF → DOCX/PPTX/XLSX/MD/EPUB, Pages/Keynote/Numbers bez LibreOffice, titulky (SRT/VTT).

Známá omezení:
- DOCX/ODT → PDF/HTML přes textutil nepřenese vše (obrázky v RTF mezistupni, komentáře, sledované změny); textutil nezná Markdown ani EPUB.
- CSV výstup z LibreOffice je jen první list a vždy UTF-8 s čárkou (TSV s tabulátorem).
- ZIP/TAR/GZ nemají průběh (bsdtar ho nehlásí) – HUD ukazuje neurčitý průběh; zrušení ale funguje a smaže rozdělaný archiv.
- Šifrované ZIPy se nerozbalí (`bsdtar` neumí všechny šifry) – hlásí „chráněný heslem“. 7z a RAR rozbalení bylo ověřeno jen na prázdném 7z
  (na Macu není nástroj, který by je uměl vyrobit).
- Nastavení DPI renderu PDF (teď 300) a kvality zatím není v UI (fáze 8). PDF → ICNS (stránka se roztáhne na 1024 px čtverec) v testu skončilo
  `cannotEncode` – chování ImageEngine z fáze 3, nezkoumáno.

## Fáze 6: Stránka „Nástroje“ ✅ (11. 12. 2026)

Stránka ukazuje jen to, co sedí na přetažené soubory (u výběru víc typů průnik); když nesedí nic, stránka v kolečku není.
Dílky s variantami (KOMPRESE, ROZMĚR, OŘEZ, RYCHLOST, OTOČIT, ČÍST) otevřou nabídku. Výstup je vždy nový soubor vedle originálu
s popisem v názvu (`foto komprimováno.jpg`, `klip zkráceno.mp4`), originál se nepřepisuje ani nemaže.

| Nástroj | Typy | Čím |
|---|---|---|
| Komprese (Malý soubor / Vyvážená / Vysoká kvalita) | JPG, HEIC, AVIF, WEBP, video, audio, PDF | ImageIO, cwebp, ffmpeg, PDFKit + Quartz filtr |
| Rozměr (75/50/25 %, 3840/1920/1280/800 px; video 1080/720/480/360 p, nikdy nezvětšuje) | obrázky, video | ImageIO, ffmpeg |
| Ořez (1:1, 4:3, 3:2, 16:9 na střed + okno pro ruční výřez) | obrázky | CoreGraphics |
| Zkrátit (okno s přehrávačem; volitelně rychle bez překódování) | video, audio | AVKit, ffmpeg |
| Rychlost 0,5× – 4× | video, audio | ffmpeg (`setpts`, `atempo`) |
| Otočit / zrcadlit (PDF jen otočit) | obrázky, video, PDF | CoreGraphics, ffmpeg, PDFKit |
| Ztlumit, Hlasitost (`loudnorm`) | video (hlasitost i audio) | ffmpeg |
| Rozdělit, Sloučit (podle názvů, přirozené řazení), Stránky (okno: přeřadit, smazat, otočit) | PDF | PDFKit |
| Odstranit pozadí → PNG | obrázky | Vision `VNGenerateForegroundInstanceMaskRequest` |
| Číst text (OCR) / QR kód → schránka | obrázky | Vision |
| QR kód z textu (max 1500 znaků) | TXT, MD | CoreImage |
| Anotace (začernit, rámeček, šipka, text) | obrázky | vlastní okno, CoreGraphics; výstup bez metadat |
| Odstranit metadata (GPS, EXIF, název, autor) | obrázky, video, audio, PDF | ImageIO, ffmpeg bez překódování, PDFKit |

- Nástroje sdílejí se zbytkem aplikace `Operation`/`OperationCatalog`/`JobQueue`/`OutputNamer`. Nové: `OperationGroup` (dílek s podnabídkou),
  `InteractiveOperation` (nejdřív otevře okno, po potvrzení zařadí úlohu), `JobContext.reportNote` (HUD: „Ušetřeno 42 %“, „Text zkopírován“).
- Komprese, která by soubor nezmenšila, nic nevytvoří a řekne to. WAV/AIFF/FLAC se komprimuje do M4A.
- PDF komprese překóduje vložené obrázky do JPEG a omezí jejich delší stranu (3000 / 1600 / 1000 px). Volby PDFKitu
  `saveImagesAsJPEG` a `optimizeImagesForScreen` soubor nezmenšily vůbec (změřeno), proto vlastní Quartz filtr.
- Velikost souboru čti přes `FileManager`, ne přes `URL.resourceValues` (cachuje hodnotu z doby, kdy byl výstup prázdný).
- Nic dalšího se neinstalovalo; `exiftool` se nepoužívá.
- Testy: 339 celkem zelených. Nové `Tests/ToolLogicTests.swift` (presety, geometrie ořezu, plán stránek, argumenty ffmpeg, názvy,
  nabídky) a `Tests/ToolEngineTests.swift` (skutečné operace na malých vygenerovaných souborech, včetně OCR, QR a zrušení).
- Okna (zkrátit, ořez, stránky, anotace) a nové dílky v kolečku **ještě nikdo naživo nezkoušel** – testy pokrývají jen logiku a zpracování.

Zbývá z `PROMPT.md` (neimplementováno):
- Zobrazení metadat (je jen odstranění).
- Komprese PNG, GIF, TIFF.
- OCR naskenovaných PDF (OCR umí jen obrázky).
- Koláž z více obrázků.
- Anotace/začernění v PDF.
- Zadání rozsahů stránek textem (`PagePlan.parseRanges` existuje a je otestované, ale nemá UI).

Známá omezení:
- Silnější komprese PDF může u skenů viditelně rozmazat drobný text.
- Rychlé zkrácení bez překódování řeže na klíčových snímcích, začátek se tak může o pár sekund lišit.

## Fáze 7: Stránka „Akce“ ✅ (11. 12. 2026)

Stránka Akce funguje pro libovolný soubor i složku (i výběr více položek) a je v kolečku vždy. Žádný dílek už není placeholder.
`WheelAction` dostal případ `.file(FileAction)`; id dílků (`airdrop`, `pin`, `copy-to`, `move-to`, `terminal`, `copy-path`) jsou stabilní kvůli fázi 8.

| Dílek | Co dělá |
|---|---|
| AIRDROP | `NSSharingService(named: .sendViaAirDrop)`, systémové okno AirDropu; nedostupnost / chyba → HUD („Zkontroluj Wi-Fi a Bluetooth“), zavření okna se nehlásí jako chyba |
| PŘIPNOUT | malé okno nad všemi (`.floating`, na všech plochách i ve fullscreenu, nikdy nekrade fokus) s ikonou a názvem; víc souborů = seznam + „Přetáhnout vše“. Z okna jde soubor přetáhnout ven (vlastní `NSDraggingSource`, i víc souborů najednou), dvojklik / pravé tlačítko = Zobrazit ve Finderu / Kopírovat cestu. Okno se přesouvá za záhlaví, ✕ zavře. Další pin se posune stranou |
| KOPÍROVAT / PŘESUNOUT | po dropu menu u kurzoru: naposledy použité složky (max. 6) → Plocha / Dokumenty / Stažené (jen ty, co v „naposledy“ ještě nejsou) → „Vybrat složku…“ (`NSOpenPanel`) → „Vymazat naposledy použité“. Pak jedna úloha na položku přes `JobQueue` (HUD, zrušení ✕, chyby česky) |
| CESTA | beze změny (fáze 2) |
| TERMINÁL | `NSWorkspace.open` v Terminal.app: složka sama, soubor / balíček (`.app`) jeho nadřazená složka, odkaz na složku jako složka, duplicity jednou. Bez práv k Automation |

**Kopírování a přesun (`Actions/FileTransfer.swift`, `Catalog/TransferOperation.swift`)**
- Nikdy nepřepíše: cíl se rezervuje atomicky přes `OutputNamer.claim` (`O_EXCL`), kolize = `foto 2.jpg`. `OutputNamer` dostal
  `claim(stem:extension:in:…keepsExtensionCase:)` – přípona se nezmenšuje (`IMG.JPG` zůstane), `data.tar.gz` → `data 2.tar.gz`, složka `v1.2` → `v1.2 2`.
- Kopie: `/usr/bin/ditto --clone` přes `ProcessRunner` (na APFS klon = okamžitě, zachová xattry / tagy / ACL, jde zrušit; zrušení nebo chyba smaže
  rozdělanou kopii). Atributy samotné složky doplní `copyfile(COPYFILE_METADATA)`. Symlink se kopíruje jako odkaz, ne jeho cíl.
- **Přesun je jediná akce, která smí smazat originál**, a to až po úplné kopii: před kopií se uloží snímek originálu (cesta, typ, velikost, cíl odkazu,
  mtime), po ní se ověří, že originál je beze změny a že kopie obsahuje každou položku se stejným typem a velikostí (`.DS_Store` se ignoruje).
  Teprve pak se kopie „potvrdí“ (přestane být mazatelná při ukončení appky) a originál se smaže. Nesedí → `copyIncomplete`, originál zůstane,
  kopie se smaže. Nejde smazat originál (read-only složka) → hotová kopie zůstane a chyba to říká.
- Odmítnuto: cíl neexistuje, složka do sebe / do své podsložky (porovnává se podle inode, takže funguje i při jiné velikosti písmen a přes symlinky),
  přesun disku / domovské složky / čehokoli, co ji obsahuje; přesun do složky, kde položka už je, nic nedělá („Už je ve složce …“).
- HUD: výsledek kopie se nehlásí jako „uloženo vedle originálů“ (`Operation.savesNextToOriginals`), stejné poznámky se říkají jednou.
  `JobCenter.showFailure` ukazuje chyby akcí mimo frontu (AirDrop, Terminál).
- `RecentDestinations` (UserDefaults `recentDestinations`, cesty, nejnovější první, max. 6, neexistující se při výpisu přeskočí, ale zůstanou
  uložené – odpojený disk se vrátí).

Testy: 394 celkem zelených. Nový `Tests/ActionTests.swift` (55): pojmenování cíle a velikost přípon, úložiště posledních složek, rozlišení cesty
pro Terminál a bezpečnost přesunu na skutečných souborech v tmp (neúplná / zkrácená / za běhu změněná kopie, chyba, zrušení, read-only cíl i zdroj,
složka do sebe, symlinky, skryté soubory, diakritika, xattry, ochrana domova a disku), `TransferOperation`, stránka Akce, text HUD, geometrie
připnutého okna.

**Neověřeno živě**: aplikace po buildu startuje, ale gesto (drop na dílky Akce), menu cílových složek, připnuté okno, AirDrop a okno Terminálu
jsem nezkoušel – testy pokrývají logiku, ne UI. Ruční scénáře jsou v „Další kroky“.

Známá omezení:
- Kopie přes `ditto` nehlásí průběh (HUD je neurčitý); zrušení funguje.
- Táhnutí z připnutého okna jen kopíruje / odkazuje (nikdy nepřesune originál); kolečko z něj neotevřeš (tažení z vlastní aplikace globální monitor nevidí).
- „Oblíbené“ složky a volba terminálu jsou ve fázi 8 v nastavení (panel Akce).
- Plocha / Dokumenty / Stažené jako cíl vyvolá při prvním použití systémový dotaz na přístup ke složce.

## Fáze 8: Nastavení do detailu ✅ (11. 12. 2026)

Panely „Kolečka“, „Kvalita“, „Výstup“ jsou hotové (už žádný `ComingSoonPane` v postranním panelu) a přibyl panel „Akce“.
Všechno jde přes jednu Codable hodnotu `Preferences` (`App/Preferences.swift`) uloženou jako JSON pod klíčem `preferences`
v UserDefaults; jednoduché přepínače z fází 1–2 (zvuk, haptika, velikost, otevírací stránka…) zůstaly v `SettingsKey`.

**Úložiště** (`PreferencesStore`, thread-safe, čte ho i `JobQueue`; `PreferencesModel` je jeho `@Observable` tvář pro SwiftUI)
- Verze (`Preferences.currentVersion = 1`) + `migrate`; data bez verze (před fází 8) se berou jako verze 0 a povýší se.
  Data z **novější** verze nebo nečitelná/poškozená data → výchozí hodnoty (do logu, nikdy pád). Chybějící nebo špatně typované pole
  spadne jen samo na výchozí hodnotu (`lenient`), zbytek se zachová. Čísla se ořezávají do platných rozsahů (`sanitized`),
  přípona názvu nesmí obsahovat `/` `:` ani řídicí znaky (max. 40 znaků), oblíbené složky jsou absolutní, bez duplicit, max. 12.
- Změna v nastavení platí pro **další úlohu / další tažení**: fronta čte `PreferencesStore.current` při spuštění každé úlohy,
  kolečko při otevření.

**Kolečka** (`Wheel/WheelConfiguration.swift`, `App/Settings/WheelsSettingsPane.swift`)
- Typy souborů: Obrázky (vč. RAW/SVG), Video, Zvuk, PDF, Dokumenty a tabulky, Archivy, Složky, Ostatní; pro každý a každou stránku
  (Převést / Nástroje / Akce) seznam dílků s přetažením (pořadí) a přepínačem (skrýt), živý náhled `WheelDiscView`,
  „Obnovit tuhle stránku / celý typ / všechna kolečka“. Ukládají se jen odchylky od výchozího pořadí (shodné s výchozím se zahodí).
- Dílky se řadí podle `Operation.id` / `FileAction`; dílek, který v uloženém pořadí není (nový po aktualizaci), jde na konec ve výchozím pořadí.
  Skrytý dílek není ani pod „DALŠÍ…“. Více typů najednou: skrývá se, co skrývá kterýkoli typ, pořadí je z prvního typu s vlastním pořadím.
  Když by skrytí nechalo kolečko bez jediné stránky, použije se výchozí nabídka (kolečko nikdy není prázdné).
  Seznam v nastavení ukazuje všechny dílky typu (i ty, které by teď zešedly kvůli chybějícímu nástroji).
- `WheelCatalog.pages(forKinds:availability:configuration:)` – `WheelController` předává uloženou konfiguraci při každém otevření.

**Kvalita** (`QualitySettings` → `ImageEngine.Options` / `MediaEngine.Options` v `JobContext`)
- JPEG / HEIC / AVIF / WebP kvalita; video CRF (H.264, HEVC, VP9) a rychlost x264/x265 (`videoPreset`, nově v `MediaEngine.Options`);
  datový tok AAC a Opus, VBR třída MP3; GIF: fps, max. šířka, max. délka; PDF → obrázky dpi (`ImageEngine.Options.pdfRenderDPI`,
  `renderPDFPage(_:number:dpi:)`, `load(_:pdfDPI:)`); tři úrovně komprese (`CompressionSettings`: JPEG/HEIC/AVIF/WebP kvalita, video CRF,
  zvuk kb/s) – používají je Komprimovat u obrázků i videa/audia (`FFmpegToolArguments.build(… options:, compression:)`).
  Rychlost videa používá datový tok zvuku z nastavení, ostatní nástroje preset kódování. PDF komprese má pevné úrovně.

**Výstup** (`OutputSettings`, `OutputFolderResolver`, `OutputNamer`)
- Kam: vedle originálu (výchozí) / pevná složka (neexistující nebo read-only → zpět vedle originálu, do logu) / zeptat se vždy
  (jednou za dávku, `OutputFolderResolver.endBatch()` volá `JobCenter` po dokončení; zrušení dialogu zruší celou dávku bez dalšího ptaní).
  Read-only složka dál spouští „Uložit sem“ jako dřív.
- Pojmenování: přípona (`foto.png` → `foto_web.webp`, jen u převodů; nástroje mají vlastní popis `komprimováno`) a styl kolizí
  (`foto 2`, `foto (2)`, `foto-2`, `foto_2`; platí i pro Kopírovat/Přesunout) s živou ukázkou.
- Ukázat výsledek ve Finderu po dávce (vypnuto), počet souběžných úloh 1–8 (výchozí 2; `JobQueue` ho čte živě).

**Akce**: oblíbené složky (přidat, odebrat, přetáhnout pořadí) – v menu po KOPÍROVAT/PŘESUNOUT jako první sekce s hvězdičkou;
výběr terminálu Terminál / iTerm / Ghostty (nabízí se instalované; chybí-li vybraný, otevře se Terminál).

Testy: 454 celkem zelených. Nový `Tests/PreferencesTests.swift` (60): kódování/dekódování, migrace nezverzovaných dat, data z budoucnosti,
poškozené a špatně typované hodnoty, ořezání rozsahů, perzistence v izolovaném UserDefaults, konfigurace kolečka (pořadí, skrytí, neznámá id,
smíšený výběr, reset, nikdy prázdné kolečko, skrytí pod „DALŠÍ…“, seznam v nastavení vs. katalog), enginy (kvalita JPEG mění velikost,
dpi PDF mění pixely, argumenty ffmpeg – preset/CRF/bitrate/GIF, předvolby komprese u obrázku i ffmpegu), výstup (přípona, styl kolizí,
pevná složka, zeptat se jednou za dávku, zrušení), fronta čte živé nastavení a limit souběžnosti, terminál a oblíbené složky.

**Neověřeno živě**: vzhled a chování panelů v běžící aplikaci jsem jen prošel; gesto s upravenou konfigurací kolečka nezkoušeno.

Není hotové (mimo rozsah fáze 8):
- Přemapování kláves (Shift/Command/Control pro jednotlivé stránky, jako u Tangerine) – `REFERENCE.md` ho zmiňuje, ve fázích není.
- Nastavení rozsahu stránek PDF textem, zobrazení metadat, komprese PNG/GIF/TIFF, OCR skenovaných PDF (viz fáze 6).
- Úroveň komprese PDF (světlá / vyvážená / silná) zatím nemá nastavitelné hodnoty.

## Fáze 9: Závěrečné ladění ✅ (11. 12. 2026)

**Oznámení.** Příčina: macOS má pro `app.shiftwheel.Shiftwheel` uložený stav „zamítnuto“ (z dřívějších spuštění s ad-hoc podpisem) –
`notificationSettings()` vrací `denied` a systém už okno s dotazem nikdy neukáže, `requestAuthorization` pak končí chybou
„Notifications are not allowed“. Stálý podpis na tom nic nemění, tuhle volbu může vrátit jen uživatel.
Oprava: `NotificationPermission` (`Jobs/NotificationPermission.swift`, `NotificationState` je čistá mapa stavů) čte stav bez dotazu,
při prvním spuštění (stav „neurčeno“) požádá o povolení po `NSApp.activate()` (agent bez okna jinak dotaz může schovat), a v
Nastavení → Oprávnění je nový řádek **Oznámení**: stav, „Povolit…“, „Zkušební oznámení“ a při zamítnutí „Otevřít Nastavení systému“
(přímo Oznámení). Bez povolení se jen přeskočí banner; okno s průběhem (HUD), zvuk a haptika fungují vždy.
Pro tenhle Mac: Nastavení systému → Oznámení → Shiftwheel → Povolit oznámení.

**Ikona.** Originální ikona (osm lístků, oranžový zvýrazněný, tmavý podklad dle `Theme`) a menu bar šablona (osm lístků, `template`) se
generují skriptem `scripts/make-icons.swift` (`make icons`) do `Shiftwheel/Assets.xcassets` (`AppIcon` všech velikostí macOS, `MenuBarIcon`).
Menu bar používá `Image("MenuBarIcon")` místo SF symbolu.

**Release a instalace.** `make release` (Release konfigurace, podpis lokální identitou, kontrola `codesign --verify`), `make install`
(Release → `/Applications/Shiftwheel.app`, spustí ho; **nespouští se automaticky, jen na pokyn uživatele**), `make uninstall`, `make icons`.
Spouštění po přihlášení: Nastavení → Obecné ukáže nápovědu, když aplikace neběží z `/Applications` nebo čeká na schválení v Položkách přihlášení
(`LaunchAtLogin.hint`, otestováno).

**README.md** pro veřejné repo (co to je, požadavky, sestavení, volitelné nástroje přes Homebrew, poznámka k podpisu).

**Výkon.** Změřeno: kolečko pro 5 000 souborů se skládalo ~205 ms (jeden `resolvingSymlinks` + UTType na soubor, v hlavním vlákně). Teď
`FileKind.kinds(for:)` nad 64 položek rozpozná typ jednou na příponu (složky a soubory bez přípony vždy zvlášť) → pod 50 ms
(test `LargeSelectionTests` to hlídá). Detekce tažení a klávesový tap dělají jen drobné práce (porovnání `changeCount`, mapování kódu klávesy);
převody běží mimo hlavní vlákno ve frontě úloh.

**Hrany.** Už z dřívějška: Shift před i po začátku tažení, Esc/Q/E jen při otevřeném kolečku, kolečko napříč Spaces včetně fullscreen
(`canJoinAllSpaces` + `fullScreenAuxiliary`), monitor pod kurzorem, read-only výstup, iCloud zástupce, diakritika a mezery v názvech.
Nově: kolečko se zavře při změně zapojení displejů a při uspání, VoiceOver ohlásí konec úlohy / chybu (HUD nebere fokus),
průběh v HUD má hodnotu v %.

**Přístupnost.** Štítky pro ikonová tlačítka (HUD, editory, nastavení) byly z dřívějška; doplněno: průběh v HUD, skryté dekorativní ikony,
oznámení pro VoiceOver, Omezit pohyb v kolečku a v animacích dál platí. Kontrast: popisek na oranžovém tlačítku byl bílý (~2,4 : 1) →
tmavý `Theme.onAccent` (≥ 4,5 : 1); terciární text zesvětlen z 38 % na 55 % bílé. `Contrast` + `ContrastTests` hlídají AA.

Testy: 466 celkem zelených (nové: `NotificationStateTests`, `LargeSelectionTests`, `LaunchAtLoginTests`, `ContrastTests`).
Build bez varování z našeho kódu (zůstává jen systémové „Metadata extraction skipped“ od Xcode).

**Neověřeno živě**: vzhled ikony v Docku/menu baru (screenshoty nástroje Shiftwheel nezachytí, vykresleno a zkontrolováno z PNG),
banner oznámení (čeká na povolení v Nastavení systému), druhý monitor a fullscreen Space jen podle kódu.

## Vzhled kolečka (po fázi 9)

Nová sekce **Nastavení → Vzhled kolečka** s živým náhledem nahoře (najetí myší zvýrazní dílek, Q/E klávesy nebo tlačítka přepínají
stránky, barevné pozadí ukáže průhlednost/sklo). Změny se projeví okamžitě v náhledu a při dalším otevření kolečka.

- **Motiv:** Tmavý (výchozí), Světlý, Podle systému, Sklo (`NSVisualEffectView` .hudWindow + tónování); posuvník neprůhlednosti disku
  (u skla sytost tónu, nikdy pod 62 %).
- **Barvy:** 7 předvoleb (oranžová, modrá, zelená, růžová, fialová, červená, grafit) + vlastní přes ColorPicker; volitelně jiná barva
  pro Převést / Nástroje / Akce (platí i pro tečky stránek). Text na zvýrazněném dílku je černý nebo bílý podle kontrastu
  (`Contrast.readableText`, vždy ≥ 4,58 : 1) – pozn.: dříve byl bílý na oranžové (~2,4 : 1), teď je výchozí zvýraznění s tmavým textem.
- **Velikost a tvar:** velikost (přesunuto sem z Obecné, klíč `wheelScale` beze změny), tvar dílků Zaoblené lístky / Ostré segmenty /
  Bubliny, mezery 0–12 pt, zaoblení 0–20 pt.
- **Obsah dílků:** ikona a text / jen text / jen ikona (formáty bez ikony si text nechají), velikost písma 80–130 %, verzálky ano/ne
  (bez verzálek „Kopírovat“, „AirDrop“; názvy formátů zůstanou PNG, MP4).
- **Střed:** velikost souboru (dosavadní) / počet souborů / jen cíl při najetí / nic.
- **Animace:** normální / rychlé / vypnuté; systémové Omezit pohyb má přednost (jen prolínání). Zvuk při najetí na dílek (Tink, výchozí vyp.);
  haptika zůstává v Obecné.
- **Obnovit výchozí vzhled.** Uložení: nové pole `appearance` v JSON `Preferences` (lenientní dekódování po polích → stará data bez něj
  dostanou výchozí vzhled, ostatní nastavení zůstane; neznámá hodnota spadne jen u toho pole).

Text vždy leží na neprůhledné ploše (dílek, středová „pilulka“ = barva dílku, štítek stránky 94 %), takže průhlednost disku kontrast nesnižuje.
Testy: `WheelAppearanceTests` (model, migrace, ořezání hodnot, velká písmena, střed, animace, geometrie bublin/segmentů, kontrast všech motivů
× systémový režim × průhlednost × pozadí černé/šedé/bílé × 7 předvoleb + 208 dalších barev). Celkem 485 testů zelených.
`make snapshots` vykreslí mřížku motivů × variant do `build/snapshots/*.png` (snímky tmavého a světlého motivu zkontrolovány očima).

**Neověřeno živě:** rozmazání u motivu Sklo (vykreslení mimo obrazovku blur nezachytí a shell nemá oprávnění k záznamu obrazovky) a samotné
gesto s novým vzhledem; zvuk při najetí.

## Oprava: Nastavení a spolehlivost sledování (17. 12. 2026)

**Nastavení se neotevíralo.** Ověřeno: okno nastavení existovalo, ale nebylo na obrazovce (SwiftUI `Settings` scéna otevřená přes
`SettingsLink` z menu bar aplikace `LSUIElement` neaktivuje aplikaci → okno zůstalo za jinými aplikacemi / na jiné ploše).
Teď vlastní `SettingsWindowController`: aplikace se po dobu otevřeného okna přepne na `.regular` (ikona v Docku, ⌘-Tab, fokus klávesnice),
okno se přesune na aktuální plochu a pokaždé přijde dopředu; zavřením se vrátí do menu baru. Otevře ho i nové spuštění aplikace
(Finder, Spotlight, `open -a Shiftwheel`) a ⌘, v menu aplikace. Ověřeno na nainstalované aplikaci: 3× po sobě s Finderem/Safari vepředu
→ okno Shiftwheelu je nahoře (pořadí oken z `CGWindowListCopyWindowInfo`).

**„Zapnuté, ale nefunguje“.** Příčina neověřena (starý build skoro nic trvale nelogoval; žádné vypnutí tapu za 3 dny v logu). Přidáno:
- watchdog každé 3 s: tap vypnutý systémem → znovu zapnout, mrtvý port / chybějící tap → vytvořit znovu; chybějící monitor tažení → spustit
  (ne během otevřeného kolečka);
- po probuzení, probuzení obrazovek a přepnutí uživatele se oba monitory po 1 s vytvoří znovu;
- menu bar ukazuje stav (✓ Sledování aktivní / ⚠ Nefunguje: důvod) a položku **Restartovat sledování**;
- `MonitorState` + `MonitorStatusTests`.

**Logování.** Start, oprávnění, start/stop tapu a monitoru tažení, zásahy watchdogu, otevření/zavření kolečka a nastavení, důvody,
proč se kolečko neotevřelo – úroveň `.notice`/`.error`, takže zůstanou v `log show`. Pozor: v shellu tohoto Macu je `log` přepsaný
(funkce/alias) → používej `/usr/bin/log show --last 1h --predicate 'subsystem == "app.shiftwheel"'`.

Testy: 493 zelených. **Neověřeno:** skutečné uspání/probuzení (nesimulováno, uspalo by Mac), položka Restartovat sledování kliknutím
(menu bar nejde ovládat bez oprávnění k ovládání obrazovky), vzhled okna nastavení očima.

## Oprava: Kolečka, opakované použití, PDF, vlastní kolečko (23. 12. 2026)

- **Nastavení → Kolečka** rozbíjelo celé okno: panel si řekl o výšku 1565 bodů a vytlačil postranní lištu. Velikost teď
  určuje okno, ne panel (`sizingOptions = []`, `minWidth/minHeight: 0`). Hlídá `SettingsWindowTests` (skutečné okno, všech 9 panelů).
- **Kolečko fungovalo jen jednou**: přesná příčina u uživatele není prokázaná (v logu „no drop arrived“). Opravené slabiny:
  tažení odepsané kvůli pozdě naplněnému pasteboardu, pozdní mouse-down, ztracené puštění Shiftu (`ShiftLatch` + čtení
  při tažení), nedoručený drop (dílek se spustí i tak), závislost otevření na key tapu, skrytí panelu přes ⌘H.
- **Vlastní kolečko** (`WheelCustomLayout`): pro každý typ souboru až 6 stránek po 12 dílcích, libovolné pořadí, vlastní
  popisky a názvy stránek, předvolby skupin jako samostatné dílky. Nedostupný dílek zešedne na místě, nebo se skryje.
- **Průhlednost**: motiv „Průhledný“, podklad i dílky 0–100 %; tenký povrch dostane kolem textu stín.
- **PDF**: stránka přesně podle obrázku (volitelně A4 s okraji), zachovaná průhlednost, `0x0.jpg.webp` → `0x0.pdf`.
  HTML a Markdown sází WebKit (`WebPDFRenderer`, bez JavaScriptu), textutil je záloha. Vzdálené obrázky a styly v HTML se stahují.
- **ICNS** nešlo uložit z obrázku nad 512 px a z 33–64 px (ImageIO chce u 64 a 1024 px 144 DPI).
- `EveryPetalTests` pouští každý dílek Převést a Nástroje na skutečných souborech (kromě oken a zápisu do schránky).

## Vydání v0.1.0 (24. 12. 2026)

První GitHub Release: `Shiftwheel-0.1.0-arm64.zip` (`make release` + `ditto -c -k --keepParent`), lokální podpis, bez notarizace.
518 testů zelených. **Neověřeno:** Release build nebyl před vydáním ručně spuštěn.

## Projekt hotov – shrnutí a známá omezení

Fáze 1–9 jsou hotové. Shiftwheel umí převod obrázků, videa/audia, PDF, dokumentů, tabulek a archivů, řadu nástrojů, akce (AirDrop, připnutí,
kopírovat/přesunout, Terminál, cesta), plně nastavitelná kolečka, kvalitu a výstup. Zůstává:

- Žádný z externích nástrojů není povinný; bez ffmpeg / LibreOffice / pandoc jsou odpovídající dílky šedé (viz fáze 4–5).
- Přemapování kláves (Shift/Command/Control per stránka) není; Q/E/Esc jsou pevné.
- Animovaný GIF a vícestránkový TIFF se čtou jako první snímek; 16bit obrázky se ukládají jako 8bit; video se při převodu vždy překóduje.
- OCR jen obrázky (ne skenované PDF), rozsahy PDF stránek se zadávají jen v editoru, ne textem; komprese PNG/GIF/TIFF a zobrazení metadat chybí.
- Podpis je lokální self-signed (žádný notarizovaný build): první spuštění na jiném Macu vyžaduje povolení v Soukromí a zabezpečení.
- Spouštění po přihlášení spolehlivě až z `/Applications` (`make install`).
- Živé gesto napříč monitory / fullscreen Spaces a banner oznámení jsem neověřil očima, jen kódem a testy.

## Další kroky

- Ruční ověření gesta a převodu (Finder, plocha, jiné aplikace; Shift před/po začátku tažení; Q/E/Esc; fullscreen Space;
  2. monitor) a doladění podle pocitu.
- Ruční ověření převodu videa/audia (MOV→MP4, MKV→MP4, video→MP3, audio→M4A, zrušení z HUD, bez ffmpeg v PATH).
- Ruční ověření fáze 5 (PDF → obrázky/TXT, DOCX/MD → PDF, ZIP z Finderu → rozbalit, složka → ZIP, víc souborů → Archiv.zip, šedé dílky u XLSX/PPTX).
- Ruční ověření fáze 6: stránka Nástroje (Q/E) u obrázku, videa a PDF; podnabídky; všechna čtyři okna (zkrátit, ořez, stránky,
  anotace); OCR → schránka; odstranění pozadí na reálné fotce.
- Ruční ověření fáze 7: na stránce Akce (Q/E) – KOPÍROVAT a PŘESUNOUT na soubor i složku (menu, výběr složky, kolize jmen, zrušení z HUD,
  přesun na jiný disk), PŘIPNOUT (jeden i víc souborů, přetažení ven do Finderu / Mailu, ✕, přesouvání za záhlaví, fullscreen Space),
  AIRDROP (okno s okolními zařízeními), TERMINÁL (soubor, složka, `.app`, víc položek z různých složek).
- Ruční ověření fáze 8: Nastavení → Kolečka (přetáhnout/skrýt dílek, náhled, reset; pak tažení souboru s Shiftem), Kvalita (např. JPEG 40 % → menší soubor),
  Výstup (pevná složka, přípona, zeptat se vždy, ukázat ve Finderu), Akce (oblíbená složka v menu KOPÍROVAT, iTerm/Ghostty).
- Fáze 9 hotová (viz výše). Zbývá jen ruční ověření: banner oznámení po povolení v Nastavení systému, ikona v menu baru / Docku, `make install` na pokyn.
