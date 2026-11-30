# Android

Kód je ve složce `android/` (Kotlin, Media3), sdílené testovací fixtures v `shared/`. iPhone appka je vzor, Android ji kopíruje soubor po souboru.

- Podrobný stav každého souboru: [../android/PORTING.md](../android/PORTING.md) (Swift soubor, jeho Kotlin dvojče, iOS commit, stav).
- Kredity modelů: [../android/model-credits.md](../android/model-credits.md).
- CI: `.github/workflows/android.yml`, `android-captions.yml`, `parity.yml` (parity testy hlídají, že Android počítá stejně jako iOS).
- Nákup: Play Billing, trial drží telefon (Play má trial jen pro předplatné), jednorázový produkt `cz.krechler.bombocut.full`.

Plán Androidu (`android-plan.md`) a test titulků (`android-captions-real-test.md`) jsou v claude.ai Projektu. Až budou v `project-docs/`, shrnout sem.

## Hotovo
- 2026-12-01: Jemné barvy skupin u ikon v liště akcí (`editor/ToolGroups.kt`, kopie iOS `ToolGroups.swift`).
- 2026-11-30: Import SRT do titulků (panel Titulky a panel řádku titulků), parser 1:1 s iOS, testy proti `shared/srt/`.

## Otevřené
- [ ] Doplnit plán a pořadí dalších kroků z `android-plan.md`
