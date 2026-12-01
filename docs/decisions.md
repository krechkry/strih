# Rozhodnutí

Nejnovější nahoře. Formát: datum, rozhodnutí, proč.

## 2026-12-02
- **iPhone: "Do vrstvy" zůstává jak je** (Krystof: "na ios magnetická a to rozdělení jak je teď, to bych neměnil. Ten usecase pro iphone je prostě jiný než na mac/ipad."). Na Macu se timeline mění na volný canvas (Mac 28), na iPhonu ne: hlavní stopa zůstává magnetická (bez mezer), horní stopy (vrstvy) zvlášť, tah klipu nahoru do vrstev zůstává. Jediná změna: tlačítko "Kopírovat jako vrstvu" z iPhonu zmizí (Krystof: "ano"), stačí Duplikovat a přetáhnout nahoru. Zmizí i z rychlého menu (uložená volba se tiše vynechá). Funkce `copyClipAsOverlay` v kódu zůstává kvůli Mac větvi.
- **Osm výchozích presetů titulků (Krystof):** Clean, Brainrot, Box highlight, Mixed font, Cinematic, Cinematic 2, Write on basic, Popping. Clean zůstal beze změny i se svým id (C1), nové mají nová id (`...0014NN`). Punch (C2) a Box (C3) z výchozí sady zmizely. Projekty, které je mají vybrané, se nerozbijí: styl je uložený v projektu, změní se jen to, že v mřížce už nesvítí vybraná karta. Kdo už appku měl, dostane nových sedm za Clean (nebo na začátek, když Clean smazal, a smazaný Clean se nevrací). Jeho nezměněné kopie Punch a Box se uklidí, upravené mu zůstanou jako vlastní presety. Řídí to klíč `presetsSeeded14` (jede přes iCloud jako ostatní).
  - Fonty jen přibalené (Google Fonts, licence OFL / Apache, soubory i licence už v `Bombocut/Fonts/`): Brainrot a Popping Montserrat (900 / 800), Box highlight Barlow Condensed ExtraBold, Mixed font Oswald 400, Cinematic a Write on basic Inter (600 / 700). Clean dál systémové písmo.
  - Nové věci ve stylu (všechny volitelné, staré soubory a Android je nečtou ani nepotřebují): barvy po slovech (`wordColors`, střídají se po celé stopě, ne od začátku každého řádku), barva stínu (`shadowColor`, světlý stín bez posunu = záře), zaoblení boxu (`boxRadius`, 0 = hranaté rohy), pozadí za mluveným slovem (`wordBox`, s animací Zvýraznění, barva = barva zvýraznění). Ve Stylu jdou zapnout: Barevná slova, Hranaté rohy, Pozadí za mluveným slovem. Barva stínu zatím jen z presetu.
  - Nové animace: Poskakování (mluvené slovo vyskočí nahoru a lehce se zvětší) a Vyskakující slova (slova přibývají a každé naskočí z malého s překmitem). Write on basic používá stávající Psací stroj.
  - Neznámá animace v souboru (z novější verze) už nerozbije načtení stylu, vezme se Prolnutí.
  - Karty presetů kreslí skutečný renderer titulků (stejný jako náhled a export) na šedém pozadí, aby byl vidět černý box a obrys.
  - Barvy Brainrot podle vzoru z inboxu: bílá, fialová, bílá, žlutá dokola.

## 2026-12-01
- **Android: jemné barvy skupin u ikon v liště akcí jako na iPhonu a Macu** (inbox). Nový `editor/ToolGroups.kt` je kopie `Editor/ToolGroups.swift`: stejné skupiny podle anglického názvu nástroje, stejné barvy (Střih bílý, Vzhled levandulový, Rámeček nebeský, Text růžový, Zvuk jantarový). Barvu dostane jen ikona, popisek zůstává bílý jako na iPhonu. Limetková (zapnuté) má přednost. Pořadí a layout lišty beze změny. Vypnout jde jedním přepínačem `ToolGroup.colorsOn` (na iPhonu taky bez tlačítka v nastavení).
- **Masky (ořez: obdélník, elipsa, křivka) se keyframují s klipem a Stackem** (inbox, Krystof: "vypadá to že dají, ale nic to nedělá"). Každý keyframe si pamatuje svůj ořez, mezi keyframy se plynule přelije se stejným easingem jako vzhled. Keyframy bez vlastního ořezu (starší projekty) berou pevný ořez klipu. Druh tvaru, Invert a zrcadlení se přepnou až na dalším keyframu, křivka se hýbe jen se stejným počtem bodů. Úprava ořezu s keyframy mění keyframe pod playheadem (nebo přidá nový), jako u vzhledu. Vrstvy (overlay) mají vlastní keyframy a zatím zůstávají s pevným ořezem. Android projekty se starým formátem dál otevře (neznámé klíče ignoruje), přenést na Android později.

## 2026-11-30
- **1.3.2 je venku, `main` je teď 1.3.3** (Krystof). Drobné opravy jdou na `main` do další podverze (1.3.3), novinky dál do 1.4 na `v1.4`. Opravy z `main` se slučují do `v1.4`. Sessions pro `main` se jmenují "iOS / 1.3.3 / NN / ...".
- **Malé iPhony (SE, mini, šířka 375 bodů): písmo v appce nepřeroste standardní velikost**, i když má uživatel v Nastavení zvětšené písmo. Jinak se nevejde horní lišta, popisky nástrojů ani záložky panelů (feedback uživatele s iPhonem SE 3. gen). Menší písmo z Nastavení platí dál. Větší iPhony a iPad respektují velikost písma jako dřív.
- **Pády na 4 GB iPhonech (XS, 11, 12, 13):** appka má nárok `increased-memory-limit` (iOS jí dovolí víc paměti). Model na titulky se na iPhonech pod 6.5 GB nenačítá při spuštění a po titulkách se uvolní (pomalejší start titulků, ale editor má paměť). Titulky hlídají volnou paměť (před načtením 520 MB, během poslechu stop pod 120 MB) a končí hláškou. Menší model nenasazen: Parakeet je jediný model pro 25 jazyků, menší by zhoršil titulky všem. První `./upload.sh` po téhle změně zapne nárok u App ID sám (automatické podepisování); kdyby archivace hlásila chybu profilu, zapnout "Increased Memory Limit" v developer.apple.com u App ID `cz.krechler.bombocut`.
- **iPhone a iPad: jemné barvy skupin u ikon v liště akcí jako na Macu** (inbox, Krystof chce stejné jako na Macu). Barvy a skupiny jsou jeden sdílený kód s Macem (`Editor/ToolGroups.swift`, převzaté commity z `mac`), takže se při sloučení `v1.4` a `mac` nic nezdvojí. Na iPhonu se mění jen barva ikon: pořadí nástrojů, oddělovače a layout lišty zůstávají (řazení do skupin dál jen na Macu, `ToolRow(grouped: Device.mac ...)`). Střih bílý, Vzhled levandulový, Rámeček nebeský, Text růžový, Zvuk jantarový, limetková dál jen pro to, co je zapnuté. Importovat SRT patří do skupiny Text. Vypnout jde jedním přepínačem `ToolGroup.colorsOn`. Android zatím ne (zvlášť).
- **Import SRT (všechny platformy):** v panelu Titulky pod "Vytvořit titulky" je "Importovat SRT", v nástrojích stopy titulků "Importovat SRT" s volbou Nahradit titulky v této stopě / Přidat do této stopy. Na Macu jde .srt přetáhnout z Finderu do střižny: bez titulků vznikne nová stopa, jinak se zeptá (nahradit, přidat, nová stopa). Na Androidu je to v panelu Titulky (s titulky se ptá na totéž) a v panelu řádku titulků.
  - Časy ze souboru jsou časy na timeline (stejně jako export SRT), takže soubor udělaný k tomuhle videu sedí. Řádky po konci videa se vynechají, poslední se zkrátí na konec videa. Překrývající se řádky se zkrátí, aby se vždy zobrazoval jen jeden.
  - Každý blok ze souboru = jeden řádek titulků, slova se rozloží po řádku jako u ručně přepsaného textu (dají se dál upravovat, dělit a spojovat). Začátky bloků se pamatují jako ruční dělení, takže nové rozdělení ve Stylu (počet řádků, délka) se drží bloků ze souboru. Text zůstane přesně jak je v souboru (s interpunkcí a zalomením), tagy jako `<i>` a `{\an8}` se zahodí.
  - Nová stopa dostane stejný vzhled jako vygenerované titulky (první stopa výchozí šablonu, další stopa šablonu, kterou ještě žádná stopa nemá, a posune se nad ostatní titulky). Nahrazení si nechá styl stopy. Přidání do stopy: kde se nový řádek překrývá se starým, starý zmizí.
  - Kódování: UTF-8 (i s BOM), UTF-16 s BOM, jinak Windows-1250 (staré české a slovenské titulky). Časy s čárkou i tečkou, CRLF i LF, chybějící čísla bloků i prázdné řádky navíc nevadí. Rozbitý soubor ukáže srozumitelnou hlášku a nic nezmění.
  - Jazyk nové stopy pozná iPhone a Mac z textu (offline, NaturalLanguage). Android zatím vezme jazyk aktivní stopy nebo poslední jazyk titulků.
  - Sdílené testovací soubory jsou v `shared/srt/` (iOS i Android je čtou stejně).

## 2026-11-29
- **TRANS-00 Zoom, Posun a Pop předělané:** pohyb jde po symetrické bezier křivce (nejrychlejší uprostřed, kde se klipy přepnou), motion blur je skutečný: obraz se vykreslí v několika okamžicích během závěrky a zprůměruje (3 v editoru, 7 v exportu), zoom blur zmizel. Nové posuvníky Ostrost pohybu (výchozí 65) a Motion blur (výchozí 180°), pamatují si poslední hodnotu. Týká se i přechodů ve starých projektech (vypadaly špatně, Krystof chtěl předělat). Pop: klip naskočí z malého s malým překmitem, odcházející klip se trochu zmenší.
- **Nové přechody (TRANS-01 až 04) jako "vzhled" přechodu:** Záblesk, Třes, Light leak a Glitch jsou nová dlaždice v panelu přechodu vedle stávajících. V souboru je pod nimi dál obyčejný crossfade, takže Android a starší verze přehrají normální prolínačku (nic se nerozbije). Nastavení se mění po puštění posuvníku (přechod se hned přehraje znovu), ne živě během tažení, protože přechod se počítá při sestavení videa. Light leak má místo libovolných barev 4 palety (Teplá, Červená, Zlatá, Růžová), vlastní barvy jdou přidat později. Klipy se přepnou v nejsvětlejším nebo nejsilnějším momentu (u Záblesku podle posuvníku Vrchol).
- **EFF-03 VHS Overlay:** jde na hotový obraz klipu (po filtru a Adjust), takže řádky a text sedí na snímku. Ovládání: Síla, Řádky, Šum, Třes, Rozpité barvy, Pruh trackingu (zap/vyp + síla), Text na obrazovce (Vypnuto / PLAY / REC, tečka u REC bliká), Datum (dnešní datum v rohu). Šum a trhání se mění 30x za sekundu a pro stejný snímek vypadají vždy stejně (náhled = export). K tomu vestavěný filtr VHS ve Filtrech (vybledlé barvy, zvednutá černá, trochu zrna), dá se kombinovat s efektem.
- **Nahrávání do TestFlightu přes App Store Connect API klíč** (role App Manager), ne přes přihlášení v Xcode, které samo vyprší. Klíč a jeho čísla jsou jen na Mac Studiu v `~/.appstoreconnect/`, nikdy v gitu.
- **LOG záběry, jak je to postavené:** appka pozná Apple Log podle značky v souboru (Log transfer function v popisu videa), u klipů z Fotek i ze Souborů, při novém projektu i při přidání do projektu. Otázka je karta přes obrazovku (ne samostatné okno, aby se nepohádala s galerií, která se zrovna zavírá). Klepnutí mimo kartu = nepřevádět, a příště se zeptá znovu. Převod dá na klip filtr Log Neutral, jde změnit nebo smazat ve Filtrech. Apple Log 2 z nejnovějších iPhonů má jinou křivku, zatím se nepozná (filtry na něj nejsou). Vrstvy (video jako overlay) se zatím neptají. Nastavení je v Nastavení, Výchozí hodnoty, řádek LOG záběry.
- **LOG záznam (1.4):** při importu LOG záběru se appka zeptá: "Nepřevádět, nabarvím si sám" nebo "Konvertovat do Rec.709", s checkboxem "A už se mě neptej". V Nastavení je na to přepínač. Převod = filtr Neutral z Apple Log. Převody Apple Log a vlastní `.cube` LUTy už ve Filtrech jsou, nové je jen rozpoznání při importu, otázka a nastavení (Krystof).
- **Efekty:** nástroj "Efekty" u klipu (vedle Filtrů), jeden efekt na klip, nový nahradí starý s hláškou. Nastavení se pamatuje pro celou appku. První dva: Camera Shake a Mosaic Blur (nemají otevřené otázky). Mosaic zatím na celý obraz, Camera Shake má motion blur jako úhel závěrky (180° výchozí, 3 vzorky v editoru, 7 v exportu).
- **Inbox: opravy, které se týkají i 1.3.2, jdou na `main`** a slučují se do `v1.4`. Opravy funkcí, které existují jen v 1.4 (Stack s vrstvami, Auto mix, voiceover), jdou rovnou na `v1.4`.
- **Stack trim:** vrstvy ve Stacku drží svoje snímky. Co leží nad uříznutou částí, se uřízne s klipem, vrstva jen nad uříznutou částí zmizí (zpět přes Undo).
- **Auto mix:** efekty se řídí nejhlasitějším momentem (ne průměrem) a nesmí se zesílit o víc než 3 dB. Každý druh zvuku má strop pro nejhlasitější moment. Ztlumené a vypnuté zvuky auto mix nikdy nezapne. Panel má jen předvolby, seznam "Co auto mix slyšel" zůstal sbalený kvůli opravě špatně poznané kategorie.
- **Voiceover nahrává vždy mikrofonem iPhonu.** Bluetooth jen jako výstup v plné kvalitě (A2DP), výběr mikrofonu zmizel.
- **AUD-03 křivka zvuku klipu je uvnitř spodního okraje klipu** (ne samostatný řádek), aby timeline nebyla vyšší. Jde snadno přesunout, Krystof rozhodne po testu.
- **Testy v simulátoru jen když je to opravdu potřeba.** Když build projde a CI je zelené, build jde do TestFlightu a Krystof testuje na iPhonu (je to rychlejší).
- **Plán 1.4 je v repu** (`docs/1.4-backlog.md`), převzatý z claude.ai Projektu. Rozhodnutí z 2026-11-27 a 28 k efektům, přechodům, Autotune a Bombo Library jsou zapsaná přímo u položek v backlogu.
- **Opravy z 1.3.2 sloučené do `v1.4`.** Tam, kde obě větve měnily totéž (výběr "Apply to", řádky v timeline), zůstává obojí: Apply to pro zvuky a texty i vrstvy ve Stacku, místo pro živý voiceover i pro novou stopu titulků.
- **První TestFlight build 1.4** z větve `v1.4`, aby šly novinky 1.4 vyzkoušet na iPhonu. Do App Store jde dál 1.3.2.
- **Nahrávání do TestFlightu z Mac Studia** přes `./upload.sh` (xcodebuild, bez Xcode GUI). Nový distribuční certifikát bez Š, starý cloudový s Š Apple odmítal.
- **Cena zvednutá na 9.99** (jednorázově, dřív 149 Kč). Krystof změnil v App Store Connect.
- **Kontext žije v repu**, ne v next-chat dokumentech: `CLAUDE.md` + `docs/`. Aby se nic neztrácelo v chatech.
- **Workflow:** kód v Code session na Mac Studiu ve složce `strih`, jedna session na jeden úkol. Byznys, marketing, App Store texty a rozhodování v chatech v claude.ai Projektu Bombocut.
- **Zálohy:** GitHub (kód + docs), Mac Studio (pracovní kopie), Time Machine (celá složka `CLAUDE AI`). Velké soubory (`assets/`, `backups/`) nejsou v gitu.
- **Větve:** `main` = opravy 1.3.2, `v1.4` = velké novinky. Na `main` se smí pushovat rovnou.

## 2026-11-28
- **1.4 na vlastní větvi** `v1.4`, aby opravy 1.3.x mohly jít ven bez nedodělaných novinek.

## 2026-11-23
- **3D:** jen trackball, živé keyframování z trackballu odstraněno (Krystof: glitchy, teď ne).

## 2026-11-04
- **Apple tým přejmenován na "KRYSTOF KRECHLER"** kvůli chybě Apple s písmenem Š v názvu týmu (FB24633162). Obejití přes `fix-upload.sh` by už nemělo být potřeba.

## 2026-10-23
- **Paywall v každém store buildu, i v TestFlightu.** App Review běží ve stejném sandboxu, beta zdarma by recenzentovi schovala nákupy.

## 2026-10-21 (overnight, podrobně v [archive/2026-10-21-overnight.md](archive/2026-10-21-overnight.md))
- Výběr jen v timeline, žádné klepnutí do náhledu pro výběr ("nehádat").
- Průhledné video jako HEVC s alfa kanálem (.mov), ne PNG sekvence ani GIF.
- "Keyframe" a "Motion blur" zůstávají v češtině anglicky, tak to říkají čeští střihači.
- Stabilizace a tracking nejsou v Apply to, měří se pro každý klip zvlášť.
