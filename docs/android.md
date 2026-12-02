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
- [x] České titulky nejdou vůbec (Android při balení rozbalí `.gz` asset a slovník se nenašel). Opraveno: `cs-words.dat` + test.
- [x] Výběr klipu klepnutím po splitu. Opraveno: `EditorModel.tapClip` čte výběr v okamžiku klepnutí + test.
- [ ] Náhled videa po splitu ukazoval jiný snímek, než je čas přehrávací hlavy. Bez přechodu se později choval správně. S přechodem náhled v emulátoru stojí (emulátor má jen 5 dekodérů videa, přechod potřebuje dva klipy naráz). Ověřit na telefonu.
- [x] Export měl jen asi 16 snímků za sekundu a export s přechodem padal ("Codec exception"). Příčina: náhled držel dekodéry i během exportu. Opraveno: náhled se při exportu uvolní, export s přechodem projde, ~26 fps v emulátoru. Na telefonu ověřit 30 fps.
- [x] Uříznuté popisky v liště akcí. Opraveno (celá šířka tlačítka, dva řádky jako iOS).

Chybí oproti iPhonu (stav 2026-12-02 11:00, podrobně `android/PORTING.md`): efekty, filtry a LUT, ořez a maska, pozadí (barva), keyframy v UI a pohyb klipu po keyframech, Freeze, Reverse, Stack UI, voiceover, Auto Mix, přichytávání na doby a BPM z hudby, překlad titulků, vlastní (importovaná) písma, oblíbená písma, náhled aplikace v sociálním rámečku (PlatformMock), nové přechody 1.4 (Flash, Shake, Light leak, Glitch), efekty 1.4 (Camera Shake, Mosaic, VHS), LOG footage.

Google Play (ověřeno 2026-12-02 na support.google.com/googleplay/android-developer/answer/14151465): osobní účet založený po 13. 11. 2023 musí mít uzavřený test s aspoň 12 testery, kteří jsou přihlášení 14 dní v kuse. Teprve pak jde požádat o produkci (Google se ptá, jestli testeři zkusili všechny funkce a co se z testu změnilo, kontrola trvá obvykle do 7 dní). Před spuštěním uzavřeného testu musí být v Play Console hotové nastavení appky (listing, hodnocení obsahu, zásady ochrany soukromí, bezpečnost dat).

Doporučení: (a) testery shánět hned. Sehnat 12 lidí a jejich Google e-maily trvá a 14 dní začíná běžet až s prvním buildem v uzavřeném testu. Hlavní cesta funguje, chybějící funkce test nevadí. Před nahráním buildu ale opravit české titulky (malá oprava) a výběr klipu, aby testeři nehlásili hned to samé. Stav v 11:00: obojí opravené, doporučení (a) platí. Build pro testery postavit až po sloučení větve `claude/android-02-screens-v14` do `v1.4` a ověření přechodů na skutečném telefonu.

## Hotovo
- 2026-12-02 večer (větev `claude/android-03-parita`, z `claude/android-02-screens-v14` + čerstvá `v1.4`; do `v1.4` neslučovat, rozhoduje Krystof): Speech (odstranění šumu se silou pro klip, Stack i zvuk, offline model GTCRN 0.5 MB přibalený v appce přes sherpa-onnx, vyčištěný zvuk se udělá jednou a hraje v náhledu i exportu; ověřeno v emulátoru: šum v pauzách z 33 na 1, hlas zůstal), Stack: Split, Fill, Reset, Duplicate, Speech, Motion blur a vlastní hlasitost Stacku, zvuk: rychlost 0.5x až 2x a Reverse / Forward (kopie pozpátku jako WAV), vrstvy: Composite (9 režimů prolnutí pro texty a obrázky jako GL průchod, krytí s keyframy; ověřeno exportem), video vrstvy: hlasitost a rychlost, Disable / Enable pro klip, Stack, vrstvu, zvuk a řádek titulků (v exportu ověřeno), Motion blur pro klip a Stack (doznívající stopa předchozích snímků; ověřeno exportem).
- 2026-12-02 (větev `claude/android-02-screens-v14`): české titulky, výběr klipu, popisky v liště, hlasitost v dB (-32 až +32, 0 dB uprostřed, zesílení nad 0 dB v náhledu i exportu, stejný formát jako iOS), 74 písem appky v textech a titulcích s váhami a kurzívou a výběr písma, osm presetů titulků 1.4 (barvy slov, záře, box za slovem, Poskakování, Vyskakující slova), Aspect (formát videa), Fill a Reset, panel Transform, vykreslení posunu / zvětšení / otočení klipu, přechody mezi klipy (výběr a délka), štítek trialu na domově a karta po konci trialu, uložení zachová hodnoty z iPhonu, které Android ještě nezná (i v .bbc), náhled se při exportu uvolní, sociální rámeček (Reels, TikTok, Shorts, Stories) a vodítka v náhledu (třetiny, středy, zlatý řez, úhlopříčky, bezpečné oblasti, rámeček pro jiný formát), obojí se pamatuje, tempo projektu (BPM) z iOS 1.4: nástroj BPM (tempo, tap, první doba, takt) a mřížka dob a taktů na timeline.
- 2026-12-02 odpoledne (stejná větev, do v1.4 se nemerguje, rozhoduje Krystof): Freeze a Reverse, ořez a maska (obdélník se zaoblením a měkkým okrajem, elipsa, obrácení, zrcadlo), pozadí za klipem (barva, rozmazání), filtry (11 vestavěných), LUT (tři Apple Log vzhledy přibalené, vlastní .cube přes Add LUT), efekty (mozaika, VHS), keyframy v UI (diamant a Easing vedle Play, plynulost Linear / Ease / Quad / Bezier, skoky mezi keyframy), Stack (vytvoření, výběr, Transform, filtry, rozdělení), voiceover, Auto Mix (vyrovnání hlasitosti a mastering exportu), přichycení k BPM, styly přechodů 1.4 (Flash, Shake, Light Leak, Glitch) s nastavením, export titulků (.srt nebo text), výběr více projektů na domově, banner stahování řečového modelu.
- 2026-12-01: Jemné barvy skupin u ikon v liště akcí (`editor/ToolGroups.kt`, kopie iOS `ToolGroups.swift`).
- 2026-11-30: Import SRT do titulků (panel Titulky a panel řádku titulků), parser 1:1 s iOS, testy proti `shared/srt/`.

## Otevřené
- [ ] Doplnit plán a pořadí dalších kroků z `android-plan.md`
- [ ] Překlad titulků a maska postavy: ML Kit by stahoval modely od Googlu a posílal statistiky, to je proti pravidlu "žádný sběr dat". Rozhodne Krystof (jiná offline cesta, nebo vynechat).
- [ ] Zbývá z parity s iOS (stav 2026-12-02 večer): Stabilize a Track (port analyzátoru pohybu `Analyzer.swift` CameraMotion / LucasKanade, matematika `Stabilization.curve` už v `Motion.kt` je), AutoZoom, Mask (osoba / kreslená), vrstvy ve Stacku a Open stack, titulky jen pro vybraný klip (Captions u klipu), Adjust a Filters pro vrstvy, adjustment layer, prolnutí u video vrstev, Enhance voice (Sidon, velký model), importovaná a oblíbená písma, keyframované barvy, plynulost pro Stacky a vrstvy, vlastní uložené vzhledy, zrno / vinětace filtrů, překlad titulků (offline model), Remove silence pro všechny klipy z prázdného výběru.
- [ ] Náhled v emulátoru po změně často stojí na starém snímku (export je v pořádku). Na telefonu ověřit, že se náhled po Disable, Composite a Speech překreslí.
- [ ] Sloučení s `v1.4`: větev už obsahuje merge origin/v1.4 (BPM, 85d0985), konflikty byly jen v dokumentech. Zkouška 2026-12-02 13:15: v1.4 má navíc 5 commitů (hlasitost v dB na iOS, parity fixtures), konflikt jen v `docs/roadmap.md` (ponechat obě strany). Po sloučení ověřit, že Android čte hlasitost stejně jako nové iOS (fixtures z bd08944).
