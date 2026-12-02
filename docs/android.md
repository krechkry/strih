# Android

Kód je ve složce `android/` (Kotlin, Media3), sdílené testovací fixtures v `shared/`. iPhone appka je vzor, Android ji kopíruje soubor po souboru.

- Podrobný stav každého souboru: [../android/PORTING.md](../android/PORTING.md) (Swift soubor, jeho Kotlin dvojče, iOS commit, stav).
- Kredity modelů: [../android/model-credits.md](../android/model-credits.md).
- CI: `.github/workflows/android.yml`, `android-captions.yml`, `parity.yml` (parity testy hlídají, že Android počítá stejně jako iOS).
- Nákup: Play Billing, trial drží telefon (Play má trial jen pro předplatné), jednorázový produkt `cz.krechler.bombocut.full`.

Plán Androidu (`android-plan.md`) a test titulků (`android-captions-real-test.md`) jsou v claude.ai Projektu. Až budou v `project-docs/`, shrnout sem.

## Test v emulátoru 2026-12-02 (v1.4 b0b0c78, debug build)
Hlavní cesta na emulátoru bombocut-36 (Android 16) s 10s testovacím videem (česká řeč).

Funguje:
- Import videa z galerie (Photos), nový projekt, timeline s náhledy.
- Split, trim (tažením kraje, ripple), smazání klipu, undo a redo.
- Stažení modelu titulků (650 MB, s pauzou a zrušením), generování titulků v angličtině, titulky na timeline i ve videu.
- Export Full HD 30 do galerie (Movies / BOMBOCUT), titulky jsou ve videu vypálené.
- Projekt se po zavření appky znovu otevře i s titulky. Úložiště ukazuje model a projekty.
- Paywall při prvním spuštění (trial 7 dní nebo koupě) a po konci trialu (koupit nebo jen exportovat). Nic se nekupovalo.

Chyby:
- [ ] České titulky nejdou vůbec: Android při balení appky rozbalí `assets/cs-words.txt.gz` na `cs-words.txt`, `CzechWords.kt` hledá `.gz` a spadne na FileNotFoundException. Angličtina jde. Malá oprava (přejmenovat soubor, nebo číst `cs-words.txt`).
- [ ] Výběr klipu klepnutím: klip, který byl vybraný ve chvíli, kdy vznikl (třeba druhá půlka po splitu), už nejde klepnutím vybrat a jiný nejde klepnutím odznačit. Příčina: `TimelineView.kt` ClipBlock, `pointerInput(c.id)` si pamatuje starou hodnotu `selected`.
- [ ] Náhled videa po splitu ukazoval jiný snímek, než je čas přehrávací hlavy (stál na 6,8 s, hlava na 3,4 a 5,3 s). Ověřit na skutečném telefonu, může to být emulátor.
- [ ] Export měl jen asi 16 snímků za sekundu místo 30. Ověřit na telefonu (emulátor kóduje softwarově).
- [ ] Drobnost: popisky v liště akcí se uřezávají ("Remove" místo Remove silence, "Duplicat").

Chybí oproti iPhonu (podle `android/PORTING.md`): efekty, look a filtry v UI, ořez a maska, přechody v UI, sdílení .bbc a trial štítek na domově, písma appky, animace po slovech, překlad titulků, jména v titulcích, SafeZone a vodítka, všechny novinky 1.4.

Google Play (ověřeno 2026-12-02 na support.google.com/googleplay/android-developer/answer/14151465): osobní účet založený po 13. 11. 2023 musí mít uzavřený test s aspoň 12 testery, kteří jsou přihlášení 14 dní v kuse. Teprve pak jde požádat o produkci (Google se ptá, jestli testeři zkusili všechny funkce a co se z testu změnilo, kontrola trvá obvykle do 7 dní). Před spuštěním uzavřeného testu musí být v Play Console hotové nastavení appky (listing, hodnocení obsahu, zásady ochrany soukromí, bezpečnost dat).

Doporučení: (a) testery shánět hned. Sehnat 12 lidí a jejich Google e-maily trvá a 14 dní začíná běžet až s prvním buildem v uzavřeném testu. Hlavní cesta funguje, chybějící funkce test nevadí. Před nahráním buildu ale opravit české titulky (malá oprava) a výběr klipu, aby testeři nehlásili hned to samé.

## Hotovo
- 2026-12-01: Jemné barvy skupin u ikon v liště akcí (`editor/ToolGroups.kt`, kopie iOS `ToolGroups.swift`).
- 2026-11-30: Import SRT do titulků (panel Titulky a panel řádku titulků), parser 1:1 s iOS, testy proti `shared/srt/`.

## Otevřené
- [ ] Doplnit plán a pořadí dalších kroků z `android-plan.md`
