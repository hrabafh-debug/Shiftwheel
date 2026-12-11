# Shiftwheel

Nativní menu bar aplikace pro macOS: **chyť soubor, podrž Shift** a u kurzoru se objeví radiální kolečko akcí.
Pusť soubor na dílek a hotovo – převod formátu, úprava, nástroj nebo akce se souborem.

- **Převést** – obrázky, video, audio, PDF, dokumenty, tabulky, archivy.
- **Nástroje** – komprese, změna rozměru, ořez, zkrácení videa, výběr stránek PDF, QR kódy, OCR, odstranění pozadí, anotace…
- **Akce** – AirDrop, připnout do plovoucího okna, kopírovat / přesunout do složky, otevřít v Terminálu, kopírovat cestu.
- `Q` / `E` přepíná stránky kolečka, `Esc` ho zavře. Kolečka, kvalitu a výstupní složky nastavíš v Nastavení.
- Vše běží lokálně. Žádné účty, žádná analytika, žádné odesílání souborů.

Uživatelské rozhraní je česky.

## Požadavky

- macOS 14 (Sonoma) nebo novější, Apple silicon.
- Xcode 16+ a [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`) pro sestavení ze zdrojů.
- Oprávnění **Zpřístupnění** (Accessibility) – aplikace s ním zachytává Shift, Q, E a Esc během tažení souboru.
  Nic nenahrává ani neodesílá; průvodce při prvním spuštění ukáže, kam kliknout.
- Volitelně **Oznámení** (banner po dokončení úlohy). Bez nich zůstává okno s průběhem u kurzoru.

## Sestavení

```bash
make build      # Debug build (generuje projekt přes XcodeGen)
make test       # unit testy
make run        # sestaví a spustí
make release    # Release build, podepsaný lokální identitou
make install    # zkopíruje Release build do /Applications a spustí ho
```

`Shiftwheel.xcodeproj` se generuje z `project.yml` a není ve verzování.

## Volitelné nástroje

Aplikace funguje i bez nich; pomůcky jen odemknou další formáty. Stav najdeš v Nastavení → Nástroje.

```bash
brew install ffmpeg      # video a audio (MKV, WEBM, MP3, FLAC, …)
brew install webp        # rychlé WebP
brew install libavif     # AVIF
brew install exiftool    # metadata
brew install pandoc      # EPUB, Markdown jako cíl
brew install --cask libreoffice   # tabulky a prezentace
```

## Podpis

Aplikace není podepsaná vývojářským certifikátem Apple. Makefile používá lokální self-signed identitu
**„Shiftwheel Local Signing“**, pokud existuje v tvém klíčence; vytvoří ji `make signing-cert`
(macOS si při důvěřování certifikátu vyžádá potvrzení). Stabilní identita zajistí, že oprávnění Zpřístupnění
přežije další sestavení. Bez ní se použije ad-hoc podpis a oprávnění je po každém sestavení třeba udělit znovu.
`make verify-signature` podpis zkontroluje.

## Ikona

Ikona aplikace i ikona v menu baru jsou originální a generuje je `make icons` (`scripts/make-icons.swift`).

## Struktura

| Složka | Obsah |
|---|---|
| `Shiftwheel/DragDetection` | detekce tažení souborů a klávesy (event tap) |
| `Shiftwheel/Wheel` | geometrie, vzhled a ovládání kolečka |
| `Shiftwheel/Catalog` | co se nabídne pro který typ souboru |
| `Shiftwheel/Engines` | převody a nástroje (ImageIO, AVFoundation, PDFKit, ffmpeg…) |
| `Shiftwheel/Jobs` | fronta úloh, průběh, oznámení |
| `Shiftwheel/Actions` | AirDrop, kopírování/přesun, Terminál, připnutá okna |
| `Shiftwheel/App` | nastavení, menu bar, životní cyklus |
| `Tests` | unit testy (Swift Testing) |

Průběh vývoje po fázích je v [`PROGRESS.md`](PROGRESS.md).
