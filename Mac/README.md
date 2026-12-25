# Nativní Mac

Větev `mac-native` (z `v1.5`). Je tu nová Mac appka (`Mac/App`) a pod ní společný kód iPhonu na nativním Macu, vrstva příkazů a cesta od složky se záběry a pár vět zadání k hotovým videím. Do `v1.5`, `mac-tracks` ani `main` se nic neslučuje. Co appka je a jak se chová: [docs/mac-native.md](../docs/mac-native.md).

**Chceš z natočeného udělat videa? Postup pro Claude je v [zadani.md](zadani.md).**

## Co tu je

- `Bombocut/` je pořád iPhone appka. Kousky, které potřebuje i Mac, se jen přestěhovaly z obrazovek do vlastních souborů (`App/Basics.swift`, `Model/Folders.swift`, `Model/ClipCut.swift`, `Model/FollowFootage.swift` a další). Chování se nemění.
- `Mac/Core/` nahrazuje to, co má jen iPhone (UIKit a pár věcí z obrazovek).
- `Mac/Footage/` rozbor záběrů: co je vidět, co je slyšet, co kdo říká.
- `Mac/Edit/` vrstva příkazů, návrhy, zámky, ukládání, kontrola, snímky, export a propojení s modelem.
- `Mac/App/` appka: start a projekty, střih, titulky, export, Claude v okně, nastavení. Okno nemění projekt bokem, každá změna jde přes `Mac/Edit` (`Session.change`).
- `Mac/Gyro/` čtečka gyra z kamer Sony (balíček `SonyMotion`) a měřicí program k ní.
- `Mac/Tool/` program bez okna `bombocut-edit`.
- `Mac/edit.sh` ten samý program bez hledání: když se kód změnil, postaví ho, a rovnou ho spustí.
- `Mac/Gyro/` samostatná čtečka pohybu kamery ze Sony a měření pro stabilizaci. V appce zapojená není ([README](Gyro/README.md)).
- `Mac/Tests/` testy. K nim běží na nativním Macu i soubory testů z iPhonu (seznam v `project.yml`).

## Jak buildit

```bash
xcodegen generate
```

```bash
xcodebuild -project Bombocut.xcodeproj -scheme BomboCore -destination 'platform=macOS,arch=arm64' CODE_SIGNING_ALLOWED=NO test
```

Appka:

```bash
xcodebuild -project Bombocut.xcodeproj -scheme BombocutMac -destination 'platform=macOS,arch=arm64' CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual build
```

Na GitHubu testy i appku dělá "Native Mac core" (`.github/workflows/mac-core.yml`), jen na téhle větvi. Zkušební videa vyrobí `.github/scripts/make-test-media.sh` (potřebuje ffmpeg, bez něj se část testů přeskočí).

## Co umí

- **Rozbor složky** (`footage`): čas natočení, den a noc, pohyb, ostrost, tváře, co je na obraze, klidné úseky a co v nich dělá kamera (stojí, jede dopředu, dozadu, kolem, do strany, nahoru nebo dolů), nejlepší kusy, LOG z kamery, hlasitost, druh zvuku (smích, výkřik, potlesk, hudba, jen hluk), přepis po slovech, kdy někdo mluví do kamery, u písničky tempo, těžká doba a kde se zvedne. Počítá se jednou, podruhé je hned.
- **Velké záběry na jiném disku** (`start --link --to SLOŽKA`): záběry se nekopírují, projekt má jen odkazy na ně, a hotová videa jdou jinam než k záběrům. Na disk se nic nezapíše. Projekt hraje, jen když je disk připojený, a záloha projektu záběry neobsahuje. Složka na vstupu může být i jen výběr odkazů.
- **Víc videí z jedné složky** (`start`): jeden projekt na každé video, k tomu LUT, předvolby titulků a zadání, co leží ve složce. Předvolba i LUT jdou vzít taky z projektu sdíleného z iPhonu (`.bbc`).
- **Střih**: podle slov, na doby hudby, pořadí, délky, rychlost, výřez. Obraz na šířku ve videu na výšku sám najede na toho, kdo mluví.
- **Podcast** (`line_up`, `cameras`, `clean`): srovná kamery a mikrofony podle zvuku, i když jejich hodiny nejdou stejně rychle, střihy potom jdou přes všechny naráz a kamery se střídají podle toho, kdo mluví.
- **Vlog** (`vlog`, `over`, `clean`): řeč do kamery podle času natočení, záběry bez řeči přes ni.
- **Víc timelin v projektu** (`timelines`): short z úseku dlouhého střihu nebo celý střih v jiném poměru stran, obraz se vyplní a drží na obličeji. Každá má vlastní střih a Zpět, `--timeline JMÉNO` u ostatních příkazů, `export --timeline all` udělá všechny.
- **Pořádek na timeline** (`tidy`, `parts`): roztřídí všechno na stopy podle druhu beze změny obrazu a zvuku, udělá části videa a z nich kapitoly pro YouTube (`write` chapters).
- **Zvuk**: hudba od těžké doby, hlasitost, vyčištění hlasu, `mix` srovná řeč, hudbu a zvuky na pozadí podle sítě a ztlumí hudbu pod řečí.
- **Obraz**: filtry a LUT, S-Log3 a Apple Log, úpravy barev, Glow, zrno, efekty, přechody, krytí a režim prolnutí na kterékoliv stopě (`composite`).
- **Titulky a texty**: karta s titulkem na jednobarevné ploše (`card`), titulky z předvolby, styl jednoho na všechny, soubory SRT a VTT, čistý text, přepis, popis k videu.
- **Přehled záběrů** (`storyboard`): celý projekt, složka nebo jeden záběr v pár obrázcích, s časy, slovy a zvuky. `takes` najde stejnou větu řečenou víckrát.
- **Kdo mluví** (`voices`): hlas 1, hlas 2 u každé věty, stejné číslo v celém projektu, hlasy jdou pojmenovat. Potřebuje jedno stažení (22 MB), v okně se nabídne samo, bez okna `Mac/edit.sh voices --download`. Čísla a licence: `docs/mac-native.md`, Kdo mluví.
- **Jmenovky** (`lower_third`, `name_style`): jméno a titul, jeden vzhled pro celý projekt, místo si najdou samy.
- **Složky a jména záběrů** (`organize`): vypíše, co je v kterých složkách a co je na čem slyšet, zakládá složky, přesouvá a pojmenovává hodně věcí najednou. Jeden krok zpět, soubory na disku se nemění. Co zařadil člověk, nechá být.
- **Hromadně podle podmínky**: noční záběry, jen hluk, LOG, tváře, co je na obraze, čas natočení.
- **Kontrola** (`check`): střih ve slově, titulky přes obličej, pod tlačítky Reels nebo mimo obraz, řeč bez titulků, slyšitelný hluk, ztlumený pozdrav, text přes obličej, LOG bez filtru, stejný záběr dvakrát, střih mimo dobu, rozmazaný záběr, délka proti zadání.
- **Export** (`export`): náhled 720p, `mobile` (náhled do 30 MB, který projde do mobilu), 1080p, plná kvalita. Do podsložky `BOMBOCUT` u záběrů, nikdy nic nepřepíše. Hotový soubor si program sám pustí a změří: černý nebo stojící obraz, hlasitost, ticho, kolika slovům z titulků je rozumět a jestli u střihu nezůstal kus vystřiženého slova.

## Soubory

| Soubor | Co dělá |
|---|---|
| `Footage/Footage.swift`, `FootageFile.swift` | rozbor složky, uložený výsledek, založení projektů, LUT a předvolby ze složky |
| `Footage/Watching.swift`, `Listening.swift` | co je vidět, co je slyšet |
| `Footage/Moving.swift` | pohyb kamery: kde stojí nebo jede rovnoměrně jedním směrem a kde se třese, škube nebo přejíždí |
| `Footage/Ready.swift`, `InWork.swift` | rozbor na pozadí: co ještě chybí, kdo na tom dělá (okno nebo Claude) a jak je daleko |
| `Footage/Storyboard.swift`, `Signs.swift` | snímky tam, kde se obraz mění, a znaky v řeči (smích, zvýšený hlas, zrychlení, pauza) |
| `Footage/Overview.swift`, `OverviewPaper.swift` | přehled záběru, projektu nebo složky pro model a jako PDF |
| `Footage/Meeting.swift` | kde je kdo poprvé dobře vidět, kde zazní jméno, co je napsané v obraze |
| `Footage/Takes.swift` | víc pokusů o stejnou větu pohromadě |
| `Footage/Telling.swift`, `Voices.swift` | kdo kdy mluví: poslech po deseti minutách a roztřídění úseků podle hlasu |
| `Footage/Cast.swift` | hlasy celého projektu dohromady, jejich čísla a jména |
| `Footage/VoicesModel.swift` | stažení modelů na hlasy a jejich kontrola |
| `Footage/Ear.swift` | poslech celého zvuku: co v něm slyší systém a jak se mění hlasitost a výška |
| `Footage/Sorting.swift`, `SortPlan.swift` | kam zvuk, video nebo fotka patří a jak se má jmenovat, co je nesmyslné jméno, a převod na složky |
| `Footage/Edges.swift` | srovná časy slov podle hlasitosti a najde nejtišší místo pro střih |
| `Edit/EditCommand.swift`, `LookCommands.swift` | všechny příkazy a jediné místo, kde se projekt mění |
| `Edit/Kinds.swift` | co je věc na timeline zač a jak se jmenuje stopa: jedno pravidlo pro okno, úklid i model |
| `Edit/Aligning.swift`, `RigAlign.swift` | srovnání nahrávek podle zvuku: čtení v původní rychlosti, posun a rozdíl hodin |
| `Edit/Rigging.swift` | podcast na timeline: společné hodiny kamer a mikrofonů, střih přes všechny, převod na obyčejné klipy |
| `Edit/Switching.swift`, `RigEyes.swift` | střídání kamer podle mluvčího, čí je která kamera |
| `Edit/RigCommands.swift`, `RigMix.swift` | příkazy podcastu a vlogu pro model, hlasitost podle mikrofonů |
| `Edit/Cleaning.swift` | co v řeči vyčistit: pauzy, váhání, věty řečené znovu |
| `Edit/Vlog.swift`, `TalkInput.swift` | co ve vlogu mluví a co jde přes řeč |
| `App/Guide.swift`, `Cameras.swift` | kroky vlevo u podcastu a vlogu |
| `Edit/Tidy.swift` | Uklidit: co musí zůstat nad čím, nejmíň stop, a kam patří nová věc |
| `Edit/PartsHold.swift`, `PartsGuess.swift` | části videa drží u svých klipů, jejich návrh z řeči, kapitoly |
| `Edit/Touch.swift` | porovná projekt před a po a řekne, čeho se změna dotkla |
| `Edit/ProjectDoc.swift` | verze, krok zpět, návrhy, zámky, deník |
| `Edit/Held.swift` | co přesně hraje na zamčeném místě. Zámek to porovná před úpravou a po ní |
| `Edit/Shelf.swift` | složky a jména záběrů projektu, bez okna |
| `Edit/Organizing.swift` | nástroj `organize` pro model |
| `Edit/GyroMotion.swift`, `SteadyByGyro.swift` | stabilizace podle gyra: převod na záznam stabilizace, nula a ohnisko podle obrazu, výběr mezi gyrem a obrazem |
| `Edit/Always.swift` | co je po ruce ve všech projektech: GIFy a šipky appky, seznam Moje věci, průhledná loga |
| `Edit/EditInput.swift` | příkazy tak, jak je píše model (c3, A1, čísla slov, podmínky) |
| `Edit/DocText.swift` | projekt převedený na text |
| `Edit/Checks.swift` | střih ve slově, věta dvakrát, vycpávky, dlouhé pauzy, a co je opravdu ticho |
| `Edit/Review.swift` | sebekontrola: timeline proti záběrům a zadání, pak hotový soubor |
| `Edit/Delivery.swift` | export, velikosti, kam se ukládá, kreslí se jeden projekt najednou |
| `Edit/LowerThird.swift` | jmenovky: vzhled, místo mimo titulky a obličeje, nástup |
| `Edit/Patience.swift` | nástroj odpoví dřív, než appka s modelem přestane čekat |
| `Edit/FolderAsk.swift` | model požádá o složku, odpovědět může jen člověk v okně |
| `Edit/Papers.swift` | SRT, VTT, text, přepis, popis a čtení dlouhého rozhovoru po větách |
| `Edit/Clips.swift` | klipy z rozhovoru, které model navrhne (nástroj `clips`): okno je označí v textu, video se nezmění |
| `Edit/FrameMaker.swift` | snímky z timeline v jednom obrázku |
| `Edit/DocStore.swift` | ukládání a povolení |
| `Edit/Together.swift` | co má člověk v okně v ruce a co model právě dělá |
| `Edit/Assistant.swift`, `MCPServer.swift` | nástroje pro model |
| `Edit/CommandLineTool.swift` | příkazy pro člověka i pro Claude |

## Jak fungují úpravy

- Projekt zůstává ve stejném souboru a formátu jako na iPhonu. Vše navíc (deník, kroky zpět, návrhy, zámky, povolení) leží vedle, v `Edits/<číslo projektu>/`.
- Model stříhá sám (Krystof 2026-12-23). Nový projekt mu ukáže přepis i snímky a jeho úpravy platí hned. Celý úkol je pro člověka jeden krok zpět a před ním vznikne verze, ke které jde vždycky vrátit (`versions`, `back`). Vypnout se to dá u každého projektu zvlášť, pro jeden model nebo pro všechny: `allow PROJEKT all see=nothing`. Návrhy (`edits=ask`) zůstaly, jen nejsou výchozí.
- Když člověk stříhá zároveň, platí jeho verze: co změnil od chvíle, kdy se model díval, to model nepřepíše a dozví se to. Dlouhá práce (kreslení, měření, export) běží na kopii a projekt člověku nezamyká.
- Zpět i znovu (`undo`, `redo`) přežijí zavření. Znovu dělá jen člověk a celý úkol modelu je i tady jeden krok.
- Okno zapisuje, co má člověk otevřené a vybrané (`Edits/window.json`), a model to uvidí v `look`. Co model právě dělá, zapisuje program do `Edits/activity/`.
- Data, která zapsala novější appka, se při uložení neztratí. Projekt, který potřebuje něco, co tahle verze nezná, jde jen prohlížet.
- Model nemá nástroj na přijetí návrhu, na povolení, na zámky ani na zveřejnění. Originálů se nedotkne, projekt má vlastní kopie.
- Žádný server ani port: program si spustí přímo aplikace s modelem a mluví spolu přes vstup a výstup. Heslo a místní port přijdou až s oknem, kdy se druhý program bude připojovat k běžící appce.
- Složku s projekty jde pro pokusy přesměrovat proměnnou `BOMBOCUT_HOME`.

## Jak to zkusit

```bash
Mac/edit.sh help
```

vypíše všechny příkazy. Připojení ke Claude Code jako nástroj:

```bash
claude mcp add bombocut -- "$PWD/Mac/edit.sh" mcp
```

Claude Code může i rovnou spouštět příkazy. Z okna Terminálu je to člověk, z programu model jménem claude, který smí jen to, co mu projekt dovolí. Do složky se záběry se nástroj pro model dívá jen v `Bombocut zadání` na iCloud Drive a tam, kam ho pustí `mcp --folder "SLOŽKA"`.

### Claude a appka

Appka je sama i program pro model: `Bombocut.app/Contents/MacOS/Bombocut mcp`. Běží bez okna, ve stejném sandboxu a nad stejnými projekty, mluví přes vstup a výstup, žádný port. Nástroje jsou stejné jako u `bombocut-edit` (`BombocutTool.serve`), program bez okna ale do sandboxu appky nevidí a naopak.

- Nastavení > Claude > Připojit vyrobí rozšíření `Bombocut.mcpb` a otevře ho v appce Claude. Pro Claude Code je tam příkaz ke zkopírování.
- Záběry, které jsou v projektu, zná Claude vždycky, složka se kvůli nim povolovat nemusí. Okno je připravuje na pozadí hned po přidání (`App/Preparing.swift`): nejdřív zvuk a slova, potom obraz. Dlouhý obraz se ukládá po pěti minutách, takže zavření appky nic nezdrží.
- Složky navíc vybere člověk tamtéž, nebo klikne na Pustit, když o ně Claude požádá (`App/FolderQuestion.swift`). Nová i odebraná platí hned.
- Povolené složky otevírá okno i program pro Claude hned na začátku (`App/Grants.swift`). Složky vybrané jen kvůli přehrávání jsou v `footage-folders.json` a Claude do nich nevidí.
- Žádná odpověď netrvá déle než 45 vteřin (`Edit/Patience.swift`), protože appka Claude po minutě přestane čekat. Dlouhá práce běží dál a příští volání řekne, jak je daleko.
- Když má člověk označený úsek In a Out, úpravy beze jména klipu (nebo `"clip":"all"`) pracují jen v něm a odpověď to řekne. `"part":"all"` je celé video, `"part":[12,20]` jiný úsek. Pravidlo: `Edit/Scope.swift`, tabulka v `docs/mac-native.md`.
- Okno píše do `Edits/window.json`, co je otevřené, označené a kde stojí hlava, `look` to modelu řekne.

### Appka se umí projít sama

Jen v ladicím buildu: `BOMBOCUT_DRIVE` je soubor s příkazy (klik, tažení, klávesa, čekání, snímek okna), `BOMBOCUT_SHOTS` složka na snímky, `BOMBOCUT_HOME` vlastní prázdná složka místo té skutečné. Příkazy popisuje `Mac/App/SelfDrive.swift`. Myš a klávesy posílá appka sama sobě, skutečnou ruku to nenahradí.

- Místo na timeline: `V 2 3.5` (stopa V2 v čase 3,5 s), `A 1 4`, `clip 2 0.5`, `edge 2 end`, `cut 1`, `track 5 over` (nad horní stopou, založí novou), `track 5 under`, `head V2` (jméno stopy), `headedge V2` (okraj, který mění výšku), `line 700` (předěl mezi obrazem a zvukem, `line 40` v hlavičkách).
- `wheel MÍSTO -> 60 shift` otočí kolečkem (`alt`, `cmd`, druhé číslo je do strany: `wheel MÍSTO -> 0 40`).
- Co na timeline leží: `join 1 start|mid|end` (přechod), `diamond 2` (klíčový snímek), `bend 1 2` (druhý bod křivky na prvním klipu), `plus` a `plus all` (tlačítko u střihu), `slipoff` (značka zapnutého Slipu). Čísla platí pro to, co je zrovna vidět.
- `press Text` klikne na tlačítko v okénku, které se otevřelo nad oknem, `over jméno` ho vyfotí.
- `right MÍSTO` vypíše nabídku pravého tlačítka, `times` vypíše, jak dlouho trvá jeden pohyb myši a překreslení timeline.
- `drag MÍSTO -> MÍSTO` táhne, `with alt` drží Option, `carry shot JMÉNO -> V 2 3.5` pustí záběr z panelu, `hold` a `letgo` nechají věc v ruce, aby šla vyfotit.
- `encoder hangs 2` zasekne kodér u dalších dvou exportů (hlídač pak čeká jen 4 s), `encoder goes` ho pustí. `busy JMÉNO` předstírá, že jiné video právě dělá Claude, samotné `busy` skončí.
- `into shot JMÉNO|JMÉNO -> @Moje věci` pustí záběry nebo soubory (celou cestou) na složku v panelu, `own` vypíše GIFy a Moje věci, `reply no` nebo `reply yes` předem odpoví na otázku systému.
- `state` vypíše klipy, vrstvy a zvuky s časy, `expect` je porovná.
- Když skript a složky leží mimo sandbox appky, postav ji s `CODE_SIGN_ENTITLEMENTS= ENABLE_APP_SANDBOX=NO`.

### Stopy okna

`App/Tracks.swift` jsou pravidla timeline pro všechny stopy bez okna a přehrávače (testy `TracksTests`), `App/Cuts.swift` totéž pro V1 samotnou, `App/Hands.swift` klávesy a schránka, `App/TimelineView.swift` kreslení a myš, `App/Heads.swift` hlavičky se jmény a přepínači, `App/Lanes.swift` výšky a předěl (testy `LanesTests`), `App/TrackLook.swift` náhledy a nastavení timeline. Co mění délku nebo posouvá věci, jde vždycky přes `Session.arrange` (u posuvníku `peek` a `keepPreview(settled: true)`) a uvnitř přes `rippling` (V1) nebo `along` (ostatní stopy). Obyčejné `change` po sobě posouvá věci ještě jednou podle pravidel iPhonu a nezná zámky, hodí se jen na změny, které čas nemění. Obrazové stopy se čtou přes `Project.footage` (klipy ze všech stop), ne přes `clips`: tam je jen V1.

## Změřeno (2026-12-23, Mac Studio)

- Začátek slova na umělé řeči (120 slov, česky a anglicky, přesné časy jsou známé): prostřední chyba 0,043 s (dřív 0,094), 90 % slov do 0,110 s (dřív 0,161). U skutečné řeči přesné časy nikdo nezná, měří se jen to, že střih padne do ticha.
- Rozbor 90 minut záznamu bez řeči: 3 min 28 s. Přepis dlouhé řeči změřený není.

## Co ještě neumí

- Trim klipu s rychlostní křivkou, keyframy, masky a sledování příkazem.
- Neslyší hudbu ani náladu, jen měří. Zvuky pod 60 % jistoty jsou tip.
- Kreslit jde jen jeden projekt najednou (vzhled leží ve společných úložištích, plán kapitola 5). Víc exportů naráz si proto počká ve frontě, i mezi programy. Okno a Claude jsou dva procesy, takže se navzájem neruší a okno opravu nepotřebuje.
- Předvolby titulků a LUT z iPhonu Mac sám nevidí, musí ležet ve složce (viz [zadani.md](zadani.md)).
- Přijímat návrh jde v okně nebo v Terminálu. Kontrola, že píše člověk, je plot, ne zámek: program, který smí na Macu všechno, ho obejde.
- Zámek platí pro úpravy na tomhle Macu. Změnu, která přijde z iPhonu, odmítnout nejde, jen se ukáže v deníku a jde vzít zpět.
