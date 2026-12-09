# Shiftwheel – pokyny pro Claude

- Nejdřív přečti `PROGRESS.md` (co je hotové, další fáze). Z `PROMPT.md` čti jen sekce relevantní pro aktuální fázi;
  `REFERENCE.md` jen když řešíš rozsah funkcí nebo vzhled.
- S uživatelem česky; kód, typy, komentáře a commit zprávy anglicky. UI texty česky.
- Build/test: `make build`, `make test`, `make run` (generuje projekt přes XcodeGen; `Shiftwheel.xcodeproj` je v .gitignore).
- Pravidla: Swift 6 strict concurrency bez varování, žádné `!` force unwrap / `try!`, žádné prázdné `catch`,
  nic neblokuje main thread. Logy přes `Log.*` (`os.Logger`).
- Geometrie kolečka: `WheelLayout` – dílek 0 nahoře, indexy po směru hodin, y dolů. Vizuální tokeny v `Design/Theme.swift`.
- Po každé fázi: build bez varování, testy zelené, aktualizovat `PROGRESS.md`, commit a `git push` (veřejné repo github.com/hrabafh-debug/Shiftwheel, větev main).
- Podpis: identita „Shiftwheel Local Signing“ (Makefile ji najde sám) → Zpřístupnění vydrží rebuild. Bez ní ad-hoc (viz PROGRESS.md).
