# Android: noční test 15. až 16. 12. 2026

Session "Android / 1.5 / 02 / Noční test a titulky", větev `claude/android-15-test`, slučováno do `v1.5`.
Emulátor `bombocut-36` (Android 16, vlastní instance `-read-only`), debug build.
Testovací média (mimo git): `assets/test-media/` (Krystofovy fotky) a `assets/test-media/gen/` (videa z fotek
s řečí přes macOS `say`: Zuzana česky, Samantha anglicky, klip přepínající češtinu a angličtinu, šum, ticho).
Snímky obrazovky: `assets/test-media/android-shots/` (mimo git).

Srovnání s iOS: titulky jsem pustil i přes iOS knihovnu (FluidAudio, model Parakeet Ultra, stejný jako v appce)
na Macu na stejných videích, a přes stejný int8 model jako Android (sherpa-onnx na Macu), takže jde přímo
porovnat, co napíše iPhone a co Android.

Značky: OK = funguje stejně jako iOS. CHYBA = rozbité. JINAK = funguje, ale jinak než iOS.
OPRAVENO = opraveno v této session (commit).

## Titulky

### Text, který model napíše

| Klip | iOS (Core ML) | Android před | Android po |
|---|---|---|---|
| cs-diakritika (13 s, hodně ř, ů, ě) | Ahoj, tady Krištof, dneska zkouším nový střihač videa řeřicha, kuň, čtvrť, příští týden, úžasné, žluťoučký kuň upěl džábelské ódy. | Ahoj tady Krištof dneska zkouším nový střihač videa,řešitcha / Kuň čtvrť příští týden / úžasné žlutoučký kuň upěl gábelské ógyy | Ahoj, tady Krištof, dneska zkouším nový střihač videa. Řeřicha, Kuň, čtvrť, příští týden, úžasné, žloťoučký kuň úpěl dábelské ódy. |
| cs-sum (taxi, šum) | Přijel jsem taxíkem Škodou Favorit, ... 40 minut, ještě že jsem si vzal čepici. | Přijel jsem tak síkem, ... vzal čici. | Přijel jsem tak síkem, škodou favorit, ... vzal čepici. |
| en-mluveni | Hello everyone, ... The weather in Prague is cold but beautiful today. | ... the weather in Pra is cold ... | ... the weather in Prague is cold but beautiful today. |
| cs-en-prepinani (čeština, angličtina, čeština) | anglická věta CHYBÍ úplně (i s jazykem English) | anglická věta CHYBÍ | Takže tohle je první část videa v češtině, a teď přepnu do angličtiny. Now I am speaking English for a little while, to check the automatic language switching. A zase zpátky česky. ... |
| ticho a čistý šum | nic | nic | nic (žádná vymyšlená slova) |

Pozn.: hlas Zuzana z macOS mluví nepřirozeně (ř a ď), takže "kuň" a "džábelské" píše i iPhone. Skutečná řeč bude lepší.

- OPRAVENO: Mezera za čárkou chyběla ("videa,řešitcha"). Model posílá mezeru jako samostatný kousek, iOS to od 28. 11.
  řeší, Android ne. Teď stejně, i "necelých 10" místo "necelých10".
- OPRAVENO: Android měl horší přepis než iPhone (int8 model, menší přesnost). Přepnuto na beam search se 4 cestami:
  vrací většinu slov, která iPhone má (řeřicha, čepici, Prague). Zbylé rozdíly dělá zmenšený model, viz Otevřené.
- OPRAVENO (částečně): Automatické přepínání jazyků. Model (na iPhonu stejně) občas celou větu v jiném jazyce
  vynechá, když je vedle delší řeči v jiném jazyce. Android teď najde místa, kde je slyšet řeč, ale není napsané
  ani slovo, a poslechne je znovu samostatně: anglická věta uprostřed češtiny se přepíše anglicky. Ověřeno na
  syntetických klipech s pauzou aspoň 0,4 s. Nepomůže, když je pauza před větou kratší než 0,25 s nebo když model
  z vynechané věty napsal aspoň jedno slovo. Ticho a rovnoměrný šum nespouští nic, hudbu jsem nezkoušel.
  Krystofova skutečná videa (jedna řeč) to nijak nezměnilo. **iOS má tu samou chybu**: ověřeno přes FluidAudio
  na Macu (`bench/parakeet` upravený na model Ultra s jazykem jako appka, klipy cs-en-prepinani a mixBC v
  `assets/test-media/gen/`). Oprava pro iPhone je v roadmapě.
- OPRAVENO (jinak než iOS): Kontrola písma podle jazyka (žádná azbuka v češtině, žádná latinka v ukrajinštině).
  iOS kousek v cizím písmu při dekódování nahradí nejlepším ve správném písmu, Android ho po dekódování vynechá
  (sherpa-onnx na výměnu nemá háček). Uprostřed slova tak může kousek chybět. Znovu poslechnutá věta v jiném jazyce
  smí mít své písmo (anglická věta v ukrajinských titulcích).
- OK: vymyšlená slova. iOS žádný zvláštní filtr nemá (model Parakeet nehalucinuje jako Whisper). Na tichu a šumu
  Android i iOS nenapíšou nic.
- OK: diakritika, česká pravidla pravopisu (polské a slovenské tvary na české) a jména z pole "Jména a slang".

### Panel titulků

- OPRAVENO: Word rise (Slova nahoru, iOS 1.5) na Androidu chyběla, projekt z iPhonu s ní se otevřel jako Fade.
  Teď dlaždice, vykreslení ve videu (stejná křivka, maska a rozmazání) a výběr snímku pro náhled.
- OPRAVENO: Nová stopa titulků na videu na výšku má jeden krátký řádek (18 znaků) jako iOS, dřív 2 řádky po 32.
  Pamatuje si "Čárky a tečky" a "Přirozené zalomení". Celá stopa přes celé video se posune o řádek nad druhou.
- OPRAVENO: Výběr jazyka jako iOS: tvoje jazyky jen jménem a "Další" se všemi 25 (s vlajkou), vybraný se přidá.
  Dřív natvrdo čeština, slovenština, angličtina s vlajkami a rozbalení všech 25 do řádku.
- OPRAVENO: Pořadí na stránce generování (jazyky, jména, Poslouchat), texty průběhu jako iOS ("Načítám zvuk…",
  "Připravuju model…"), pryč navíc tlačítko Nová stopa, řádek "Titulky hotové" a patička (iOS je nemá).
- OPRAVENO: Ruční změna stylu zruší zvýraznění presetu (iOS), řádky a délka se uloží do tvého presetu.
- OPRAVENO: Pilulka s průběhem titulků nahoře vlevo, když panel zavřeš (iOS statusPill), "Titulky jsou hotové" a
  ťuk otevře titulky. Na stránce průběhu věta "Klidně to zavři a stříhej dál". Na úzkém displeji se text zkrátí.
- OPRAVENO: Titulky se umisťují tahem prstem v náhledu a štípnutím se mění velikost, když je otevřené Rozložení
  (iOS). Dřív Android neuměl tah a měl místo toho posuvník Pozice, ten je pryč. Chytí se kterákoli stopa pod prstem.
- OPRAVENO: Přepínač "VHS vzhled" je v sekci Animace jako na iOS (byl v Box).
- OPRAVENO: Počet znaků na řádek je kolečko 8 až 48 po dvou vedle "1 řádek / 2 řádky" jako iOS (dřív +/-).
- JINAK: Na Androidu je při otevřeném panelu vidět jen horní část náhledu, titulky dole jsou pod panelem (iOS
  náhled zmenší nad panel). Pro tah je potřeba je mít nahoře nebo panel stáhnout.
- OPRAVENO: Přehrávání se při generování titulků zastaví jako na iOS.

## Posuvníky

- OPRAVENO: Všechny posuvníky na Androidu kreslil Material 3 se svislou čárkou místo kuličky. Teď jeden vlastní
  posuvník jako iOS BSlider: bílá kulička 28 se stínem, tenká dráha, tah jen do strany (panel jde dál posouvat
  nahoru a dolů), hodnota neskočí na místo dotyku. Ověřeno v Rychlosti, stylu titulků a Upravit.
- OPRAVENO: Dvojité ťuknutí na posuvník vrátí výchozí hodnotu jako iOS (Upravit, Filtry, Chroma key, Transformace,
  přechody). Ověřeno v Transformaci: X tahem na 53 %, dvojité ťuknutí zpět na 0 %.

### Krystofova skutečná videa (IMG_1816 až 1821, screen recording)

Stejný model, iOS (FluidAudio na Macu) proti Androidu (int8 + beam + doplnění):
- IMG_1816 iOS: "Číslo 5, ... přibylo 12 nových presetů ... Brainrod, yellowbox" / Android: "Číslo pět, ... přybylo 12 nových prisectů ...". 
- IMG_1817 iOS: "... WHS Retro ..." / Android: "... VHS Retro ... Stact Emphasis, Mixt font".
- IMG_1819 iOS: "Featura číslo šest ..." / Android: "Feature číslo 6 ...".
- IMG_1818, 1820, 1821: skoro shodné, Android má navíc tečky na konci.
- Screen recording (anglická písnička, nastavená čeština): oba napíšou anglicky. Přepínání jazyků tedy funguje.
- Celkově: Android je na skutečné řeči zhruba na úrovni iPhonu, každý udělá pár jiných chyb v anglických názvech.
- OPRAVENO: Appka dávala modelu zvuk zakódovaný AAC při 16 kHz s výchozím datovým tokem. Nízký datový tok
  prokazatelně kazí slova (na Macu AAC 24 kb/s: "aby si mohla", "Máš ptám"). Teď AAC 192 kb/s v původní
  frekvenci a převzorkování na 16 kHz průběžně při dekódování, s dolní propustí (paměť stejná jako dřív, test
  `downsamplerKeepsSpeechAndDropsWhatWouldFold`). Na IMG_1821 je "mohl / mohla" hraniční místo: i na Macu se
  stejným modelem se přepne jen změnou 44,1 a 48 kHz, v appce teď vychází "mohla".
- OK: Překlad titulků cs > en (stažení češtiny 36 MB, nová anglická stopa nad původní).

## Export

- OK: Export Full HD 30 H.264 do galerie, titulky vypálené, závěrečná karta.
- OPRAVENO (upozornění): HEVC export v emulátoru vyšel 270x480 místo 1080x1920. Media3 potichu zmenší video, když
  kodér velikost neumí (emulátor). iOS vždy zapíše vybranou velikost, Android teď aspoň řekne, že vyšlo menší
  a ať zkusíš H.264. Na telefonech HEVC zvládá 4K, tam by se to stávat nemělo.
- JEN EMULÁTOR: Videa s B-snímky (i Krystofova 4K z iPhonu) mají v exportu jen 16 fps. Příčina je emulátorový
  dekodér (`c2.goldfish.h264.decoder`). Se softwarovým dekodérem stejný projekt plných 30 fps. Na telefonu ověřit.
- OK: Po výběru presetu se "Automatický" datový tok ukáže vypnutý, stejně jako na iOS (`Sheets.swift` isOn: autoBitrate && preset == nil).

## Ostatní funkce

- OK: Import z Fotek (víc klipů v pořadí výběru), import přes Soubory (Files), nový projekt.
- OK: Rychlost (kulatý posuvník, tah, jeden krok Zpět), Transformace, Track, Maska (People / Main subject,
  Chroma key), Motion blur, Autotune, Freeze, Kopírovat jako překrytí, Pozadí (barvy).
- OK: Odstranit ticho (najde pauzy i v šumu, 9,8 s > 8,8 s, Zpět vrátí).
- OK: Speech (odšumění): zapnout, "Ready" za pár sekund.
- OPRAVENO: Filtry ukazovaly jen barevný přechod, iOS ukazuje vybraný záběr přes každý filtr. Teď náhled záběru
  pod playheadem (klip, obrázkový klip, vrstva, vrstva úprav, Stack), načte se jen při změně výběru.
- OPRAVENO: Dlaždice filtrů jako iOS: 3 sloupce přes celou šířku, každá na šedé kartě, vybraná limetková s černým
  názvem, Apple Log vzhledy taky jako obrázky.
- JINAK (zbývá, větší port): iOS má u filtrů kategorie, oblíbené (srdíčko), přetahování do kategorií a kulaté
  tlačítko Upravit přímo na vybrané dlaždici; Android má nastavení filtru pod galerií.
- JINAK (lišty, parita, nechávám session Android 1.5 01): chybí Stickers, Chroma Key jako vlastní nástroj u fotky
  a Stacku, Efekty na vrstvě úprav a Stacku, Unstack u klipu ve Stacku, Track a Mask u fotky, Transform a Adjust
  u textu, u vrstvy úprav "Composite" místo "Opacity", police oblíbených u přechodů, většina efektů 1.5.

## Kritik (subagent, 16. 12. noc) a co z toho je opravené

- OPRAVENO: Paměť při čtení zvuku pro titulky (bez převzorkování v Media3 by 10 minut při 48 kHz zabralo 3x víc).
- OPRAVENO: Náhledy filtrů se při přehrávání přepočítávaly každý snímek.
- OPRAVENO: Znovu poslechnutá věta v jiném písmu se zase mazala; Zrušit teď funguje i mezi nimi.
- OPRAVENO: Hláška o menším exportu radí H.264 jen u HEVC, tolerance 16 px na zarovnání kodéru.
- OPRAVENO: Posuvník: hodnota mimo rozsah při tahu neskočí na kraj, vypnutí během tahu ukončí úpravu,
  vypnutý posuvník to řekne čtečce.
- OPRAVENO: Slova nahoru s Mixed font počítá s větším písmem, průhledné slovo nevyjíždí.
- OPRAVENO: Limetkový střed jezdce a limetková hodnota, když je hodnota pod playheadem klíčovaná (iOS keyed),
  v Transformaci a Upravit; hodnota v Transformaci v políčku jako iOS. Barevnou dráhu iOS nikde nepoužívá.
- OPRAVENO: Pole na jména plné jako iOS, tlačítko Generovat s ikonou titulků a výškou 54, "asi 650 MB",
  bez klipů šedé, Import SRT rovnou podle situace (nová stopa, nebo místo řádků aktivní stopy) jako iOS.

## Kritik 2 (UI titulků proti iOS) a co z toho je opravené

- OPRAVENO: Posuvníky stylu titulků mění titulky ve videu už během tahu (dřív až po puštění), jeden krok Zpět,
  dvojité ťuknutí vrátí výchozí hodnotu, bez čísla vedle názvu (jako iOS).
- OPRAVENO: "1 řádek / 2 řádky" a v Překladu "Přidat jako novou stopu / Nahradit" jsou dvoustranný přepínač
  jako iOS (šedý pruh, světlejší dílek se přesune, ikony).
- OPRAVENO: Otevřená sekce stylu se pamatuje, přepnutí sekce posune playhead na celý titulek.
- OPRAVENO: Záložka Text: ikony místo znaků ↻ a ✕, řádky 8 od sebe, psát se začne jen ťuknutím do slov,
  Import SRT už není pod seznamem, ale v liště řádku titulků jako menu (Nahradit / Přidat) jako iOS.
- OPRAVENO: Lišta řádku titulků: Rozdělit šedé u jednoho slova, Sloučit šedé bez souseda, Sloučit nejdřív
  vybere řádek (limetková ikona) a ťuk na souseda je spojí (iOS mergePick). Ověřeno v emulátoru.
- OPRAVENO: Značka stopy titulků vlevo na timeline svítí i při vybraném řádku.
- OPRAVENO: Barvy všude jako iOS ColorControl: bublina s barvou (menu s hex kódem, mými barvami a posuvníky
  odstín / sytost / jas s barevnou dráhou), kapátko z videa (ověřeno: barva ze střechy), oblíbené barvy.
- OPRAVENO: Sekce Písmo v jednom řádku jako iOS (bublina, posuvník tloušťky se jménem váhy, kulatá kurzíva).
- OPRAVENO: Překlad: kolečko jazyků, ikony na tlačítkách, bez nadpisu uvnitř záložky.
- OPRAVENO: Export titulků je menu (Sdílet soubor SRT, Kopírovat jako text, u více stop podle jazyka).
- ZBÝVÁ: prohlížeč písem jako celá obrazovka (iOS v panelu), přepínače Material místo iOS.

## Postupy, kombinace a iOS chyby (noc 2, od 00:15)

Seznam případů z historie iOS chyb (59 případů a 10 postupů): `side-session-notes/.../android-15-02-ios-bug-tests.md`.

- OK postup 1: rozdělit, přechod Slide left, efekt VHS na druhém klipu, Zpět a Znovu, export Full HD. Export
  odpovídá (přechod s rozmazáním, VHS jen na druhém klipu), bez pádu.
- OPRAVENO postup 2: titulky, rozdělit klip, zrychlit půlku 2x, export. Rozdělení klipu zkrátilo řádek titulků přes
  místo střihu na 0,04 s ("ale cesta trvala" zmizel). Teď řádek pokračuje do druhého kousku. Test
  `SplitKeepsCaptionsTest`. **iOS má stejný kód** (`Captions.remapped`), čeká na opravu (roadmap).
  Po opravě: titulky drží, po zrychlení 2x jdou s klipem, export 7,4 s v pořádku.
- OK zátěž: rychlé tahání po timeline tam a zpět 80x, Play/Pause 25x, tahání za přehrávání, Zpět/Znovu 40x,
  rychlé otevírání panelů. Žádný pád, žádné ANR.
- OPRAVENO (iOS 47c14e78, aa768940): hlídání paměti. Řečový model zůstával v paměti navždy (appka 1 GB po
  titulcích). Při nedostatku paměti ho appka uvolní (a náhledy): 1012 MB > 270 MB, model se příště načte znovu.
- OPRAVENO (iOS e939244f): export zkontroluje volné místo a skončí hláškou místo pádu.
- OPRAVENO (iOS 4e76acc1): ťuk do prázdné timeline odznačí i Stack.
- OK postup 5 (část): obrázek z greenscreenu jako vrstva nad videem z iPhonu, Chroma key Green, Lens Blur na klip,
  náhled správně. Celý export s klíčem a rozmazáním projde. Export části: 3,2 s od 0:02.7, klíč i titulky
  správně. CHYBA (paritní session): v exportu části chybí závěrečná karta, s Lens Blur export části spadl na
  "Codec exception" emulátorového dekodéru, a část se počítá z renderu celé timeline (10+ minut). Nahlášeno.
- OK postup 6: rozdělení a hned násilné ukončení appky, po spuštění je úprava uložená.
- OK iOS 44 / 46: ztlumení klipu (-∞ dB) vydrží po znovuotevření, v exportu je ten klip tichý (změřeno), zbytek
  má zvuk.
- OK iOS 53: Zrušit export 4K projektu na 12 % vrátí na nastavení za ~5 s, bez pádu.
- OK iOS 55: Duplikovat projekt, v kopii smazat klip: originál beze změny.
- OK iOS 58 (kód): čas pod náhledem je samostatný kus UI, editor se při přehrávání nepřekresluje celý.
- Postup 4: Stack ze dvou klipů, Vrstvy (text a video vrstva do Stacku), Dadcam na Stack, export.
  OPRAVENO: při výběru vrstev Stacku zakrýval červený koš tlačítko Hotovo (bylo vidět jen "Do").
  JEN EMULÁTOR: export projektu s video vrstvou a Stackem padá na "Codec exception" dekodéru goldfish (při exportu
  vzniká přes 70 dekodérů za sebou a emulátor je odmítne, i s větším filler videem). Se softwarovým dekodérem
  (pokus, nesloučeno) export projde s 30 fps, ale ve 4,0 s je napůl černý a zelený snímek a náhled zčerná, což
  vypadá jako rozpad dekódování v emulátoru. **Na telefonu ověřit**: projekt se Stackem, video vrstvou a efektem
  na Stacku, export a snímek kolem 4 s.
- OPRAVENO (iOS 20653a34): po restartu služeb médií (zabité kodeky za přehrávání) náhled zůstal mrtvý s chybou až
  do znovuotevření projektu. Teď si postaví nový přehrávač a hraje dál (ověřeno: zabití mediaserveru a kodeků,
  za 1 s náhled zpátky, Play pokračuje).
- OK iOS 17: Zvuk z videa a pak titulky pro klip: slova jsou ("Škodou favorit, řidič byl příjemný...").
- OK iOS 48: Autotune zapnout, vypnout, zapnout rychle za sebou: za pár sekund "Hotovo".
- OK zátěž s Lens Blur: rychlé tahání po timeline 60x, přehrávání s taháním, Zpět/Znovu 30x: bez pádu a ANR.
- NEPRŮKAZNÉ iOS 24 (čárky po změně presetu): syntetický zvuk nemá čárky, přepínač nemá co změnit.

## Kritik 3 a titulky ze skutečných videí v appce

- Titulky v appce na Krystofových videích: IMG_1816 (24 s) "Číslo 5 aby toho nebylo málo přibylo 12 nových prisetů
  ..." (iOS "presetů"), IMG_1819 (49 s, hotovo za 21 s v emulátoru) skoro shodné s iOS, jen "který už je tří hodně
  času" místo "ušetří". IMG_1821 "aby si mohla" místo "mohl".
- Zjištění: zvuk, který appka dává modelu, je o 3 dB tišší a má proti přímému převodu z videa odstup jen 17 dB
  (Media3 mix a AAC). Na Macu stejný model na zvuku z appky napíše stejnou chybu, na přímém převodu správně.
  Normalizace hlasitosti to spolehlivě neřeší (hraniční slova se přelévají). **Další krok:** číst zvuk klipů pro
  titulky přímo z videí (bez AAC), Media3 jen pro složité případy (rychlost, Stack, odšumění).
- OPRAVENO: titulky čtou zvuk klipů přímo z videí (49 s řeči za 11 s místo 21 s, bez ztráty kvality); rychlost,
  křivky, pozpátku, Stack a odšumění dál přes export. Delší kusy pro model (55 s) jsem zkusil a vrátil: paměť
  1,79 GB místo 1,19 GB (měřeno na 49 s videu), slova stejná.
- VYSVĚTLENO "už je tří" (IMG_1819): zvuk z appky je teď stejný jako převod na Macu (odstup 61 dB), jen začíná
  o 2048 vzorků (43 ms) později, jak Android dekodér zahodí začátek AAC. Ten samý model na Macu dá "ušetří" při
  posunu 0 ms, "už letří" při 10 ms a "už je tří" při 21 a 43 ms. Je to hraniční slovo, ne chyba appky; iOS má
  v těch hraničních místech prostě štěstí. Vypnutí úpravy hlasitosti v AAC dekodéru (DRC) nic nezměnilo.
- OPRAVENO (kritik): kapátko se zruší, když se zavře panel nebo změní výběr, a barva jde do ovládání v jeho
  aktuálním stavu (dřív mohl pozdní ťuk přepsat starou kopii efektu); v liště je Zrušit.
- OPRAVENO (kritik): po chybě přehrávače se po obnovení zase přehrává, a pokusy se počítají znovu až po 4 s
  bez chyby (žádná nekonečná smyčka nových přehrávačů).
- OPRAVENO (kritik): tloušťka písma je jeden krok Zpět na tah, otevření Stylu neposouvá playhead dvakrát,
  tah titulků je jeden krok Zpět a pouhé ťuknutí nic nemění.

## Kritik 4 a další iOS případy (02:30 až)

- OK iOS 18: Zrušit hned při "Načítám zvuk" zastaví, žádná nová stopa, a další generování doběhne (49 s za 11 s).
- OK iOS 1: Play po rozdělení hraje od playheadu, ne od 0:00.
- OK iOS 15: rychlost klipu 1 a pak klipu 2, Zpět vrátí jen klip 2, druhé Zpět klip 1, Znovu obojí.
- OK iOS 12: Hlasitost > Všechny klipy bez změny nepřidá krok Zpět.
- OK iOS 49 (kód): Auto Mix ztlumené klipy a vypnuté zvuky vůbec nebere.
- OK iOS 20 (kód): klip bez zvukové stopy přidá ticho, žádná chyba "nejde přečíst zvuk".
- OPRAVENO iOS 6 (CL:321): ťuk na titulek skočil vždy na jeho začátek a ťuk na vrstvu, zvuk nebo klip playhead
  nehnul. Teď jako iOS `nearestEdge`: když playhead na vybraném není, jde na bližší okraj (začátek, když byl před
  ním, poslední snímek, když byl za ním), přehrávání se zastaví. Ověřeno: playhead 6,3 s, ťuk na titulek "40" >
  5,5 s (jeho konec); ťuk na klip vpravo > 2,0 s (jeho začátek).- OPRAVENO (nález při testu): dlouhý klip (delší než šířka obrazovky) končil na timeline dřív, než opravdu končí,
  a za ním byla prázdná mezera až k úchytu konce. Compose zmenšil blok na šířku obrazovky. Totéž by potkalo dlouhé
  vrstvy a zvuky (hudba). Teď má každý blok šířku podle svého času. Ověřeno: klip 1,7 až 9,8 s končí přesně u úchytu.
- OK iOS 19: titulky jen pro kousek 0,8 s s useknutým slovem "Přijel": Android napíše "Řeč nenalezena", iOS
  (FluidAudio na stejném kousku) vymyslí "Tinha". Celé slovo (kousek 1,2 s a víc) obě appky slyší.
- OK iOS 27: Upravit > Pokročilé, Křivky i HSL (červená odstín +75) mění obraz hned, Zpět vrátí.
- OK iOS 16: efekt VHS na klipu, tah nahoru (Kopírovat jako překryv): vrstva má VHS vybrané.
- OK iOS 8: začátek vrstvy jde chytit u horního i dolního okraje bloku.
- OK iOS 13: ořez Elipsa, náhled dál hraje.
- OK iOS 25: Mixed font drží druhé písmo na nejdelším slově titulku, neskáče na řečené slovo (stejně jako iOS).
- OK iOS 5: po desítkách scrubů a zoomů na projektech se střihy zůstala tlačítka "Přidat přechod", nic se samo nepřidalo.
- OK iOS 47 (měřeno): export projektu s klipy 1,58x, 1x, 1,19x. Zvuk klipu 1x sedí na 8 ms. Zrychlené klipy mají
  stálé zpoždění zvuku kolem 30 až 47 ms (stejné na začátku i na konci klipu, takže nic neujíždí jako na iOS).
  Na hranici postřehnutelnosti, **ověřit na telefonu** (rty a zvuk u zrychleného klipu).
- OK iOS 11: Zoom in na střihu 1, Použít na > Vybrat střihy > střih 2: oba střihy mají přechod a v exportu se oba
  přehrají. Na střihu 1 přijde přechod asi o 0,27 s po střihu, protože klip za ním začíná na začátku videa (není
  záznam před ním na půlku přechodu); stejné pravidlo jako iOS.
- EMULÁTOR: projekt se dvěma přechody po scrubu v náhledu zamrzne (Play nereaguje, starý snímek). Log:
  `c2.goldfish.h264.decoder` "config failed => CORRUPTED" při dvou souběžných stopách. Stejná třída jako zamrzání
  s videovrstvou. **Ověřit na telefonu.**
- OPRAVENO (kritik 4): přímé čtení zvuku pro titulky bere hlasitost Stacku (ztlumený Stack se nečte), u přechodu
  střih v půlce jako export (dva hlasy se nepřekrývají), umí 32bit (float) zvuk ze zvukové stopy, při chybě
  dekodéru zkusí export, ztlumený projekt hlásí "Není co poslouchat" místo "Řeč nenalezena" a zvuk, který začíná
  později než video, si drží čas.
- OPRAVENO (kritik 4): ťuk na vrstvu při vybírání vrstev Stacku (nebo v Použít na) už nehýbe playheadem, Stack
  jen z vrstev dostane playhead na svůj okraj, ťuk na titulek vždy zastaví přehrávání (iOS tapCaption) a
  přerušovaný rámeček při výběru stopy titulků má plnou délku i na dlouhém videu.
- OPRAVENO iOS 39 (dcb24087 a iOS playOnce): Android po výběru animace In / Out nic nepřehrál. Teď jako iOS: výběr
  animace (nebo puštění posuvníku délky) přehraje jednou začátek nebo konec (klip, Stack, vrstva, náběh z černé)
  a playhead se vrátí. Scrub nebo Pauza ukázku přeruší. Ověřeno: Slide up na začátku videa se přehraje a vrátí.
- OPRAVENO (iOS stackClips): při vytváření Stacku z klipů Android vybrané vrstvy (text, obrázek, video) zahodil a
  jeden klip s vrstvou Stack neudělal ("Vyber aspoň dva klipy"). Teď jako iOS: vrstvy nad klipy Stacku do něj
  patří, jeden klip s vrstvou nad ním Stack udělá, vrstva mimo dostane hlášku "Jen vrstva nad klipy Stacku se k
  němu může přidat". Ověřeno: klip 3 + text > Stack (1 klip, 1 vrstva).
- ROZDÍL iOS 41: Stack na Androidu nemá úchyty na zkrácení (iOS má), takže případ "zkrácení Stacku posune vrstvy"
  na Androidu nejde. Zapsáno do roadmap.
- OK iOS 18 a paměť: 49 s titulků na emulátoru, špička paměti 1,19 GB (20s kousky).
- OK iOS 56: import videa přes Soubory přidá jeden klip (nový projekt 8,9 s, jeden klip).
- OK iOS 57: 9x otevřít a zavřít projekt (tři projekty, scroll timeline): paměť 243 > 230 > 203 > 204 MB, nestoupá.
- OK zátěž nové logiky playheadu: 60 rychlých ťuknutí na titulky, vrstvy, klipy a prázdno za přehrávání s
  Play/Pauza mezi tím: bez pádu, bez ANR.

## Ráno 16. 12. (07:50 až): barvy, Písmo, Překlad, Export titulků, zátěž

- OPRAVENO: při úpravě stylu titulků zakrýval panel spodek videa, takže titulky dole (stopa na výšce 0,72) nebyly
  vidět. iOS má panel nejvýš na 47 % obrazovky a video se nad něj zmenší. Android teď stejně u všech panelů.
- OPRAVENO: nabídka barvy panel natáhla přes video. Teď ho překryje v jeho výšce (iOS panelMenu), Zpět ji zavře
  jako první.
- OPRAVENO: barva titulků se na videu změnila až po puštění posuvníku (iOS hned). Teď živě, jeden krok Zpět.
  Ověřeno: zelená během tažení, Zpět vrátí původní červenou.
- OPRAVENO: tloušťka písma (Montserrat Black > Extra Light) se mění živě během tažení jako iOS.
- OPRAVENO: při psaní titulku se celý editor zmenšil o klávesnici a video bylo malý čtvereček. Teď jako iOS:
  malý panel nad klávesnicí, video nad ním, řádek s kurzorem vidět.
- OPRAVENO: export titulků se dvěma stopami ve stejném jazyce dal oběma soubor "(cs)". Teď "Project (Czech 2).srt",
  v nabídce "Czech", "Czech 2" jako iOS. Ověřeno: sdílení stopy 2 vytvořilo `Project 16. 12. 01-52 (Czech 2).srt`.
- OK Písmo: bublina s názvem písma, prohlížeč písem na celou obrazovku, výběr Montserrat, tloušťka, kurzíva.
- OK Překlad: kolečko jazyků (abecedně, bez jazyka titulků), rychlé točení se zastaví na jazyku, nestažený jazyk
  ukáže "Italian isn't downloaded yet" a Stáhnout (37 MB), Přidat jako novou stopu / Nahradit jako iOS.
- OK zátěž nového rozložení: 15x rychle otevřít a zavřít panely, 12x za přehrávání, 10x psaní a schování
  klávesnice: bez pádu a ANR, přehrávání pak dál běží, paměť 250 MB.
- OK postup: titulky, živá změna barvy na červenou, export Full HD: export proběhl, bez pádu. (Moje ťuknutí na
  In / Out část nenastavilo, export měl celých 24 s; export části ověřila paritní session.)
- EMULÁTOR (už známé z noci 1): export videí s B-snímky má v emulátoru 9 až 16 snímků/s, video bez B-snímků plných
  30 (i s textovou vrstvou). Bez FrameDropEffect 9, takže to není naše nastavení. **Na telefonu ověřit** plynulost
  exportu z videa z iPhonu.
- OPRAVENO: nový text neotevřel klávesnici, takže psaní hned po přidání šlo nikam a slovo "Text" zůstávalo. Teď jako
  iOS focusNewText: klávesnice za 0,35 s, "Text" při psaní zmizí, prázdný text ho po schování klávesnice dostane
  zpět. Ověřeno: přidat text, napsat "Ahoj" > vrstva "Ahoj"; smazat vše a schovat klávesnici > "Text".
- OPRAVENO: posuvníky textové vrstvy ukazovaly číslo, měnily text až po puštění a dvojí ťuk nic nedělal (iOS bez
  čísla, živě, dvojí ťuk vrátí výchozí). Ověřeno: Velikost během tažení 0,273, Zpět 0,075, dvojí ťuk 0,075.
  Barvy textu, obrysu a boxu a tloušťka písma také živě. Vedle záložek je délka textu (3.0s) jako na iOS.
- KRITIK 5 (subagent, ranní změny): žádný pád ani smyčka. OPRAVENO: pořadí kroků Zpět při psaní a změně na jiné
  záložce (ověřeno: Zpět vrátí stín, pak text, pak přidání), přepnutí na jiný text během psaní, přidání textu při
  otevřené záložce Písmo, prázdný krok u tloušťky písma, smazání slova "Text" není samostatný krok, nabídka barvy
  nad krátkým panelem (Pozadí) má půl obrazovky, klávesnice při vyjíždění nepřekresluje panel každým snímkem.
- OK iOS 3 (podržet klip a přesunout na konec): přesun proběhl, editor reaguje, Zpět vrátí pořadí.
- OK iOS 7: timeline se zastaví na konci posledního klipu (9,8 / 9,8).
- OK iOS 10: zmrazený snímek odpovídá zdroji přesně v čase 3,39 s (rozdíl 2,3 proti 6,4 u 3,0 s).
- OK iOS 14: klíčové snímky ořezu (0 s 26 %, 2,24 s 54 %) drží i po zavření a otevření projektu.
- OK Překlad do angličtiny jako nová stopa (o řádek výš), Zpět ji odstraní. Presety titulků (Cinematic) i
  dlaždice animací v novém panelu v pořádku.

## Dopoledne 16. 12. (9:20 až 10:15): In / Out, zátěž, kombinace

- OK In / Out klepnutím: tlačítka vedle Play (jen když nic není vybrané, jako iOS) nastaví část 1,5 až 3,08 s,
  export se zeptá "Export the part / Export all" a výstup začíná přesně na 1,5 s zdroje (snímky sedí), 1,6 s plus
  závěrečná karta. Ranní neúspěch: byl vybraný titulek, takže tlačítka byla schovaná (stejně jako iOS), a můj skript
  nečekal na dialog. Chyba appky to není.
- OK rychlé scrubování za přehrávání: 60 rychlých tahů tam a zpět a 10x Play s tahem, bez pádu a ANR, paměť 363 MB.
- NEOVĚŘENO pinch zoom: vícedotykové události přes adb (sendevent i jako root) se k appce v tomto emulátoru
  nedostanou. **Na telefonu**: zoom dvěma prsty za přehrávání.
- OPRAVENO: záložky titulků a textu (Text, Styl, Překlad, Presety) a čipy sekcí stylu odjely při posunu seznamu
  pryč. Na iOS stojí nahoře nad posuvným obsahem. Teď stejně (`PanelHeader`).
- OK kombinace: rozdělit klip, Dadcam na klip 2, Stack z obou klipů, Nízká kvalita na Stack, barva a 2 řádky
  titulků, Zpět a Znovu po krocích ve správném pořadí, vynucené zavření appky a znovuotevření: vše uložené (2 klipy,
  Stack s efektem, Dadcam, 2 řádky). Titulky nad Stackem zůstávají ostré (efekt Stacku na ně nedopadá).
- **NA TELEFONU OVĚŘIT**: v tomto projektu (Stack s Nízkou kvalitou, Dadcam jen na klipu 2) ukazoval náhled vzhled
  Dadcamu i na klipu 1 (0 s i 1,8 s). Zároveň se náhled po přetočení na 18 s neobnovil (titulek z 12 s), takže jde
  nejspíš o zamrzání náhledu emulátoru s těžkými efekty. Kód skládá efekty po klipech správně. Export pro kontrolu
  běžel v emulátoru přes 10 minut (59 %), zrušen. Na telefonu: dva klipy, Dadcam jen na druhém, Stack z obou, Play
  a export, Dadcam smí být jen na druhém klipu.

