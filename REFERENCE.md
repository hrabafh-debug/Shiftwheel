# Reference: Tangerine (vzor pro Shiftwheel)

Zjištěno 7. 12. 2026 z nainstalované verze (před jejím odinstalováním) a z recenzí. Slouží jen jako popis funkcí
a vizuálního stylu – **nekopírovat** jejich assety, ikonu, zvuky, název ani kód.

## Základní údaje
- Tangerine: File Converter, vývojář Leap Studio, Mac App Store, verze 2.0.4 (build 11), bundle `com.th.Tangerine`.
- macOS 13+, jen Apple silicon. Menu bar aplikace (`LSUIElement`), sandboxovaná, ~82 MB.
- Model: 20 konverzí zdarma, pak jednorázový nákup (cca 15–30 USD). Akce (kolečko Control) bez limitu.
- Vše lokálně, nic se neposílá na server.

## Co mají v bundle (technologie, ze kterých se dá odvodit rozsah funkcí)
- `Tools/ffmpeg` (s LAME) – video/audio konverze.
- `Tools/cwebp` – WebP.
- `ExifTool/` + vlastní skripty `tangerine_metadata.pl`, `tangerine_privacy.pl` – čtení a mazání metadat.
- `PowerPoint/` – přibalené Java runtime + Apache POI + PDFBox → PPTX/PDF konverze.
- `PagesWriter.js` + `PagesTemplate.pages` – export do Apple Pages.
- `OfficePreview.js` – náhledy Office dokumentů.
- `HighlightSound.wav/mp3` – zvuk při zvýraznění dílku kolečka.
- RevenueCat – nákupy.

## Ovládání
- Táhneš soubor (i složku, i víc souborů) a podržíš modifikátor → u kurzoru se objeví kolečko:
  - **Shift** = File Converter (převod formátu)
  - **Command** = File Tools (nástroje)
  - **Control** = File Actions (akce)
  - (klávesy jdou v nastavení přemapovat; některé recenze zmiňují Shift+Option pro nástroje)
- Soubor pustíš na dílek → výsledek se uloží do stejné složky jako originál.
- Alternativa z klávesnice: vybraný soubor + Enter → menu formátů, šipky, Enter, Esc.
- Nekompatibilní formát → kolečko převodu se neukáže.
- Recenze zmiňují občasný mikro-lag při otevření kolečka (M1 Air) → **u nás musí být okamžité**.

## Kolečka (obsah podle screenshotů z onboardingu)
- **Converter (obrázek PNG/JPG):** PNG, WEBP, HEIC, TIFF, AVIF, BMP, PDF (7 dílků), střed `2.4 MB`.
- **File Tools (obrázek):** COMPRESS, METADATA, EDIT, ANNOTATE, ADD BG, CROP, REDACT (7 dílků).
- **File Actions:** AIRDROP, FLOAT, COPY, MOVE, COPY PATH, TERMINAL (6 dílků).

## Rozsah funkcí (podle recenzí: ~275 konverzí, 26 nástrojů, 6 akcí)
- **Obrázky:** JPG, PNG, WebP, HEIC, TIFF, BMP, GIF, AVIF, PDF export; SVG vstup; RAW vstup.
- **Audio:** MP3, M4A, WAV, FLAC, OGG, Opus, AIFF, WMA (vstup).
- **Video:** MP4, MOV, MKV, WebM, AVI, WMV, GIF, export zvuku do MP3.
- **Titulky:** SRT, VTT, TXT.
- **Dokumenty:** DOCX, Pages, Markdown, TXT, EPUB, HTML export, RTF vstup.
- **PDF →** DOCX, Pages, PPTX, XLSX, JPG, PNG, EPUB, TXT, Markdown.
- **Prezentace:** PPT/PPTX → PDF, JPG, PNG; PDF → PPTX.
- **Tabulky:** XLSX, ODS, CSV, TSV, PDF export, XLS vstup.
- **Archivy:** ZIP, TAR, GZIP, RAR (vstup).
- **Nástroje:** komprese, ořez, trim (video/audio), split, merge, normalizace zvuku, úpravy fotek, anotace,
  redakce (obrázek, video; pípnutí v audiu), odstranění metadat, PDF split a přeuspořádání stránek, čtení QR,
  rychlost videa, extrakce zvuku, přidání/odstranění pozadí, sloučení obrázků do PDF/koláže.
- **Akce:** AirDrop, Float (plovoucí připíchnutý soubor), Copy, Move, Copy Path, Terminal.
- **Nastavení:** přemapování kláves, nastavení kvality/parametrů pro každý formát.

## Vizuální styl (popis vlastními slovy)
- **Kolečko:** tmavě uhlový (skoro černý) kruhový disk. Kolem středu prstenec 6–8 samostatných dílků
  ve tvaru zaoblených lichoběžníků / okvětních lístků s úzkými mezerami. Dílky jsou o odstín světlejší šedé než
  disk, jemná hrana/stín, text bílý, malé verzálky, u nástrojů a akcí malá ikona nad textem.
- **Střed:** tmavá pilulka s velikostí souboru (`2.4 MB`) a tenkým světlejším kruhovým prstencem kolem.
- **Akcent:** teplá oranžová (mandarinková), použitá na hlavní tlačítko a zvýraznění.
- **Onboarding okno:** velké tmavé okno ve tvaru „stadionu“ (extrémně zaoblené), vlevo kolečko jako ukázka,
  vpravo nadpis (např. „File Converter“), kroky „1. Drag files  2. Tap [klávesa]“ s vykreslenou klávesou
  (keycap), oranžové pilulkové tlačítko „Continue“, „← Back“ nahoře, tečky stránek dole uprostřed,
  semafor (červená/žlutá/šedá) v levém horním rohu.
- Celkově: minimalistický, tmavý HUD, Apple-like, žádné ostré hrany.

## Zdroje
- Screenshoty onboardingu (Digital Trends): `Tangerine-File-Converter-screenshot.jpg`,
  `Tangering-File-Tools-screenshot.jpg`, `Tangering-File-Actions-screenshot.jpg` na cdn.dtmg.xyz (říjen 2026)
- https://digitaltrends.com/computing/tangerine-for-mac-makes-file-conversions-seamless-with-a-simple-drag-and-drop-gesture/
- https://www.bgr.com/2329152/tangerine-mac-file-converter-app/
- https://www.macg.co/logiciels/2026/10/tangerine-un-convertisseur-de-fichiers-toujours-portee-de-main-sur-mac-311381
- https://www.gappsy.com/tools/tangerine/
