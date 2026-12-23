# BOMBOCUT pro Mac

Stav a plán Mac verze. Větev `mac`. Začato 2026-11-29.

## Jak to děláme

Mac Catalyst: ta samá appka (stejný kód jako iPhone a iPad), jen postavená pro macOS. Žádná druhá appka, žádný přepis. Na Macu vypadá jako iPad verze v okně, postupně ji "zmacujeme" (klávesy, menu, myš).

Proč ne zvlášť appka pro Mac (AppKit): byl by to přepis celé appky, měsíce práce a dvojí údržba. Catalyst dá funkční Mac verzi hned a každá novinka z iPhonu je automaticky i na Macu.

Nastavení (v `project.yml`):
- `SUPPORTS_MACCATALYST: YES`
- jen Apple Silicon (M1 a novější): modely na titulky a úklid hlasu na Intelu nejedou (Float16), Intel Macy navíc končí s macOS 26
- macOS 26 a novější: překlad titulků (Apple Translation) na Macu potřebuje macOS 26
- `Config/Info-mac.plist`: stejné jako `Info.plist`, jen macOS chce, aby appka otevírala soubory projektů "na místě" (appka je jen čte, nic nepřepisuje)
- stejné bundle ID jako iPhone: jedna appka a jeden záznam v App Store Connect, stejné projekty přes iCloud. **Mac má ale vlastní nákup** (rozhodnuto 2026-11-30, viz blok 07)

## Fáze

### 0. Postavit a spustit (hotovo 2026-11-29)
- [x] Mac build projde (Debug, bez podpisu, Xcode 27.2)
- [x] Appka se na Mac Studiu spustí: úvod, výběr jazyka, iCloud krok, stažení modelů "Později", domovská obrazovka, okno pro výběr souborů (nativní Mac okno)
- [x] CI: workflow "Build Mac app" (`.github/workflows/mac.yml`), pushnutý 2026-11-29 (gh už má právo "workflow")

### 1. Projít appku na Macu (další krok, Krystof)
**Nový testovací build 2026-11-30: `BOMBOCUT/backups/mac-test/BOMBOCUT-den.app`** (dvojklik, jmenuje se "BOMBOCUT test"). Postavený znovu večer 2026-11-30 z `mac` (commit be6803f): má všechno z bloků 01 až 05, 07 až 17 a 15b. Stopy (blok 06) v něm nejsou, ty jsou na větvi `mac-tracks`. Stejný sandbox a testovací ID jako noční build, iCloud a nákup v něm nefungují, paywall se neukáže. Kdyby macOS hlásil, že appku nejde otevřít: pravým tlačítkem > Otevřít. Navíc vyzkoušet:
- [ ] lišta nástrojů je mezi náhledem a timeline, timeline sahá až dolů
- [ ] workspace vlevo (v širokém okně): Média (klik, pravé tlačítko > Barva, Přesunout do složky, Nová složka, přetažení do složky, barevný proužek na klipu v timeline), Efekty a Přechody (klik), Assety
- [ ] Claude: Nastavení > Claude > zapnout, zkopírovat text do Claude Desktop (Nastavení > Developer > Edit Config), Clauda restartovat, otevřít projekt a napsat "co je v mém projektu v BOMBOCUT?", "vystřihni první dvě sekundy", "zpomal druhý klip na polovinu", pak Cmd+Z v BOMBOCUT
- [ ] záložky Média, Efekty, Přechody, Assety v horní liště (s názvy)
- [ ] lišta akcí: Střih, Titulky, Rámeček, Vzhled (Adjust první), Zvuk
- [ ] stavový pruh dole, velký přehrávač vlevo (tlačítko vedle Exportu u videa na výšku)
- [ ] panely vpravo (Text, Titulky, Adjust, Filtry): víc najednou, presety v mřížce (blok 16)
- [ ] Assety: kategorie vlevo, dlaždice vpravo, klik dá věc do projektu, vlastní obrázky a zvuky (blok 17)
- [ ] (nákup pro Mac jde vyzkoušet jen z Xcode, postup u bloku 07)

Předchozí build z noci:
Testovací build: **`BOMBOCUT/backups/mac-test/BOMBOCUT-noc.app`** (dvojklik, jmenuje se "BOMBOCUT test"). Je z noci 2026-11-29 a má všechno z bloků 01 až 05. Běží ve vlastním sandboxu jako skutečná Mac appka (vlastní testovací ID `cz.krechler.bombocut.mactest`, takže se neplete s budoucí opravdovou appkou a nic nepíše do Dokumentů). Není podepsaný Apple účtem, takže **iCloud a nákup v něm nefungují**, to je v pořádku. Kdyby macOS hlásil, že appku nejde otevřít: pravým tlačítkem > Otevřít. Starý `BOMBOCUT.app` (fáze 0) je bez sandboxu a vytvořil prázdné složky `Media` a `Projects` v tvých Dokumentech, můžeš je smazat. Vyzkoušet:
- [ ] import z Fotek a ze Souborů (Finder)
- [ ] přehrávání, střih, timeline (myš, trackpad: zoom dvěma prsty, posun)
- [ ] text, hudba, rychlost, keyframy
- [ ] titulky: stažení modelu (650 MB) a přepis
- [ ] úklid hlasu (Voice cleanup), stabilizace
- [ ] export: do Fotek a do souboru
- [ ] co je rozbité nebo divné: screenshot do `inbox/` s poznámkou "mac"

### 2. Zmacovat (Claude, noc 2026-11-29)
Krystof: "jedeme celou noc". Každý blok = vlastní session vnořená pod "Mac / 1.4 / Mac verze" (koordinace), jedna po druhé, ať si nelezou do stejných souborů. Práce jde do větve `mac`, která od 2026-11-29 stojí na `v1.4` (Mac vyjde s 1.4).

Už hotové z iPadu (ověřeno v kódu 2026-11-29): klávesové zkratky a menu Úpravy / Přehrávání (`App/KeyCommands.swift`): mezerník, Cmd+Z, šipky, Cmd+B střih, Cmd+D, Delete, Cmd+K keyframe, Cmd+E export, Cmd+= / Cmd+- zoom, F celá obrazovka, Return, Escape.

- [x] **01 Myš, trackpad a menu** (hotovo 2026-11-29): kolečko a trackpad v timeline (posun, zoom sevřením i Cmd+kolečko), kurzor nad úchyty klipů (šipky vlevo vpravo), J/K/L, menu File: New Project, Import, Export; Cmd+, Nastavení
  - Timeline: kolečko nahoru a dolů posouvá timeline (jako bokem), trackpad dvěma prsty bokem posouvá pás, sevření prstů zoomuje (kolem playheadu, jako na iPhonu). Cmd nebo Option + kolečko zoomuje kolem kurzoru: místo pod kurzorem zůstane pod kurzorem, playhead (je pořád uprostřed) se tím posune. Při přehrávání zoomuje kolem playheadu. (`Editor/TimelineView.swift`, `WheelScrub`)
  - Kurzor (jen Mac, `App/MacPointer.swift`): šipky vlevo vpravo nad úchyty klipů a nad kraji bloků v ostatních stopách (titulky, overlaye, zvuk), nad kraji ořezu v náhledu šipky vlevo vpravo nebo nahoru dolů (rohy beze změny). Ruka nad keyframy, přechody a zámkem Stacku. Catalyst nemá kurzor v SwiftUI, takže se `NSCursor` volá jménem za běhu.
  - J / K / L (menu Přehrávání): L přehraje, další L zrychlí na 2x a 4x. J přehrává pozpátku (další J rychleji), kde to náhled neumí, skočí o sekundu zpět. K zastaví. Funguje i na iPadu s klávesnicí.
  - Menu File: Nový projekt (Cmd+N, galerie Fotek, otevřená střižna se nejdřív zavře jako tlačítkem zpět), Importovat... (Cmd+I, ve střižně stejné jako tlačítko + v timeline, na domovské obrazovce výběr souborů), Export (Cmd+E). Cmd+, otevře Nastavení appky (menu BOMBOCUT). Platí i pro iPad.
  - Vyzkoušet na Macu: kolečko myši a trackpad v timeline (posun, sevření, Cmd+kolečko a Option+kolečko nad různými místy), kurzor nad úchyty klipu a kraji titulků / hudby, jestli kurzor nezůstává se šipkami viset, J/K/L (hlavně J pozpátku: plynulost a zvuk), menu File a Cmd+, i z otevřené střižny.
- [x] **02 Okno a texty** (hotovo 2026-11-29)
  - Okno: nejmenší 900 x 620, při úplně prvním spuštění 1280 x 860 uprostřed obrazovky (ověřeno na Mac Studiu). Potom si macOS pamatuje, kde a jak velké okno bylo. Titulek okna je BOMBOCUT, v otevřeném projektu jeho jméno. (`App/MacWindow.swift`)
  - Texty: Mac si bere vlastní verzi textu ("mac"), a když chybí, ukáže iPad text (ověřeno). Všech 19 textů, které mají iPad verzi, má teď i Mac verzi ("on your Mac", "v Macu"), EN i CS. U soukromí na Macu chybí "baterka". Navíc Mac verze tipů při importu (Optimalizovat úložiště Macu, Cmd+B a J K L místo "na iPadu") a hlášek "iPhone neumí přehrát" ("Mac neumí přehrát").
  - Otáčení, vibrace: na Macu se nic nemění (Mac se chová jako iPad, otáčení tam nic nedělá, vibrace se ignorují). "Needs an iPhone 15 Pro" se v appce nikde nepoužívá.
  - Vyzkoušet na Macu: první spuštění (smaž `defaults delete cz.krechler.bombocut macWindowPlaced`, pak otevřít), zmenšení okna na minimum (je střižna ještě použitelná?), titulek okna v projektu, texty v Nastavení > O aplikaci, u titulků a překladu.
- [x] **03 Soubory** (hotovo 2026-11-29, platí pro Mac i iPad)
  - Přetažení z Finderu: na domovskou obrazovku = nový projekt z videí a fotek (projekty `.bombocut` se přidají), do střižny = klipy na konec (stejně jako + a Soubory), hudba a zvuky do zvukových řádků. Při tažení se ukáže rámeček s nápisem. (`App/MacFiles.swift`)
  - Export: na obrazovce "Hotovo" vedle Sdílet tlačítko "Uložit do složky…" (systémové okno Uložit, ukládá kopii).
  - Projekt `.bombocut` dvojklikem: appka je pro ten typ souboru zaregistrovaná už od fáze 0 (`Config/Info-mac.plist`), otevře ho stejná cesta jako na iPhonu.
  - Vyzkoušet na Macu: přetáhnout jedno i víc videí na domovskou obrazovku, do střižny video, fotku a mp3, přetáhnout `.bombocut`, "Uložit do složky…" po exportu, dvojklik na `.bombocut` ve Finderu. Přetahování jsem nemohl vyzkoušet sám (nemám přístup k myši na Macu), jen build.
- [x] **04 Široká střižna** (hotovo 2026-11-29, jen Mac)
  - Panel nástroje (Úpravy, Rychlost, Titulky...) se na Macu otevře jako sloupec vpravo vedle náhledu, vysoký jako místo nad timeline. Timeline zůstává dole přes celou šířku, horní lišta (zpět, Export) zůstává. Zpět / znovu a keyframe tlačítka jsou v horním řádku panelu. Výběr objektu (sledování) zůstává dole, protože překrývá klipy, po kterých se posouvá. iPhone a iPad beze změny (`sideLayout` v `Editor/EditorView.swift`).
  - Ověřeno snímky z Mac buildu (Úpravy, Rychlost s křivkou, Titulky): panel vpravo, náhled vlevo, nic se nepřekrývá.
  - Nejmenší okno je teď 1100 x 760 bodů appky (Mac ukazuje iPad rozložení na 77 %, na obrazovce je to asi 850 x 585).
  - Vyzkoušet na Macu: otevřít různé panely (hlavně Text, Barvy a písma, které otevírají menu přes panel, Maska, Ořez, Přechody), psaní textu v panelu, zmenšené okno.
  - Nápad na později: iPad na šířku by mohl mít panel vpravo taky. Zatím ne, iPad je otestovaný tak, jak je.

Jak se Claude dívá na Mac rozložení bez přístupu k obrazovce: Debug build, `-demo <režim>` (např. `adjust`, `speed`, `captions`) a `BOMBO_SNAP=/cesta/snimek.png` (appka uloží snímek okna a skončí, `App/DebugSnap.swift`). Spouštět s `CFFIXED_USER_HOME` na testovací složku, jinak testovací build bez sandboxu píše do skutečných Dokumentů (`~/Documents/Media` a `Projects`, prázdné složky tam vytvořil test z fáze 0).

- [x] **05 Příprava vydání** (hotovo 2026-11-29, nic se nenahrávalo)
  - App Sandbox pro Mac (`Config/Bombocut-mac.entitlements`): síť (stažení modelů, ověření nákupu), soubory, které uživatel vybere nebo přetáhne, Fotky, mikrofon (komentář), stejný iCloud jako iPhone. Ověřeno: appka v sandboxu naběhne a otevře projekt.
  - Stejné bundle ID jako iPhone (`cz.krechler.bombocut`), kategorie Video, macOS 26+, ikona se pro Mac vyrobí sama z iPhone ikony.
  - `./upload.sh mac` udělá archive pro Mac a nahraje ho do App Store Connect. Poprvé nahráno 2026-12-04 (1.4, build 2612041055 z `mac-tracks` 5bb3f997), export s ručním podepisováním `Config/ExportOptions-mac.plist`, postup v `docs/app-store.md`.
- [x] **06 Stopy V1, V2... na Macu**: hotovo 2026-11-30 na větvi `mac-tracks`, podrobně v 2d níže.
- [x] **07 Nákup pro Mac** (rozhodnuto 2026-11-30, Krystof: "Mac zvlášť"; kód hotový 2026-11-30, v App Store Connect zatím nic): iPhone a iPad zůstávají za 9.99, Mac má vlastní jednorázový nákup, kdo má iPhone verzi, dostane Mac levněji. Pořád žádné předplatné a žádné zamčené funkce: na Macu se po zkoušce odemkne celá appka jedním nákupem.
  - Ceny (Krystof potvrdil 2026-11-30): Mac 24.99, Mac pro majitele iPhone verze 14.99.
  - Nové nákupy (non-consumable, Family Sharing on): `cz.krechler.bombocut.mac` (plná cena), `cz.krechler.bombocut.mac.upgrade` (sleva, appka ho nabídne jen tomu, kdo má `cz.krechler.bombocut.full`), `cz.krechler.bombocut.mac.trial` (cena 0, vlastních 7 dní na Macu, aby zkouška z iPhonu nespotřebovala tu na Macu).
  - V kódu (`App/Purchases.swift`): na Macu odemyká `mac` nebo `mac.upgrade`, na iPhonu a iPadu `full` jako teď. Návrh: koupě pro Mac odemkne i iPhone (kdo zaplatil víc, má všechno).
  - Paywall na Macu ukáže správnou cenu a u majitelů iPhone verze slevu. Testovací `Bombocut.storekit` dostane nové nákupy.
  - K ověření před stavbou: Apple v dokumentaci nepíše výslovně, že jeden záznam appky smí mít nákup platný jen na Macu. Technicky to jde (appka sama rozhoduje, který nákup co odemyká), ale riziko je v review. Ověřit dotazem na Apple Developer Support. Když by to neprošlo, záloha je samostatný záznam pro Mac (jiné bundle ID, Mac jako placená appka), projekty přes iCloud by šly sdílet dál přes společný iCloud kontejner.
  - Krystof v App Store Connect: založit tři nové nákupy, nastavit ceny.
  - Postaveno 2026-11-30: pravidla co co odemyká jsou v `PurchaseRules` (`App/Purchases.swift`), testy v `Tests/PurchaseRulesTests.swift`. Na Macu odemyká `mac` nebo `mac.upgrade`, zkouška běží z `mac.trial`. Na iPhonu a iPadu odemyká `full` jako dřív a navíc i koupě pro Mac. Kdo má `full`, tomu Mac nabídne `mac.upgrade` (14.99) s větou "BOMBOCUT máš na iPhonu, takže Mac verzi máš levněji". Mac si pamatuje koupi a zkoušku pod vlastními klíči (`ownedMac`, `trialStartMac`). Obnovení nákupu funguje pro všechny.
  - Jak to vyzkoušet bez App Store: Debug build z Xcode paywall přeskakuje (vše odemčené). Pro test paywallu na Macu: v Xcode Product > Scheme > Edit Scheme > Run > Build Configuration přepnout na Release (StoreKit soubor `Bombocut.storekit` už schéma má), spustit na "My Mac". Bez nákupu paywall ukáže 24.99. V Xcode Debug > StoreKit > Manage Transactions jde přidat koupi `full`, pak má Mac nabídnout 14.99. Potom Build Configuration vrátit na Debug.

### 2d. Den 2026-11-30 (Claude samostatně, Krystof testuje až 2026-12-01)
Krystof: "věnuj se zatím projektu samostatně". Řídí session "Mac / 1.4 / Mac verze", každý blok je vlastní session pod ní, po jednom, každý pushuje na `mac`.
- [x] **07 Nákup pro Mac** (kód, StoreKit testovací soubor, paywall, hotovo 2026-11-30). Ověření u Applu a založení nákupů v App Store Connect zůstává na Krystofovi.
- [x] **08 MCP 1: příkazová vrstva** v appce (příkazy nad projektem a střižnou, každý = jeden krok zpět), čtení projektu a titulků. Hotovo 2026-11-30.
- [x] **09 MCP 2: spojení** (Claude Desktop a Claude Code), zapínání v Nastavení, text o soukromí. Hotovo 2026-11-30, bez pomocného programu (viz 2c).
- [x] **10 MCP 3: úpravy přes Clauda** (opravit titulky, střih podle přepisu, smazat, přesunout, rychlost, hlasitost, text, snímek z videa, otevřít export). Hotovo 2026-11-30. Export spustí uživatel sám na obrazovce exportu.
- [x] **11 Lišta nástrojů mezi náhledem a timeline** (inbox: Split, Filters, Effects... nemají být úplně dole, ale mezi přehrávačem a timeline). Jen Mac. Hotovo 2026-11-30 (`toolbarAbove` v `Editor/EditorView.swift`). Při výběru objektu ke sledování (trackPick) se lišta vrátí dolů, protože ten panel kryje všechno pod pásem klipů.
- [x] **12 Workspace vlevo nahoře** (inbox): prázdné místo vlevo od náhledu dostane panel, nad ním řada ikonek: 1) Média (vlastní složky, barvy klipů), 2) Efekty, 3) Přechody, 4) Assety (zatím prázdné, pro budoucí knihovnu). Jen Mac. Držet jednoduché a hravé, žádný strašidelný software jako DaVinci. Hotovo 2026-11-30 (`Editor/Workspace.swift`, `Model/MediaBin.swift`):
  - Ukáže se, když je okno dost široké (od zhruba 1000 bodů na obrazovce Macu), jinak zůstane jen náhled a panel vpravo.
  - Média: všechny soubory projektu s náhledem, délkou a kolikrát jsou použité. Klik = playhead na první použití a výběr. Pravé tlačítko: Barva, Přesunout do složky, Přidat na konec. Tlačítko Nová složka, složky jde sbalit, přejmenovat, smazat (soubory zůstanou), soubor jde do složky i přetáhnout. Barva se ukáže i jako proužek na klipech v timeline.
  - Složky a barvy se ukládají do projektu (`mediaBin`), takže přežijí cestu na iPhone a zpět (iPhone 1.4 je nese, jen je neukazuje).
  - Efekty: klik dá efekt na vybraný klip (druhý klik ho sundá). Přechody: klik dá přechod na střih nejblíž playheadu. Assety: zatím jen "chystá se".
  - Vyzkoušet na Macu: barva a složky na pravé tlačítko, přetažení souboru do složky, klik na efekt a přechod, Cmd+Z.
- [x] **13 Stavový pruh dole** (inbox, hotovo 2026-11-30, jen Mac, `Editor/MacStatusBar.swift`): u spodní hrany okna často vyjíždí schovaný Dock, takže tam není nic, na co se kliká často. Místo toho tichý pruh: vlevo název projektu, vpravo vytížení procesoru, paměť (použitá / celková) a volné místo na disku (obnovuje se po 2 s), v rohu ikonky Úložiště a Nastavení. Timeline je teď o pruh výš.
- [x] **14 Velký přehrávač vlevo pro vertikální video** (inbox, hotovo 2026-11-30, jen Mac): u projektu na výšku je v horní liště vedle Exportu nové tlačítko (obdélník s levou půlkou). Zapne rozložení: video vlevo na celou výšku okna, vpravo workspace, otevřený panel, lišta nástrojů a timeline. Volba se pamatuje. Ukáže se od šířky okna zhruba 1000 bodů appky, u videa na šířku se nenabízí. Při výběru objektu ke sledování se dočasně vrátí běžné rozložení (ten panel kryje celý spodek okna). Ověřeno snímky z Mac buildu.
- [x] **15 Lišta akcí na střed, skupiny a barvy** (Krystof, hotovo 2026-11-30, jen Mac, `Editor/ToolGroups.swift`): ikony v liště mezi náhledem a timeline jsou vycentrované (dlouhá řada se dál posouvá od levého kraje). Akce jsou seřazené do skupin podle toho, s čím souvisí, mezi skupinami slabá svislá čárka: Střih (Split, Speed, Freeze, Reverse, Duplicate, Stack...), Text a titulky, Rámeček (Transform, Fill, Reset, AutoZoom, Track, Aspect), Vzhled (Adjust, Filters, Effects, Mask, Transition, Background...), Zvuk (Volume, Speech, Remove silence, Audio, Voiceover, Auto Mix...), na konci Disable. Uvnitř skupiny zůstává pořadí jako na iPhonu. Ikony mají jemnou barvu skupiny (Střih bílá, Vzhled levandulová, Rámeček nebeská, Text růžová, Zvuk jantarová), limetková dál značí, co je zapnuté. Barvy jdou vypnout jedním přepínačem `ToolGroup.colorsOn` (v Debug buildu i `-macToolColors NO`). Krystof 2026-11-30: barvy nechat. iPhone a iPad beze změny.
- [x] **15b Pořadí skupin a Adjust** (Krystof 2026-11-30): Text a titulky hned za Střihem, Vzhled až za Rámečkem (přehozené). Adjust je na Macu v liště vždycky jako první ve Vzhledu, i v jednoduchém režimu (na iPhonu jen v Pro). Hotovo 2026-11-30.
- [x] **Import SRT přetažením** (inbox, hotovo 2026-11-30, z `v1.4`): .srt z Finderu pusť kamkoli do střižny (i na timeline). Bez titulků vznikne nová stopa, s titulky se zeptá: Nahradit titulky v této stopě, Přidat do této stopy, Nová stopa titulků. Tlačítka Importovat SRT (panel Titulky, nástroje stopy titulků) přišla z `v1.4` (`App/MacFiles.swift` `isSubtitles`, `Editor/EditorView.swift` `dropped`).
- [x] **06 Stopy V1, V2 na Macu** (s funkcemi stop z inboxu: zamknout, vypnout video, u zvuku Solo a Mute, hlasitost stopy, ve stylu BOMBOCUT). Hotovo 2026-11-30 na vlastní větvi `mac-tracks` (= `mac` + `v1.4-tracks`). **Do `mac` se sloučí až po otestování `v1.4-tracks`** (stopy se nesmí dostat do `mac` dřív než do `v1.4`).
  - Vlevo od timeline je na Macu sloupec hlaviček zarovnaný s řadami: nahoře titulky (C1, C2...), pak řady vrstev (V2 hned nad klipy, V3, V4... nahoru), klipy V1 a zvukové řady (A1, A2, A3). Tlačítko + vedle timeline zůstává. (`Editor/TrackHeaders.swift`)
  - Video řady a titulky: oko (skrýt) a zámek. Zvukové řady: malá lišta hlasitosti (táhnout do stran, dvojklik = 100 %), M (Mute), S (Solo) a zámek. Zapnuté tlačítko má barvu (oko modrá, zámek oranžová, M červená, S limetková), vypnuté je šedé.
  - Skrytá řada: v náhledu ani v exportu se nekreslí, v timeline je průhledná. Zvuk videa ve skryté řadě hraje dál (jako v DaVinci). Skrytá V1 = místo klipů jen pozadí, vrstvy a titulky zůstanou.
  - Mute ztlumí řadu, Solo: hraje jen sólo řady (zvuk klipů a videí ve vrstvách se ztlumí taky), Mute má přednost před Solo. Hlasitost řady se násobí s hlasitostí každého zvuku. Platí v přehrávání i exportu. Řada, která není slyšet, je v timeline průhledná.
  - Zamčená řada nereaguje na klik ani tažení, výběr v ní se zruší, nic se do ní nepřetáhne. Klik na ni ukáže "V2 je zamčená". Na iPhonu (bez hlaviček) druhé klepnutí hned potom řadu odemkne.
  - Stavy se ukládají do projektu (`Project.trackStates`, klíče "v1", "v2", "a1", "c1"), takže je iPhone respektuje taky (přehrávání, export, zámek). Každá změna je jeden krok zpět. Když se řady přečíslují (smazaná vrstva, zvuky se přeskládají), stav jde s bloky své řady (`carryTrackStates`). Testy `Tests/TrackStateTests.swift`.
  - Titulky z řeči (generování) poslouchají dál všechno, i ztlumené řady.
  - Android stavy řad zatím ignoruje (projekt otevře, ale ztlumí / skryje nic).
  - Vyzkoušet na Macu (build z větve `mac-tracks`): projekt s textem nebo videem ve vrstvě a hudbou. Oko u V2 (vrstva zmizí z náhledu, exportovat a zkontrolovat), oko u V1, M a S u zvukových řad (poslechnout, i s videem ve vrstvě), lišta hlasitosti a dvojklik, zámek (klik a tažení nic neudělají, hláška), Cmd+Z po každém přepnutí, smazat spodní vrstvu (stav vyšší řady se posune s ní), otevřít projekt na iPhonu (skryté a ztlumené platí i tam).

Pořadí: 07, 11, 08, 09, 10, 12, 06. Na konci dne nový testovací build `BOMBOCUT/backups/mac-test/` pro Krystofa a seznam, co zkusit.

Výchozí volby k MCP, které Claude zvolil sám (Krystof může změnit): první umí číst projekt, timeline a titulky, opravit titulky, stříhat podle přepisu a exportovat. Snímky z videa Claude vidí, jen když si o ně řekne. Celé MCP je v základu vypnuté.

### 2e. Večer 2026-11-30 (Krystof po screenshotech)

- [x] **12b Záložky workspace v horní liště s názvy** (Krystof: ikonky vlevo nahoře jsou moc kryptické). Média, Efekty, Přechody, Assety jsou teď tlačítka s ikonou a názvem v horní liště střižny hned za šipkou zpět (`WorkspaceTabs` v `Editor/Workspace.swift`). Panel pod nimi začíná rovnou obsahem. Hotovo 2026-11-30.
- [x] **16 Panely na Macu využijí místo** (Krystof: na iPhonu je v menu hodně záložek, Text, Captions, všude kde jsou presety; na Macu nemá být půlka panelu prázdná a zbytek nacpaný záložkami). Jen Mac, iPhone a iPad beze změny. Hotovo 2026-11-30: panel vpravo dostane `panelSide` (`App/Pad.swift`), každý panel si podle něj na Macu přeskládá ten samý obsah, nic se nekopíruje.
  - Text: bez záložek. Nahoře slova, pod nimi Presety (mřížka 4 vedle sebe), Písmo, Styl (v režimu Pokročilý), každé s nadpisem a tenkou čárou.
  - Titulky: záložky jen Text, Styl, Přeložit. Styl = Presety (mřížka 4) a pod nimi Animace (mřížka 3), Layout, Písmo, Barva, Obrys, Stín, Pozadí, bez malých záložek sekcí. Layout je pořád vidět, takže titulky jdou v náhledu rovnou táhnout.
  - Úpravy: Základní a Efekty ukážou všechny posuvníky najednou (ikona, název, hodnota), změněné mají limetkovou ikonku. Extra posuvníky efektu (Bloom, Halation, Grain) se ukážou pod ním, až je efekt zapnutý. Pokročilý ukáže Křivky i HSL pod sebou.
  - Filtry: kategorie se zalamují (všechny vidět, na každou jde pustit filtr), dlaždice 3 vedle sebe.
  - Přechod a Animace (text, vrstva, klip): volby jako mřížka místo pásu do strany.
  - Prolnutí, Maska (druh, chroma key), Vodítka a menu Písmo: pilulky se zalamují, Vodítka 2 vedle sebe.
  - Nové demo režimy pro snímky: `filters`, `fx`, `volume`, `textanim`, `textblend`.
  - Zůstává (pro další session): Rychlost (Stálá / Křivka je přepínač režimu, ne záložky, nechal jsem), oblíbené barvy v `ColorControl` (pás do strany), Řeč, Pozadí, Zvuk, Auto mix a Ticho jsem prošel jen v kódu (nemají záložky ani presety). Panel Text nemá zatím žádné vestavěné presety, takže u nového uživatele je v mřížce jen Uložit (návrh: přidat pár startovních jako u titulků).
- [x] **17 Asset browser** (Krystof: "ikonka nahoře vlevo + kategorie pak jako side panel v menu/okně samotném"). Hotovo 2026-11-30, jen Mac (`Editor/AssetBrowser.swift`, `Model/AssetCatalog.swift`, testy `Tests/AssetCatalogTests.swift`):
  - Záložka Assety v horní liště otevře prohlížeč: vlevo uvnitř sloupec kategorií (jako boční panel Finderu), vpravo mřížka dlaždic. Kategorie si pamatuje. Když je okno dost široké, workspace se pro Assety rozšíří z 300 až na 460 bodů (video si nechá aspoň 700 bodů vedle otevřeného panelu). V úzkém okně má sloupec kategorií jen ikonky s malým názvem. Ve velkém přehrávači vlevo (tallLayout) bere prohlížeč všechno místo, které nechá otevřený panel.
  - Text: Nový text a tvoje uložené presety textu (ze záložky Presety u textu, sdílené mezi projekty). Klik: vybraný text dostane vzhled (zůstane, kde je), jinak přibude nový text s tím vzhledem na playheadu (jeden krok zpět).
  - Titulky: tvoje styly titulků (Clean, Punch, Box a vlastní). Klik dá styl titulkům, stejně jako v panelu Titulky (čárky a přirozené zalomení zůstávají tvoje). Bez titulků to jen řekne "Nejdřív udělej titulky".
  - Filtry: Moje (uložené filtry a importované LUTy), Filtry, Apple Log, s náhledem na vybraném klipu. Klik dá filtr na vybraný klip, vrstvu nebo skupinu, druhý klik ho sundá.
  - Efekty a Přechody: stejně jako záložky Efekty a Přechody (efekt na vybraný klip, přechod na střih nejblíž playheadu).
  - Skupiny (Stacks): skupiny v projektu s náhledem a délkou, klik na ni skočí a vybere ji.
  - Zvuky a Obrázky: nahoře co projekt už používá (klik přidá znovu na playhead), dole Moje knihovna.
  - Druhá část, vlastní knihovna napříč projekty: hotovo pro obrázky a loga, hudbu a zvuky. Leží v `Application Support/Library` jen na tomhle Macu (nic se nikam neposílá, zatím ani do iCloudu). Plní se přetažením souborů z Finderu do kategorie Zvuky nebo Obrázky, nebo pravým tlačítkem na zvuk či obrázek z projektu: "Nechat v mé knihovně". Klik dá věc do projektu, projekt si vezme vlastní kopii, takže "Odebrat z mé knihovny" (pravé tlačítko) žádný projekt nerozbije. Uložené vzhledy (filtry, styly textu a titulků) vlastní složku nepotřebují, ty už jsou sdílené mezi projekty.
  - Nestihlo se: přetahování dlaždic z prohlížeče na timeline (teď jen klik), knihovna přes iCloud na další Mac, tlačítko "Přidat soubory…" (teď jen přetažení z Finderu). Panel Titulky má vlastní kopii logiky stylu, sjednotit s `Captions.applying` až po bloku 16 (ten panely předělává).
  - Vyzkoušet na Macu: Assety v horní liště, proklikat kategorie, klik na styl textu s vybraným textem i bez, styl titulků, filtr na klip a znovu (sundá), skupinu, přetáhnout logo a mp3 z Finderu do Obrázků a Zvuků, klik na ně (přidá do projektu), pravé tlačítko Nechat v mé knihovně a Odebrat, Cmd+Z po každém kliku, úzké okno, velký přehrávač u videa na výšku.

### 2f. Inbox 2026-11-30 večer: první test na Mac Studiu s 4K monitorem
Krystof: "Funkčně zatím super, ale nedá se to používat." Vizuál a UX jsou teď slabé. Držet jednoduché a hravé, žádný strašidelný software jako DaVinci. Screenshoty v `../inbox/` (mimo git).

- [x] **18 Research desktopových střihaček a plán předělání Mac verze** (hotovo 2026-11-30, nic se nestavělo): plán je hned pod tímto seznamem ("Plán z bloku 18"), podle něj jdou bloky 19, 20 a 22.
- [ ] **19 Velikost a pořádek v editoru** (po 18). **19a hotovo 2026-12-01** (`mac`, `App/MacMetrics.swift`): Zobrazení > Velikost ovládání (Normální / Větší / Největší, výchozí Větší na obrazovce širší než 2000 bodů), větší horní lišta, lišta akcí, záložky workspace, čas a přehrávání pod náhledem, stavový pruh, název panelu a nadpisy sekcí. Každé ovládání na jednom místě: přehrávání, předchozí / další střih, čas a celá obrazovka pod videem, zpět / znovu vlevo v liště akcí, klíčový snímek (se šipkami), křivka, koš (šedý, červený pod myší) a zoom timeline vpravo. Na Macu pryč fajfka, plovoucí zpět / znovu a klíčový snímek nad panelem, panel má nahoře název a křížek. Táhla šířky workspace a panelu (pamatuje se, dvojklik vrátí). Nestihlo se: text uvnitř panelů neroste (Catalyst ignoruje Dynamic Type, viz decisions), název projektu uprostřed horní lišty (je v titulku okna a ve stavovém pruhu). Vyzkoušet na Macu: menu Zobrazení > Velikost ovládání, tažení hran workspace a panelu, zpět / znovu / klíčový snímek / koš v liště, Delete, Esc a klik do prázdna ruší výběr. **19b hotovo 2026-12-01 na `mac-tracks`** (do `mac` až s `v1.4-tracks`): čas 0 vlevo, playhead jezdí a stránkuje, kolečko posouvá pohled, Cmd + kolečko zoom kolem myši, výšky řad podle tabulky (titulky 50, vrstvy 44), titulky ve vlastním pásu, Option + kolečko a posuvník nad hlavičkami = výška řad, táhlo výšky timeline nad lištou akcí (38 %, nejmíň 220), svislé posouvání řad pod pravítkem, hlavičky 150 / 13, + v hlavičkách místo ostrůvku, větší štítky. Nestihlo se / další: Shift+Z celý projekt do okna, automatické posouvání pohledu při tažení myší za kraj. Vyzkoušet na Macu: kolečko (posun), Option + kolečko (výška), Cmd + kolečko (zoom), tažení čáry nad lištou, přehrávání za pravý kraj, klik a tažení na pravítku. Původní zadání: na 4K je všechno mikro. Všechny ikony 2x až 3x větší, větší záložky workspace, hlavičky stop a štítek "Vrstva úprav", vyšší timeline, prázdné místo mezi workspace a playerem využít. Sjednotit zdvojené ovládání (undo a klíčový snímek nahoře vpravo, přehrávání a klíčový snímek dole vlevo, undo / redo / celá obrazovka dole vpravo, červený koš). (mac-editor-titerne-poznamky.webp)
- [x] **20 Onboarding v malém okně** (hotovo 2026-12-01: okno 720 x 560 uprostřed, po dokončení se zvětší na 1280 x 860, header art z postaviček appky, jazyky jako mřížka, Základní / Pokročilý jako karty, paywall ve dvou sloupcích, paywall po zkušební době a otázka na iCloud jako karta uprostřed velkého okna; snímky přes `-demo welcome / uimode / cloudsetup / langsetup / paywall / expired`) (po 18): malé okno uprostřed jako okno s aktualizací v DaVinci, políčka blízko sebe. Úvod bez věty o titulcích ve 25 jazycích, jen claim "vše offline, bez serverů, účtu a sběru dat", obrázek header art užší a vyšší. Jazyky, iCloud a Základní / Pokročilý ve stejném okně. Krok "Kolik toho chceš vidět" předělat. (mac-onboarding-1 až 4, mac-onboarding-header-art.webp)
- [x] **21 Opravy: scrub tažením a Enter** (hotovo 2026-11-30, `mac` e19e83c): klik a tažení myší v timeline (nad klipy i na klipu) posouvá playhead. Enter potvrzuje výběr, funkce a dialogy jako hlavní tlačítko. (mac-timeline-scrub-tazenim.png)
  - Timeline (jen Mac, `MouseScrub` v `Editor/TimelineView.swift`): klik na pravítko dá playhead na to místo (výběr zůstane), klik do prázdného místa taky a zároveň zruší výběr. Tažení kdekoli (pravítko, prázdné řádky, po klipu) skočí na místo, kde jsi zmáčkl, a pak playhead jede s myší (doprava = dál v čase), pás klipů se posouvá pod ním. Krátký klik na klip ho dál jen vybere. Úchyty, přesun klipu (podržet a táhnout), tah rovně nahoru (klip do vrstvy) a ořez mají přednost. Ověřeno na Mac Studiu v Debug buildu: tažení nad klipy, po klipu, klik na pravítko, klik na klip vybírá.
  - Enter: v editoru už fungoval (menu Přehrávání > Hotovo zavře panel, potvrdí výběr nebo Slip, ověřeno). Nově na Macu potvrzuje dialogy (Uložit, Přejmenovat, Pokračovat, Stáhnout, OK), sheety a úvod (Export, Hotovo v Nastavení, Úložišti a O aplikaci, Pokračovat v úvodu a iCloudu, Stáhnout jazyky, zkouška zdarma / koupit). Mazací dialogy Enter nepotvrdí, jen Escape zavře. Když je nad editorem dialog nebo Nastavení, menu Hotovo Enter nebere. Enter v dialozích jsem nezkoušel klávesnicí (nástroj neumí poslat klávesu do sheetu v pozadí), je to standardní "hlavní tlačítko" macOS: vyzkoušet (Krystof).
  - Vyzkoušet na Macu: tažení po timeline a po klipu, klik na pravítko, přesun klipu (podržet a táhnout) a úchyty jestli fungují jako dřív, Enter v přejmenování projektu, v Nastavení, v Exportu a v úvodu.
- [x] **22 Graf editor v timeline** (hotovo 2026-12-01 na `mac-tracks`, `mac` s bloky 25a, 25b, 26 a 27 do `mac-tracks` sloučen týž den: Ctrl+V v menu Klip, snímky `scripts/mac-kritik.sh` 26 a 27 = pruh Animace, kroky a, b, c; d volné úchyty podle Krystofa zatím ne): pruh Animace pod klipy (Ctrl+V, tlačítko křivky v liště, tlačítko na vybraném klipu, Esc nebo křížek zavře), kosočtverce všech keyframů, křivky hodnot ze skutečného výpočtu přehrávání (`Model/AnimGraph.swift`, test proti kompozici), víc hodnot najednou, hodnoty na playheadu v hlavičkách. Výběr klikem, Shift, Cmd a obdélníkem, tažení v čase a hodnotě (Shift jeden směr), pravé tlačítko tvar úseku a zpomalení, Delete, dvojklik přidá, Option + kolečko zoom hodnot, výška pruhu tažením. Rychlostní křivka v témže pruhu. Klipy, vrstvy i Stacky. Vyzkoušet na Macu: tažení keyframu a bodu rychlosti, pravé tlačítko, Shift a Cmd klik, obdélník, Delete, Cmd+Z. Nestihlo se / další: přesné číslo dvojklikem na bod, šipky a G / T / B klávesy jako v Blenderu, přichytávání k playheadu, rychlost video vrstev, volné úchyty (d). Původní zadání (po 19): křivky rychlosti a klíčových snímků přímo v timeline pod klipem, dá se otevřít a zavřít, úpravy myší. Na Macu jiné a lepší než na iPhonu. Inbox 2026-12-01: hlavní vzor funkčnosti je Blender (Graph Editor). Graf musí odpovídat tomu, co se opravdu animuje (skutečné hodnoty a interpolace, ne ilustrace). Promyslet UI: výběr keyframů, posun, úchyty křivek, typy interpolace, zoom os.
- [x] **19b doplněk z inboxu 2026-12-01** (hotovo 2026-12-01 na `mac-tracks`) (patří do 19b na `mac-tracks`): stopy textů a titulků rozhodně vyšší, stopa titulků oddělená od ostatních stop, vertikální zoom timeline. Nejmenší displej je 13" MacBook.

- [x] **30 Písmo, velikost ovládání, titulky a úvodní obrazovky** (hotovo 2026-12-02, `mac-tracks`, Krystof po testu na 4K 2. 12.). Jen Mac, kromě opravy presetů titulků (všude).
  - Písmo: jedna škála 11 / 12 / 13 / 15 / 17 / 22 / 28 bodů na obrazovce (`App/MacText.swift`), všechny `.font(.caption)`, `.body`... v appce jdou přes `Font.p...` (na iPhonu beze změny), pevné velikosti na domově a v úvodu přes `.ms()` (přichytí se ke škále). Váha medium jako na iPhonu (Mac měl regular, proto "placeholder"). Rodina zůstává systémová jako na iPhonu.
  - Velikost ovládání: výchozí Normální všude. Při prvním otevření projektu karta "Jak velké má být ovládání?" se třemi náhledy (`App/MacSizeChooser.swift`, `-demo sizechoose`), pak Zobrazení > Velikost ovládání.
  - Titulky: snímky iPhone simulátoru a Macu (`-demo captionsframe`, Punch, 2,05 s) jsou po přepočtu stejné, render je jeden (`CaptionRenderer` kreslí do obrazu videa, 77 % na něj nemá vliv). Příčina horšího vzhledu: nový Mac neměl presety (Clean, Punch, Box), protože příznak `presetsSeeded` přišel přes iCloud bez souboru. Opraveno v `TemplateStore.load`. Snímky `BOMBOCUT/assets/mac-kritik/mac-30-titulky/`. Zbývá (sessions 28 a 29): na Macu je video menší část okna, takže titulky působí menší.
  - Domov: lišta BOMBOCUT + Úložiště, Nastavení, O aplikaci s názvy, Projekty v mřížce náhledů 16:9, dlaždice Nový projekt (Soubory, Fotky, přetažení), řazení, výběr víc projektů. Jeden styl tlačítek `MacPill` (kapsle 30, 13 semibold) i v úvodu a v kartě velikosti.
  - KRITIK úvodu (`KRITIK_ONLY=uvod scripts/mac-kritik.sh`, snímky `BOMBOCUT/assets/mac-kritik/mac-30-kolo1` až `mac-30-kolo3-oprava`):
    - Kolo 1 (19 nálezů, 2 x P1): náhledy projektů na výšku, dlaždice Nový projekt zmáčknutá, každá obrazovka jiná tlačítka (kapsle 25 a 30, obdélníky 31), okraje 22 až 32, zaoblení 8 až 16, popisky ukázek nástrojů 6 až 8 bodů, text bety pro iPhone, BOMBOCUT mimo škálu. Opraveno 16, nechané U-16 (posuvník velikosti náhledů), U-18 (paywall), hledání projektů.
    - Kolo 2 (15 nových, 3 x P1): malé dlaždice na 4K, karta velikosti přetéká a ukázky useknuté v půlce ikon, tečky kroků skáčou, okraj úvodu 22. Opraveno 11, nechané V-11 (ikona jen u iCloudu), V-12 (přepínače velikosti iOS, sdílené s iPhonem), V-13 (věta o offline dvakrát), V-15.
    - Kolo 3: soudržnost 7/10 (kolo 1 odhadem 4/10). Nové: tečky kroků pod tlačítkem nákupu na paywallu (P1, opraveno), popisky Pokročilého zmenšené (opraveno, 5 sloupců), dlaždice na 4K pořád úzké (opraveno, 320 až 480), prázdná spodní půlka kroků Režim a iCloud (ukázky vyšší), paywall má čtyři limetkové věci, "Obnovit nákup" holý text, banner bety jinak široký než mřížka (nechané na příště).
    - Doporučení kritika: nepoužívat `minimumScaleFactor` v úvodu, zaoblení na jednom místě v `MacMetrics` (karta 12, dialog 16, vnitřní 8), před "natvrdo uprostřed" projít všechny kroky.
  - Druhá dávka (noc 2026-12-02, zadání od Mac mastera): hledání projektů na domově (pole vedle řazení, Cmd+F, bez ohledu na velikost písmen a diakritiku), banner bety přes celou šířku, paywall s jedinou limetkovou akcí (druhý řádek nadpisu a ikony šedé, "Obnovit nákup" jako běžné tlačítko). Panely, zbytek kritika 25b: P-1 řádky sliderů 28 + 4 všude (`MacRowKey` v `PanelStack`, Hlasitost, Inspector, Transform), P-2 nadpisy sekcí opravdu tučně (`.fontWeight(.bold)` přebije medium celé appky), Transform a Filtry mají stejný nadpis sekce, P-4 jednotky (`%` u velikosti, obrysu, stínu, síly), P-8 desetinná čárka v češtině jen na Macu (`MacTyped.local`: pole s hodnotou, Rychlost), P-9 dlaždice presetů a Křivky rostou s Velikostí ovládání, P-10 nápověda presetů v Textu a Titulcích je na Macu bublina nad Uložit. Texty pro myš (klikni, dvojklik, pravé tlačítko) v Úpravách, Rychlosti a u presetů. Reproduktor u Hlasitosti je ikona řádku (klik ztlumí), pole s hodnotou jsou pod sebou.
  - KRITIK panelů (snímky `BOMBOCUT/assets/mac-kritik/mac-30b-panely-kolo`, opravy `mac-30b-panely-oprava`): 15 nálezů, 1 x P1 (krajní body grafu Rychlosti uříznuté, opravilo spolu s blokem 28), P2 opravené: Q-2 (čárka v Rychlosti), Q-3 (Inspector 34 -> 32), Q-4 (Transform), Q-5 (Filtry), Q-6 (Křivky), Q-7 (Hlasitost), Q-8 (texty pro dotyk). Nechané: Q-9 pravý panel jen 43 % výšky na 4K (rozložení editoru, návrh: panel na celou výšku, FCP Ctrl-Cmd-4), Q-10 "+ Uložit" do nadpisu Presety, když žádné nejsou, Q-11 řádek Tloušťka mimo sloupec popisků, Q-12 rychlost psaná třemi způsoby (1x, 1.0x, 1,33×), Q-13 "Vypnuto" v poli Fade, Q-14 Vrátit schovat místo zašednout, Q-15 šipka sbalení v Inspectoru vlevo.
  - Třetí dávka (drobnosti, 2026-12-02 ráno): Q-10 bez presetů jen malé tlačítko "Uložit jako preset", Q-11 Tloušťka ve sloupci popisků, Q-12 rychlost všude jako "1x / 0,5x", Q-13 Fade na nule "0,0 s" ztlumeně, Q-14 "Vrátit" se schová, když není co vracet, Q-15 šipka sbalení v Inspectoru vpravo, V-13 věta o offline na paywallu pryč (je na Vítej), kroky Režim a iCloud mají obsah uprostřed volného místa.
  - **Q-9 rozhodnuto 2026-12-02: Ne** (Krystof přes INBOX), pravý panel zůstává, jak je.
  - **Původní otázka (Q-9):** pravý panel na 4K zabírá jen asi 43 % výšky okna (zbytek je timeline). Chceš, aby panel nástrojů šel na celou výšku okna vpravo (jako inspektor ve Final Cutu, přepínač v Zobrazení), a timeline byla jen vlevo od něj? Je to změna rozložení editoru, proto jsem ji nedělal.
  - Vyzkoušet na Macu: první otevření projektu (smaž `defaults delete cz.krechler.bombocut macSizeChosen`), přepínání velikosti v kartě, domov na 13" a 4K, pravé tlačítko na projektu, přetažení videa na domov, celý úvod.

#### Inbox 2026-12-01 (Krystof: "Super", ale pořád "daleko od použitelného")
- [x] **23 Hloubkový research "Desktop Editing Software UI and UX"** (hotovo 2026-12-01): sekce "Research z bloku 23" níž, pravidla R-01 až R-74 v bodech obrazovky se zdroji (HIG, FCP, Resolve, Blender, Premiere, AE, CapCut, iMovie, Screen Studio, Descript) a návrh graf editoru napojený na data v `EditorModel` (část I).
- [x] **24 KRITIK** (hotovo 2026-12-01): `scripts/mac-kritik.sh` (36 snímků, 13" 1470 x 920 a široké okno 2560, úvod), zadání a formát v [mac-kritik.md](mac-kritik.md), první výsledek níž v sekci "KRITIK (blok 24)" (24 nálezů, 2 x P1). Pouštět po každé větší změně Mac UI.
- [ ] **25 Doladit všechny workspaces, menu, slidery a panely** (po 24, podle výstupu KRITIKA, návrh rozdělení 25a až 25d je na konci sekce "KRITIK (blok 24)"): velikost, proporce, UX, UI. Nejmenší displej je 13" MacBook (okno zhruba 1470 x 920 bodů): tam musí workspace dávat smysl, víc místa už jen přidává.
- [x] **26 Lišta nástrojů po kategoriích** (hotovo 2026-12-01, `mac`, nahrazuje tlačítko "Další" z 25a). Krystof: "ikonky by měly být víc grouped podle kategorií (výjimka Basic Edits) a po přejetí myši se rozbalit". Jen Mac, iPhone a iPad beze změny.
  - Střih (Rozdělit, Rychlost, Zmrazit, Pozpátku, Duplikovat...) zůstává v liště rozbalený. Text a titulky, Rámeček, Vzhled, Zvuk a Ostatní jsou každá jedno tlačítko (ikona, název, šipka nahoru, barva skupiny z bloku 15 na podkladu). Skupina s jediným nástrojem ukáže rovnou nástroj. Kategorie svítí limetkově, když je v ní zapnutý nástroj (efekt, prolínání zvuku, beaty).
  - Najetí myší (0,25 s) nebo klik rozbalí nad lištou zaoblený panel s nástroji kategorie (ikona + název, rámeček v barvě skupiny, stín). Odjetí z tlačítka i panelu zavře po 0,35 s, klik na nástroj hned. Panel se otevírá k středu lišty. Výběr nástrojů dál podle výběru (klip, text, titulky, zvuk). Zpět a znovu vlevo, klíčový snímek, křivka, koš a zoom vpravo beze změny, menu Klip beze změny (`ToolItemsKey`).
  - Kód: `ToolRow`, `ToolCategory`, `ToolCategories` v `Editor/ToolGroups.swift`; lišta v `EditorView.toolScroller` (na Macu bez ScrollView, ten by panel ořízl i pro kliky), `toolContent` je seznam nástrojů. `MacMetrics.toolPanelRadius`, `toolPanelPadding` (místo `moreWidth`). Debug: `-macOpenCategory look|text|frame|sound|other` otevře kategorii pro snímky.
  - Snímky `BOMBOCUT/assets/mac-kritik/2026-12-01-26/` (skript má nové `*-17-kategorie-vzhled`, `*-18-kategorie-zvuk`, `*-19-kategorie-text`). Na 13" s vybraným klipem: 6 nástrojů Střihu, Titulky, 3 kategorie, Vypnout, všechno se vejde s místem navíc. 2560 jen 2560 x 1051 (displej Mac Studia byl 1920 x 1080).
  - Kritik (2026-12-01, snímky `2026-12-01-26/`, žádné P1): opraveno K-2 (otevření po 0,25 s, ať panel nevyskočí cestou k Přehrát), K-3 (šipka 9 bodů, krytí 0,8), K-4 ("Text a titulky" se nezmenšuje, kategorie je o 10 bodů širší než nástroj, `MacMetrics.categoryExtra`), K-8 (rámeček panelu 0,7), K-9 (klik na otevřenou kategorii ji zavře, takže panel po menu nezůstane viset), K-10 (zvýraznění a nápověda pod myší). Krystof rozhodl: K-1 ne (kategorie vždy jako pilulky), K-7 ano (nástroj "Přidat zvuk", jen Mac). Nechávám, K-5 (panel se otevírá ke středu řady nástrojů, ne celé lišty, z okna nevyjede), K-6 (skupina s jedním nástrojem nemá pilulku), otevřený panel zakryje řádek přehrávání (zmizí odjetím myši). Esc panel nezavírá (Esc ruší výběr, ten panel zavře taky).
  - Neověřeno (jen Krystof na Macu): najetí myší a odjetí (nástroje na pozadí neumí pohnout myší), klik na nástroj v panelu, menu Zvuk / Importovat SRT / Export z panelu (panel má zůstat otevřený, dokud je menu otevřené).

#### Inbox 2026-12-01: blok 27 Najít funkci (Shift+Space)
Krystof: "Shift+Space zkratka, která otevře nové vyhledávací okno se všemi efekty/přechody/funkcemi... menu by mělo zobrazovat jen features funkční pro daný výběr. Funkčně je to samé v DaVinci, vizuálně úplně mimo."
- [x] **27 Najít funkci** (hotovo 2026-12-01, jen Mac, větev `mac`)
  - Shift+Space (a menu Úpravy > Najít funkci…) otevře tmavé zaoblené okno nahoře uprostřed nad střižnou: pole hledání s kurzorem, pod ním seznam ve skupinách Efekty, Přechody, Filtry, Text a titulky, Animace, Zvuk, Nástroje, Assety, Aplikace. Každý řádek má ikonu nebo náhled (filtry na vybraném klipu, styly textu "Aa" v jejich písmu), název a vpravo co to je. Vpravo nahoře, na co to platí ("Videoklip", "Klipy: 3", "Text"). Vybraný řádek limetkový, co už na výběru je, má fajfku (druhé vybrání to sundá, jako klik v panelu).
  - Psaní filtruje: velikost písmen a diakritika nehrají roli ("prolin" najde Prolínačku), shoda i uvnitř slova, česky i anglicky, víc slov = všechna musí sedět. Nejlepší shoda nahoře. Šipky nahoru a dolů, Enter nebo klik použije a zavře, Esc nebo klik vedle zavře. Mezerník dál přehrává, Shift+Space přehrávání nepouští (jiná zkratka v menu).
  - Jen to, co funguje pro výběr: nic (přechod na střih u playheadu, nový text, styly, assety, aplikace), video klip a fotka (efekty, filtry, animace, přechody, nástroje lišty), skupina, text (styly, animace, nástroje), obrázek, video a vrstva úprav (filtry, animace; vrstva úprav jen prolínačka), titulky (styly titulků, nástroje), zvuk (nástroje zvuku). Nástroje bere z lišty (stejný seznam jako tlačítko Další a menu Klip), efekty, přechody a filtry ze stejných zdrojů jako workspace a Assety, nic se nepíše ručně dvakrát.
  - Víc klipů: Cmd + klik přidá nebo ubere klip, Shift + klik vybere všechny klipy mezi. Přidané klipy mají limetkový rámeček. Efekt, filtr, animace a přechod (na střih před každým klipem) jdou na všechny jako jeden krok zpět. Nástroje lišty pracují s jedním klipem, takže se u víc klipů nenabízí.
  - Na domovské obrazovce okno nabízí jen akce appky (Nový projekt, Importovat, Nastavení).
  - Kód: `Editor/FeatureFinder.swift` (výběr, hledání, katalog z existujících zdrojů, aplikace přes `EditorModel`), `Editor/FeatureFinderView.swift` (okno), `EditorModel.moreClipIDs` a `asOneStep`, `MacKeys.held` (Cmd a Shift při kliku, `App/KeyCommands.swift`). Testy `Tests/FeatureFinderTests.swift`. Snímky: `-demo find|findclip|findclips|findsearch|findtext|findhome`, ve `scripts/mac-kritik.sh` jako `*-17` až `*-22`.
  - KRITIK na okno (2026-12-01, snímky `BOMBOCUT/assets/mac-kritik/mac-27-najit-funkci/`): 12 nálezů, žádný P1. Opraveno: Nástroje první (Rozdělit, Rychlost nahoře místo přechodů), animace "Nástup / Odchod" místo "Příchod" vedle "Přechod", popisky vpravo jen když něco říkají (přechod: "Na střih u playheadu" nebo "Před každý klip"), u vybraného textu "Nový text" až za jeho nástroji, nástroje Efekty a Filtry se neopakují, jména filtrů přes překlad, seznam vyšší na velkém okně, domov bere Velikost ovládání, ikony skupin, okraj u posuvníku, patička "⌘ nebo ⇧ + klik přidá klipy" a "Změní se klipů: 3". Zbývá (nápady na později): VHS je efekt i filtr (popsat rozdíl), Log filtry nabízet jen u Log klipů, při hledání ukázat šedě i to, co na výběr nesedí ("vyber klip"), skupina Naposledy použité, tlačítko "Přechod" u textu v liště přejmenovat na Animace. Při tom se opravil `scripts/mac-kritik.sh`: neúspěšný build už nepoužije starou appku.
  - Vyzkoušet na Macu: Shift+Space v editoru bez výběru, s klipem, s textem, se zvukem a na domovské obrazovce; že Shift+Space nepustí přehrávání; psaní bez háčků; šipky, Enter, Esc, klik vedle; Cmd + klik a Shift + klik na klipy, pak efekt nebo filtr na všechny a jedno Cmd+Z.

#### Inbox 2026-12-02: blok 29 Inspector, záložka Klip, pravé tlačítko, přetahování (větev `mac-tracks`)
Krystof testoval `BOMBOCUT-vse.app` a poslal feedback 2. 12. (screenshoty `mac-editor-socials-presunout.webp`, `mac-do-vrstvy-ostatni.png`). Jen Mac, iPhone a iPad beze změny. "Do vrstvy" ruší session 28 (timeline jako volný canvas).
- [x] **29.1 Inspector vpravo** (jako v DaVinci Resolve): sloupec vpravo od videa ukazuje vlastnosti vybrané věci, každá hodnota jeden `MacSliderRow`: Transformace (Pozice X, Y, Velikost, Natočení), Oříznout (Vlevo, Vpravo, Nahoře, Dole; elipsa a kreslený tvar jen odkazem do panelu), Prolnutí (Režim prolnutí u vrstev jako menu, Krytí, u vrstvy úprav Síla), Rychlost (0,1x až 10x, mění délku klipu, proto jeden krok zpět po puštění; s křivkou jen odkaz), Zvuk (Hlasitost a ztlumení). Nahoře druh věci a kosočtverec s předchozím a dalším keyframem. Hodnoty jdou stejnou cestou jako panely a prsty v náhledu (`editTransform`, `editLook`, `editOverlayOpacity`, `editCrop`, `setVolume`), takže keyframy fungují stejně: na keyframu limetkové a mění ho, mezi keyframy přidají nový. Pod každou sekcí odkaz "Transformace…", "Rychlost…" na celý panel. Sekce jdou sbalit kliknutím na nadpis (pamatuje se). Bez výběru: nápověda a projekt v číslech (délka, klipy, vrstvy, zvuky). Panel nástroje se otevírá do stejného sloupce (stejná šířka, video neskáče), po zavření je tam zase Inspector. Tlačítko Inspector v horní liště ho schová a ukáže (pamatuje se), od šířky okna 1100. Kód `Editor/MacInspector.swift`, `EditorView.inspectorShown`.
- [x] **29.2 Záložka Klip ve workspace** (vedle Média, Efekty, Přechody, Assety): všechny nástroje pro vybranou věc po kategoriích lišty jako dlaždice s názvem, Vzhled, Rámeček, Zvuk a Text nahoře, Střih (ten je v liště vždy) na konci. Seznam bere z lišty (`ToolItemsKey`), takže lišta, záložka, menu Klip a Najít funkci nabízí vždy totéž. Bez výběru nástroje pro celý projekt.
- [x] **29.3 Sociální sítě a vodítka u playeru**: z pravého horního rohu okna do řádku pod videem vlevo od přehrávání (u úzkého playeru jen ikony).
- [x] **29.4 Pravé tlačítko všude**: klip (Střih, Vzhled, Rámeček, Zvuk, Keyframe, pruh Animace, Titulky, Vypnout, Smazat), zavřený Stack (Otevřít, Rozdělit, Vrstvy, Duplikovat, Zrušit skupinu, panely, Smazat), přechod na střihu (Upravit, výběr přechodu, Odebrat), text a vrstva (Upravit text, Styl, Přechod, Transformace, Úpravy, Filtry, Maska, Prolnutí, Rychlost a Hlasitost u videa, Rozdělit, Duplikovat, Do hlavní stopy, Keyframe, Vypnout, Smazat), zvuk, řádek titulků, hlavička stopy (skrýt, zamknout, Mute, Solo plus co přidat), prázdné místo timeline (Importovat, Text, Titulky, Poměr stran, Přechod na každý střih), dlaždice efektů a přechodů (na vybraný klip / střih u playheadu, na všechny klipy / každý střih, jeden krok zpět), styly textu a titulků, filtry, skupiny. Média a vlastní knihovna menu měly už dřív. Položka nejdřív vybere, na co se kliklo, pak udělá totéž co tlačítko v liště (`performQuick`, `requestedPanel`). Kód `Editor/MacContextMenus.swift`, v `TimelineView` a `TrackHeaders` jen jeden řádek `.macMenu` na místo. Pruh Animace má vlastní menu z bloku 22. Session 28 (5a0260a): menu a drop jsou jen na klipech v záběru (`ClipMenuAndDrop`, kvůli plynulému zoomu), "Do hlavní stopy" z menu vrstvy zmizelo (video se táhne do V1), propojený zvuk má vlastní menu (Odpojit zvuk, Ztlumit).
- [x] **29.5 Přetahování z prohlížeče na timeline**: efekt a filtr na klip, přechod na střih (levá polovina klipu = střih před ním, pravá = za ním; na prázdné místo = nejbližší střih), médium projektu jako nový klip na nejbližší střih (nebo zvuk a obrázek na ten čas), zvuky a obrázky z Assetů i z vlastní knihovny. Klip pod tažením má limetkový čárkovaný rámeček. Soubory z Finderu dál jdou do importu. Kód `Editor/MacDrag.swift`, testy `Tests/MacDragTests.swift`.
- [x] **29.7 Panel Média: zobrazení a řazení** (Krystof přes mastera 2. 12.): nahoře přepínač Dlaždice / Řádky s detaily (délka, rozlišení, fps, datum, kolikrát použito) / Seznam (jako dřív) a menu řazení: Pořadí v timeline (jako dřív), Název (čísla přirozeně, Video 2 před Video 10), Datum, Délka, Typ, Použití, vzestupně nebo sestupně. Obojí se pamatuje, platí i uvnitř složek. Rozlišení a fps se čtou ze souboru na pozadí. Testy `MediaSortTests`.
- [x] **29.6 Lišta**: "Vypnout" / "Zapnout" je samostatné tlačítko na konci lišty, kategorie Ostatní zmizela, "Do vrstvy" a "Do hlavní stopy" jsou ve Střihu.
- Snímky kritika: `BOMBOCUT/assets/mac-kritik/2026-12-02-29/` (skript má nové `*-28-ws-klip`, `*-29-ws-klip-nic`, `*-30-media-dlazdice`, `*-31-media-detaily` a volby `-macMediaView`, `-macMediaSort`). 4K okno jen 2560 x 1051 (displej Mac Studia 1920 x 1080).
- KRITIK bloku 29 (2026-12-02, 12 nálezů, žádný P1). Opraveno: K-1 záložka Klip přes `MacMetrics` (písmo 12 a nadpisy 13, roste s Větší), K-2 tlačítko Inspector už není limetkové jako Export, limetková ikona a rámeček jen když je Inspector opravdu vidět, s otevřeným panelem klik panel zavře, K-3 Inspector v pořadí Transformace, Rychlost, Zvuk, Prolnutí, Oříznout a poslední dvě na začátku sbalené (na 13" je vidět Rychlost), K-5 menu klipu ve třech skupinách (Rozdělit, Duplikovat, Rychlost, Zmrazit, Pozpátku / podmenu Vzhled, Rámeček, Zvuk, Další / Keyframe, Animace, Vypnout, Smazat), K-7 dlaždice mimo posuvník, K-9 a K-11 tlačítka keyframů a ztlumení 28 bodů, K-10 "Vrátit" jen když je co vracet, K-12 česky "Vlastnosti", Inspector bez výběru má nadpis Projekt. Nechávám: K-4 otevřený panel kategorie z lišty zakryje řádek pod videem (už v bloku 26, zmizí odjetím myši), K-6 dlaždice otevřeného panelu v záložce Klip zvýraznit, K-8 jedna hlavička pro Inspector i panely, K-9 šipky keyframů v liště, když je vidět Inspector (zdvojené). Panel Média (29.7) kritik neviděl, zkontroloval jsem ho sám na snímcích 30 a 31 (oprava dlaždic svislých videí a fps).
- [x] **29.8 Noční dávka 2 (2026-12-02, Mac master)**:
  - Kritik: K-6 v záložce Klip má dlaždice otevřeného panelu limetkový rámeček, K-8 Vlastnosti mají stejnou hlavičku jako panely (název a křížek, bez ikony), K-9 se zobrazenými Vlastnostmi má lišta jen kosočtverec keyframu (šipky jsou ve Vlastnostech). K-4 (panel kategorie zakryje řádek pod videem) dál nechávám, chování z bloku 26.
  - Najít funkci: skupina "Naposledy použité" nahoře, když se nic nepíše (posledních 6, pamatuje se v `macFinderRecent`). Při hledání jsou šedě i efekty, filtry, přechody a animace, které na výběr nesedí, s důvodem ("Vyber klip", "Potřebuje dva klipy", "Vyber klip nebo vrstvu", "Jen pro Log záběry"), Enter ani klik je nespustí. Log filtry jen u Log klipů (soubor se přečte jednou na pozadí, `LogFootage.known`; klip, který už Log filtr má, se počítá). VHS má popis "Efekt: šum, pruhy a chvění" a "Filtr: jen barvy a zrno". Snímek `*-32-najit-sede` (`-demo findgrey`), testy ve `FeatureFinderTests`.
  - Tlačítko "Přechod" u vybraného textu je na Macu "Nástup / Odchod" (EN "In / Out", jako v Najít funkci; lišta, záložka Klip, nadpis panelu, pravé tlačítko). "Animace" zůstává jen pruh s křivkou (Ctrl+V). iPhone a iPad mají dál Přechod. Rozhodl Mac master v noci, Krystof může změnit.
  - Pravé tlačítko ukazuje zkratky stejných příkazů z menu: Rozdělit ⌘B, Duplikovat ⌘D, Smazat ⌫, Keyframe ⌘K, Ukázat nebo skrýt animaci ⌃V, Importovat ⌘I (`MacMenuKeys`).
- KRITIK bloku 29, kolo 2 (2026-12-02, snímky `BOMBOCUT/assets/mac-kritik/2026-12-02-29b/`, 10 nálezů, 1 x P1). Opraveno: K-1 (P1) v Najít funkci šedý řádek nikdy nesvítí limetkově, šipky ho přeskočí, a když je šedé všechno, patička místo "použít" řekne, co udělat; K-2 popis zůstává (VHS efekt / filtr), důvod jako malá pilulka vedle; K-3 odkaz na celý panel je ikona v nadpisu sekce Vlastností (dřív vlastní řádek), na 13" je teď vidět Transformace, Rychlost i Hlasitost; K-5 názvy dlaždic v záložce Klip se nezmenšují (dva řádky, šipka menu v rohu); K-6 přepínač a řazení v Médiích přes `MacMetrics` (28 bodů, roste s Větší); K-7 záložka Klip ve stejném pořadí kategorií jako lišta (Střih na konci); K-9 "použito 1×" místo "jednou"; K-10 "Vrátit" bíle, limetkově jen pod myší (všechny panely). Nechávám: K-4 jedna společná hlavička sekcí pro Vlastnosti, záložku Klip a panely (větší úprava napříč panely, s šipkou sbalení vpravo podle R-33), K-8 Vlastnosti bez výběru víc využít (poměr stran jako hodnota, pozadí, rozlišení exportu).
- Neověřeno (nástroje neumí pravé tlačítko ani tažení myší, jen Krystof na Macu): všechna kontextová menu, tažení dlaždic na klip a na prázdné místo, posuvníky Inspectoru s keyframy (limetková hodnota na keyframu, nový keyframe mezi nimi), Rychlost v Inspectoru (délka klipu po puštění), menu Režim prolnutí.

#### Inbox 2026-12-02: blok 28 Timeline jako volný canvas (větev `mac-tracks`)
Krystof 2. 12.: "Na Macu musí být celá timeline volný canvas." Jen Mac, iPhone a iPad beze změny. Rozhodnutí v `docs/decisions.md` 2026-12-02.
- [x] **28.1 Kolečko podle kláves**: Shift = výška stop, Option (a Cmd) = zoom času kolem kurzoru, Control nebo kolečko do strany (boční kolečko, trackpad bokem) = posun po timeline, bez klávesy svislý posun stop. Nad pruhem Animace Shift = zoom hodnot. Kód `WheelAction.mac` a `WheelScrub(both:)` v `Editor/TimelineView.swift`, test `Tests/WheelActionTests.swift`.
- [x] **28.2 Plynulý zoom při přehrávání**: změřeno `scripts/zoom-bench.sh` (demo projekt 36 klipů a 6 video vrstev, `-demo zoombench`, výsledky v `BOMBOCUT/assets/zoom-bench/`). Před: přehrávání 19 fps, přehrávání + zoom 14 fps, zoom bez přehrávání 18 fps. Po (před sloučením bloku 29, klidný Mac): 60 / 53 / 60 fps. Po sloučení bloku 29 a se zátěží od ostatních sessions: asi 54 / 30 / 48 fps (pravé tlačítko a přetahování z bloku 29 na každém klipu a vrstvě stojí při zoomu, teď jen na klipech v záběru). Příčiny a opravy: celý editor se překresloval 60x za sekundu kvůli času a při každém kroku zoomu, stavový pruh četl volné místo na disku na hlavním vlákně, dialogy četly tabulku překladů. Podrobně v decisions.
- [x] **28.3 Volný canvas**: "Do vrstvy" a "Do hlavní stopy" pryč z lišty i z pravého tlačítka. Kterýkoli klip z V1 tažením nahoru do stopy pod myší (i nové stopy nahoře), video z kterékoli stopy tažením dolů za nejnižší stopu do V1 na nejbližší střih (limetková čárka ve V1). V1 zůstává magnetická (bez mezer), stopy nad ní volné. Test `Tests/FreeCanvasTests.swift`.
- [x] **28.4 Náhledy ve všech stopách**: video a obrázek ve V2, V3... ukazují snímky (`LayerFilmstrip`, obrázky přes `StillThumbs`).
- [x] **28.5 Zvuk jako propojený klip**: pod V1 řady A1 (zvuk V1), A2... (zvuk videí každé stopy nad V1), pak volné zvuky. Blok se kreslí z videa (posouvá se a ořezává s ním), klik vybere video, pravé tlačítko Odpojit zvuk nebo Ztlumit / zapnout. Odpojený zvuk = samostatný zvuk ve volné řadě, video ztlumené a bez propojeného bloku (pole `soundDetached`, zpětně kompatibilní, test `Tests/LinkedSoundTests.swift`). Vlnka uvnitř klipů na Macu zmizela. Kód `Model/LinkedSound.swift`, `LinkedSoundLane` (jedno kreslení na řadu, kvůli plynulému zoomu).
- [x] **28.6 Druhá dávka (noc 2. 12., od mastera)**:
  - Pravítko, propojený zvuk a pruh Animace se po zoomu hned překreslí (Canvas si nechával starou kresbu: klipy měly nové měřítko, pravítko staré). Snímek `-demo canvaszoom`.
  - Zobrazení > Přichytávání (klávesa N, pamatuje se): klipy, vrstvy, zvuky, titulky a keyframy se přichytávají k playheadu a hranám (limetková čára), Cmd při tažení přichytávání na chvíli vypne.
  - Pruh Animace: keyframy se při tažení přichytí k playheadu a střihům, šipky vlevo / vpravo posunou vybrané keyframy o snímek (bez výběru dál posouvají playhead), dvojklik na keyframe otevře malé pole s přesnou hodnotou (Enter nastaví, Esc nebo křížek zavře, jeden krok zpět).
  - Panel Rychlost (P-5): krajní body grafu už nejsou uříznuté, graf je na Macu vyšší, popisky osy za prvním bodem.
  - Videa úplně bez zvuku nemají prázdnou řadu A1. Při změně zoomu se vlny propojeného zvuku nekreslí, dokreslí se 0,3 s po zastavení.
- Snímky: `BOMBOCUT/assets/mac-kritik/mac-28-canvas/` (`-demo canvas`: dlouhý projekt s video vrstvami, `-demo canvaszoom`: totéž po zoomu).
- Měření po druhé dávce (2:45, Mac vytížený systémovou službou PerfPowerServices, čísla kolísají o desítky procent): přehrávání asi 54 fps, přehrávání + zoom 25 až 30, zoom bez přehrávání 30 až 42. Profil ukazuje jen obecnou režii SwiftUI (velký strom pohledů timeline), žádné jedno pomalé místo. Další krok: během tažení zoomu jen roztáhnout hotový obraz timeline (transformace) a přepočítat až po zastavení.
- Zoom po druhé dávce (3:00 až 3:45, A/B měření hned po sobě, `BOMBOCUT/assets/zoom-bench/`): náhledy snímků se na Macu kreslí jen u klipů v záběru (dřív 1,5 obrazovky na každou stranu), zoom bez přehrávání 48 → 52 fps, přehrávání + zoom 29 → 31 fps. Zkoušeno bez efektu a vráceno: menu pravého tlačítka jen na klipu pod myší, bez menu na prázdné timeline, editor během zoomu bez hlášení času, pevný počet náhledů během zoomu, náhledy kreslené jedním Canvasem. Strop bez náhledů úplně: 59 / 36 fps, takže přehrávání + zoom brzdí hlavně samo přehrávání (každý snímek přes 16 ms padne na 30 fps). Další krok zůstává: během zoomu roztáhnout hotový obraz timeline a přepočítat až po zastavení (větší přestavba, ne na noc bez testu myší).
- Nestihlo se / další: mezery ve V1 (V1 jako úplně volná stopa, práce na model, blok 2b), ořez a posun přímo na propojeném zvukovém bloku, při tažení klipu přes stopy ukázat cílovou stopu i nad samotným klipem (teď je vidět, kam klip skočí), zoom při přehrávání po bloku 29 ještě zrychlit (menu a cíle přetažení vrstev), setrvačnost posunu trackpadem do strany.
- Neověřeno (nástroje neumí kolečko s klávesami, tažení ani pravé tlačítko, jen Krystof na Macu): Shift / Option / Control + kolečko, boční kolečko, tažení klipu z V1 nahoru do stopy a videa dolů do V1, pravé tlačítko na zvukovém bloku, odpojení zvuku.

#### Fronta Mac (2026-12-02)
- [x] **31 BPM projektu na Macu** (2026-12-02, `mac-tracks`, převzato z iOS commitu b5c2bfc na `v1.4`): model `ProjectTempo` (`Model/Tempo.swift`), akce (`Editor/TempoActions.swift`), klíč `tempo` v projektu, testy `TempoTests`. Ruční BPM má přednost před dobami hudby. Na Macu: mřížka dob a taktů přes celou timeline pod pravítkem, limetkový zářez na každém taktu v pravítku. Přichytávání k mřížce jede přes přichytávání z bloku 28 (N vypne, Cmd na chvíli) a nově i keyframy v pruhu Animace. Ovládání: Vlastnosti bez výběru (nadpis Projekt) mají sekci "BPM projektu": přepínač Mřížka dob, slider BPM (psaní čísla, tažení pole, 20 až 400), Ťukni (tap tempo), První doba tady, takt 2/4 až 6/8 a hustota 1/1 až 1/16. Ikona vpravo v nadpisu otevře panel Beaty, kde je totéž i s posunem první doby po kouscích. Tlačítko BPM je i v liště nástrojů, když není nic vybrané.
  - Vyzkoušet na Macu: zapnout mřížku ve Vlastnostech, vyťukat tempo, "První doba tady" na začátku taktu písničky, táhnout klip, text a keyframe k mřížce (N vypnout, Cmd podržet), takt 3/4 a hustota 1/8, Zpět po tažení slideru BPM (jeden krok).

- [x] **32 Hlasitost v dB na Macu** (2026-12-02, `mac-tracks`, převzato z iOS 6fe9891 a 94a2aa1 ve `v1.4`): model `Gain` (projekt dál ukládá násobek, 1 = 0 dB, převod na dB jen v UI), zesílení nad 0 dB přes audio tap `Engine/GainTap.swift`, testy `GainTests`. Mac: jeden řádek `MacGainRow` (v `MacPanelRows.swift`) ve Vlastnostech (klip, vrstva, Stack, zvuk), v panelu Hlasitost a v panelu Zvuk. Slider vlevo ticho, uprostřed 0 dB, vpravo +32 dB, pole ukazuje "+6 dB", "-3,5 dB" (česky čárka), psaní čísla v dB (čárka i tečka), tažení pole do strany, dvojklik na slider nebo popisek = 0 dB, ztlumení beze změny. Hlasitost stopy v hlavičce řady zůstává do 0 dB, bublina při tažení ukazuje dB.
  - Oprava pro Mac: `GainTap.swift` se v Mac Catalyst nepřeložil (`UnsafeMutableAudioBufferListPointer` je tam v CoreAudio), přidaný `import CoreAudio`. Bez toho by Mac build z `v1.4` spadl.
  - Ověřeno na Mac Studiu: GainTests přímo v Mac Catalyst (17 testů s TempoTests, žádný přeskočený), čtení zvuku jako při exportu: +12 dB = 3,98x, -6 dB = 0,50x, +32 dB ořízne. Mac po ořezu přestřelí víc než iPhone (špička 1,13 proti 1,03, stejný soubor), test na Macu povoluje 1,2. Přehrávání používá stejný audio mix s tapem, slyšet to musí Krystof.
  - Vyzkoušet na Macu: hudbu na +12 dB a na +32 dB (má přebudit), klip ve V1 i video ve stopě nad 0 dB, napsat "-3,5" do pole, dvojklik na slider, export s hlasitostí nad 0 dB.

- [x] **33 Stopy jako DaVinci + barvy stop a klipů** (2026-12-02, `mac-tracks`, Krystof přes INBOX 2026-12-02): paleta 16 barev jako v DaVinci (`Model/TrackColor.swift`), barva stopy, barva klipu, přejmenování stopy, hlasitost stopy v dB do +32, Option a Shift klik na přepínačích, pravé tlačítko na hlavičce se všemi volbami. Model: jen volitelná pole (`TrackState.color` a `.name`, `color` u klipu, vrstvy, zvuku a řádku titulků, ukládá se jméno barvy, např. "orange"). Staré projekty se otevřou beze změny, neznámá nebo divná barva = žádná barva, iPhone nová pole drží, ale nic nového nekreslí. Testy `TrackStateTests` (ukládání, staré projekty, divné hodnoty, barva klipu přebije stopu, jeden krok Zpět, Option a Shift klik, hlasitost stopy nad 0 dB) a `GainTests.testTrackPast0dBIsLouder` (stopa na +12 dB je v exportním mixu 4x hlasitější).
  - Barva stopy: pravé tlačítko na hlavičce stopy > Barva stopy. Hlavička dostane barevný proužek vlevo. Klipy a videa ve stopě jsou tónované a mají dole plnou barevnou linku (náhledy a štítky zůstávají čitelné), texty, zvuky, zvuk videí a řádky titulků mají barevnou výplň (na tmavé barvě bílé písmo). Bez barvy vypadá stopa jako dřív.
  - Barva klipu: pravé tlačítko na klipu, Stacku, textu, vrstvě, zvuku nebo řádku titulků > Barva klipu. Na vybraném klipu obarví všechny vybrané (Cmd / Shift klik), v zavřeném Stacku všechny jeho klipy. Přebije barvu stopy, "Bez barvy" ji vrátí. Jeden krok Zpět.
  - Stopy: dvojklik na název přejmenuje (Return uloží, Esc zruší, prázdné = zase V1, A1...), dlouhý název se zkrátí, celý je v bublině nápovědy. Hlasitost řady v hlavičce jede na stupnici dB (čárka = 0 dB, nad 0 dB oranžová), pravé tlačítko > Hlasitost stopy otevře slider v dB s psaním čísla. Nad 0 dB přes GainTap (přehrávání i export). Option + klik na M nebo S = jen tahle stopa (znovu = vypne), Shift + klik na zámek = zamkne všechny stopy (když jsou všechny zamčené, odemkne).
  - Ověřeno na Mac Studiu: Mac Catalyst build, testy TrackStateTests a GainTests v Mac Catalyst, snímek `-demo tracks` (barvy stop, růžový klip, žlutý text, přejmenovaná V1). Kliky myší (Option, Shift, dvojklik, pravé tlačítko, popover) jsem nemohl vyzkoušet sám.
  - Vyzkoušet na Macu myší: pravé tlačítko na hlavičce V1 > Barva stopy > Modrozelená (klipy zmodrají, proužek v hlavičce), pak na jednom klipu Barva klipu > Růžová, Cmd + klik na další klip a Barva klipu na oba, Zpět (jeden krok), Bez barvy. Barva na textu, hudbě a řádku titulků. Dvojklik na "V1", napsat jméno, Return. Pravé tlačítko na A1 > Hlasitost stopy, napsat 12 a poslechnout (má být hlasitější), export s tím. Option + klik na S u A1 (ostatní sóla zhasnou), Option + klik na M, Shift + klik na zámek (všechny stopy zamčené), znovu Shift + klik (odemčené). Starý projekt otevřít, nic se nesmí změnit.

- [x] **34 Hudba (Music) na Macu** (2026-12-03, `mac-tracks`, Krystof "Pusť 34"). **ODLOŽENO 2026-12-04:** Hudba je vypnutá jako na iPhonu (`MusicFeature.robo = false`, blok 35): žádná záložka Hudba, nic v nabídkách, žádné Poslouchej, ShazamKit ani mikrofon kvůli Hudbě. Kód (`MacMusic.swift`) zůstává, stačí přepnout `MusicFeature.robo` a vrátí se. Starý projekt s robo písničkou se otevře bez ní. Seznam níže platí až po zapnutí. nejdřív sloučená `v1.4` (178 commitů: Hudba, Robo písnička, Beat This!, presety titulků, náhledy přechodů a efektů) do `mac-tracks`, pak Mac strana Hudby. iOS kód Hudby je beze změny, Mac má vlastní panel `Editor/MacMusic.swift` (`MacMusicPanel`).
  - Hudba je nová záložka workspace vlevo od videa (vedle Médií, Klipu, Efektů, Přechodů a Assetů), jako hudební prohlížeč v Mac střižnách. Audio > Hudba v liště nástrojů, + u zvukové stopy a nabídka Přidat otevřou tuhle záložku. Když je okno užší než 1300 bodů a workspace není vidět, otevře se Hudba jako panel jako na iPhonu.
  - Hledání (Enter), výsledky s obalem, interpretem a délkou, klik = Robo verze se hned pustí, pravé tlačítko na výsledku: Pustit robo verzi nebo rovnou Přidat na zvukovou stopu. U hotové písničky: přehrát / pauza, Přidat na zvukovou stopu (na místo playheadu, doby na zvuku, BPM projektu a mřížka v timeline z bloku 31 se nastaví samy), poznámka "hrubý odhad" a Poslouchej.
  - Poslouchej přímo v panelu: Start (mikrofon Macu, asi 10 s, ShazamKit podle přepínače), Stop, Použít / Zkusit znovu. Nebo Soubor s písničkou… (okno souborů) nebo přetažení souboru s písničkou či záznamu obrazovky z Finderu kamkoli do panelu. Soubor se jen přečte, kopie, kterou macOS při přetažení někdy dá, se hned smaže. Funguje pro písničku vybranou v panelu i pro robo písničku vybranou na timeline (pak se přepočítá na místě, mřížka BPM jde s ní).
  - Mřížka BPM: robo písnička nastaví BPM projektu a první dobu (`syncGrid`), Mac timeline ji kreslí (blok 31). Posun nebo slip robo písničky na timeline posune mřížku s ní (jako na iPhonu, `audioTiming`).
  - Mikrofon a ShazamKit: Mac entitlements už mají `com.apple.security.device.audio-input` (sandbox) a síť. Popis mikrofonu má Mac vlastní ("na tomhle Macu", `project.yml`, `[sdk=macosx*]`). ShazamKit služba je na App ID `cz.krechler.bombocut` a Mac Catalyst používá stejný bundle ID (`DERIVE_MACCATALYST_PRODUCT_BUNDLE_IDENTIFIER: NO`), takže žádné další entitlement není potřeba. Žádost o mikrofon ukáže macOS při prvním Startu (stejná cesta `AVAudioApplication.requestRecordPermission` jako komentář).
  - LRCLIB zůstává vypnutý, z Deezeru a iTunes jen údaje (`docs/music-zdroje.md`). Žádná ukázka se nestahuje.
  - Nové iPhone obrazovky Hudby (Hudba, Poslouchej, robo panel v Beatech) mají na Macu stejnou škálu písma jako zbytek (blok 30, `.pFootnote` atd.), na iPhonu beze změny.
  - Co Mac neumí (bez náhrady přes cloud): Poslouchej přes mikrofon neslyší písničku ze sluchátek, hrát musí z reproduktorů (Macu nebo jiného zařízení). Písnička puštěná na tomtéž Macu jde přes reproduktory do mikrofonu, slabší a s ozvěnou místnosti, lepší je druhé zařízení nebo soubor. Bombo Library (vlastní hudba) zatím není ani na iPhonu. ShazamKit potřebuje podepsanou appku (Xcode Run nebo TestFlight), v nepodepsaném testovacím buildu poznávání nepůjde, zbytek ano.
  - Ověřeno na Mac Studiu: sloučení (Mac Catalyst build, iPhone build, celé testy v Mac Catalyst), build s panelem. Neověřeno: klikání myší, mikrofon a ShazamKit (potřeba podepsaný build a člověk u Macu).
  - Vyzkoušet na Macu myší a mikrofonem: 1) Záložka Hudba nahoře, napsat "Levitating", Enter, kliknout na výsledek, robo verze hraje, pauza. 2) Přidat na zvukovou stopu: robo písnička na A řádku od playheadu, BPM projektu ve Vlastnostech, mřížka v timeline, posunout písničku myší, mřížka jde s ní. 3) Poslouchej: Start, macOS se zeptá na mikrofon (Povolit), pustit písničku z telefonu nahlas, po pár sekundách "Rozpoznáno", Použít. 4) Přetáhnout z Finderu .m4a nebo záznam obrazovky do panelu, "Čtu doby", Použít. 5) Vybrat robo písničku na timeline a v záložce Hudba ji zarovnat přetažením souboru. 6) Pravé tlačítko na výsledku > Přidat na zvukovou stopu. 7) Užší okno (pod 1300): Audio > Hudba otevře panel. 8) Export: robo písnička ve videu není, v okně exportu je napsané, kde pustit opravdovou písničku.

- [x] **35 Knihovna zvuků a nová lišta zvuku na Macu** (2026-12-04, `mac-tracks`, brief `../inbox/brief-mac-1.4-35-zvuky.md`)
  - Sloučená `v1.4` (vrchol 07ecb49d: Bombo Library AUD-04, nová lišta zvuku, Hudba vypnutá, Android 12 a 13) do `mac-tracks` jako vlastní commit. Konflikty: lišta nástrojů (Mac má `toolContent`, v1.4 přidala Přidat zvuk a Knihovnu zvuků), timeline (Mac pás animace + v1.4 kulatá tlačítka na střizích), překlady (sloučené po klíčích), docs (obě strany), privacy (bez Hudby, s Claude na Macu), popis mikrofonu (jen komentář, jako v1.4), `upload.sh` (Mac platforma + vyplnění Co testovat). Mac `LibraryItem` (vlastní knihovna v Assets) přejmenovaný na `OwnLibraryItem`, kolidoval s `LibraryItem` Knihovny zvuků.
  - Hudba vypnutá přepínačem `MusicFeature.robo` (viz blok 34). Záložka Hudba se neukazuje (`Workspace.Tab.shown`), zapamatovaná záložka Hudba otevře Média.
  - Lišta: kategorie Zvuk má "Přidat zvuk" (nota s plusem: Ze Souborů, Z videa ve Fotkách) a "Knihovna zvuků" (nota ve složce), stejné ikony jako iPhone. Totéž v + u zvukové stopy (hlavička A) a ve Find a feature.
  - Menu Clip (Mac nemá samostatné menu Audio, nástroje lišty jsou v menu Clip): nahoře vždy, ať je vybráno cokoli, Přidat zvuk > Ze Souborů (Shift+Cmd+A), Z videa ve Fotkách (Option+Cmd+A) a Knihovna zvuků (Shift+Cmd+L). Appka tyhle zkratky jinde nepoužívá (prošel jsem všechny keyboardShortcut v kódu).
  - Knihovna zvuků = záložka Zvuky ve workspace (`Editor/MacSoundLibrary.swift`). Když je okno úzké a workspace není vidět, otevře se iPhone panel. Nahoře Hudba / Zvukové efekty / Oblíbené, hledání (Cmd+F, Esc vymaže), kategorie jako štítky, zobrazení dlaždice / řádky s detaily / seznam jako Média (blok 29), písmo ze škály bloku 30, dole Hlasitost náhledu (`MacSliderRow`).
  - Klik na zvuk = náhled (stáhne se, když ještě není na Macu), klik znovu nebo mezerník = stop. Dvojklik = přidá na playhead. Přetažení na timeline = přidá tam, kam se pustí. Pravé tlačítko: Přehrát, Přidat na playhead, Oblíbit, Licence (bublina s autorem, licencí a zdrojem).
  - Stav: obláček u zvuku, který ještě není stažený, kolečko při stahování, oranžový řádek "Offline" bez internetu (přibalené a už použité zvuky jdou dál).
  - Ověřeno na Mac Studiu: Mac build, iPhone build, testy v Mac Catalyst z kopie mimo Plochu. Nové testy `MacDragTests.testSoundLibraryDrag` a `testWorkspaceTabsWithoutMusic`. Neověřeno: klikání myší, přetažení a zvuk náhledu (potřeba člověk u Macu).
  - Vyzkoušet na Macu myší: 1) Nic nevybrané, kategorie Zvuk v liště: Přidat zvuk (menu Ze Souborů, Z videa ve Fotkách) a Knihovna zvuků. Knihovna zvuků otevře záložku Zvuky vlevo. Záložka Hudba nikde. 2) Ve Zvucích přepnout Hudba / Zvukové efekty / Oblíbené, kliknout na kategorii, Cmd+F a napsat "whoosh", Esc. 3) Kliknout na zvuk: hraje, klik znovu stop, jiný zvuk a mezerník: stop (timeline se nerozjede). Hlasitost náhledu dole. 4) Dvojklik na zvuk: je na zvukové stopě od playheadu. 5) Přetáhnout zvuk na timeline doprostřed: začne tam, kde se pustil. 6) Srdíčko, pak Oblíbené. 7) Přepnout zobrazení dlaždice / řádky / seznam. 8) Vypnout Wi-Fi: oranžový řádek Offline, přibalené zvuky hrají, nestažený zvuk napíše, že není stažený. 9) Menu Clip > Přidat zvuk > Ze Souborů a Shift+Cmd+A, Shift+Cmd+L otevře Zvuky. 10) Pravé tlačítko na zvuku > Licence. 11) + v hlavičce zvukové stopy: Ze Souborů, Z videa, Knihovna zvuků. 12) Starý projekt s robo písničkou se otevře bez ní.

- [x] **36 iOS 1.4.1 na Macu** (2026-12-12, větev `claude/mac-141-01-parita-483b88`, čeká na sloučení do `mac-tracks`)
  - Sloučená `v1.4` (3e2b3f2c, 173 commitů od 2026-12-04). Nic z `v1.4`, `mac-tracks`, `mac` ani `main` se nezměnilo, do App Store Connect se nic nenahrávalo.
  - Přišlo samo sloučením: hlasitost přes Použít na hraje hned a hláška s počtem, vypnutý filtr, náhled stylu stop titulků, krátké klipy a první slovo, keyframy ořezu na vrstvách, přichytávání ořezu, přechody na vybrané střihy ve videu, Vjezd postavy ve 4 směrech, Play od místa úpravy, waveforma, anamorfní export, Autotune karta, půlky tlačítek přechodu na krajích videa.
  - Doděláno pro Mac: Duplikovat v pravém tlačítku na Mac domovské obrazovce, Efekty na vrstvách (záložka Efekty, přetažení na vrstvu, pravé tlačítko, Najít funkci, kategorie Vzhled), Oříznout zvlášť v kategorii Rámeček a v pravém tlačítku, limetkové hodnoty ořezu na keyframu ve Vlastnostech, šipky / Enter / Esc v menu stop titulků, Esc zastaví "Pracuju na hlasu", klipy vybrané s Cmd nebo Shift jsou v Použít na > Vybrat už označené, zamčené stopy se vynechají, Autotune v pravém tlačítku, posuvníky `MacSliderRow` v panelu Přechod, "Klikni" místo "Ťukni".
  - Ověřeno v běžící Mac appce snímky (`-demo captionpick`, `cutpick`, `layerfx`, `textfx`, `layercrop`, `transition`, `pro`, `home`): menu stop titulků, výběr střihů, stín na videu ve V2 a na textu, ořez s keyframy na V2, knihovna přechodů, Rámeček s Oříznout. Celá sada testů v Mac Catalyst z kopie mimo Plochu: 606 prošlo, 0 chyb, 42 přeskočených (chtějí zkušební videa nebo stažený model). Nové testy `MacApplyTests` a `AnamorphicTests.testHeldFramesOfALayerKeepThePixelShape`.
  - Plynulost (`scripts/zoom-bench.sh`, 5 měření před a po sloučení, střídavě): zoom bez přehrávání 23 až 31 → 41 až 45 fps, přehrávání + zoom 21 až 26 → 28 až 33 fps, samotné přehrávání beze změny (asi 47 až 56 před, 44 až 54 po, kolísá podle zátěže Macu).
  - Neověřeno: klikání a tažení skutečnou myší, pravé tlačítko, poslech hlasitosti a Autotune uchem (u Macu nikdo nebyl, povolení ovládání myší vypršelo).
  - Vyzkoušet na Macu myší:
    1. Domovská obrazovka: pravé tlačítko na projekt > Duplikovat. Kopie je první, otevře se a originál se úpravou kopie nezmění.
    2. Vyber klip, ztlum ho ve Vlastnostech, panel Hlasitost > Použít na > Všechny klipy. Hláška řekne počet a hned po Play je ticho. Cmd+Z vrátí zvuk.
    3. Klikni na klip, s Cmd na dva další, Hlasitost > Vybrat klipy: ty dva jsou už označené. Použít. Zkus totéž se zamčenou V1.
    4. Klip bez filtru, ostatní s filtrem: Filtry > Použít na > Všechny klipy filtr sundá.
    5. Projekt s titulky: vyber krátký klip (půl vteřiny až vteřina) bez titulků > Titulky. Stopy mají náhled ve svém stylu, šipky vybírají, Enter potvrdí, Esc zavře. Vygeneruj: první slovo nechybí a konec sedí s klipem. Během načítání zkus Zrušit.
    6. Obrázek nebo video ve V2: pravé tlačítko > Oříznout. Táhni okraj a celý rámeček: u středu a krajů se přichytí s limetkovou čarou, s Cmd ne. Přidej keyframe, posuň playhead, změň ořez, přehraj. Pak Použít na > Všechna překrytí.
    7. Přechod na střihu: panel Přechod > Použít na > Vybrat střihy, klikni na čárkované střihy v timeline, Použít, přehraj každý. Vyzkoušej Vjezd postavy nahoru, dolů, doleva, doprava.
    8. Efekt přetáhni ze záložky Efekty na text, obrázek a video ve V2 (kolem vrstvy se ukáže rámeček). VHS a Dadcam na text nejdou, ukáže se hláška. Zkus i pravé tlačítko > Efekty a Shift+mezerník.
    9. Dlouhý projekt hodně přibliž a přehraj: timeline jede plynule. Smaž klip uprostřed a hned mezerník: hraje od místa úpravy.
    10. Anamorfní klip exportuj a porovnej s náhledem. Autotune na klipu: karta po dokončení sama zmizí, Esc ji zastaví.
    11. Klip ve V1: pravé tlačítko > Kopírovat jako překrytí (i v liště vedle Duplikovat, v menu Klip a přes Shift+mezerník "kopírovat"). Klip zůstane, kopie je přesně nad ním, hlasitost 0. Jedno Cmd+Z ji odebere. Zkus i v projektu s jediným klipem.
    12. Klip přetáhni nahoru do V2: přesune se (ve V1 nezůstane) i se zvukem. Cmd+Z ho vrátí.
    13. Knihovna zvuků nikde není (záložka Zvuky, lišta, menu Klip, + u A1, hledání). Přidat zvuk > Ze Souborů funguje a starší projekt se zvukem z knihovny hraje.

- [x] **37 Výkon a dlouhá videa** (2026-12-13, Mac / 1.4.1 / 02, větev `claude/mac-141-02-vykon`, sloučeno do `mac-tracks`)
  - Feedback Krystofa z MacBooku (build 1.4.1 88a4c8ad): timeline seká, nejde oddálit na celé dlouhé video, převod 62 AVI "zaseknutý na 100 %", AVI nejde přetáhnout z Finderu. Proč a čísla před a po: `docs/decisions.md` 2026-12-13.
  - Řada klipů se staví jen kolem záběru, úzké klipy kreslí jedno plátno (`ClipStubs`), zvuková řada videí a waveformy jen viditelný úsek, klip přesně tak široký jako jeho délka. Oddálení až na celý projekt, Přehrávání > Zobrazit celou timeline (Shift+Z), pravítko v hodinách.
  - Převod starých souborů: řádek se odškrtne hned po převodu, Mac převádí 2 až 4 soubory najednou. Přetažení z Finderu bere soubor tam, kde leží (systém dřív dělal celou kopii).
  - Měření: `scripts/zoom-bench.sh` s `BENCH_LONG=dlouhe.mp4` (`-demo longbench`: 300 střihů z jednoho videa; bez `BOMBO_BENCH` jen otevře projekt oddálený na celé video), `BENCH_PART=zoom|pan|play` jedna část na 25 s pro profiler. Testy `LegacyBatchTests` (s `BOMBOCUT_AVI_BATCH`), `LegacyDropTests`, `ExportBenchTests` (s `BOMBOCUT_EXPORT_BENCH`). Testovací 90min video a AVI jsou mimo git v `BOMBOCUT/assets/perf-test/`.
  - Ověřeno: celá sada testů v Mac Catalyst z kopie mimo Plochu (661, 0 chyb, 44 přeskočených), snímek běžící appky s 90min projektem oddáleným na celé video (`BOMBOCUT/assets/zoom-bench/2026-12-13-long-90min-fit.png`), převod 8 AVI, export. Neověřeno: skutečná myš a trackpad, přetažení z Finderu rukou, Krystofovy vlastní AVI.
  - Vyzkoušet na Macu (testovací appka `BOMBOCUT-1.4.1-vykon.app`):
    1. Dlouhé video (podcast, 1 hodina a víc): naimportuj, nastříhej hodně střihů (Cmd+B nebo Rozdělit). Zoom Option + kolečko nebo trackpadem až úplně ven: celé video se vejde, pravítko ukazuje 1:00:00.
    2. Shift+Z (Přehrávání > Zobrazit celou timeline): celý projekt od začátku. Pak zoom zpátky dovnitř a posun kolečkem: plynulé, bez sekání.
    3. Úplně oddáleno: klikni na úzký klip, vybere se (limetkový proužek), Delete ho smaže.
    4. Při přehrávání zoomuj a posouvej.
    5. Karta se starými AVI (klidně všech 62): přetáhni je z Finderu na domovskou obrazovku. Ptá se na převod, karta ukazuje převod 2 až 4 souborů najednou, počítadlo "x z 62" roste, hotové se odškrtávají. Na konci projekt se všemi.
    6. Totéž přetažením do otevřené střižny (do levého panelu nebo na timeline).
    7. Krátký projekt: zoom a přehrávání jako dřív, nic se nerozbilo (výběr, ořez okrajů, tažení klipů).
  - Druhá část (2026-12-12 odpoledne): sloučená `v1.4` 67af5774, Kopírovat jako overlay na Macu a Knihovna zvuků schovaná do 1.5 (co je v bloku 35 o záložce Zvuky, platí zase od 1.5). Ověřeno snímky (lišta vybraného klipu, kategorie Zvuk, zapamatovaná záložka Zvuky otevře Média) a testy v Mac Catalyst: 614 prošlo, 0 chyb, 42 přeskočených. Myší neověřeno.
  - Co z 1.4 na Macu chybí nebo potřebuje vlastní práci (nestavělo se):
    - ~~Záložky Efekty a Přechody vlevo nemají kategorie, Oblíbené ani pohyblivé náhledy (panel vpravo je má).~~ Hotovo v bloku 38 (2026-12-16).
    - Autotune pro video v horní stopě (neumí ho ani iPhone, tam ale videa v horních stopách nemají panel Řeč).
    - Hlasitost a Řeč u videa v horní stopě nemají řádek Použít na.
    - ~~Vlastnosti (Inspector) nemají Autotune.~~ Sekce Efekty i Autotune jsou od bloku 38 (2026-12-16).
    - KRITIK na celé Mac rozhraní po sloučení se nepouštěl.
- [x] **38 iOS 1.5 na Macu** (2026-12-15 noc, Mac / 1.5 / 01, větev `claude/mac-15-parita` z `mac-tracks` b65cc79e + `v1.5` 85487796, **sloučeno do `mac-tracks` 2026-12-16** merge commitem a3b8eb33 na Krystofovo "Ano, sloučit")
  - Sloučená celá `v1.5`. Mac je Mac Catalyst (stejný kód), takže všechno z iOS 1.5 je na Macu hned: Rozmazání objektivu a Helios, Nízká kvalita, Dadcam s posuvníkem 144p až 720p, animace titulků Word rise, víc efektů na jednom klipu (Pořadí), Cenzura 1 a 2, Chroma Key jako vlastní nástroj, Magic Mask schovaný, samolepky, GIF vrstvy, export části timeline, náhledy vrstev. S `v1.5` přišla i celá 1.4.1 (červený snímek před negativem, maska osoby a Vjezd postavy sledují postavu po střihu, export nečeká na závěrečné kartě).
  - Po macovsku: záložka Efekty ve workspace vlevo, Assety, Najít funkci a přetažení efektu na klip nebo vrstvu přidají jeden efekt k ostatním (druhý klik sundá jen ten jeden), ukazují jen efekty z knihovny (`FXKind.library`). Chroma Key je v liště, v menu Klip a v panelu vpravo s názvem. Samolepka je pro Najít funkci obrázek. Hlavička panelu Efekty: na Macu bez nadpisu (je v panelu nahoře), tlačítko Pořadí zůstává. Mac písma (`.pFootnote`, `.ms`) a větší rozměry zůstaly, nové hodnoty z 1.5 platí na iPhonu.
  - Ověřeno: Mac build (Debug, Mac Catalyst), celá sada testů v Mac Catalyst z kopie mimo Plochu (848, 0 chyb, 49 přeskočených; dva Mac testy čekaly na `.mosaic`, v 1.5 je to `.censor`), snímky běžící appky (`scripts/mac-kritik.sh` s novým snímkem `13-04b-panel-efekty`: workspace Efekty s novými efekty, panel Efekty na vrstvě).
  - Vyzkoušet na Macu:
    1. Vyber klip, ve workspace Efekty klikni na Rozmazání objektivu, pak na Helios: oba svítí, v panelu Efekty vpravo je tlačítko Pořadí. Druhý klik na Helios sundá jen Helios.
    2. Panel Efekty > Upravit u Rozmazání objektivu a Heliosu (posuvníky), Nízká kvalita, Dadcam (posuvník rozlišení skáče po 144p, 240p, 360p, 480p, 720p).
    3. Přetáhni efekt z workspace na klip a na vrstvu v V2: přidá se k těm, co tam jsou.
    4. Cenzura 1 (oblast, sledování) a Cenzura 2 (pruh přes oči) na klipu s člověkem.
    5. Chroma Key: v liště (kategorie Vzhled), menu Klip, Shift+Space "chroma". Maska už Chroma key nemá, Magic Mask v Masce není.
    6. Titulky > Animace > Word rise.
    7. Samolepky (lišta bez výběru), GIF jako vrstva, export části timeline (In / Out).
  - Co na Macu ještě chybí nebo potřebuje vlastní práci: Bombo je na Macu schovaný (tlačítko ve střižně jen na iPhonu a iPadu, uvítací prohlídka se na Macu nespustí, protože Mac domov nemá kartu Nový projekt, na kterou míří). Prohlídky by potřebovaly Mac rozložení (kategorie lišty, workspace, panel vpravo).
  - Druhá část (2026-12-16 ráno, Krystof: "do té doby ještě intenzivně pracuj na všem co se nestihlo"):
    - Vlastnosti (Inspector) mají sekci Efekty (u klipu a u vrstvy, ne u vrstvy úprav): efekty v pořadí, jak jdou na klip, s číslem, když jich je víc. Klik na název nebo na posuvníky otevře panel Efekty rovnou na nastavení toho efektu, šipky nahoru a dolů mění pořadí, křížek efekt sundá. "Přidat efekt" ukáže menu efektů, které se k výběru hodí a ještě na něm nejsou. Vrátit v nadpisu sundá všechny. Každá změna je jeden krok zpět (stejná volání jako panel). Na 13" je sekce pod Zvukem, sbalitelná jako ostatní.
    - Záložky Efekty a Přechody vlevo mají nahoře Oblíbené, Vše a kategorie (stejné čipy a stejné oblíbené jako panel vpravo, `LibraryShelfView`) a dlaždice s pohyblivým náhledem (`FXPreview`, `TransitionPreview`). Srdíčko v rohu, v pravém tlačítku "Přidat do oblíbených". Zapnutý efekt má limetkový rámeček a číslo v pořadí. Pod dlaždicemi oranžová poznámka, když se efekty nesnesou (`FXStack.warning`). Přechody ukazují stejný seznam jako panel (dřív i pohyby, které přechodem nejsou).
    - Záložka Zvuky čte knihovnu v2 (adresa `v2/` přišla s `v1.5`, Mac ji teď i ukazuje): kategorie s ikonami a českými názvy z knihovny, zvuky ve skupinách podle kategorie (Vše, hledání) nebo podle podtypu (v jedné kategorii), názvy zvuků v jazyce appky, ikona zvuku podle podtypu. Oblíbené zůstávají jeden seznam v pořadí, jak se přidávaly.
    - Vlastnosti mají sekci Autotune (u klipu s videem, u Stacku a u zvuku): vypínač jako v panelu (nejdřív najde tóninu, pak hlas jednou vyrobí), posuvníky Vocoder a Robo (hlas se vyrobí znovu až po puštění posuvníku, dvojklik nebo Vrátit na 0 %) a Tónina (Auto nebo ručně). Ikona v nadpisu otevře celý panel Autotune.
    - Bombo zůstává na Macu schovaný. Prohlídky jsou postavené na dotyku (ťuknutí, tažení, štípnutí s animovaným prstem) a na nástrojích v jedné řadě lišty, které jsou na Macu schované v kategoriích. Aby fungovaly, každý krok by potřeboval Mac cíl (kategorie lišty, workspace, Vlastnosti) a ověření myší. To je samostatný úkol, ne ranní dodělávka.
    - Ověřeno: Mac build, testy v Mac Catalyst (848, 0 chyb, 49 přeskočených), snímky `13-04c-inspector-efekty` (nové demo `clipfx`: Dadcam a Rozmazání objektivu na klipu), `13-04d-ws-zvuky`, `13-05-ws-prechody`. Myší neověřeno.
    - Vyzkoušet na Macu: 0) Vyber klip s mluveným hlasem, ve Vlastnostech zapni Autotune: chvilku "Hledám tóninu…", pak Vocoder, Robo a Tónina; posuň Robo a pusť, přehraj. Totéž u zvuku v A1. 1) Vyber klip, ve Vlastnostech sekce Efekty > Přidat efekt > Helios, pak Dadcam: dva řádky s čísly 1 a 2. 2) Šipka dolů u Heliosu: Dadcam je první. 3) Klik na název Heliosu: vpravo se otevře panel Efekty rovnou s posuvníky Heliosu. 4) Křížek sundá jen ten efekt, Vrátit v nadpisu sekce všechny, Cmd+Z vrací po krocích. 5) Záložka Efekty vlevo: čipy Retro, Kamera, Čas, Stylizace, srdíčko u efektu, pak čip se srdíčkem ukáže jen oblíbené (stejné jako v panelu vpravo). 6) Záložka Přechody: totéž, klik dá přechod na střih u playheadu. 7) Záložka Zvuky > Zvukové efekty: kategorie s ikonami, klik na kategorii ukáže skupiny podle podtypu.

#### Plán z bloku 18 (research 2026-11-30)

Podklady: Krystofovy screenshoty v `../inbox/` (mac-editor-titerne-poznamky, mac-onboarding-1 až 4, header art, scrub), snímky Mac buildu přes DebugSnap (okno 2540 x 1380 a 1300 x 860, Úpravy, úvod), kód (`EditorView`, `TimelineView`, `Workspace`, `ToolGroups`, `MacStatusBar`, `Home/Onboarding`), dokumentace a recenze Final Cut Pro, iMovie, CapCut desktop, DaVinci Resolve a LumaFusion.

**Proč je všechno mikro (hlavní nález)**
1. Appka běží na Macu v režimu "jako iPad" (Mac Catalyst, Scale Interface to Match iPad) a Mac ji celou zmenšuje na 77 %. Co je v kódu 11 bodů, je na obrazovce 8,5. Popisky pod ikonami lišty mají 8,5 bodu, záložky workspace 10, čas pod videem 10. Mac appky mají běžný text 13 bodů a nejmenší kolem 11.
2. Mac Studio s Krystofovým monitorem jede jako 2560 x 1440 bodů (ověřeno). Okno přes celý monitor má ale lištu, ovládání a timeline stejně malé jako okno 1300 bodů: nic neroste. Timeline zabírá asi 10 % výšky okna, ve Final Cutu, iMovie a CapCutu je to 35 až 45 %.
3. Timeline je z iPhonu: playhead stojí uprostřed a klipy začínají v půlce šířky. Na desktopu všude začíná čas 0 u levého kraje (hned za hlavičkami stop) a playhead jezdí.
4. Stejné ovládání je na více místech: zpět a znovu nad panelem i vpravo pod videem, klíčový snímek nad panelem i vlevo pod videem, červený koš místo fajfky u lišty, fajfka v panelu. Na iPhonu to dává smysl (palec), na Macu to mate.
5. Onboarding je iPhone obrazovka roztažená přes celé okno: text nahoře, tlačítko dole, mezi tím prázdno, 25 jazyků jako řádky přes celou šířku.

**Co dělají ostatní (jen to, co se nás týká)**
- Final Cut Pro: prohlížeč vlevo nahoře, náhled uprostřed, inspektor vpravo, timeline dole přes celou šířku. Přehrávání a čas pod náhledem. Tlačítka zpět nemá (Cmd+Z a menu). Výšku klipů v timeline nastavíš posuvníkem (Clip Appearance). Klíčové snímky: Clip > Show Video Animation (Ctrl+V) otevře pod klipem pruh s řádkem pro každý efekt, zavírá se křížkem. Rychlost: Cmd+R ukáže nad klipem barevný pruh (oranžová pomaleji, modrá rychleji), mění se tažením úchytu.
- iMovie: jen tři části (prohlížeč, náhled, timeline), hranici mezi náhledem a timeline jde táhnout, Okno > Původní rozložení. Nejbližší duchu BOMBOCUT: jednoduché.
- CapCut desktop: nejbližší vzor. Média a assety vlevo nahoře (řada záložek s ikonou a názvem), přehrávač uprostřed s časem pod ním, vlastnosti vpravo, timeline dole. Nad timeline jedna řada nástrojů: vlevo zpět, znovu, rozdělit, smazat, vpravo zoom. Klíčový snímek je kosočtverec.
- DaVinci Resolve: odstrašující hromada tlačítek. Bereme jen zvyky: hlavičky stop se zámkem, okem, M a S, a křivky rychlosti a klíčových snímků otevírané tlačítkem na klipu přímo v timeline.
- LumaFusion na Macu: iPad rozložení v okně, působí stísněně. Potvrzuje, že iPad rozložení na Macu nestačí.
- Zkratky jsou všude stejné: mezerník, J / K / L, B nebo Cmd+B rozdělit, Delete, Cmd+Z, I / O začátek a konec výběru, Shift+Z celý projekt do okna. Enter v okně = hlavní tlačítko (standard macOS).
- Úvodní okna Mac appek (Xcode, aktualizace DaVinci, Pixelmator): malé okno uprostřed, 600 až 800 bodů, obrázek nahoře, tlačítka vpravo dole (hlavní úplně vpravo), Enter pokračuje, Esc zavře.

**A. Velikosti (blok 19)**
- Zůstáváme v režimu "jako iPad", velikosti pro Mac píšeme zvlášť. Přepnutí na "Optimize Interface for Mac" (100 %) by zvětšilo všechno najednou, ale změní vzhled všech přepínačů, posuvníků a nabídek a celá appka by se musela projít znovu. Možnost na později, po vydání 1.4.
- Všechny míry pro Mac v jednom souboru (`App/MacMetrics.swift`), žádná čísla natvrdo v jednotlivých obrazovkách. iPhone a iPad beze změny.
- Volba velikosti: menu Zobrazení > Velikost ovládání: Normální, Větší, Největší (x1, x1,2, x1,4). Výchozí Větší, když je obrazovka širší než 2000 bodů (Krystofův monitor), jinak Normální.

Míry (body na obrazovce Macu; v kódu se násobí 1,3, protože Mac pak všechno zmenší na 77 %):

| Co | teď | nově Normální | Větší |
|---|---|---|---|
| Popisky pod ikonami lišty, stavový pruh, pravítko | 8,5 | 11 | 13 |
| Text v panelech | 13 | 13 | 15,5 |
| Nadpisy sekcí v panelech | 13 | 15 | 18 |
| Ikona v liště akcí | 15 | 22 | 26 |
| Tlačítko v liště akcí (šířka x výška) | 51 x 46 | 68 x 60 | 82 x 72 |
| Výška lišty akcí | 58 | 76 | 90 |
| Horní lišta okna | 38 | 52 | 60 |
| Záložky workspace: výška / písmo / ikona | 23 / 10 / 10 | 32 / 13 / 16 | 38 / 15 / 19 |
| Přehrát (kruh / ikona) | 31 / 15 | 36 / 18 | 42 / 21 |
| Čas pod videem | 10 | 15 tučně | 18 |
| Hlavičky stop: šířka sloupce / písmo / ikony | úzké, asi 7 / 8 | 150 / 13 / 16 | 170 / 15 / 19 |
| Štítky na klipech (délka, Vrstva úprav) | asi 7 | 11 | 13 |

Timeline (výšky řad v bodech na obrazovce, Normální):

| Řada | teď | nově |
|---|---|---|
| Pravítko | 20 | 24 |
| V1 hlavní stopa | 46 | 72 (posuvník 48 až 120 jako Clip Appearance ve FCP) |
| V2, V3, text a obrázky | 17 | 44 |
| Zvuk | 23 | 44 |
| Titulky | 14 | 32 |

- Výška celé timeline: táhlo mezi náhledem a timeline (jako iMovie), výchozí 38 % výšky okna, nejmíň 220 bodů, pamatuje se. Řady začínají hned pod pravítkem, co se nevejde, posouvá se svisle.

**B. Rozložení editoru (blok 19)**

```
+--------------------------------------------------------------------------------------------+
| <  [Média] [Efekty] [Přechody] [Assety]     Název projektu     [Sítě] [Mřížka] [|#] [Export] |  horní lišta
+-------------------+-------------------------------------------+----------------------------+
| Workspace         |                                           | Panel           Název  [x] |
| 300 až 420 bodů,  |                 NÁHLED                    | 360 až 440 bodů,           |
| šířka jde táhnout |      (bere všechno, co zbude)             | šířka jde táhnout          |
|                   |                                           |                            |
|                   |      |<    [ > ]    >|    0:23.1 / 0:46.5   [celá obr.] |            |
+-------------------+-------------------------------------------+----------------------------+
| [zpět][znovu] | Rozdělit Rychlost ... (skupiny na střed jako teď) | [<> < >][křivka] [koš] [- zoom +] |
+---------------+----------------------------------------------------------------------------+
| V2  zámek oko | 0s        5s        10s        15s   (čas 0 vlevo, playhead jezdí)         |
| V1  zámek oko | [klip    ][klip         ][klip   ]                                          |
| A1  zámek M S | [hudba                         ]                                          |
| T1            | [titulky ]                                                                 |
+---------------+----------------------------------------------------------------------------+  <- táhlo výšky
| Název projektu                                     CPU  Paměť  Disk   [Úložiště] [Nastavení] |  stavový pruh
+--------------------------------------------------------------------------------------------+
```

Jedno místo pro každou věc:
- **Přehrávání**: jen pod náhledem uprostřed: předchozí střih, přehrát, další střih, vedle čas, vpravo celá obrazovka. Přehrát vlevo dole zmizí.
- **Zpět a znovu**: jen vlevo v liště akcí (jako CapCut) a Cmd+Z / Shift+Cmd+Z. Zmizí vpravo pod videem i nad panelem. Panelové zpět (jen kroky v panelu) na Macu není potřeba.
- **Klíčový snímek**: jen vpravo v liště akcí: kosočtverec (přidat nebo smazat na playheadu), šipky na předchozí a další, tlačítko křivky (dnes easing, po bloku 22 otevře graf editor). Ukáže se, jen když je vybrané něco, co klíčové snímky umí, místo je vyhrazené, takže lišta neposkakuje. Zmizí nad panelem a vlevo pod videem.
- **Koš**: vpravo v liště akcí, šedý jako ostatní ikony, červený až pod myší. Hlavní cesta je klávesa Delete. Fajfka "hotovo" na Macu zmizí: výběr se ruší klikem do prázdna nebo Esc.
- **Panel vpravo**: nahoře název a křížek (nebo Esc), bez fajfky a bez plovoucích tlačítek.
- **Prázdné místo mezi workspace a videem**: náhled bere, co zbude, šířka workspace a panelu jde táhnout za hranu a pamatuje se. Video na výšku má dál volbu velký přehrávač vlevo (blok 14).
- **Timeline (19b)**: čas 0 u levého kraje, playhead jezdí, při přehrávání timeline přeskočí o stránku, když playhead dojede k pravému kraji (jako FCP). Klik a tažení na pravítku a v prázdném místě posouvá playhead (blok 21 to udělá v dnešní timeline, 19b to převezme). Zoom: Cmd+= / Cmd+-, Cmd+kolečko, posuvník vpravo v liště, Shift+Z celý projekt do okna. Hlavičky stop z bloku 06 ve velikostech z tabulky.

**C. Onboarding v malém okně (blok 20)**
- Opravdové malé okno: při prvním spuštění 720 x 560 bodů uprostřed obrazovky, nejde zvětšit. Po dokončení se samo zvětší na 1280 x 860 uprostřed (jako teď první spuštění z bloku 02). Záloha, kdyby změna velikosti okna v Catalystu zlobila: karta 720 x 560 uprostřed tmavého okna.
- Nahoře header art (BOMBOCUT a postavičky) oříznutý na 720 x 240, postavičky blíž k nápisu. Pod ním obsah kroku, dole lišta: vlevo tečky kroků a Zpět, vpravo vedlejší tlačítko (Později) a hlavní limetkové (Pokračovat, Stáhnout, Začít). Enter = hlavní, Esc = Později nebo Zpět.
- Krok 1 Vítej: jen "Všechno běží offline, přímo v Macu. Žádné servery, žádný účet, žádné sbírání dat." a "Od jednoho filmaře z Česka." Pod tím jazyk aplikace (English / Čeština) jako dvě pilulky. Věta o titulcích ve 25 jazycích na Macu pryč.
- Krok 2 Jazyky: 25 jazyků jako mřížka 3 sloupce (vlajka, název, limetkové zaškrtnutí), řádky 30 bodů, vejde se bez posouvání. Pod mřížkou jeden řádek "Automatické titulky, asi 650 MB", Stáhnout a Později v liště dole.
- Krok 3 iCloud: jedna věta a jeden přepínač, ve stejném okně (teď se otevírá zvlášť přes celou obrazovku).
- Krok 4 "Kolik toho chceš vidět": místo živé střižny dvě karty vedle sebe (asi 300 x 200): Základní a Pokročilý, na každé malý obrázek lišty (pár ikon proti hodně ikonám) a jedna věta. Klik vybere (limetkový rámeček), Enter pokračuje. iPhone zůstává, jak je.
- Paywall a další úvodní otázky na Macu taky jako malé okno nebo list uprostřed, ne přes celé okno.

**D. Graf editor v timeline (blok 22)**
- Otevře se tlačítkem křivky v liště akcí, Ctrl+V (jako FCP) nebo pravým tlačítkem na klipu > Ukázat animaci. Zavře se stejně nebo křížkem v rohu pruhu.
- Pod vybraným klipem (nebo vrstvou) se otevře pruh Animace přes délku klipu, výchozí výška 140 bodů, jde táhnout. Ostatní řady se odsunou dolů. Vždy jen pro jeden klip, ať je to jednoduché.
- V pruhu jen řádky toho, co klip opravdu animuje: Rychlost (má-li křivku), Pozice, Velikost, Otočení, Krytí, Úpravy. Řádek 24 bodů s kosočtverci na místech klíčových snímků. Klik na řádek ho rozbalí na křivku, rozbalený je vždy jen jeden.
- Rychlost: stejná křivka a data jako panel Rychlost. Body táhnout nahoru (rychleji) a dolů (pomaleji), dvojklik přidá bod, Delete smaže. Barvy z lišty: rychlejší úsek nebeský, pomalejší jantarový, normální šedý (hravě, jako barevný pruh ve FCP).
- Klíčové snímky: kosočtverec táhnout do strany = jiný čas, v rozbalené křivce nahoru a dolů = hodnota. Pravé tlačítko na kosočtverci: Plynule, Lineárně, Zrychlit, Zpomalit (dnešní easing), Smazat. Úsek mezi dvěma snímky ukazuje tvar easingu.
- Všechno přes `EditorModel` jako panely: každá úprava jeden krok zpět, stejná data jako na iPhonu, projekty zůstávají kompatibilní. iPhone dál používá panel Rychlost a easing.
- První verze: rychlost, kosočtverce a easing. Tažení hodnot (Pozice, Krytí) v křivce až ve druhé verzi.

**E. Pořadí a rozsah**
1. **21** scrub a Enter (běží zvlášť, malé).
2. **19a Míry a jedno místo pro ovládání** (hotovo 2026-12-01): `MacMetrics` a volba velikosti, horní lišta, lišta akcí, záložky workspace, transport pod náhledem, zpět / znovu / klíčový snímek / koš do lišty, panel bez fajfky a plovoucích tlačítek, táhla šířky workspace a panelu. Jedna session (`EditorView`, `Workspace`, `ToolGroups`, `MacStatusBar`, `Pad`).
3. **20 Onboarding** v malém okně (hotovo 2026-12-01): může běžet souběžně s 19a, sahá na jiné soubory (`Home/Onboarding`, `LanguageSetupView`, `UIMode`, `CloudSetupView`, `App/MacWindow`). Jedna session.
4. Nový testovací build pro Krystofa po 19a a 20, ať vidí velikosti dřív, než se sáhne na timeline.
5. **19b Timeline pro desktop**: výšky řad a posuvník výšky klipů, táhlo výšky timeline, čas 0 vlevo a jezdící playhead, větší hlavičky stop. Až po sloučení `mac-tracks` do `mac` (hlavičky stop a `TimelineView` by se jinak popraly). `TimelineView` má 2500 řádků postavených kolem playheadu uprostřed, počítat s jednou až dvěma sessions.
6. **22 Graf editor** po 19b (staví na nové timeline). Jedna až dvě sessions.

**F. Otázky na Krystofa** (Krystof odpověděl 2026-11-30: všechno podle doporučení. Timeline jako na desktopu, výchozí Větší + volba v menu Zobrazení, zpět a znovu jako tlačítka v liště + Cmd+Z, onboarding jako malé okno, které se pak zvětší.)
1. Timeline jako na desktopu (čas 0 vlevo, playhead jezdí, jako FCP, CapCut, DaVinci), nebo nechat playhead uprostřed jako na iPhonu? Doporučuju desktop.
2. Velikost: výchozí "Větší" na velkém monitoru a volba v menu Zobrazení (Normální, Větší, Největší). Stačí, nebo chceš výchozí ještě větší?
3. Zpět a znovu jako tlačítka vlevo v liště akcí (CapCut), nebo jen Cmd+Z jako ve Final Cutu?
4. Onboarding jako opravdové malé okno, které se po dokončení zvětší: OK?

Poznámka pro snímky: DebugSnap funguje jen přes `open -n -W --env CFFIXED_USER_HOME=... --env BOMBO_SNAP=... Bombocut.app --args -demo adjust`. Přímé spuštění binárky z terminálu okno neukáže a snímek nevznikne.

#### Research z bloku 23 (2026-12-01)

Navazuje na "Plán z bloku 18" (ten říká, co a kam, tohle říká, jak velké a jak se to chová). Pravidla mají číslo R-xx, aby se na ně dal odvolat KRITIK (`docs/mac-kritik.md`). Všechna čísla jsou **body na obrazovce Macu** (v kódu x 1,3, viz `App/MacMetrics.swift`), pro Normální velikost; Větší = x 1,2. Zdroje: HIG = Apple Human Interface Guidelines pro macOS (developer.apple.com/design/human-interface-guidelines, stránka v závorce), FCP = Final Cut Pro User Guide (support.apple.com/guide/final-cut-pro), Blender = docs.blender.org/manual (editors/graph_editor), Resolve = DaVinci Resolve manuál, Premiere a AE = helpx.adobe.com. Co výrobci nedokumentují (výšky stop, šířky inspektorů v bodech), je označené "naše volba" a odvozené z HIG.

**A. Displeje a měřítko**
- R-01 Nejmenší cíl: 13" MacBook Air, výchozí zobrazení "jako 1470 x 956" (hlášeno uživateli, Apple uvádí jen panel 2560 x 1664, apple.com/macbook-air/specs). Okno bez lišty menu a Docku je asi **1470 x 920**. 14" MacBook Pro 1512 x 982 (9to5mac 2021). Velký monitor 2560 x 1440.
- R-02 Catalyst "jako iPad" zmenšuje na 77 %: 100 bodů v kódu = 77 na obrazovce, 17 bodů iOS textu = 13 bodů Mac textu (WWDC20 10056, Apple "Choosing a user interface idiom for your Mac app"). Každé číslo v kódu = cíl x 1,3.
- R-03 Na 13" musí být vidět bez posouvání: náhled, lišta akcí, aspoň 3 řady timeline (V1, jedna vrstva, zvuk) a otevřený panel. Víc místa na velkém monitoru jde do náhledu a timeline, ne do větších mezer (Resolve: menší obrazovky dostávají zkrácené názvy a ikony, rozložení zůstává, forum.blackmagicdesign.com).

**B. Písmo**
- R-10 Běžný text 13 bodů, nejmenší 10 (HIG accessibility, typography). Textové styly macOS (velikost / řádek): nadpis okna 22/26, Title2 17/22, **Title3 15/20 (nadpis sekce)**, **Headline 13/16 tučně (název řádku, záložka)**, **Body 13/16**, Callout 12/15, Subheadline 11/14, Footnote a Caption 10/13 (HIG typography).
- R-11 Kde co: název panelu 15 tučně, nadpis sekce 13 tučně, popisek slideru 12, hodnota 12 s číslicemi stejné šířky, nápověda pod ovládáním 11, popisek pod ikonou v liště 11, pravítko a štítky na klipech 10 až 11. Nic pod 10 (HIG).
- R-12 macOS nemá Dynamic Type (HIG typography), proto musí každé písmo v panelech jít přes `MacMetrics` (v Catalystu "jako iPad" `dynamicTypeSize` nefunguje, decisions 2026-12-01). Text uvnitř panelů roste s volbou Velikost ovládání stejně jako lišty.

**C. Ovládání a mezery**
- R-20 Klikací plocha: výchozí 28 x 28, nejmenší 20 x 20 bodů (HIG accessibility). Ikonové tlačítko v liště 28 až 32 vysoké. Kolem ovládání s rámečkem 12 bodů volna, kolem bez rámečku 24 (HIG accessibility).
- R-21 macOS 26 zvedl výšky ovládání (mini až medium "o něco vyšší", nová velikost extra large pro hlavní akci, velké jsou kapsle; WWDC25 310). Náš limetkový Export jako kapsle a jediná hlavní akce vpravo v horní liště odpovídá (HIG toolbars: jedna zvýrazněná akce, na konci lišty).
- R-22 Mřížka 4 bodů (naše volba, HIG číslo neuvádí): odsazení obsahu panelu 12, mezi řádky 4 až 8, mezi sekcemi 16, okraj okna 8.
- R-23 Horní lišta okna: nejvýš 3 skupiny (navigace a workspace, střed, akce vpravo), názvy do 15 znaků, každá věc z lišty musí být i v menu (HIG toolbars).

**D. Panely a inspektory (pravý panel)**
- R-30 Řádek slideru (naše volba z HIG sliders + FCP + CapCut): výška **28**, zleva popisek 12 bodů ve sloupci **88** široký (zarovnaný doleva, ukončený bez dvojtečky, jak to dělá FCP), slider přes zbytek, pole s hodnotou **52 x 22** vpravo, za ním kosočtverec klíčového snímku 16 (jen když panel klíčové snímky umí). Minimum vlevo, maximum vpravo (HIG sliders).
- R-31 Pole s hodnotou: tažení myší do strany mění hodnotu (Blender a AE "scrubby" pole), dvojklik = psaní čísla, Return potvrdí, Esc vrátí. Šipky nahoru dolů o krok, se Shiftem 10 kroků. Nad sliderem při tažení bublina s hodnotou (HIG sliders: ukázat hodnotu, pro přesnost dát pole s číslem).
- R-32 Dvojklik na slider vrátí výchozí hodnotu (dnes `BSlider` umí). Změněná hodnota je vidět (limetková ikonka, blok 16) a sekce má vpravo v nadpisu "Vrátit" (FCP: Reset u každého efektu).
- R-33 Sekce: nadpis 13 tučně, výška řádku nadpisu **32**, šipka sbalení vpravo (zavřená ukazuje doprava, otevřená dolů), pamatuje se. Nejčastější sekce otevřené, pokročilé sbalené (HIG disclosure-controls; FCP Show / Hide u efektu, Resolve skupiny v Inspectoru). Nejvýš jedna úroveň sbalování.
- R-34 Klíčové snímky v panelu: tlačítko je **u nadpisu panelu nebo sekce, ne u každého řádku.** Důvod v datech: jeden klíčový snímek nese celý vzhled najednou (`Keyframe.look`, viz H), takže kosočtverec u řádku "Krytí" by ve skutečnosti přidal snímek všem hodnotám (Resolve to dělá stejně: kosočtverec skupiny přidá snímek všem parametrům skupiny). Řádky, které se mezi snímky mění, mají u hodnoty malou tečku. Vedle kosočtverce šipky na předchozí a další snímek (FCP Option-; a Option-'). Změna hodnoty, když už klip snímky má, přidá nebo upraví snímek na playheadu sama (FCP, dnes `applyLook`).
- R-35 Šířka panelu: 340 až 440, výchozí 360 na 13" a 400 na velkém monitoru (naše volba; FCP inspektor jde přepnout na půl a celou výšku Ctrl-Cmd-4). Mřížky dlaždic v panelu: dlaždice 72 až 96 široká, 3 sloupce na 360, 4 na 440 (blok 16 má 3 a 4).
- R-36 Panel se schová a ukáže zkratkou a příkazem v menu Zobrazení (HIG split-views: schovatelné části mají tlačítko a příkaz s klávesou; FCP Cmd-4 inspektor). Návrh: Cmd-4 panel, Ctrl-Cmd-1 workspace (FCP prohlížeč), Esc zavře panel.
- R-37 Dělicí čára mezi sloupci 1 bod, táhlo hrany s plochou aspoň 8 bodů, nejmenší a největší šířka, aby čára nezmizela (HIG split-views).

**E. Menu a kontextová menu**
- R-40 Pořadí lišty menu: BOMBOCUT, File, Edit, View, (Clip / Mark, vlastní menu), Playback, Window, Help (HIG the-menu-bar). Window menu musí být i s jedním oknem, View musí mít Enter / Exit Full Screen.
- R-41 Nedostupné položky v liště menu zešednout, ne schovat (HIG the-menu-bar). Popisky jsou slovesa, "..." když následuje další volba, skupiny oddělené čárou, podmenu jen jedna úroveň a když má víc než asi 5 položek, patří do vlastního menu (HIG menus).
- R-42 Kontextové menu (pravé tlačítko): málo položek, nejvýš asi 3 skupiny, nedostupné **schovat** (kromě Vyjmout, Kopírovat, Vložit), bez zkratek, jedna úroveň podmenu, a každá položka musí být i v liště menu (HIG context-menus). Na klipu tedy jen to, co se s klipem dělá nejčastěji (Rozdělit, Rychlost, Duplikovat, Smazat; Ukázat animaci; Barva klipu).
- R-43 Přepínače v menu mají fajfku nebo text "Ukázat X / Skrýt X" (HIG menus). Velikost ovládání, Ukázat animaci, Ukázat titulky.

**F. Workspaces a přepínání**
- R-50 Naše workspace záložky (Média, Efekty, Přechody, Assety) jsou obsah levého sloupce, ne rozložení okna. FCP rozložení ukládá zvlášť v Window > Workspaces (support.apple.com/guide/final-cut-pro ver6b3626147). Pro BOMBOCUT: žádné vlastní ukládání rozložení (jednoduché), jen Window > Původní rozložení (iMovie) a velký přehrávač vlevo (blok 14).
- R-51 Přepínání záložek i z klávesnice: Option-Cmd-1 až 4 (naše volba, Cmd-1 až 4 nechat na menu Window) a v menu View. Aktivní záložka limetková pilulka (dnes), ostatní text 13 a ikona 16.
- R-52 Levý sloupec se sám sbalí, když by náhledu zbylo méně než **640 bodů šířky** (HIG sidebars: sbalit při zúžení okna; nesbalovat ve výchozím stavu). Sbalený = jen záložky v horní liště, klik ho vrátí.
- R-53 Sidebar: nejvýš 2 úrovně (složky v Médiích jsou jedna), důležité věci ne dole (HIG sidebars). Řádek položky v Médiích 44 s náhledem 40 x 40 (naše volba, macOS má velké řádky sidebaru až kolem 32 bez náhledu).

**G. 13" MacBook proti velkému monitoru (rozpočet výšky)**
- R-60 Na 13" (okno 920 vysoké) se výška dělí takhle (naše volba z R-03): horní lišta 44, náhled s přehráváním aspoň 400, lišta akcí 60, timeline aspoň 300, stavový pruh 24. Lišty dohromady nejvýš 130 (14 %). Dnes (19a, Normální) mají horní lišta 52 + přehrávání 48 + lišta akcí 76 + stavový pruh 26 = 202 bodů (22 %), na timeline zbývá málo: zmenšit lištu akcí na 13" (ikona 20, popisek 11, výška 60) a přehrávání dát na jeden řádek s časem (36).
- R-61 Na velkém monitoru (1400 vysoké, Větší) roste: písmo a ovládání x 1,2, timeline na 38 až 45 % výšky (FCP, iMovie, CapCut 35 až 45 %, blok 18), náhled bere zbytek. Mezery a okraje x 1,2, ne víc.
- R-62 Šířka na 13": workspace 280 až 320, panel 340 až 360, náhled zbytek (nejmíň 640, jinak R-52). Video na výšku (9:16) dostane víc výšky volbou velký přehrávač vlevo (blok 14).

**H. Timeline**
- R-70 Výšky řad (Normální, z bloku 18 a inboxu 2026-12-01: text a titulky výrazně vyšší): pravítko 24, V1 72 (posuvník 48 až 120, FCP Clip Height ve Vzhledu klipů), vrstvy a texty **48**, zvuk 48, titulky **40**. Štítky na klipech 11.
- R-71 Titulky mají vlastní řadu **nahoře nad videem**, oddělenou čárou, nejvýš 25 % výšky timeline (Premiere: stopa titulků je vždy nahoře a max 25 % výšky; Resolve: stopa titulků nad video stopami).
- R-72 Svislý zoom: Shift + kolečko mění výšku všech řad, Option + kolečko nad hlavičkou jen té řady (Premiere, Resolve), posuvník výšky klipů v liště nebo menu (FCP Clip Height, Resolve Track Height), Option-Shift-Z svisle vše do okna (FCP).
- R-73 Vodorovný zoom: Cmd-= a Cmd-- (dnes), Shift-Z celý projekt do okna (FCP, plán 18), Cmd + kolečko a sevření prstů kolem kurzoru (dnes, blok 01).
- R-74 Hlavičky stop 150 široké (blok 18), písmo 13, ikony 16 (zámek, oko, M, S). Výška hlavičky = výška řady.

**I. Graf editor (návrh UI pro blok 22, hlavní vzor Blender Graph Editor)**

Co je dnes v datech (ověřeno v kódu na `mac`, 2026-12-01). Graf musí kreslit přesně tohle, nic si nevymýšlet:

| Co | Kde | Čas | Hodnota | Mezi body |
|---|---|---|---|---|
| Klíčový snímek klipu | `Clip.keyframes: [Keyframe]` (`Model/Look.swift`) | `t` = sekundy ve zdrojovém souboru (po střihu i změně rychlosti zůstane na stejném políčku) | celý `Look`: `transform` (x, y, scale, rotation, stretch, anchor, 3D tilt, roll, depth...), `opacity`, `effects` (expozice, kontrast... všech asi 20 posuvníků) | `ease` (Linear, Ease, Quad, Bezier) a `easeDir` (In, Out, Both) platí pro celý úsek k dalšímu snímku a pro **všechny** hodnoty najednou; `LookState.look(atSource:)` = `Look.lerp(a, b, ease.apply(f))` |
| Klíčový snímek vrstvy (text, obrázek, video) | `Overlay.keys: [OverlayKey]` (`Model/Overlay.swift`) | `t` = sekundy od začátku vrstvy | `transform` a `opacity` | stejně jako u klipu (`pose(at:)`) |
| Klíčový snímek Stacku | `Stack.keyframes` (`Model/Stack.swift`) | sekundy od začátku Stacku | celý `Look` | stejně |
| Rychlostní křivka | `Clip.speedCurve: [SpeedPoint]` (`Model/Models.swift`), u video vrstev `Overlay.speedCurve` | `t` = 0 až 1 přes zdrojový úsek klipu (in až out) | `v` = násobek rychlosti 0,05x až 15x | hladká monotónní kubika v log2 (`SpeedCurve.value`, Fritsch a Carlson: nikdy nepřestřelí bod), z ní `Retime` skládá až 240 úseků, a ty dávají délku klipu |

Důsledky pro návrh:
1. **Čas je společný, hodnoty ne.** Jeden klíčový snímek nese všechny hodnoty najednou. Posun kosočtverce do strany posune čas pro všechny kanály (jako sloupec v Dope Sheetu Blenderu), nahoru a dolů se mění jen hodnota jednoho kanálu. Kanál (řádek v grafu) = jedna hodnota, která se mezi snímky opravdu mění (např. Velikost a Krytí), ostatní se neukazují.
2. **Úchyty nejsou za bod, ale za úsek.** Tvar mezi dvěma snímky je jedna časová křivka 0 až 1 (easing), společná pro všechny kanály, tak jako "Influence" v After Effects nebo `cubic-bezier` v CSS. V grafu se proto ukážou dva úchyty na úsek (odchod z levého snímku, příchod do pravého) a jejich tvar platí pro všechny kanály toho úseku. Typy z Blenderu se mapují: Constant = (zatím není, návrh "Držet"), Linear = Linear, Bezier = Bezier, Ease In / Out / In-Out = `easeDir`, Sine = Ease, Quad = Quad. Ostatní Blender typy (Back, Bounce, Elastic) nedělat.
3. **Volné úchyty potřebují nové pole.** Dnešní data mají jen 4 hotové tvary. Tažení úchytu by uložilo vlastní tvar: návrh `Keyframe.bez: [Double]?` (x1, y1, x2, y2 jako `Ease.cubicBezier`), stejně u `OverlayKey`. Starší appka nové pole přeskočí a použije `ease`, projekt se neotevře rozbitý, jen s hotovým tvarem. Rozhodnutí pro blok 22 (zeptat se Krystofa), v první verzi stačí hotové tvary.
4. **Rychlost má úchyty automaticky** (jako Auto Clamped v Blenderu): křivka mezi body se počítá sama a nepřestřelí. Žádné úchyty k tažení, jen body. To je správně a jednoduché, nechat.
5. **Osa času v timeline není lineární vůči datům.** Klíčové snímky jsou ve zdrojovém čase, rychlost v 0 až 1 zdroje. Na timeline se kreslí přes `Retime.local(atSource:)` (zdroj na čas v klipu) a zpět `source(atLocal:)`. U klipu s rychlostní křivkou se tedy body hustí tam, kde je klip zrychlený.
6. **Tažení rychlosti mění délku klipu.** Během tažení bodu nahoru a dolů zůstane měřítko osy x zamčené (kreslit podle zdrojového času klipu, jako je teď v panelu), nová délka klipu se ukáže číslem ("4,2 s, bylo 6,0 s") a timeline se přepočítá až po puštění. Jinak by graf pod myší ujížděl.

Rozložení (Mac, pod vybraným klipem v timeline, z plánu bloku 18 část D, upřesněno):

```
+--------------------+-------------------------------------------------------------------+
| V1 [klip ........] |                                                                   |
+--------------------+-------------------------------------------------------------------+
| Animace        [x] |  0s        1s        2s        3s        4s   (čas = timeline)   |
| ( ) Rychlost   2,0x|        o----------\                                               |
| (*) Velikost  135 %|  <>----------------<>-------------<>      <- kosočtverce = snímky  |
| ( ) Krytí      80 %|           ___/----\___                     <- rozbalený kanál      |
| ( ) Expozice  +0,3 |  ___/                  \___                   s úchyty úseku       |
| [Plynule v]  [A] []|  osa hodnot vlevo: 100 % ... 150 %  (svislý zoom vlastní)        |
+--------------------+-------------------------------------------------------------------+
```

- Vlevo seznam kanálů (jako kanály v Blenderu), šířka stejná jako hlavičky stop. Kanál: barevná tečka (Pozice X červená, Y zelená jako v Blenderu, Velikost nebeská, Krytí bílá, Úpravy levandulová podle skupin lišty, Rychlost jantarová), název, hodnota na playheadu (dá se přepsat číslem). Klik vybere kanál, Shift a Cmd přidá další, oko skryje. Víc kanálů se kreslí přes sebe, každý v rámci své normalizované výšky (Blender Normalize), aby Krytí 0 až 100 % a Pozice -0,2 až 0,2 byly vidět najednou; s jedním kanálem jsou osy ve skutečných jednotkách.
- Jednotky jako v panelech, ne vnitřní čísla: Pozice v % šířky plátna, Velikost v %, Otočení ve stupních (v datech radiány), Krytí v %, Úpravy -100 až +100 jako slider. Rychlost na ose v násobcích 0,05x až 15x se stejnou logaritmickou osou jako panel Rychlost (`SpeedSheet.graphY`, 1x je vodorovná čára, nad ní rychleji, pod ní pomaleji), takže iPhone a Mac ukazují stejný tvar.

Ovládání (Blender jako vzor, zjednodušené, vše i myší bez klávesnice):

| Akce | Myš | Klávesa | Pozn. |
|---|---|---|---|
| Vybrat snímek | klik | | Shift+klik přidá, Cmd+klik přepne |
| Vybrat víc | tažení obdélníku z prázdna | B (Blender), Cmd+A vše, Esc nic | |
| Posun v čase | tažení kosočtverce do strany | G pak myš (Blender), šipky vlevo vpravo o snímek | nejde přes sousední snímek, přichytí se k playheadu a střihům (magnet jako v timeline) |
| Změna hodnoty | tažení bodu nahoru a dolů | šipky nahoru dolů, Shift = 10x | Shift při tažení = zamknout osu (jen čas nebo jen hodnota, jako X a Y v Blenderu) |
| Přesná hodnota | dvojklik na bod: pole s číslem | Return potvrdí | |
| Přidat snímek | dvojklik na křivku | Cmd+K (už existuje) | nový snímek bere hodnotu z křivky v tom místě, nic neposkočí |
| Smazat | | Delete | stejné jako dnes kosočtverec |
| Typ úseku | pravé tlačítko na úseku nebo snímku: Linear, Plynule, Quad, Bezier a In / Out / Oba (dnešní `EaseGrid` jako malá ikonková nabídka) | T (Blender) | platí pro úsek od vybraného snímku dál |
| Úchyty úseku | tažení úchytu (jen u Bezier, bod 3 výš) | V: typ úchytů | v první verzi bez volných úchytů |
| Zoom času | Cmd+kolečko, sevření prstů | Cmd+= / Cmd+- | sdílený s timeline (graf je pod klipem) |
| Zoom hodnot | Option+kolečko nad grafem, tažení osy hodnot | | jen svisle, vlastní pro graf |
| Vše do okna | dvojklik na prázdné místo | Home nebo Shift+Z (Blender Home, FCP Shift+Z) | vybrané do okna: F |
| Výška pruhu | tažení spodní hrany | | výchozí 160 bodů (13") až 220 (4K), nejmíň 100, pamatuje se |
| Zavřít | křížek, Esc | Ctrl+V (FCP Show Video Animation) | |

Co v první verzi neumět (držet jednoduché): grafy víc klipů najednou, kopírování křivek, modifikátory (Blender Noise, Cycles), Back / Bounce / Elastic, volné úchyty pro každý kanál zvlášť.

Postup stavby pro blok 22: (a) jen čtení: pruh, kanály, kosočtverce, správně nakreslené křivky přes `look(atSource:)` a `SpeedCurve.value` (test: graf v každém pixelu = hodnota, kterou vykreslí náhled); (b) výběr, posun v čase, změna hodnoty, typ úseku; (c) rychlost v grafu; (d) případně volné úchyty s novým polem. Každá úprava přes `EditorModel` (`mutateLook`, `setCurve`) jako jeden krok zpět.

Zdroje grafu: Blender manuál (graph_editor/introduction: navigace, Home, Normalize, výběr A / B / Alt-A; fcurves/editing: G, S, T interpolace, V úchyty, Shift pomaleji; fcurves/properties: Constant, Linear, Bezier, easing In / Out / In-Out, typy úchytů Automatic, Auto Clamped "bez přestřelení, doporučený výchozí", Vector, Aligned, Free; channels: skrýt, zamknout, Ctrl-klik sólo), FCP (Ctrl-V Video Animation, Option-klik přidá snímek, bílé kosočtverce, Cmd-R retime), Resolve (Curve Editor tlačítkem na klipu nebo Shift-C, Bezier úchyty u snímků s easingem), After Effects (Value a Speed graph, Easy Ease F9 = rychlost 0 a vliv 33,33 % na obou stranách).

#### KRITIK (blok 24)

Poslední běh: 2026-12-01, commit ffa28499 (= `origin/mac` 7e362bb + jen Debug změny bloku 24), snímky `BOMBOCUT/assets/mac-kritik/2026-12-01-0141-ffa28499/` (mimo git). Postup a zadání: [mac-kritik.md](mac-kritik.md). Nový běh tuhle sekci nahradí.

Omezení tohoto běhu: displej Mac Studia byl nastavený na 1920 x 1080, takže okno "4K" má 2560 x 1051 místo 2560 x 1400 (šířka a velikosti platí, svislé proporce ne). Nastavení a Export (sheety) DebugSnap zatím nezachytí. Kritik hodnotil 32 snímků editoru a domova a 4 snímky úvodu.

Shrnutí kritika: Horní lišta, lišta nástrojů a úvodní okno už vypadají jako Mac, ale všechno pod nimi je pořád iPhone: timeline, obsah panelů a workspace mají iPhone velikosti, písmo 7 až 10 bodů a s volbou Větší nerostou. Největší problém je lišta nástrojů na 13", která bez náznaku schovává 10 nástrojů, druhý je timeline (135 bodů z 920, řady 14 až 17 bodů). Dobře: záložky a Export 31 bodů s písmem 13, lišta nástrojů ikony 22 a popisky 11, zpět, klíčový snímek a koš na jednom místě, panel zavírá jen křížek.

**Top 10**
1. K-1 Na 13" nejsou vidět Maska, Stabilizace, Hlasitost a 7 dalších nástrojů a nic nenaznačuje, že tam jsou.
2. K-2 Timeline má 15 % výšky, řady 14 až 17 bodů a playhead uprostřed.
3. K-3 Text pod 10 bodů je skoro v každém panelu, ve workspace i v timeline.
4. K-4 Lišty berou 226 bodů z 920 a ubírají místo timeline.
5. K-5 Volba Větší zvětší rám, ale obsah panelů, workspace i timeline zůstane stejný.
6. K-6 Slidery jsou iPhonové (60 bodů na řádek, bez čísla), v panelu se vejde málo a nejde zadat přesná hodnota.
7. K-8 Asi 35 textů na Macu radí klepat a sahat prstem.
8. K-7 Rychlost má vlastní zpět a přehrávání, Efekty, Přechody a Filtry jsou na dvou až třech místech.
9. K-12 Levý sloupec a malé panely jsou ze 70 až 85 % prázdné, zatímco timeline je zmáčknutá.
10. K-14 Nápověda v panelech leze pod posuvník a k okraji, vypadá to rozbitě.

**Problémy podle závažnosti** (P1 brání práci nebo vypadá rozbitě, P2 zdržuje nebo mate, P3 kosmetika; míry v bodech obrazovky)

K-1. [P1] Lišta nástrojů na 13" tiše schovává 10 nástrojů
- Snímek: 13-03, 13-04, 13-10, 13-12 proti 4k-03, 4k-10
- Co je špatně: s vybraným klipem 4k ukazuje 27 nástrojů, 13" jen 17. Filtry, Efekty, Maska, Stabilizace, Motion blur, Přechod, Zvuk z videa, Řeč, Hlasitost, Odstranit ticho jsou za vodorovným posunem bez posuvníku a bez náznaku (27 x 68 = 1836 bodů, okno 1470).
- Pravidlo: R-03, R-60, plán 18 B
- Návrh: změřit šířku prostřední skupiny, co se nevejde, dát pod tlačítko "Další" (ellipsis.circle, 68 x 60) s nabídkou; všechny nástroje i do lišty menu (menu Klip, R-40). `EditorView.swift` `toolScroller` (ř. 1377), `ToolGroups.swift`.
- Blok: 25

K-2. [P1] Timeline je pořád iPhonová: nízká, drobné řady, playhead uprostřed
- Snímek: 13-02, 13-08, 13-16, 4k-02, 4k-16
- Co je špatně: výška 135 z 920 (15 %), na 4k 136 (neroste). Pravítko asi 16, V1 46, text a vrstvy 15 až 17, titulky 14, zvuk 15. Playhead uprostřed, 43 % šířky na začátku prázdné, hlavičky stop chybí, písmo štítků 7 až 8.
- Pravidlo: R-60, R-61, R-70, R-74, R-11
- Návrh: podle plánu 19b táhlo výšky (38 %, na 13" nejméně 300), čas 0 vlevo, jezdící playhead, výšky řad z `MacMetrics` místo konstant v `TimelineView.swift` (`LaneLayout` ř. 2206, `OverlayLane.rowHeight` 22, `CaptionLane.height` 18, `AudioLane.rowHeight` 30, `stripHeight` 60): pt(24), pt(72), pt(48), pt(48), pt(40).
- Blok: 19b

K-3. [P2] Písmo pod 10 bodů skoro všude mimo lišty
- Snímek: všechny 13-* a 4k-*, setup-3
- Co je špatně: "Souborů: 3" asi 9, podtitul média 9,5, nápovědy v Efektech a Přechodech 9, popisky dlaždic 9, nápovědy v panelech 10, podtitulky přepínačů v Rychlosti 8,5, osa grafu rychlosti 7, "Kopírovat jako překrytí" a "Odstranit ticho" zmenšené na 8,5, "+ Aa" v timeline 7, náhled Pokročilý v úvodu 5,5.
- Pravidlo: R-10, R-11, R-12
- Návrh: textové styly v `MacMetrics` (`caption` pt(11), `label` pt(12), `body` pt(13), `heading` pt(13)), na Macu jimi nahradit `.caption`, `.caption2`, `.footnote` a `.system(size: <11)` (nejvíc `TimelineView` 20, `CaptionsSheet` 18, `MotionBlurSheet` 16, `Sheets` 15, `UIMode` 11, `Onboarding` 10, `AdjustSheet` 9, `FiltersSheet` 8, `Workspace` 7, `SpeedSheet` 7). Dlouhé popisky v liště zalomit na dva řádky místo zmenšování.
- Blok: 25

K-4. [P2] Lišty berou čtvrtinu výšky 13"
- Snímek: 13-02 a všechny 13-*
- Co je špatně: horní pruh 84 (pilulky 31 sedí až na y 42), přehrávání 40 až 48, lišta nástrojů 75, stavový pruh 27, dohromady asi 226 (25 %), timeline 135. Panel 380 (na 13" má být 340 až 360).
- Pravidlo: R-60, R-62
- Návrh: Normální v `MacMetrics`: `barHeight` pt(60), `toolHeight` pt(52), `toolIcon` pt(20), `transportHeight` pt(36), `statusHeight` pt(24), `panelDefault` pt(360). Zjistit, proč je nad pilulkami 40 bodů volna (titulková lišta okna?), horní lištu na 44.
- Blok: 25

K-5. [P2] S volbou Větší roste jen rám, obsah ne
- Snímek: 4k-02, 4k-07, 4k-12 proti 13-02, 13-07, 13-12
- Co je špatně: roste lišta nástrojů (75 na 89), záložky a nadpis panelu. Řádek média 40 na obou, nápověda v panelu Text na 4k 8,5 (menší než na 13"), graf rychlosti 145 a 143, timeline 135 a 136, dlaždice stejné. Panel na 4k 452 široký, písmo stejné.
- Pravidlo: R-12, R-61
- Návrh: `@Environment(\.mac)` v panelech (`PanelControls`, `BSlider`, `AdjustSheet`, `SpeedSheet`, `CaptionsSheet`, `OverlaySheet`, `FiltersSheet`) a v obsahu workspace (`Workspace.swift` ř. 91 až 205, `AssetBrowser.swift`), výšky grafů z `mac.pt(150)`.
- Blok: 25

K-6. [P2] Řádky sliderů jsou iPhonové, bez pole s hodnotou a každý jinak
- Snímek: 13-07, 13-10, 13-13, 4k-10
- Co je špatně: popisek nad sliderem, řádek 55 až 60, v Úpravách se na 13" vejdou 2 slidery HSL. Hodnota jen někde (Hlasitost "100 %", Úpravy "0", Text nic), pole na přesné číslo chybí všude.
- Pravidlo: R-30, R-31
- Návrh: jeden `MacSliderRow` (popisek vlevo, `BSlider`, pole s hodnotou, které jde táhnout a psát) ve všech panelech. `BSlider.swift`, `PanelControls.swift`.
- Blok: 25

K-7. [P2] Zdvojené ovládání a tři cesty k témuž
- Snímek: 13-12, 4k-03, 13-06
- Co je špatně: panel Rychlost má vlastní Zpět, Znovu a Přehrát. Efekty jsou záložka, nástroj v liště i kategorie v Assetech, Přechody taky, Filtry nástroj i kategorie.
- Pravidlo: plán 18 B, R-50
- Návrh: v `SpeedSheet` na Macu schovat panelové zpět, znovu a přehrát. Z Assetů na Macu vyřadit Efekty a Přechody, nebo sloučit záložky do "Efekty a přechody".
- Blok: 25

K-8. [P2] Na Macu se pořád "klepe" a "dotýká prstem"
- Snímek: 13-01 (Beta karta), 13-10 ("Dotkni se křivky..."), 13-12 ("Klepnutím na čáru..."), 13-09, 13-08 (demo titulek "přímo v iPhonu")
- Co je špatně: asi 35 českých textů s "klepni", "prst", "dotkni". Efekty a Přechody už mají "Klikni".
- Pravidlo: plán 18, HIG (jazyk platformy)
- Návrh: Mac verze textů (jako blok 02, klíč s "mac"), slova "klikni", "dvojklik", "táhni myší". Beta kartu na Macu přepsat (Nápověda > Poslat zpětnou vazbu).
- Blok: 25

K-9. [P2] Ikony bez popisku
- Snímek: 13-01 (Info, Úložiště, Nastavení), 13-02 (mřížka a rozložení v horní liště, disk a kolečko ve stavovém pruhu), 13-10 a 13-16 (oko v náhledu), 13-08 (kruhová šipka u titulků), 13-11 (postava a srdce ve filtrech)
- Pravidlo: R-23, R-20, HIG toolbars
- Návrh: ikonám v horní liště a na domově krátký text, všude `.help("...")`, kruhovou šipku u titulku pojmenovat, oko v náhledu jako pilulka s textem.
- Blok: 25

K-10. [P2] Tlačítka pro přidání vrstvy v timeline jsou mikro
- Snímek: 13-02, 4k-02
- Co je špatně: "+ Aa", "+ obrázek", "+ nota" 32 x 15, písmo asi 7, na 4k stejné.
- Pravidlo: R-20, R-74
- Návrh: do hlaviček stop z 19b, "+" 28 x 28 s tooltipem, nebo jedno "+ Přidat" s nabídkou.
- Blok: 19b

K-11. [P2] Výchozí zoom timeline neukáže celý projekt
- Snímek: 13-16, 4k-16, 13-02
- Co je špatně: projekt 16,7 s zabírá na 13" 385 z 1470 bodů, na 4k 384 z 2560.
- Pravidlo: R-73
- Návrh: při otevření a změně velikosti okna (dokud uživatel nezoomoval) `pxPerSec` tak, aby projekt zabral asi 90 % šířky.
- Blok: 19b

K-12. [P2] Prázdná místa v levém sloupci a panelech, timeline nemá místo
- Snímek: 13-02, 13-04, 13-13, 13-08, 4k-02
- Co je špatně: Média 3 řádky ve sloupci 320 x 590 (80 % prázdné), Efekty 85 % prázdné, Hlasitost 70 %, Titulky Text 50 %. Na 4k náhled 9:16 jen 360 z asi 1750 bodů šířky.
- Pravidlo: R-03, R-61, R-53
- Návrh: řádek média 44 s náhledem 40 x 40 a pod seznamem plocha "Přetáhni sem videa z Finderu", víc výšky pro timeline (K-2), malé panely nižší.
- Blok: 25 a 19b

K-13. [P2] Záložka Assety mění šířku sloupce a video poskočí
- Snímek: 13-06 proti 13-04, 4k-06
- Co je špatně: sloupec z 320 na 380 (4k 384 na 463), video se posune o 30 bodů.
- Pravidlo: R-35, R-37, R-62
- Návrh: jedna šířka pro všechny záložky, kategorie Assetů jako pilulky nahoře nebo sloupec ikon 44 široký.
- Blok: 25

K-14. [P2] Nápověda v panelu leze pod posuvník a k okraji
- Snímek: 13-07, 13-09
- Co je špatně: odstavec bez pravého odsazení, text na x 1443 a 1444, posuvník na 1440.
- Pravidlo: R-22
- Návrh: obsahu panelu vpravo pt(12), posuvníku vlastní okraj (`EditorView.swift` ř. 239). Pětiřádkové nápovědy zkrátit na větu, zbytek do `.help()`.
- Blok: 25

K-15. [P2] Domov neroste a je to ostrůvek uprostřed prázdna
- Snímek: 13-01, 4k-01
- Co je špatně: obsah 498 x 320, pod ním 56 % výšky prázdné, na 4k stejně široký a stejné písmo, popis "Vyber klipy..." asi 9, žádná nápověda k přetažení z Finderu.
- Pravidlo: R-12, R-61, R-10
- Návrh: `HomeView` na Macu přes `MacMetrics`, sloupec 50 % okna (nejvíc 900), projekty jako mřížka náhledů, plocha "Přetáhni sem videa".
- Blok: 25 (domov)

K-16. [P2] Paywall: chybí Zpět a podmínka koncové karty je schovaná
- Snímek: setup-4
- Co je špatně: v liště jen tečky a "Obnovit nákup", Zpět chybí. Že se ve zkušební verzi koncová karta vypíná u každého exportu, je uprostřed šedého odstavce o 7 řádcích v písmu asi 10.
- Pravidlo: plán 18 C, R-10
- Návrh: Zpět jako v ostatních krocích, podmínka jako vlastní řádek v seznamu vlevo s ikonou, písmo 13.
- Blok: 25 (úvod)

K-17. [P3] Nadpisy: panel a první sekce se opakují, sekce mají dva styly
- Snímek: 13-07 (Text / Text), 13-13 (Hlasitost / Hlasitost), 13-11, 13-12 a 13-13 ("POUŽÍT NA"), 13-01 ("PROJEKTY")
- Co je špatně: nadpis sekce jednou 15 tučně (stejně jako název panelu), jinde 9 verzálkami šedě.
- Pravidlo: R-11, R-33
- Návrh: jedna komponenta nadpisu sekce v `PanelControls.swift` (13 tučně, výška 32, vpravo Vrátit a sbalení), vypustit první sekci se stejným jménem jako panel.
- Blok: 25

K-18. [P3] Vrácení na výchozí hodnotu je v každém panelu jinak
- Snímek: 13-10, 13-11, 13-08, 13-12, 13-13
- Pravidlo: R-32
- Návrh: všude textové "Vrátit" vpravo v nadpisu sekce, zešedlé, když není co vracet.
- Blok: 25

K-19. [P3] Čeština smíchaná s angličtinou
- Snímek: 13-13 (Fade in, Fade out), 13-03 (Keyframe, Tracking, AutoZoom), 4k-03 (Motion blur), 13-05 (Light leak, Glitch), 4k-09 (Layout), 13-11 (LUTy)
- Pravidlo: R-41
- Návrh: nejdřív Fade in a Fade out. Pozor: "Keyframe" a "Motion blur" zůstávají anglicky záměrně (decisions 2026-10-21), ostatní rozhodnout s Krystofem.
- Blok: 25

K-20. [P3] Slider Tloušťka vypadá jinak než ostatní
- Snímek: 13-07, 4k-07
- Co je špatně: šedý palec asi 22 a zelenavá dráha, ostatní bílý palec 28, působí jako vypnutý.
- Pravidlo: R-30
- Návrh: stejný `BSlider` styl, nebo napsat, proč je vypnutý (systémové písmo).
- Blok: 25

K-21. [P3] Graf rychlosti: drobné popisky a "1x" pod bodem
- Snímek: 13-12, 4k-12
- Co je špatně: popisky osy asi 7, "1x" překrývá krajní bod, graf 350 x 145 na 4k neroste.
- Pravidlo: R-11, R-61, část I
- Návrh: popisky pt(10), osa vlevo mimo plochu bodů, výška mac.pt(150), v bloku 22 sdílet kreslení osy s pruhem Animace.
- Blok: 22

K-22. [P3] Dvě tlačítka Smazat s jiným významem
- Snímek: 13-12
- Co je špatně: "Smazat" v panelu Rychlost maže bod křivky, "Smazat" v liště klip.
- Pravidlo: plán 18 B
- Návrh: v panelu "Smazat bod", Delete při vybraném bodu maže bod.
- Blok: 25 (v 22 se přesune do grafu)

K-23. [P3] Otevření Titulků posune celý editor o 17 bodů
- Snímek: 13-08 proti 13-07
- Co je špatně: přibude řada titulků, timeline vyroste a náhled i lišta vyjedou nahoru.
- Pravidlo: R-71, plán 18 B
- Návrh: řada titulků v timeline vždy (prázdná 24), nebo pevná výška timeline.
- Blok: 19b

K-24. [P3] Úvod: prázdná místa, drobné popisky, různé výšky tlačítek
- Snímek: setup-1, setup-2, setup-3
- Co je špatně: ve Vítej mezera asi 105 mezi textem a jazykem, v kroku režimu 185 bodů prázdných pod kartami, náhled Pokročilý popisky 5,5, Zpět 25 vysoké a ostatní 30.
- Pravidlo: R-10, R-20, plán 18 C
- Návrh: tlačítka lišty 30, náhled Pokročilý bez popisků nebo s popisky 10, karty vyšší (asi 300), jazyk ve Vítej pod text s mezerou 24.
- Blok: 25 (úvod)

**Co je dobře** (při opravách nerozbít): horní lišta (záložky 31, písmo 13, limetková pilulka, Export jako jediná kapsle vpravo, na 4k roste); lišta nástrojů (ikony 22, popisky 11, skupiny, zpět a znovu vlevo, klíčový snímek a šedý koš vpravo, panel jen s křížkem); úvod 720 x 560 (jazyky 3 sloupce bez posouvání, hlavní tlačítko vpravo dole); panel Filtry (3 sloupce dlaždic asi 112 s živým náhledem); čas pod videem 15 tučně se stejně širokými číslicemi.

**Nejde posoudit ze snímků**: Nastavení a Export (viz omezení), lišta menu a kontextová menu (R-40 až R-43), hover a tooltipy, tažení (sloupce, slidery, klipy, Finder), klávesy (Esc, Enter, Cmd-4, Shift-Z), úchyty transformace v náhledu, svislé proporce na 4k a velikost Největší, náhledy animací v Titulky > Styl (na 13" zachycené uprostřed animace), hudba v bohatém projektu (zvuková řada není vidět).

**Návrh rozsahu bloku 25** (z K-čísel, nejmenší displej první):
- 25a Lišta a místo na 13" (jedna session): K-1 (tlačítko Další a menu Klip), K-4 (míry lišt a panelu na Normální), K-7 (zdvojené ovládání), K-13 (jedna šířka workspace), K-22.
- 25b Panely (jedna až dvě sessions): K-3 a K-5 (textové styly v `MacMetrics`, růst s Větší), K-6 (`MacSliderRow` s polem pro číslo), K-14, K-17, K-18, K-20.
- 25c Texty a ikony (jedna session): K-8 (Mac texty bez klepání), K-9 (popisky a tooltipy), K-19.
- 25d Domov a úvod (jedna session): K-15, K-16, K-24, K-12 (prázdná místa, plocha pro přetažení).
- Do 19b: K-2, K-10, K-11, K-23. Do 22: K-21.

**Stav 25b (panely, 2026-12-01, větev `mac`)**: písmo v panelech přes `Font.pCaption`, `.pSubheadline`, `.pBody`... a `.ms()` (`App/MacText.swift`, velikosti z `MacMetrics.live`), řádek slideru `MacSliderRow` s polem pro číslo, `MacSectionHeader` a textové "Vrátit" (`Editor/MacPanelRows.swift`), `BSlider` na Macu menší a roste s velikostí. Snímky `BOMBOCUT/assets/mac-kritik/2026-12-01-0848-27fce53d-25b/` (jen panely, 13" a 2560). Kritik panelů:
- Vyřešeno: K-3 (nic pod 10 bodů, nápověda 11), K-6 (jeden řádek slideru s polem 52 x 22 všude), K-14 (nápověda 8 bodů před posuvníkem).
- Částečně: K-5 (písmo a pole rostou, dlaždice, grafy a mezery ne), K-17 (Text a Hlasitost bez zdvojení; Efekty, Přechod, Stabilizace a Motion blur mají nadpis panelu ještě jednou uvnitř), K-18 ("Vrátit" v Úpravách, Filtrech a Transformu; Rychlost a Titulky mají dál kruhovou šipku, Křivky "Resetovat křivku"), K-20 (Text i Titulky: "Jen jeden řez" místo šedého slideru).
- Zbývá (návrh 25e nebo k 25c): P-1 mezery mezi řádky sliderů se liší panel od panelu (32 až 42, cíl 28 přes `MacMetrics`), P-2 nadpisy na snímcích nevypadají tučně a mají pět podob (ověřit váhu písma v Catalystu, vše přes `MacSectionHeader`), P-4 čísla bez jednotky (Velikost textu), P-5 graf rychlosti uřezává krajní body (blok 22, K-21), P-8 desetinná tečka v češtině ("1.2 s"), P-9 dlaždice a mezery s Větší nerostou (`mac.pt` v `Sheets.swift` a dalších), P-10 panel Text: presety a nápověda zaberou třetinu výšky na 13". Celý výstup kritika: sdílené poznámky `mac-25b-panely.md`.

**Stav 25a (2026-12-01, větev `mac`)**
- K-1 vyřešené (tlačítko Další 2026-12-01 nahradily kategorie z bloku 26): lišta nástrojů počítá, kolik nástrojů se vejde, zbytek dá pod tlačítko "Další" na konci lišty (menu ve skupinách lišty, v nápovědě pod myší jejich jména). Všechny nástroje lišty jsou i v menu Klip v liště menu (jen Mac). Jeden zdroj: každý nástroj nese `ToolItem` (`ToolGroups.swift`), menu z něj staví `ToolMenuSections`. Na 13" s vybraným klipem 11 nástrojů v liště a 16 pod Další (celá skupina Vzhled: Úpravy, Filtry, Efekty, Maska..., a Zvuk), bez výběru se vejde všech 12. Místo pro klíčové snímky vpravo je vyhrazené jen při výběru (bez výběru ho dostanou nástroje). Otázka pro Krystofa: dát na 13" pod Další spíš méně časté nástroje (Zmrazit, Pozpátku, Kopírovat jako překrytí, Vyplnit) a nechat v liště Úpravy a Filtry?
- K-4 z velké části: horní lišta 44, lišta nástrojů 60 (tlačítko 54, ikona 20), přehrávání 36, stavový pruh 24, panel 360 (`MacMetrics`). Lišty 128 + přehrávání 36, dřív 202. Ušetřených 38 bodů zatím dostal náhled (588 místo 550): timeline má pevnou výšku podle řad, výšku timeline (táhlo, 38 % okna) dělá 19b na `mac-tracks`, tam to místo přejde. Zbývá titulková lišta okna (asi 32 bodů nad horní lištou): skrytí názvu okna ji neodstraní (horní okraj okna zůstává 41 bodů v kódu), přesun horní lišty do ní by chtěl ověřit klikání a tažení okna myší. Návrh na později: horní lištu dát do titulkové lišty (unified toolbar), jen s testem na Macu.
- K-7 vyřešené: Assety na Macu bez Efektů, Přechodů a Filtrů (mají záložku nebo panel), panel Rychlost na Macu bez vlastního zpět, znovu a přehrát.
- K-13 vyřešené: workspace má jednu šířku (výchozí 300) pro všechny záložky, kategorie Assetů jako úzký sloupec ikon.
- K-12 část: Média mají řádky 44 s náhledem 40 x 40 a pod seznamem plochu "Přetáhni sem videa, obrázky nebo zvuky z Finderu" (klik = import). Efekty (3 dlaždice) a malé panely jsou dál z velké části prázdné, patří do 25d.
- K-22 vyřešené: v panelu Rychlost "Smazat bod", a když je bod vybraný, klávesa Delete smaže bod, ne klip (`EditorModel.deletePoint`). Panel Rychlost na Macu po Cmd+Z nebo změně klipu načte rychlost z projektu znovu (bez vlastního zpět by jinak ukazoval starou křivku a přepsal vrácenou změnu, nález kritika N-1).
- Kritik 25a (subagent, snímky `BOMBOCUT/assets/mac-kritik/2026-12-01-0849-25a/`, opravy ověřené v `2026-12-01-25a-c/`): K-1, K-7, K-13 vyřešené, K-4 a K-12 částečně. Opravené nové nálezy: N-1 (Rychlost po Cmd+Z, P1), N-3 (bez výběru prázdné místo v liště a 2 nástroje pod Další). Otevřené: N-2 pořadí pod Další (otázka výš; Další už svítí limetkově, když je pod ním zapnutý nástroj), N-4 "Transformace" zmenšená na 80 % a "Kopírovat jako překrytí" na dva řádky blízko spodní hrany (25b nebo 25c), N-5 kritik navrhuje menu "Nástroje" a tlačítko "Více" místo Klip a Další (Krystof rozhodl Další a menu Klip, nechávám), N-6 limetkové kolečko Vložit bez popisku (25c). Z 13-04 (Efekty) chybí výběr klipu, ověřit ve skriptu.
- `scripts/mac-kritik.sh` umí `KRITIK_DD` (vlastní build složka, když staví víc sessions najednou).

### 2c. MCP pro Claude (Krystof 2026-11-29: "velmi důležité", zatím nestavět)
Krystof chce, aby Mac BOMBOCUT měl MCP pro Clauda: Claude (desktop appka, Claude Code) se k běžící appce připojí, vidí projekty a ovládá střižnu. S tím se od teď počítá v každém rozhodnutí o Mac verzi.

Co by Claude mohl (návrh, Krystof upřesní):
- číst: seznam projektů, timeline (klipy, délky, rychlost, efekty), texty a titulky, přepis řeči
- dělat: otevřít projekt, střih v čase, zkrátit, smazat, rychlost, text, vytvořit a opravit titulky, přeložit, Auto mix, Remove silence, export
- možná: snímek z videa v daném čase (aby Claude viděl, co stříhá)

Jak to postavit (návrh):
1. **Příkazová vrstva v appce**: každý nástroj jako příkaz se jménem, parametry a popisem nad `EditorModel` a `ProjectStore`. Udělat jednou a použít pro MCP, klávesy a menu (`App/KeyCommands.swift` už je malý začátek), Zkratky (App Intents) i zaparkovaného AI asistenta. Každý příkaz od Clauda = jeden krok zpět (Cmd+Z ho vrátí).
2. **Spojení**: malý pomocný program `bombocut-mcp` přibalený v appce. Claude Desktop ho spustí (MCP přes stdio), on mluví s běžící appkou přes místní socket ve sdílené složce (App Group). Nic nejde přes internet, Bombocut sám nic neposílá. Instalace do Clauda jedním klikem (Desktop Extension `.mcpb`) nebo tlačítkem v Nastavení appky.
   Varianta: MCP server přímo v appce na `localhost` (sandbox právo `network.server`), jednodušší, rozhodne se při stavbě.
   K ověření při stavbě: podle zpráv chystá Apple v macOS 26.x MCP přímo pro App Intents. Jestli to vyjde, stačily by App Intents a pomocný program by nebyl potřeba. Nejisté.
3. **Soukromí**: v základu vypnuté, zapíná se v Nastavení. Text v Nastavení a v privacy policy: co appka Claudovi pošle (názvy, titulky, případně snímky), jde do Clauda, tedy k Anthropicu. Bombocut sám dál nic nesbírá ani neposílá. Pravidlo "žádné AI filtry" platí dál: MCP je ovládání appky zvenku, ne AI uvnitř appky.

Co to znamená pro dnešní Mac práci: nic z bloků 01 až 05 tomu nepřekáží. Při stavbě přibude do `Config/Bombocut-mac.entitlements` App Group (nebo `network.server`) a do `project.yml` druhý target `bombocut-mcp`. Universal purchase beze změny.

Otázky na Krystofa (než se začne):
- ~~Jen Mac, nebo i iPhone?~~ Jen Mac (2026-11-30).
- Co má Claude umět jako první? Návrh: číst projekt a titulky, opravit titulky, střih podle přepisu, export.
- Má Claude vidět snímky z videa?
- Kdy: s Mac 1.4, nebo hned po ní?

Postaveno 2026-11-30 (bloky 08 až 10, složka `Bombocut/MCP/`):
- `MCPServer.swift`: MCP zprávy (JSON-RPC, jedna zpráva na řádek, verze 2025-06-18, 2025-03-26, 2024-11-05). Testy `Tests/MCPServerTests.swift`.
- `BomboTools.swift`: co Claude umí. Číst: `list_projects`, `get_timeline`, `get_captions` (i časy slov), `get_frame` (snímek z videa). Dělat: `open_project`, `seek`, `split`, `remove_range` (vystřihne úsek a zavře mezeru, titulky a vrstvy jdou s ním), `delete_clip`, `move_clip`, `set_speed`, `set_volume`, `set_clip_off`, `edit_caption`, `delete_caption`, `add_text`, `undo`, `redo`, `show_export`. Každá úprava jde přes `EditorModel` jako ťuknutí, takže je to jeden krok zpět a hned se uloží.
- `BomboLink.swift`: otevřená střižna a seznam projektů pro nástroje (vyplní je `EditorView` a `HomeView`).
- `MCPListener.swift`: spojení. Appka poslouchá jen na `127.0.0.1:51740` (nic ze sítě se nedostane), jen když je v Nastavení zapnuté "Ať s tebou stříhá Claude". Claude spouští `/usr/bin/nc 127.0.0.1 51740`, který jen přeposílá řádky, takže není potřeba žádný pomocný program. Požadavek z webové stránky (HTTP) appka hned zavře. Sandbox právo `network.server` v `Config/Bombocut-mac.entitlements`.
- `ClaudeSettings.swift`: Nastavení > Claude (jen Mac): vypínač, stav (čeká / připojený) a text pro Claude Desktop a příkaz pro Claude Code s tlačítkem Kopírovat. Privacy policy (`docs/privacy.html`) má nový odstavec EN + CS.
- Vyzkoušeno 2026-11-30 na Mac Studiu (Debug build, demo projekt): přečtení projektu, snímek, střih, rychlost, vystřižení úseku, třikrát zpět, chybové hlášky.
- Vyzkoušet na Macu (Krystof): Nastavení > Claude > zapnout. V Claude Desktop: Nastavení > Developer > Edit Config, vložit zkopírovaný text, Clauda restartovat. Otevřít projekt v BOMBOCUT a napsat Claudovi třeba "co je v mém projektu v BOMBOCUT?", "vystřihni pauzy podle titulků", "oprav překlepy v titulcích".
- Později: Claude sám vyrobí titulky, přeloží je, Auto mix, Remove silence, efekty a filtry, export bez ťuknutí (zatím úmyslně ne, export do Fotek potvrdí člověk).

Rozhodnuto (Krystof 2026-11-30): **MCP jen na Macu.** iPhone nic nedostane (nemá místní MCP). Akce pro Zkratky na iPhonu zatím ne.

### 2b. Konec rozdílu Overlay vs. klip (Krystof 2026-11-29, velké, zatím nestavět)
Krystof: na Macu nedává smysl rozlišovat Overlay a normální klip. Na mobilu to šetří místo a zjednodušuje zobrazení, na desktopu to omezuje funkce. Cíl: video stopy jako v klasické střižně (V1, V2, V3...), každý klip v jakékoli stopě umí všechno.

Co je teď v kódu (2026-11-29):
- `Clip` (`Model/Models.swift`) umí všechno: rychlost a křivky, efekty, filtry, keyframy, maska, chroma key, úklid hlasu, přechody, Stacks, zpětný chod, crop...
- `Overlay` (`Model/Overlay.swift`) je chudší vrstva nad klipy: text, obrázek, video nebo adjustment, jen pozice, průhlednost, blend a keyframy. Video v overlayi tedy nemá rychlost, efekty, masku ani většinu dalšího.
- "overlay" se objevuje v 56 souborech (model, kompozitor, export, timeline, projektové soubory).

Na co pozor:
- Projekty se sdílí mezi iPhonem a Macem (iCloud, soubory .bbc). Když Mac změní model a iPhone ne, projekty mezi nimi přestanou fungovat. Proto nejspíš: změnit **sdílený model** (video v horní stopě je plnohodnotný `Clip`), na Macu ukázat jako stopy V1, V2..., na iPhonu nechat kompaktní zobrazení, jaké je teď.
- Staré projekty s overlayi se musí otevřít (převod při načtení).
- Je to práce na několik session. Rozdělit: 1) model a převod, 2) kompozitor a export, 3) Mac timeline se stopami, 4) iPhone zobrazení.

Rozhodnuto (Krystof 2026-11-29): **platí všude, i na iPhonu.** Video v jakékoli stopě je plnohodnotný klip. Overlay zůstává jen pro text a obrázky (a adjustment vrstvu). iPhone si nechá kompaktní zobrazení, Mac ukáže stopy V1, V2...

Protože se to týká i iPhonu, patří to do další velké verze (s `v1.4` nebo po ní), ne jen na větev `mac`.

### 3. Vydání (Krystof klikne, Claude připraví)
Kroky pro Krystofa, v tomhle pořadí:
1. [ ] V App Store Connect založit nákupy z bloku 07: Mac 24.99, pro majitele iPhone verze 14.99, zkouška na Macu 0 (ceny potvrzené 2026-11-30).
2. [ ] Xcode > Settings > Accounts > tvůj tým > Manage Certificates > + > **Mac Installer Distribution**. Nahrání na Mac je instalační balíček a ten potřebuje tenhle certifikát (pro iPhone stačí Apple Distribution, ten už máš).
3. [ ] App Store Connect > BOMBOCUT > vlevo nahoře "+" u platforem > **macOS**. Stejný záznam appky, žádná nová appka.
4. [x] (2026-12-04, build 2612041055) Napsat Claudovi "nahraj Mac do TestFlightu". Claude spustí `./upload.sh mac`. Při prvním nahrání si Xcode sám zaregistruje Mac Studio a vytvoří profil pro Mac, proto to Claude bez tebe nespouští.
5. [ ] TestFlight na Macu: stáhnout appku TestFlight z Mac App Store, nainstalovat BOMBOCUT, projít seznam z fáze 1 (teď i s iCloudem a nákupem).
6. [ ] Mac screenshoty a texty, pak odeslat k review. Hrubá sada je hotová (2026-11-29): `BOMBOCUT/assets/BOMBOCUT-store-art-mac/`, 6 obrazovek EN + CS, 2560 x 1600 (titulky, rychlostní křivka, úpravy, maska, přechod, vybraný klip). Jsou to holé snímky okna, bez nadpisů a rámečku jako u iPhone screenshotů. Vybrat, případně doplnit nadpisy. U "úpravy" zkontrolovat, jestli obraz sedí s rámečkem klipu.
   Jak se dělají: Debug build, `-demo <režim> -AppleLanguages "(cs)"`, `BOMBO_SNAP_SIZE=1280x800`, `BOMBO_SNAP_PX=2560`, záběry z `art/store/footage/` (viz "Jak se Claude dívá na Mac rozložení" výš).
- Pozor: dokud Mac verze nevyjde, Macy s M čipem si můžou stáhnout iPad verzi ("Designed for iPad"), pokud to v App Store Connect (Pricing and Availability) není vypnuté. Mac verze ji pak nahradí.

Texty do App Store (návrh):

Promo EN: BOMBOCUT is now on the Mac. The same editor, the same projects, no subscription. Captions in 25 languages, speed curves and keyframes, all offline.

Promo CS: BOMBOCUT je teď i na Macu. Stejná střižna, stejné projekty, bez předplatného. Titulky v 25 jazycích, rychlostní křivky a keyframy, všechno offline.

NEW IN 1.4 (Mac, EN)
- BOMBOCUT runs on Macs with Apple chips (macOS 26 and newer), one-time purchase, cheaper if you already own BOMBOCUT on iPhone
- Mouse and trackpad in the timeline, J / K / L, keyboard shortcuts and menus
- Drag videos, pictures and music in from the Finder, save exports to any folder
- Tool panels open next to the video, the timeline keeps the whole width

NOVINKY V 1.4 (Mac, CS)
- BOMBOCUT běží na Macu s čipem Apple (macOS 26 a novější), jednorázová koupě, levněji pro ty, kdo už mají BOMBOCUT na iPhonu
- Myš a trackpad v timeline, J / K / L, klávesové zkratky a menu
- Videa, fotky a hudbu přetáhneš z Finderu, export uložíš do jakékoli složky
- Panely nástrojů se otevírají vedle videa, timeline má celou šířku

## Audit 1.5.2 (2026-12-22 až 23, Mac / 1.5.2 / 01)

**Stav: Catalyst verze je odložená.** Krystof 2026-12-22 rozhodl, že se na iPad verzi v okně dál nestaví a bude samostatná nativní appka (plán vzniká v session Mac / 2.0 / 01, `docs/mac-native.md` na její větvi). Poslední stav je v `mac-tracks`, aby se nic neztratilo a společné jádro bylo aktuální. Nic se nemaže. Tahle kapitola je hlavně podklad pro nativní appku.

**Co přibylo proti Mac 1.5:** iOS 1.5.2 včetně Sony S-Log3, měření hardwaru, nastavení přehrávání a exportu pro Mac, mezery na V1, klávesy a menu jako ve střižnách na počítač, myš na timeline, import z Finderu včetně složek, čas na snímky, oprava rozbitého náhradního klipu.

**Jak se to ověřovalo.** Zadání chtělo projít appku skutečnou myší a klávesnicí. To se nestalo: ovládání testovací appky na Mac Studiu potřebuje jednorázové povolení od Krystofa a to nepřišlo (po změně směru už není potřeba). Tabulka funkcí níž je proto **přečtená z kódu**, ne odzkoušená rukou. Klávesy, mezery a myš mají testy (co udělají s timeline, jeden krok zpět), ale jestli je tažení v ruce příjemné, nikdo nezkusil. Hardware je změřený.

### Hardware (změřeno, M2 Ultra)

| Co | Výsledek |
|---|---|
| Dekódování | H.264, HEVC, HEVC 10 bit a ProRes do 4K čipem. |
| Kódování | HEVC a ProRes do 8K, H.264 do 4K čipem. H.264 v 8K umí jen procesor, takže 8K v HEVC nebo ProRes. |
| Přehrávání, 6 vrstev, náhled 1080p | 1080p H.264 4,0 ms na snímek, 4K H.264 a HEVC 6,0 ms, 4K ProRes 7,7 ms. Při 30 snímcích je na snímek 33 ms, vynechaný nebyl žádný. |
| Totéž, náhled ve 4K | 6,4 ms na snímek, 435 MB paměti. |
| Paměť | 6 vrstev 4K HEVC 10 bit 667 MB, 4K ProRes 844 MB. |

Nejdražší efekty na jeden snímek (náhled 1080p / náhled 4K / export 4K, v ms): Slow Shutter 36 / 640 / 161, Helios 19 / 25 / 68, Dadcam 18 / 35 / 10, VHS 4 / 26 / 27, Low Quality 7 / 15 / 52, Lens Blur 6 / 7 / 12. Ostatní pod 9. **Slow Shutter ve 4K náhledu je nepoužitelný**, to se bude řešit i v nativní appce, efekt je ve společném jádru.

Co bylo špatně nastavené a je opravené (jen pro Mac, iPhone beze změny):
- export HEVC čekal na čip. Jeho rychlý režim je 1,4 až 1,9krát rychlejší, soubor stejně velký, obraz do 0,4 dB PSNR (`kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality`). U H.264 nic nemění
- záběry v 50 a 60 snímcích se přehrávaly v polovičním počtu
- dělaly se zmenšené kopie i pro záběry, které čip čte sám
- těžké efekty začínaly na snížené kvalitě
- volná paměť se na Macu čte jako 0, takže Magic Mask se nikdy nenačetla (`os_proc_available_memory`)

Export před a po (stará a nová verze hned po sobě, Mac přitom vytížený dalšími sessions; násobek skutečného času, vyšší je lepší):

| 30 s projekt | 1 vrstva | 3 vrstvy | 6 vrstev |
|---|---|---|---|
| 4K H.264 na 4K HEVC | 3,3 → **5,9** | 3,3 → **5,8** | 3,3 → **4,2** |
| 4K HEVC na 4K HEVC | 3,3 → **5,9** | 3,3 → **5,8** | 2,9 → **4,2** |
| 4K HEVC 10 bit na 4K HEVC | 3,3 → **5,7** | 2,2 → **5,0** | 2,3 → 2,8 |
| 4K ProRes na 4K HEVC | 3,3 → **4,9** | 2,7 → **3,9** | 2,9 → 3,0 |
| 1080p H.264 na 1080p H.264 (kódování beze změny) | 10,3 → 10,6 | 8,4 → 10,9 | 7,1 → 8,3 |

Rozdíl v posledním řádku je jen kolísání zátěže, tak přesné to měření je. Šest vrstev už brzdí skládání obrazu, ne kódování. Přehrávání po opravách na klidném Macu: 18 kombinací (1080p a 4K, H.264, HEVC, HEVC 10 bit, ProRes, 1 až 6 vrstev, náhled 1080p i 4K), vynechaný snímek žádný, v průměru nejvýš 6,6 ms na snímek z 33. Skutečný záběr v 60 snímcích měřený není, jen nastavení (testy).

Neměřeno: slabší Mac (M1, MacBook), externí disk, hodinový projekt, záběry v 60 snímcích.

### Krystofův záběr ze Sony A7 V (`C1946.MP4`)

4K na výšku, 25 snímků, H.264 High 4:2:2 10 bit, 141 Mb/s, S-Log3. Hlavní případ pro novou appku. Měřeno 2026-12-23 s převodem S-Log3 na každé vrstvě, Mac skoro v klidu.

- **Import:** S-Log3 poznaný, dotaz by přišel se správným převodem, otočení sedí, žádné hlášení o neznámém formátu.
- **Dekóduje čip**, i v opravdovém přehrávání: systémový dekodér měl nejvýš čtvrtinu jednoho jádra, i když běželo přes 400 snímků za vteřinu.

| | 1 vrstva | 3 vrstvy | 6 vrstev |
|---|---|---|---|
| samotné dekódování, bez našeho kódu (celých obrazů za vteřinu) | 197 | 98 | 68 |
| hotový obraz 4K, naše skládání | 197 | 85 | 48 |
| hotový obraz 4K, skládání od Applu bez barev a převodu | 161 | 73 | 47 |
| export do 4K HEVC (snímků za vteřinu; násobek skutečného času) | 140; 5,6 | 79; 3,1 | 54; 2,2 |
| přehrávání, náhled 1080p, 8 bitů: ms na snímek, paměť | 3,9; 217 MB | 6,8; 280 MB | 11,5; 384 MB |
| totéž v 16 bitech | 4,9; 212 MB | 8,5; 270 MB | 16,5; 399 MB |
| přehrávání, náhled 4K, 16 bitů | 5,9; 396 MB | 9,6; 455 MB | 15,6; 556 MB |

Na snímek je 40 ms. Vynechané byly nejvýš 3 snímky z 200, na hranici přesnosti měření (počítá se od pevného začátku).

**Deset bitů.** Do převodu z logu jde záběr v 16 bitech na barvu, v exportu i v náhledu. V náhledu na Macu to předtím neplatilo: iPhone čte v plné přesnosti jen zmenšenou kopii a Mac kopie nedělá, takže 4K originál spadl na 8 bitů. Opraveno. Hotový obraz je ale vždycky 8bitový a export taky (kromě HDR), to je vlastnost `FrameCompositor`. Na tomhle záběru není mezi 8 a 16 bity měřitelný rozdíl, schody zakryje šum. Na umělém plynulém přechodu ano (22 z 22 kroků proti 19).

### Čí je to limit: jádro, nebo nastavení

Pro rozhodnutí, co z jádra si nativní appka nechá.

| Limit | Odkud je | Co s tím |
|---|---|---|
| 6 vrstev 4K 4:2:2: 48 hotových obrazů za vteřinu | **AVFoundation a čip.** Skládání od Applu dá 47, samotný čip 68 | vlastní čtečka by získala nejvýš 40 %, na přehrávání v 25 až 30 není potřeba |
| naše skládání: asi 3 ms na snímek a 2 ms na každou vrstvu | jádro, `FrameCompositor` | **nechat**, nebrzdí |
| hotový obraz a export jen 8 bitů | jádro, `FrameCompositor.pixelAttrs`, šetří paměť iPhonu | pro 10bitový export přidat výstup v 10 nebo 16 bitech |
| po každé úpravě se skládá celé znovu | jádro, `CompositionBuilder` znovu otevírá všechny soubory | změřila a řeší session Mac / 2.0 / 01 |
| naráz jde kreslit jen jeden projekt | jádro, vzhled leží ve společných skladech (`LookStore`, `OverlayStore`, `CaptionStore`, `StackStore`) | předávat nastavení s každým vykreslením |
| Slow Shutter ve 4K 640 ms | jádro, ten efekt | přepsat na Metal, nebo v náhledu kreslit menší |
| náhled nejvýš 30 snímků | nastavení pro iPhone, `CompositionBuilder.previewRate` | na Macu 60, hotovo |
| zmenšené kopie záběrů | nastavení pro iPhone, `Proxies.heavy` | na Macu nad 4K, hotovo |
| těžké efekty začínají na nižší kvalitě | nastavení pro iPhone, `HeavyFX.playSteps` | na Macu od plné, hotovo |
| export čeká na kódovací čip | nastavení, `Exporter` | rychlý režim HEVC, hotovo |
| Magic Mask se nenačte | předpoklad z iPhonu, `os_proc_available_memory` je na Macu 0 | hotovo, v nativní appce měřit paměť jinak |
| export maže všechny ostatní dočasné exporty | předpoklad z iPhonu (jeden export naráz), `Exporter` | pro frontu exportů změnit |
| Catalyst | nic z uvedeného | Catalyst brzdí okno, myš a timeline, ne obraz |

**Doporučení:** `FrameCompositor` si nechat, výkon omezuje čip a AVFoundation. Vlastní čtečka má smysl na trim a krokování, ne na přehrávání.

Pozor na `Device.mac`: znamená "Catalyst". Nativní cíl ho musí mít taky zapnutý, jinak dostane nastavení pro iPhone.

### Čím je společné jádro přivázané k iPhonu

Engine, Model a Import, 140 souborů.

| Závislost | Kde | Náhrada na nativním Macu |
|---|---|---|
| písma, barvy a kreslení textu (`UIFont`, `UIColor`, `UIBezierPath`, `UIGraphicsImageRenderer`) | `CaptionRenderer`, `MissingClip`, `StillVideo`, `FontCatalog` | `NSFont`, `NSColor`, CoreGraphics. Nejvíc práce je `CaptionRenderer` |
| obrázky (`UIImage`) | `Thumbnails`, `LayerThumbs`, `EffectsRenderer`, `Stickers`, `CaptionRenderer` | `CGImage` |
| jen řádek `import UIKit` | `FXRenderer`, `OverlayRenderer`, `SoundLibrary` | nejspíš jen smazat |
| běh na pozadí a životní cyklus (`UIApplication`) | `ModelDownload`, `CloudBackup`, `Speech`, `Thumbnails` | nic, nebo `NSApplication` a `ProcessInfo` |
| kontrola pravopisu (`UITextChecker`) | `Speech` | `NSSpellChecker` |
| jméno zařízení (`UIDevice`) | `CloudBackup` | `Host` |
| zvuk zařízení (`AVAudioSession`) | `Voiceover` (nejvíc), `SongListen`, `Thumbnails` | na Macu není, vstup se vybírá přes CoreAudio |
| SwiftUI v jádru | `Beats`, `EndCard`, `Translator`, `Waveform`, `Stickers`, `Speech`, `CutButtons`, `FontCatalog`, `FrameGuides`, `Languages`, `MediaBin`, `Storage`, `TrackColor` | funguje, pohledy patří do obrazovek |
| Fotky | `Exporter`, `Storage`, `ProjectFile` | export rovnou do souboru |
| kód obrazovek volaný z jádra | `Silence` a `MyGifs` (`EditorModel`), `Stickers` (postavičky, `TimelineView`), `EndCard` (`Theme`, `MemeFrame`), `Exporter`, `Storage` a `LegacyImport` (`WorkSteps`), `CloudPrefs` (`AudioMix`, `UIMode`), `ModelDownload` (`NetworkWatch`, `StorageReport`), `Models` a `ExportRange` (`Fmt`) | přesunout společné typy do jádra |
| překlad textů (`loc`) | 33 souborů, funkce je v `App/BombocutApp.swift` | přesunout do jádra |

### Slepé uličky

- **Dotykové chování pod myší.** Podržet, ťuknout znovu a tažení po sekundě sedí v každém bloku timeline zvlášť. Každá myší funkce znamenala jedno z nich vypnout. Timeline psát celou znovu.
- **Mezera jako klip.** Funguje, ale každé místo, které prochází klipy (média, náhledy, střihy, přechody), ji musí přeskočit.
- **Rychlý režim kódování u H.264** nic nezmění, jen u HEVC.
- **Měření, když na Macu pracují další sessions.** Export se šesti vrstvami vycházel až o třetinu hůř. Srovnávat jen starou a novou verzi hned po sobě. Testy víc sessions si navíc navzájem mažou dočasné exporty.
- **`xcodebuild -target Bombocut`** z `CLAUDE.md` už nejde kvůli knihovnám. Funguje `-scheme Bombocut -destination 'generic/platform=iOS'`.

### Funkce: co chybělo proti střižně na počítač (z kódu)

| Oblast | Funguje | Neohrabané | Rozbité nebo chybí |
|---|---|---|---|
| Média | složky, řazení, pohledy | přetažení na timeline skočí na střih, složky jen jednoúrovňové | nepoužitý záběr v panelu není vůbec, zdrojový náhled, skutečná jména souborů, hledání, výběr víc položek, dohledání přesunutých souborů |
| Náhled | mřížky, bezpečné zóny | celá obrazovka vyplní jen okno | uchopení obrazu myší (velikost, otočení), zoom myší, výběr kliknutím. Čas na snímky doplněný |
| Timeline | stopy, zámky, ztlumit, sólo, barvy | | mezery, roztažení bez posunu zbytku, výběr obdélníkem, vyjmout a vložit (vše doplněné). Chybí značky, slide, výběr přes klipy, vrstvy i zvuky naráz |
| Zvuk | vlny, propojený zvuk, dB, Auto Mix, doby | namlouvání | čára hlasitosti a úchyty prolnutí na klipu, měřák, keyframy hlasitosti |
| Titulky a text | presety, SRT, přepis | posun a ořez, seznam klávesami | psaní přímo v obraze, velikost a otočení myší, text ve Vlastnostech |
| Barvy | křivky, HSL, filtry, .cube | kopírování vzhledu, před a po jen podržením | vlnoměr a vektorskop, barevná kola |
| Efekty | animace, reverse, stabilizace, sledování | nové efekty mají dotykové posuvníky bez psaní čísel | Bezier u keyframů, kopírování keyframů, efekty ve Vlastnostech u Stacků a vrstev úprav |
| Vlastnosti | jednotné řádky s číslem | | výběr víc klipů mění jen jeden |
| Export | průběh | uloží nejdřív do Fotek, blokuje práci, čtyři pevná nastavení | fronta, ProRes, vlastní rozměr a datový tok, jméno podle projektu |
| Okno | menu, pravé tlačítko, tooltipy zčásti | úzké rozsahy panelů, Nastavení jako list | víc oken, Otevřít poslední, jména kroků zpět |

### Mezery na hlavní stopě (`Model/Gap.swift`)

Projekt z iPhonu drží klipy V1 těsně za sebou. Prázdné místo je proto klip `gap`: vypnutý, němý, bez souboru. iPhone takový projekt otevře a přehraje černou. Osvědčilo se:
- všechny úpravy (zvednout, přepsat, vložit, posunout, ořez bez posunu) počítat z **umístěných klipů** (klip a jeho začátek) a řadu z nich složit znovu, ne ji opravovat po kouskách
- při tažení počítat vždy od stavu na začátku tažení, takže Esc i zpět vrátí přesně původní stav
- mezera kratší než půl snímku se zavře
- přechod do klipu, před kterým je nově prázdno, zmizí

Nativní appka má mít stopy volné od začátku. Tohle je potřeba jen pro projekty, které přijdou z iPhonu, nebo by se tam měly vrátit.

### Klávesy a myš

Klávesy podle výchozího rozložení Resolve (oficiální přehled kláves Blackmagic): A T B, Shift [ a ], Shift Cmd [ a ], čárka a tečka (Shift o víc), Backspace nechá mezeru, Delete vpřed ji zavře, D, Cmd T, Shift V, Y, I O X a Shift A, Option I O X, Shift I a O, lomítko, K s J nebo L po snímku. Myš: klik jen vybírá, tažení hned přesouvá, konce se chytají uvnitř klipu, z prázdna se táhne výběr, klip nahoru se stane vrstvou.

Kde se dnešní klávesy BOMBOCUTu a Resolve hádají (rozhodne se v nativní appce): Cmd D (duplikovat proti změně délky), F (celá obrazovka proti najít snímek), Shift Cmd L a Shift Cmd A.

### Architektura: odpověď na otázku ze zadání

| | Co opraví | Co neopraví | Riziko |
|---|---|---|---|
| a) zůstat u Catalystu | nic, jen se dál záplatuje | obsah v 77 % velikosti, jedno okno, timeline ze stovek pohledů, kurzory a klávesy oklikou | malé, ale strop je nízko |
| b) Catalyst "Optimize for Mac" | ostré písmo ve 100 %, systémové ovládací prvky | timeline, okna, chování myši. Rozměry celé Mac verze by se musely přeladit | střední, málo muziky |
| c) nativní appka se společným jádrem | všechno výše | obrazovky se píšou znovu | velké, měsíce |

Čísla: jádro (Engine, Model, Import) má 40 400 řádků a UIKitu se v něm dotýká 15 ze 137 souborů. Obrazovky (Editor, Home, App) mají 56 200 řádků a jen editor sahá do UIKitu asi 490krát. Společné tedy může být právě jádro, obrazovky ne. Každá myší úprava v téhle větvi navíc znamenala obcházet dotykové chování pod ní. **Doporučení: c.** Krystof mezitím rozhodl stejně.

### Co si vzít do nativní appky

1. Zdrojový náhled s I a O a panel médií, kde je i nepoužitý materiál pod skutečným jménem. Bez toho to střižna není (KRITIK K-1, K-2).
2. Každá úprava dnes staví celé přehrávání znovu. U dlouhých projektů to session Mac / 2.0 / 01 změřila na víc než vteřinu (1 000 klipů). Nestavět na tom.
3. Měřák hlasitosti, čára hlasitosti a úchyty prolnutí přímo na klipu.
4. Úchyt ořezu uvnitř klipu, na střihu nic trvale kreslit, jméno souboru na klipu.
5. Nástroje v pevném pořadí a na stálém místě, nic nesmí překrýt přehrávání.
6. Každé ovládání jen na jednom místě. Dnes jsou Efekty na pěti.

#### KRITIK 2026-12-23 (snímky z commitu 9de7c131)

Nezávislý kritik bez znalosti předchozí práce, 30 bodů, 6 vážných. Snímky: `assets/mac-kritik/2026-12-23-0003-9de7c131` (mimo git). Vznikly před klávesami a myší.

| Bod | Co | Stav |
|---|---|---|
| K-1 | chybí zdrojový náhled | do nativní appky |
| K-2 | Média ukazují jen to, co je v timeline, a jména "Video 1" | do nativní appky |
| K-3 | čas bez snímků | pod videem opraveno, pravítko a klipy ne |
| K-4 | nástroje a jejich stav nejsou vidět | šipka, ořez a žiletka v liště, magnet a posuvník zoomu ne |
| K-5 | žádný měřák hlasitosti | do nativní appky |
| K-6 | otevřená kategorie zakryje přehrávání | neopraveno |
| K-7 | velká lišta, tlačítka mění místo | neopraveno |
| K-8, K-9 | úchyty přes sousední klipy, kolečko na každém střihu | opraveno |
| K-10 | projekt nevyplní timeline | opraveno (při otevření celý projekt) |
| K-17 | délka krátkého klipu se láme přes obraz | opraveno |
| K-11 až K-16, K-18 až K-30 | jména klipů, zdvojené Efekty a Klip, malé texty, výběr víc klipů, čeština čísel ("3 klipů"), rozmazané náhledy domova | neopraveno |

Co se kritikovi líbilo a stojí za přenesení: rozdělení výšky okna, hlavičky stop, posuvníky s polem pro číslo, pruh Animace, hledání funkcí bez diakritiky.

## Otevřené otázky
- ~~Cena Macu~~ Rozhodnuto 2026-11-30: Mac zvlášť, ve stejné appce vlastním nákupem (blok 07). Ceny 24.99 a 14.99 potvrzené. Zbývá ověřit u Applu, že to v jednom záznamu appky projde.
- Kdy sloučit `mac` do `main`: až fáze 1 projde. Změny pro Mac nijak nemění iPhone build.
