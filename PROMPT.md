# Shiftwheel – zadání pro Claude (stavba aplikace od nuly)

> **DŮLEŽITÉ – NEZAČÍNEJ PRACOVAT.**
> Tohle je kompletní zadání. Až ho přečteš, jen krátce (max. ~15 řádků) shrň, jak ho chápeš, polož maximálně 3 otázky,
> které by zásadně změnily návrh (pokud nějaké máš), a **počkej**. Pracovat začni teprve ve chvíli, kdy uživatel napíše
> **„udělej to“**. Do té doby nic neinstaluj, nevytvářej projekt a needituj soubory.
>
> Uživatel je Čech – komunikuj s ním česky. Kód, názvy typů a komentáře v kódu piš anglicky.

Podklady ve stejné složce:
- `REFERENCE.md` – co přesně umí a jak vypadá aplikace Tangerine (vzor), zjištěno z nainstalované verze a z recenzí.
- `PROMPT.md` – tento soubor.

---

## 1. Co stavíme

Nativní macOS aplikaci **Shiftwheel**: převodník a „švýcarský nůž“ na soubory, který se ovládá **gestem při tažení
souboru**. Uživatel chytí soubor (ve Finderu, na ploše, v jakékoli aplikaci, která tahá soubory), **podrží Shift**
a kolem kurzoru se objeví **kolečko** (radiální menu) s možnostmi pro daný typ souboru. Soubor pustí na zvolený dílek
kolečka a akce proběhne – výsledek se uloží vedle originálu.

Funkčně má umět víceméně všechno, co umí **Tangerine** (viz `REFERENCE.md`), ale s jiným ovládáním:

| | Tangerine | **Shiftwheel** |
|---|---|---|
| Otevření kolečka | Shift / Command / Control = tři různá kolečka | **jen Shift** (otevře vždy kolečko „Převést“, nebo poslední použité – nastavitelné) |
| Přepnutí kolečka | jiný modifikátor | **Q = předchozí kolečko, E = další kolečko** (během tažení, s animací) |
| Zrušení | – | **Esc**, nebo puštění souboru mimo kolečko |

Tři kolečka (stránky), mezi kterými se přepíná Q/E – pořadí v kruhu:
1. **Převést** (konverze formátu) – výchozí
2. **Nástroje** (komprese, ořez, metadata, úpravy…)
3. **Akce** (AirDrop, kopírovat, přesunout, cesta, Terminál, plovoucí okno)

Pod kolečkem malý indikátor stránek (3 tečky) + nápověda `Q ‹  Převést  › E`.

## 2. Rozhodnutí o technologii (už rozhodnuto – neměň bez dobrého důvodu)

**Swift 6 + SwiftUI + AppKit**, ne Avalonia. Důvody: aplikace stojí na věcech, které jdou jen nativně – globální
sledování tažení souborů a kláves, plovoucí neaktivující `NSPanel` nad všemi okny, drag & drop cíle, Quick Look
náhledy, nativní materiály (vibrancy/blur), haptika trackpadu, `ImageIO`/`AVFoundation`/`PDFKit`/`Vision`.

- Cíl: **macOS 14+**, Apple silicon (uživatel má MacBook s macOS 27, Xcode 27.2, Swift 6.4).
- Typ: **menu bar aplikace** (`LSUIElement = YES`), ikona v menu baru, bez ikony v Docku.
- **Bez App Sandboxu** – globální monitor kláves (Q/E/Esc během tažení cizí aplikace) potřebuje oprávnění
  **Zpřístupnění (Accessibility)** a spouštění externích nástrojů; distribuce jen lokálně (podepsat „Sign to Run Locally“
  / ad-hoc), žádný App Store.
- Projekt generuj přes **XcodeGen** (`project.yml`, `brew install xcodegen`), ať je projekt čitelný a reprodukovatelný.
  Build a testy přes `xcodebuild` z terminálu.
- Žádné závislosti přes síť za běhu, žádná analytika, žádné účty. Vše lokálně.

## 3. Architektura (doporučená)

```
Shiftwheel/
  App/            ShiftwheelApp.swift, AppDelegate, MenuBarController, Settings scene
  DragDetection/  DragMonitor (global NSEvent monitors + NSPasteboard(name: .drag)), KeyMonitor (Shift/Q/E/Esc)
  Wheel/          WheelPanel (NSPanel), WheelView (SwiftUI), WheelSegment, WheelPage, WheelLayout (geometrie), DropRouter
  Catalog/        FileKind (detekce přes UTType), Operation (protokol), OperationCatalog (co se nabízí pro jaký typ)
  Engines/        ImageEngine (ImageIO/CoreImage), AVEngine (AVFoundation), FFmpegEngine, PDFEngine (PDFKit),
                  DocumentEngine (NSAttributedString/textutil, volitelně pandoc/LibreOffice), ArchiveEngine, MetadataEngine
  Jobs/           JobQueue (actor), Job, Progress HUD, OutputNamer (kolize názvů), Notifications
  Tools/          ToolLocator (najde ffmpeg/cwebp/… v /opt/homebrew/bin, /usr/local/bin, nebo cestu z nastavení)
  Design/         barvy, typografie, materiály, animace, zvuky, haptika
  Onboarding/     průvodce (oprávnění, ukázka gesta, test)
Tests/            unit testy (katalog, naming, geometrie kolečka, engine smoke testy na vzorových souborech)
Fixtures/         malé vzorové soubory pro testy (vygeneruj si je sám)
```

Klíčové technické body:
- **Detekce tažení souboru odkudkoli:** globální `NSEvent.addGlobalMonitorForEvents` na `.leftMouseDragged`
  a `.leftMouseUp`; při tažení sleduj `NSPasteboard(name: .drag).changeCount` a čti `fileURL`. Kolečko ukaž jen když
  se opravdu táhnou soubory (ne text, ne okna). `.flagsChanged` pro Shift.
- **Klávesy během tažení:** globální monitor `.keyDown` (Q, E, Esc) – vyžaduje Accessibility. Zkontroluj
  `AXIsProcessTrusted()`, v onboardingu uživatele naviguj do Nastavení systému a po udělení se sám obnov (bez restartu).
  Ověř, že Q/E během tažení nezpůsobí nic nechtěného v aplikaci pod kurzorem.
- **Kolečko** = `NSPanel` s `.nonactivatingPanel`, `level = .popUpMenu`, průhledné pozadí, `collectionBehavior`
  `[.canJoinAllSpaces, .fullScreenAuxiliary]`, nikdy nekrade fokus. Otevře se **vycentrované na kurzor** (ale celé na
  obrazovce – posuň ho, když je kurzor u okraje; respektuj více monitorů a `visibleFrame`).
- **Drop cíle:** panel se registruje pro `fileURL`, v `draggingUpdated` počítej, nad kterým dílkem kurzor je
  (úhel + poloměr z `WheelLayout`), zvýrazni ho, při `performDragOperation` spusť operaci. Vrať správné
  `NSDragOperation` (copy), ať Finder ukazuje zelené plus a soubor se nikam nepřesune.
- **Úlohy:** `actor JobQueue`, paralelně max. N úloh (nastavitelné), každou jde zrušit; externí procesy přes
  `Process` s korektním ukončením při zrušení/ukončení aplikace. Nikdy neblokuj main thread.
- **Výstup:** vedle originálu, název `foto.png` → `foto.webp`; při kolizi `foto 2.webp`, `foto 3.webp`…
  Originál se nikdy nepřepisuje ani nemaže. Volitelně v nastavení: jiná výstupní složka, přípona „-converted“.
- **Zpětná vazba:** malý HUD u kurzoru / v rohu obrazovky s průběhem, po dokončení zvuk + haptika + notifikace
  s tlačítkem „Zobrazit ve Finderu“. Chyby lidsky česky („Tenhle soubor je poškozený“), detail do logu (`os.Logger`).

## 4. Funkce (cíl = parita s Tangerine)

Kompletní seznam je v `REFERENCE.md`. Shrnutí, co musí kolečka nabízet podle typu souboru:

**Převést**
- Obrázky (vstup i RAW, SVG, PDF): JPG, PNG, WebP, HEIC, TIFF, BMP, GIF, AVIF, PDF, ICO/ICNS.
- Video: MP4 (H.264/HEVC), MOV, MKV, WebM, AVI, GIF; MP3/M4A (vytáhnout zvuk).
- Audio: MP3, M4A/AAC, WAV, FLAC, OGG, Opus, AIFF.
- Titulky: SRT ↔ VTT, TXT.
- Dokumenty: DOCX, RTF, HTML, TXT, Markdown, ODT, EPUB, PDF, Pages (pokud reálně proveditelné – jinak skryj).
- PDF → JPG/PNG (stránky), TXT, DOCX, Markdown; PPTX → PDF/PNG; XLSX ↔ CSV/TSV/PDF.
- Archivy: ZIP, TAR, TAR.GZ (vytvořit i rozbalit).
- Více souborů najednou: obrázky → jedno PDF / koláž, více PDF → sloučit.

**Nástroje**
- Komprimovat (obrázek, video, PDF, audio) – s předvolbou kvality.
- Oříznout / změnit velikost (obrázek: předvolby 50 %, 1920 px, 1080 px…; video: rozlišení).
- Ořez/zkrácení videa a audia (jednoduchý trim editor v malém okně).
- Rychlost videa, otočit/zrcadlit, ztlumit, normalizovat hlasitost, vytáhnout zvuk.
- Metadata: zobrazit, **odstranit (GPS, EXIF…)**.
- PDF: rozdělit, přeuspořádat stránky, otočit, sloučit, komprimovat.
- Přečíst QR kód / text z obrázku (`Vision`) → do schránky.
- Odstranit pozadí z obrázku (`Vision` – subject lifting, macOS 14+).
- Anotace/začernění (redact) obrázku – jednoduchý editor.

**Akce** (fungují pro jakýkoli soubor i složku, bez limitu)
- AirDrop, Kopírovat do…, Přesunout do… (poslední/oblíbené složky), Kopírovat cestu, Otevřít v Terminálu,
  **Plovoucí okno** (soubor „připíchnutý“ nad ostatními okny, odkud ho jde znovu táhnout).

Kolečko ukazuje jen to, co dává smysl pro daný typ (a pro kombinaci typů při více souborech). Když je možností víc než
se vejde (max. 8 dílků), poslední dílek je „Další…“ a otevře druhou úroveň nebo malý seznam.

Externí nástroje: přednostně nativní frameworky. `ffmpeg` (už nainstalován přes Homebrew, má x264/x265/vpx/svt-av1/
opus/mp3lame), `cwebp` (nainstalován). Volitelně doinstalovat: `exiftool`, `pandoc`, `libavif`/`avifenc`,
`LibreOffice` (jen pokud to uživatel schválí – má cca 1 GB). Když nástroj chybí, dílek kolečka je šedý s nápovědou
„Vyžaduje pandoc – nainstalovat?“ (instalace jen po potvrzení uživatelem).

## 5. Design – musí vypadat skvěle

Vizuální jazyk podle Tangerine (popis v `REFERENCE.md`), ale **vlastní provedení**: nekopíruj jejich ikonu, název,
zvuky, obrázky ani soubory z jejich bundle. Navrhni vlastní ikonu aplikace a vlastní ikonky dílků (SF Symbols).

- **Kolečko:** tmavý kruhový disk (průměr ~260 pt, škálovatelné v nastavení 80–140 %), kolem středu prstenec
  **6–8 dílků ve tvaru zaoblených lichoběžníků („okvětní lístky“)** s mezerami ~4 pt; každý dílek = ikona + krátký
  popisek velkými písmeny (formát, např. `PNG`, `WEBP`, nebo `COMPRESS`). **Střed:** pilulka s velikostí souboru
  (`2.4 MB`), při více souborech počet (`3 soubory`), při najetí na dílek odhad / cílový formát.
- Hover dílku: rozsvícení + jemné zvětšení (spring), akcentní barva **oranžová** (např. `#F5893A`) na zvýrazněném
  dílku a hlavních tlačítkách. Zbytek tmavě šedá škála s jemným vnitřním stínem / hranou, vibrancy pod diskem.
- Animace: otevření = scale 0.85→1 + fade (spring ~0.25 s), dílky se „rozvinou“ postupně (stagger 15 ms);
  přepnutí Q/E = rotace/slide stránek s pružinou; zavření rychlé. Respektuj „Omezit pohyb“ (jen fade).
- Haptika (`NSHapticFeedbackManager`) při přejetí na dílek a při dropu. Krátký vlastní jemný zvuk při dokončení
  (vypínatelný).
- Onboarding okno: tvar „stadionu“ (velmi zaoblený obdélník), vlevo živé animované demo kolečka, vpravo krok
  (`1. Chyť soubor  2. Podrž Shift  3. Q/E přepíná`), velké oranžové tlačítko „Pokračovat“, tečky stránek dole.
- Nastavení: moderní SwiftUI `Settings` (sidebar): Obecné (spuštění po přihlášení přes `SMAppService`, zvuky,
  haptika, velikost kolečka), Kolečka (zapnout/vypnout a přeuspořádat dílky drag&dropem pro každý typ), Kvalita
  (per formát: JPEG/WebP/HEIC kvalita, video kodek+CRF, audio bitrate), Výstup (složka, pojmenování),
  Nástroje (stav ffmpeg/cwebp/…, cesty), Oprávnění, O aplikaci.
- Světlý i tmavý režim (kolečko může zůstat tmavé jako HUD), škálování, ostrost na Retina,
  funguje na více monitorech a ve fullscreen Spaces.
- **Responzivní = rychlé:** kolečko se musí objevit do ~50 ms od stisku Shiftu, žádné zasekávání. Detekce typu a
  výpočet nabídky předem/cache.

## 6. Kvalita – žádné bugy

- Swift 6 strict concurrency bez varování, žádné `!` force unwrap / `try!` v produkčním kódu, žádná prázdná `catch`.
- Unit testy: katalog (typ → nabídka), `OutputNamer` (kolize, diakritika, mezery, soubory bez přípony, skryté
  soubory), geometrie kolečka (úhel → dílek, okraje obrazovky), parsování výstupu ffmpeg průběhu, smoke testy
  každého engine na malých fixture souborech (vygeneruj je skriptem, necommituj velké binárky).
- Edge cases: soubory s diakritikou a mezerami v cestě, read-only složka (nabídni uložit jinam), iCloud soubory
  (ještě nestažené), velké soubory (GB video – průběh, zrušení), poškozené soubory, symlinky, balíčky (`.app`,
  `.pages`), tažení z jiných aplikací než Finderu, tažení textu/obrázku z prohlížeče (neukazovat nebo řešit
  bezpečně), Shift stisknutý před začátkem tažení, rychlé opakované Q/E, uvolnění Shiftu během tažení
  (kolečko zůstane, dokud se nepustí soubor nebo nestiskne Esc – nastavitelné), ukončení aplikace během úlohy.
- Po každé fázi: build bez varování, testy zelené, ručně ověř gesto (pokud můžeš, pomocí computer-use/screenshotů);
  poznamenej do `PROGRESS.md`, co je hotové a co zbývá.
- Commituj po fázích do gitu (repo inicializuj v této složce), commit zprávy anglicky.

## 7. Postup (fáze) – po „udělej to“

1. **Kostra:** XcodeGen projekt, menu bar app, Settings, onboarding s Accessibility, `PROGRESS.md`.
2. **Gesto + kolečko:** detekce tažení souborů, Shift → kolečko u kurzoru, hover, drop, Q/E přepínání, Esc,
   animace, haptika. Zatím s jednou testovací akcí („Kopírovat cestu“). *Tohle je srdce aplikace – vylaď to
   dokonale, než půjdeš dál.*
3. **Obrázky** (ImageIO/CoreImage/cwebp) + JobQueue, HUD, notifikace, OutputNamer.
4. **Video/audio** (AVFoundation + ffmpeg) včetně průběhu a zrušení.
5. **PDF + dokumenty + tabulky + archivy.**
6. **Nástroje** (komprese, resize, metadata, trim, QR, pozadí, PDF split/merge/reorder, redakce).
7. **Akce** (AirDrop, kopírovat/přesunout, cesta, Terminál, plovoucí okno).
8. **Nastavení do detailu**, přizpůsobení koleček, kvalita per formát.
9. **Ladění:** výkon, edge cases, přístupnost, ikona aplikace, finální build `Shiftwheel.app` do `/Applications`
   (až po potvrzení uživatelem).

Na konci každé fáze napiš uživateli krátce česky, co funguje a jak to vyzkoušet.
