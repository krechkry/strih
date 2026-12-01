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
  - `./upload.sh mac` udělá archive pro Mac a nahraje ho do App Store Connect (stejně jako `./upload.sh` pro iPhone). Zatím nespuštěné.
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
- [x] **22 Graf editor v timeline** (hotovo 2026-12-01 na `mac-tracks`, kroky a, b, c; d volné úchyty podle Krystofa zatím ne): pruh Animace pod klipy (Ctrl+V, tlačítko křivky v liště, tlačítko na vybraném klipu, Esc nebo křížek zavře), kosočtverce všech keyframů, křivky hodnot ze skutečného výpočtu přehrávání (`Model/AnimGraph.swift`, test proti kompozici), víc hodnot najednou, hodnoty na playheadu v hlavičkách. Výběr klikem, Shift, Cmd a obdélníkem, tažení v čase a hodnotě (Shift jeden směr), pravé tlačítko tvar úseku a zpomalení, Delete, dvojklik přidá, Option + kolečko zoom hodnot, výška pruhu tažením. Rychlostní křivka v témže pruhu. Klipy, vrstvy i Stacky. Vyzkoušet na Macu: tažení keyframu a bodu rychlosti, pravé tlačítko, Shift a Cmd klik, obdélník, Delete, Cmd+Z. Nestihlo se / další: přesné číslo dvojklikem na bod, šipky a G / T / B klávesy jako v Blenderu, přichytávání k playheadu, rychlost video vrstev, volné úchyty (d). Původní zadání (po 19): křivky rychlosti a klíčových snímků přímo v timeline pod klipem, dá se otevřít a zavřít, úpravy myší. Na Macu jiné a lepší než na iPhonu. Inbox 2026-12-01: hlavní vzor funkčnosti je Blender (Graph Editor). Graf musí odpovídat tomu, co se opravdu animuje (skutečné hodnoty a interpolace, ne ilustrace). Promyslet UI: výběr keyframů, posun, úchyty křivek, typy interpolace, zoom os.
- [x] **19b doplněk z inboxu 2026-12-01** (hotovo 2026-12-01 na `mac-tracks`) (patří do 19b na `mac-tracks`): stopy textů a titulků rozhodně vyšší, stopa titulků oddělená od ostatních stop, vertikální zoom timeline. Nejmenší displej je 13" MacBook.

#### Inbox 2026-12-01 (Krystof: "Super", ale pořád "daleko od použitelného")
- [ ] **23 Hloubkový research "Desktop Editing Software UI and UX"** (navazuje na 18, jde víc do hloubky: proporce, hustota, panely, inspektory, slidery, menu, timeline, keyframy, chování na malém a velkém displeji). Výstup do tohoto souboru.
- [ ] **24 KRITIK** (po 23): opakovatelný postup, který udělá snímky Mac verze (13" MacBook i 4K, hlavní obrazovky a panely) a porovná je s researchem, výstup = seznam, co je špatně, seřazený podle závažnosti. Jen skript a zadání v `docs/` (žádné změny nastavení Clauda), pouštět po každé větší změně.
- [ ] **25 Doladit všechny workspaces, menu, slidery a panely** (po 24, podle výstupu KRITIKA): velikost, proporce, UX, UI. Nejmenší displej je 13" MacBook (okno zhruba 1470 x 920 bodů): tam musí workspace dávat smysl, víc místa už jen přidává.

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
4. [ ] Napsat Claudovi "nahraj Mac do TestFlightu". Claude spustí `./upload.sh mac`. Při prvním nahrání si Xcode sám zaregistruje Mac Studio a vytvoří profil pro Mac, proto to Claude bez tebe nespouští.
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

## Otevřené otázky
- ~~Cena Macu~~ Rozhodnuto 2026-11-30: Mac zvlášť, ve stejné appce vlastním nákupem (blok 07). Ceny 24.99 a 14.99 potvrzené. Zbývá ověřit u Applu, že to v jednom záznamu appky projde.
- Kdy sloučit `mac` do `main`: až fáze 1 projde. Změny pro Mac nijak nemění iPhone build.
