# BOMBOCUT

Střihač videa pro iPhone (SwiftUI, iOS 18+), offline titulky ve 25 jazycích, rychlostní křivky, keyframy, export bez omezení. Android port ve složce `android/`. Autor: Krystof (filmař, ne programátor).

## Pravidla
- Krystof neprogramuje: vysvětluj jednoduše, česky. Nikdy nepoužívej em dash (dlouhou pomlčku), ani v kódu, commitech a textech.
- Bez předplatného: 7 dní zdarma, pak jednorázová koupě 9.99 (iPhone a iPad). Mac má vlastní jednorázový nákup, levněji pro majitele iPhone verze (rozhodnuto 2026-11-30, `docs/mac.md` blok 07). Žádné zamčené funkce.
- Offline, žádný cloud, žádný sběr dat, žádné AI filtry. AI asistent (1.3) je zaparkovaný, jen spouští vestavěné nástroje. Mac verze bude mít MCP pro Clauda (plán `docs/mac.md`, 2c), počítej s ním.
- Větve: `main` = opravy 1.3.3 (1.3.2 je venku v App Store od 2026-11-30, drobné opravy jdou do další podverze), `v1.4` = velké novinky (SUBS / TRANS / EFF, Bombo Library hudba). Na `main` se smí pushovat rovnou.
- Po každé práci jasně řekni, jestli je build připravený (CI "Build iPhone app" zelené), nebo ne.
- Update log: bez emoji, odrážky "-", Deadpan postava = "the green guy".
- Při odesílání verze dodej App Store promo text EN + CS a krátký blok "NEW IN 1.x".
- České titulky nechávají hovorovou češtinu.
- Kód je GPLv3. Jméno, ikona a art jsou vyhrazené (`TRADEMARK.md`).
- Repo je veřejné: žádná hesla, klíče, interní ceníky ani kontakty.

## Na konci každého úkolu
1. Commit a push (na `main` rovnou, na `v1.4` do své větve).
2. Počkej na CI a řekni výsledek.
3. Zápis do `docs/changelog.md` (co uvidí uživatel) a `docs/decisions.md` (co se rozhodlo), aktualizuj `docs/roadmap.md`.

## Kde co je
- `Bombocut/` kód iPhone appky, `Tests/` testy, `Models/` přibalené Core ML modely
- `android/` Android port, `shared/` sdílené parity fixtures, `bench/` měření modelů na titulky
- `project.yml` definice projektu pro XcodeGen (`Bombocut.xcodeproj` se generuje, není v gitu)
- `.github/workflows/` CI: `build.yml` (iPhone build + .ipa), `tests.yml`, `android.yml`, `parity.yml` a další
- `docs/index.html`, `docs/privacy.html` web podpory a privacy policy (GitHub Pages, nemazat)
- `docs/roadmap.md` aktuální stav a otevřené úkoly (začni tady)
- `docs/1.4-backlog.md` podrobné zadání funkcí 1.4 (kódy CAP-01, EFF-02...) a technické poznámky k hotovým
- `docs/decisions.md` rozhodnutí s datem
- `docs/changelog.md` update logy
- `docs/app-store.md` listing, release checklist, TestFlight a nahrávání
- `docs/android.md` stav Androidu (podrobně `android/PORTING.md`)
- `docs/mac.md` Mac verze (Mac Catalyst, větev `mac`)
- `docs/business/` firemní licence, marketing
- `docs/archive/` staré handoffy, jen historie

Mimo git, vedle repa v `BOMBOCUT/`: `assets/` (ikony, store art, promo, memes) a `backups/` (staré buildy, první verze, git bundle).

## Jak buildit
- Hlavní cesta je CI: každý push na iOS kód spustí "Build iPhone app" a vyrobí .ipa (artefakt `Bombocut-ipa`).
- Lokálně (Mac Studio): potřeba Xcode a XcodeGen. XcodeGen 2.49.0 je v `~/.local/bin/xcodegen` (bez Homebrew). Když `xcodegen` není v PATH, volej ho celou cestou. Ověřeno 2026-11-29: build bez podpisu prošel (Xcode s iOS SDK 27.2). `./update.sh` stáhne kód, nastaví číslo buildu a vygeneruje projekt, pak `open Bombocut.xcodeproj` a v Xcode Run. Kontrola bez podpisu:
  `xcodegen generate && xcodebuild -project Bombocut.xcodeproj -target Bombocut -configuration Release -sdk iphoneos CODE_SIGNING_ALLOWED=NO build`
- GitHub CLI: `~/.local/bin/gh` (přihlášený jako krechkry). Výsledek CI: `gh run list --branch main --limit 5`.
- Nahrání do TestFlightu: `./upload.sh` (archive + upload, nové číslo buildu). Nahrávej jen když o to Krystof požádá.
- Před každým nahráním přepiš `docs/co-testovat.md`: úplný seznam všeho, co má Krystof v tom buildu vyzkoušet (bez limitu počtu bodů, česky, kroky jak). `upload.sh` ho po zpracování buildu vyplní do TestFlightu jako "Co testovat" (`tf-what-to-test.py`, ručně: `./tf-what-to-test.py ČÍSLO_BUILDU`).
- Release postup: `docs/app-store.md`.
