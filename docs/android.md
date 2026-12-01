# Android

Kód je ve složce `android/` (Kotlin, Jetpack Compose, Media3), sdílené testovací fixtures v `shared/`. iPhone appka je vzor, Android ji kopíruje soubor po souboru: stejné názvy, stejná pravidla, stejný JSON (projekty jdou otevřít na obou).

- Podrobný stav každého souboru: [../android/PORTING.md](../android/PORTING.md) (Swift soubor, jeho Kotlin dvojče, iOS commit, stav).
- Kredity modelů: [../android/model-credits.md](../android/model-credits.md).
- CI: `.github/workflows/android.yml` (build, unit testy, emulátor se screenshoty), `android-captions.yml`, `parity.yml` (parity testy hlídají, že Android počítá stejně jako iOS).
- Nákup: Play Billing, trial drží telefon (Play má trial jen pro předplatné), jednorázový produkt `cz.krechler.bombocut.full`.

## Stav (2026-11-30)

Poslední zelené CI rodičovy větve: `c5474af` (Android a Build iPhone app zelené; iOS 1.4 + všechny bloky 01 až 09 včetně vzhledu jako iPhone; kroky emulátoru 00 až 61 včetně exportu s efekty, žádný pád appky). Debug APK je v Actions jako artefakt `bombocut-android-debug-apk`.

Hotovo a v CI (větev `claude/wizardly-rubin-e3tl0l`, session "Android / 1.4 / Android verze"):
- Projekty: seznam, řazení, přejmenování, mazání, otevření a sdílení .bbc, fotky jako klipy (uložené stejně jako na iOS), import si pamatuje soubory, trial pill, Nastavení (Výchozí hodnoty, jazyk, šetřič baterie), O aplikaci, první spuštění, Úložiště s "Uklidit vše".
- Editor: lišta nástrojů podle toho, co je vybrané (klip, text, obrázek, video vrstva, řádek titulků, zvuk, nic), panely podle jména.
- Klipy: střih, mazání, duplikace, přeskládání podržením, ripple trim, rychlost a křivky, Adjust, Filtry (knihovna, import .cube, kategorie, barvy v čase), Transformace (pozice, měřítko, roztažení, kotva, zrcadlení, ořez obdélník / elipsa, keyframy), Fill / Reset, Freeze, Reverse, Slip, Přechod (výběr na střihu), Kopírovat jako vrstvu, Zvuk z videa, Hlasitost, Odstranit ticho, Vypnout.
- Vrstvy: texty, obrázky, video vrstvy, animace dovnitř / ven, Composite (průhlednost), rychlost a hlasitost videa, Slip, Vypnout.
- Zvuky: panel hlasitost / fade / rychlost, Beats (1/1 až 1/16), Slip, Vypnout.
- Titulky: offline generování (25 jazyků), lišta pro řádek (rozdělit, spojit, upravit, styl, předvolby, znovu, reset, smazat, vypnout), jeden panel Text / Styl / Předvolby, titulky pro jeden klip, přichytávání k titulkům.
- Náhled: prsty posouvají, zvětšují a otáčejí vybranou věc (vrstvu, titulky, klip), vodítka, ťuknutí na vybraný text ho otevře, jinak play / pauza.
- Plátno: poměr stran, barva pozadí.
- Export: předvolby, "Stejné jako první klip", rozlišení, snímky za sekundu, kodek, datový tok, odhad velikosti, sdílení.

Chybí (podrobně v PORTING.md):
- Stacky (UI i engine), Maska, Sledování objektu, Stabilizace, AutoZoom, Motion blur, plynulé zpomalení.
- Úklid hlasu (Speech), reverse zvuku, waveformy na timeline.
- Blend módy vrstev (uložené, ale kreslí se jako Normal), filtry a ořez na obrázcích, vlastní fonty, předvolby textů.
- Export: end card, HDR, vlastní rozměr; přesný trim (kolečka), celá obrazovka, Deadpan (the green guy).
- Překlad titulků (na iOS Apple Translation, na Androidu zatím nic).
- Novinky 1.4: efekty klipů (FX), nové přechody (CutStyle), Stacky přes všechny stopy, video v horních stopách jako plnohodnotný klip, Auto Mix, živý voiceover, křivka zvuku, LOG záběry, export titulků.

## Jak se na Androidu pracuje

- V cloudovém kontejneru není Android SDK (Google servery jsou blokované). Build a testy dělá CI na každý push do `android/**`.
- Výsledky CI: screenshoty z emulátoru a chyby kompilace (`build-errors.txt`) jdou do větve `screenshots/<větev>` (pro `main` do `android-screens`). Čekání: `android/ci/wait-screens.sh <krátký sha>` (spustit na pozadí). Nový push zruší běžící CI stejné větve.
- Kroky v emulátoru: `android/ci/emulator-run.sh` a krátké skripty `android/ci/steps/NN-*.sh` (pomocníci `open_project`, `tap`, `shot`).
- Čistou logiku (model) jde zkompilovat a otestovat i lokálně přes kotlinc z Maven Central (jen pro kontrolu, bez Compose UI a Media3).
- Komentáře v Kotlinu: `/*` uvnitř komentáře otevírá vnořený komentář (stalo se v build.gradle.kts).

## Vnořené sessions

Vzor je iOS 1.4 s horními stopami (větev `v1.4-tracks`, sloučená do Android větve 2026-11-30). Rodič: "Android / 1.4 / Android verze" (slučuje bloky do své větve, hlídá CI, píše sem stav). Bloky:
- [x] 01 / Ověření v emulátoru: opravené zaseknutý náhled po úpravách, náhled po změně poměru stran, pád přehrávače po filtru, export s otočeným klipem; ověřené časy keyframů, orientace, fotky, Freeze (sloučeno 2026-11-30)
- [x] 02 / Stacky podle 1.4: Stack z výběru (i s vrstvami, STK-01), otevřít / zavřít, lišta Stacku, rychlost, Transform, Adjust, Filtry, hlasitost, keyframy (STK-02); chybí ořez Stacku, barvy Stacku na jeho textech (sloučeno 2026-11-30)
- [x] 03 / AutoZoom (rámeček v náhledu), stabilizace (matematika 1:1 z iOS), sledování objektu (vlastní tracker), maska Lidé / Hlavní objekt (LiteRT + přibalené modely) (sloučeno 2026-11-30); chybí vlastní maska prstem, "Za objektem" pro texty
- [x] 04 / Zvuk: úklid hlasu (offline DPDFNet), reverse, waveformy (sloučeno 2026-11-30)
- [x] 05 / Vrstvy: blend módy (9 režimů), Adjust / Filtry / Transformace na vrstvách, 74 fontů z iPhonu + import, předvolby textů, video a obrázek v horní stopě jako plnohodnotný klip podle 1.4 (lišta jako klip, Do hlavní stopy / Do vrstvy, AutoZoom, stabilizace, efekty) (sloučeno 2026-11-30); chybí maska na vrstvách
- [x] 06 / Efekty a přechody 1.4: Camera Shake, Mosaic, VHS (i na obrázkových vrstvách), filtr VHS, přechody Flash / Shake / Light Leak / Glitch, nový Zoom / Slide / Pop s motion blurem, živé posuvníky (sloučeno 2026-11-30)
- [x] 07 / Zvuk 1.4: Auto Mix (model CED tiny, doladěný na skutečných nahrávkách: 31 z 31 správně, `bench/automix-android`), živý komentář, vlna zvuku u klipů (sloučeno 2026-11-30)
- [x] 08 / LOG záběry (otázka při importu, Výchozí hodnoty) a export titulků (SRT, text) (sloučeno 2026-11-30)
- [x] 09 / Vzhled jako iPhone: písmo Inter (nejbližší SF Pro, které Apple na Androidu nedovoluje), přepínače, panely s fajfkou, obrysové ikony, posuvníky s kuličkou, transport, export (sloučeno 2026-12-01)
- [ ] Později: export (end card, HDR), přesný trim, celá obrazovka, plynulé zpomalení

## Rozhodnuto

- 2026-11-30 Krystof: živé posuvníky efektů bez motion bluru během tahu stačí (nižší rozlišení není potřeba). Auto Mix: porovnání s iPhonem na Macu Krystof nechce, stačí test 31/31 na Androidu (skript `bench/automix-android/run-mac.sh` je na větvi `claude/android-audio-14`, kdyby se hodil).
- 2026-11-30 Krystof: efekty i na obrázkových vrstvách hned; posuvníky efektů živě jako na iPhonu; velikost appky (+6 MB Auto Mix, +10,6 MB odstranění šumu) nevadí.
- 2026-11-30 Krystof: Auto Mix musí fungovat na jedno klepnutí, nanejvýš s minimálními úpravami po použití. Oprava kategorií je jen doplněk, nesmí být potřeba: rozpoznání řeči a hudby na Androidu se ladí, aby se chovalo jako iPhone.
- 2026-11-30 Krystof: ořez Stacku zatím nevadí; přechod uvnitř Stacku má jít pod celý Stack (hotovo).
- 2026-11-30 Krystof: AutoZoom jako na iPhonu (zelený rámeček v náhledu): hotovo.
- 2026-11-30 Krystof: vlna zvuku u klipů podle iOS 1.4 (uvnitř dolního okraje), žádné EQ / kompresor navíc, odstranění šumu DPDFNet zůstává.
- 2026-11-30 Krystof: maska přes LiteRT + přibalené modely (bez ML Kit, ten posílá statistiky Googlu): ano.
- 2026-11-30 Krystof: Avenir a Futura na Androidu vynechat; importované fonty a LUTy cestují v .bbc (hotovo); fonty (Google Fonts) zůstávají přibalené v appce.

## Otevřené otázky


- Na skutečném Androidu (až bude telefon): v projektu s titulky a vrstvou posunout playhead v pauze. Ukáže se správný snímek hned, nebo za pár sekund? (V emulátoru se Media3 přehrávač zasekával, appka ho po 2,5 s obnoví.)
- LOG z dalších kamer (Blackmagic Camera, Sony, Canon, Fuji a další): vyzkoušet později, až budou ukázkové klipy. Apple Log z iPhonu je ověřený.
