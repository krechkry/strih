# Nativní Mac: základy

Větev `mac-native` (z `v1.5`). Dvě věci, na kterých bude stát nová Mac appka: společný kód iPhonu na nativním Macu a vrstva příkazů. **Okno ani timeline tu nejsou.** Do `v1.5`, `mac-tracks` ani `main` se nic neslučuje, celé se to dá zahodit. Plán celé appky: `docs/mac-native.md` na větvi `claude/mac-20-01-plan-b82403`.

## Co tu je

- `Bombocut/` je pořád iPhone appka. Kousky, které potřebuje i Mac, se jen přestěhovaly z obrazovek do vlastních souborů (`App/Basics.swift`, `Model/Folders.swift`, `Model/ClipCut.swift`, `Model/FollowFootage.swift` a další). Chování se nemění.
- `Mac/Core/` nahrazuje to, co má jen iPhone (UIKit a pár věcí z obrazovek).
- `Mac/Edit/` vrstva příkazů, návrhy, zámky, ukládání, kontrola, snímky a propojení s modelem.
- `Mac/Tool/` program bez okna `bombocut-edit`.
- `Mac/Tests/` testy. K nim běží na nativním Macu i 73 souborů testů z iPhonu.

## Jak buildit

```bash
xcodegen generate
```

```bash
xcodebuild -project Bombocut.xcodeproj -scheme BomboCore -destination 'platform=macOS,arch=arm64' CODE_SIGNING_ALLOWED=NO test
```

Na GitHubu to dělá "Native Mac core" (`.github/workflows/mac-core.yml`), jen na téhle větvi. Zkušební videa vyrobí `.github/scripts/make-test-media.sh` (potřebuje ffmpeg, bez něj se část testů přeskočí).

## Jak fungují úpravy

| Soubor | Co dělá |
|---|---|
| `EditCommand.swift` | všechny příkazy a jediné místo, kde se projekt mění |
| `Touch.swift` | porovná projekt před a po a řekne, čeho se změna dotkla |
| `ProjectDoc.swift` | verze, krok zpět, návrhy, zámky, deník |
| `Held.swift` | co přesně hraje na zamčeném místě. Zámek to porovná před úpravou a po ní |
| `EditInput.swift` | příkazy tak, jak je píše model (c3, A1, čísla slov), a projekt převedený na text |
| `Checks.swift` | co změří appka: střih ve slově, věta dvakrát, vycpávky, dlouhé pauzy, a co je opravdu ticho |
| `FrameMaker.swift` | snímky z timeline v jednom obrázku |
| `DocStore.swift` | ukládání a povolení |
| `Assistant.swift`, `MCPServer.swift` | nástroje pro model |
| `CommandLineTool.swift` | příkazy pro člověka |

- Projekt zůstává ve stejném souboru a formátu jako na iPhonu. Vše navíc (deník, kroky zpět, návrhy, zámky, povolení) leží vedle, v `Edits/<číslo projektu>/`.
- Model stříhá sám (Krystof 2026-12-23). Nový projekt mu ukáže přepis i snímky a jeho úpravy platí hned. Celý úkol je pro člověka jeden krok zpět a před ním vznikne verze, ke které jde vždycky vrátit (`versions`, `back`). Vypnout se to dá u každého projektu zvlášť, pro jeden model nebo pro všechny: `allow PROJEKT all see=nothing`. Návrhy (`edits=ask`) zůstaly, jen nejsou výchozí.
- Když člověk stříhá zároveň, platí jeho verze: co změnil od chvíle, kdy se model díval, to model nepřepíše a dozví se to. Dlouhá práce (kreslení, měření, export) běží na kopii a projekt člověku nezamyká.
- Model nemá nástroj na přijetí návrhu, na povolení ani na zámky.
- Žádný server ani port: program si spustí přímo aplikace s modelem a mluví spolu přes vstup a výstup. Heslo a místní port přijdou až s oknem, kdy se druhý program bude připojovat k běžící appce.
- Složku s projekty jde pro pokusy přesměrovat proměnnou `BOMBOCUT_HOME`.

## Jak to zkusit

`bombocut-edit help` vypíše všechny příkazy. Připojení ke Claude Code (cesta k programu podle buildu):

```bash
claude mcp add bombocut -- /cesta/bombocut-edit mcp
```

Claude Code může i rovnou spouštět příkazy `bombocut-edit`. Z okna Terminálu je to člověk, z programu model jménem claude, který smí jen to, co mu projekt dovolí.

## Co ještě neumí

- Trim klipu s rychlostní křivkou, krok vpřed, úpravy barev, efektů, přechodů a zvukových stop.
- Přijímat návrh jde jen v Terminálu. Kontrola, že píše člověk, je plot, ne zámek: program, který smí na Macu všechno, ho obejde.
- "Ehm" samo nezmizí, dokud neprojdou zkouškou časy slov. Samo se smí provést jen změřené ticho.
- Zámek platí pro úpravy na tomhle Macu. Změnu, která přijde z iPhonu, odmítnout nejde, jen se ukáže v deníku a jde vzít zpět.
- Neznámá data z novější appky se při uložení ztratí, stejně jako na iPhonu (rozhodnutí 6 v plánu).
- Kreslit jde jen jeden projekt najednou (vzhled leží ve společných úložištích, plán kapitola 5).
