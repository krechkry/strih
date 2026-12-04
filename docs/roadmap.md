# Roadmap a aktuální stav

Poslední aktualizace: 2026-12-03. Tady je vždy aktuální stav a otevřené úkoly. Hotové věci jdou do [changelog.md](changelog.md).

## 1.3.3 (větev `main`)

1.3.2 je venku v App Store (2026-11-30, build 2611290909). Na `main` jdou teď jen drobné opravy do podverze 1.3.3, novinky do 1.4. Stav 1.3.3 je v roadmapě na `main`. Opravy 1.3.3 (malé iPhony SE a mini, pády na 4 GB iPhonech, ťuknutí do timeline a náhledu, keyframy masek) jsou sloučené do `v1.4` (2026-12-01).

## 1.4 (větev `v1.4`)

Velké novinky: Presets bundle (SUBS titulky, TEXT, TRANS přechody, EFF efekty), audio (Autotune, Bombo Library), texty a Stacky.
Podrobné zadání každé položky a technické poznámky: [1.4-backlog.md](1.4-backlog.md). Kódy (CAP-01 a další) odpovídají backlogu.
Plán: Krystof nejdřív otestuje novinky na iPhonu, pak se 1.4 vydá z `main` (1.3.2 už je venku, takže `v1.4` jde sloučit do `main`, až bude 1.4 otestovaná; opravy 1.3.3 z `main` se slučují do `v1.4`).

Hotovo na větvi (CI zelené):
- [x] CAP-01 Export titulků (SRT soubor nebo text)
- [x] Import SRT do titulků: iOS, Android, Mac přetažení z Finderu (2026-11-30, inbox)
- [x] Jemné barvy skupin u ikon v liště akcí na iPhonu a iPadu, stejné jako na Macu (2026-11-30, inbox). Android hotovo 2026-12-01
- [x] AUD-02 Živý voiceover, nahrávání hlasu za běhu videa
- [x] AUD-05 Auto Mix, zvukový mix jedním klepnutím
- [x] STK-01 Stacky se všemi stopami (texty, obrázky, videa)
- [x] STK-02 Keyframe a Easing pro Stack v řádku přehrávání
- [x] AUD-03 Křivka zvuku hlavních klipů ve spodním okraji klipu (2026-11-29, TestFlight build 2611291559)
- [x] Inbox 2026-11-29: Stack (trim drží vrstvy na snímcích, Stack z jednoho klipu, rychlé menu), Auto mix (opravy hlasitosti, ztlumené zůstanou ztlumené, panel jen s předvolbami, nová ikona), voiceover vždy z mikrofonu iPhonu
- [x] Opravy z 1.3.2 (`main`) sloučené do `v1.4` (2026-11-29)
- [x] První TestFlight build 1.4 (2026-11-29, build 2611291421)

Rozpracováno ve vlastní větvi:
- [ ] Video v horních stopách = plnohodnotný klip (větev `v1.4-tracks`, plán [tracks.md](tracks.md)). Hotovo 2026-11-29: stejná lišta jako u klipu, AutoZoom, Fill/Fit/Reset, Effects, Reverse, Freeze, Stabilize, keyframy Adjust, Speech, fades, Keep pitch, Remove silence, Sound from video, "Do hlavní stopy" / "Do vrstvy". Zbývá: Captions z videa nahoře, sledování objektu, motion blur (odloženo kvůli výkonu). Mac stopy V1, V2 řeší Mac session.

Čeká na Krystofa:
- [ ] Barvy ikon v liště akcí (2026-11-30, v dalším TestFlight buildu): vybrat klip, text, zvuk a nic; ikony mají barvu skupiny, zapnuté věci (Efekty, Stack s vrstvami...) dál limetkové, vypnuté ikony šedé
- [ ] Import SRT (2026-11-30, v dalším TestFlight buildu): Titulky > Importovat SRT (bez titulků i s nimi), v nástrojích stopy titulků Importovat SRT > Nahradit / Přidat, zkusit český soubor ze staré Windows appky (Windows-1250), Undo. Na Macu přetáhnout .srt do střižny.
- [ ] TestFlight build 2611292005 (2026-11-29 21:09, větev `v1.4-tracks`: celá 1.4 + video v horních stopách): vyzkoušet podle `docs/tracks.md`, pak OK na sloučení a vydání podle [release-1.4.md](release-1.4.md)
- [ ] TestFlight build 2611291826 (2026-11-29, LOG záběry): importovat Apple Log klip (iPhone i Blackmagic Camera), zkusit obě volby, "A už se mě neptej" a řádek LOG záběry v Nastavení, Výchozí hodnoty
- [ ] TestFlight build 2611291917 (2026-11-29): VHS efekt a filtr VHS, nové přechody Záblesk / Třes / Light leak / Glitch, předělaný Zoom / Posun / Pop (posuvníky Ostrost pohybu a Motion blur), Camera Shake s motion blurem už neztmavuje obraz
- [ ] Otestovat build z TestFlightu na iPhonu (seznamy "To check on device" v backlogu)
- [ ] STK-01: potvrdit dva předpoklady (vrstva ve Stacku dostane všechno ze Stacku, jako složený klip; vrstvy se do Stacku přidávají klepnutím a nástrojem Vrstvy)
- [ ] AUD-03: křivka je zatím uvnitř spodního okraje klipu. Sedí to, nebo radši tenký řádek pod klipy?
- [ ] Auto mix: hudba zatím netestovaná. Otestovat znovu efekty a hlasitost exportu po opravě.
- [ ] AUD-02: opakovaný záběr přes starý voiceover jde zatím do nového řádku (ne nahrazení). Stačí to?

Další na řadě (pořadí podle plánu z 2026-11-29):
- [x] LOG záběry: rozpoznání Apple Log při importu, otázka s "A už se mě neptej", volba v Nastavení, Výchozí hodnoty (2026-11-29)
  - [ ] Později: Apple Log 2 (nejnovější iPhony, potřebuje vlastní převodní filtry) a otázka i u videa přidaného jako vrstva
- [x] AUD-04 Bombo Library (2026-12-03, iOS 1.4 17, větev `claude/ios-14-17-bombo-library`, čeká na sloučení): Knihovna zvuků v appce (Hudba / Zvukové efekty / Oblíbené, kategorie, hledání, náhled, + na playhead, srdíčko, offline cache), přibalená startovní sada, plná knihovna z veřejného repa `krechkry/bombo-library` (GitHub Pages, stahuje a ověřuje GitHub Action). Lišta: "Přidat zvuk" a "Knihovna zvuků" místo "Zvuk".
  - [ ] Krystof: projít `https://krechkry.github.io/bombo-library/` (seznam a report), co vyhodit nebo přidat, říct v `sources.json`
  - [ ] Později: Freesound CC0 (potřebuje API klíč), BPM u hudby, víc hudby (FreePD skončil)
  - [x] Mac: "Přidat zvuk" a "Knihovna zvuků" v kategorii Zvuk, Knihovna zvuků jako záložka Zvuky ve workspace (2026-12-04, blok 35, `mac-tracks`)
  - [x] Android: Knihovna zvuků a Přidat zvuk hotové 2026-12-04 (Android 12, větev `claude/android-12-parita`)
- [x] Hudba (robo písničky) z 1.4 vypnutá (2026-12-03, Krystof "Robo music zatím vzdáme"): přepínač `MusicFeature.robo = false`, kód zůstává, viz Robo Proxy Music níže
- [ ] Systém efektů (pravidla v backlogu: jeden efekt na klip, pamatuje si poslední nastavení, efekty i na adjustment vrstvách, nesmí shodit appku)
  - [x] Základ (2026-11-29): nástroj Efekty u klipu, jeden efekt na klip, pamatuje si poslední nastavení, Reset
  - [ ] Efekty na adjustment vrstvách a na Stacku
  - [ ] Pojistky pro těžké efekty (rozpočet na snímek, hlídání paměti), až přijdou těžké efekty (Tracker HUD, VHS)
  - [ ] EFF-01 Tracker HUD (otázka: jeden efekt se třemi přepínači Coordinates / Boxes / Lines?)
  - [x] EFF-02 Camera Shake (2026-11-29). Oprava 2026-11-29: s motion blurem byl obraz moc tmavý (v buildu 2611291712), opraveno.
  - [x] EFF-03 VHS Overlay plus filtr VHS ve Filtrech (2026-11-29)
  - [x] EFF-04 Mosaic Blur (2026-11-29, zatím na celý obraz, oblast podle masky / ořezu později)
  - TestFlight build 2611291712 (2026-11-29): inbox opravy + efekty
  - [ ] EFF-05 Dadcam (před stavbou potřeba referenční záběry od Krystofa)
- [ ] Přechody (pravidla: rychlá bezier křivka, skutečný motion blur 180°, žádný zoom blur, pamatují si nastavení)
  - [x] TRANS-00 Předělat Zoom, Pop in a Swipe (2026-11-29)
  - [x] TRANS-01 Flash (2026-11-29)
  - [x] TRANS-02 Camera Shake (2026-11-29)
  - [x] TRANS-03 Film Light Leak (2026-11-29, 4 palety barev)
  - [x] TRANS-04 Glitch Flash (2026-11-29)
  - [ ] TRANS-05 Flash Mask
  - [ ] TRANS-06 Paper Cutout
  - [ ] TRANS-07 Depth Pass (otázka: vadí model na hloubku navíc ve velikosti appky?)
- [x] Osm výchozích presetů titulků (2026-12-02, Krystof): Clean, Brainrot, Box highlight, Mixed font, Cinematic, Cinematic 2, Write on basic, Popping. Nové animace Poskakování a Vyskakující slova.
  - [ ] Otestovat na iPhonu: každý preset v náhledu i v exportu, starý projekt s Punch / Box (vzhled zůstane), karty presetů
  - [x] Presety podruhé (2026-12-03, iOS 1.4 12, větev `claude/ios-14-12-presety-nahledy`): Brainrot Luckiest Guy a všechna slova barevná, Box highlight se stínem a pop animací, Mixed font opravdu mixuje písma, Cinematic 2 Barlow a pruh těsně u písmen, Popping Nunito Black
  - [x] Brainrot bílá slova a mluvené slovo v barvě ze sady (nastavitelná), Mixed font write on po slovech, mluvené slovo druhým písmem, volba Písmo 1 / Písmo 2 (2026-12-03, iOS 1.4 14, větev `claude/ios-14-14-brainrot-mixed`, čeká na sloučení do v1.4)
  - [ ] Otestovat na iPhonu: Brainrot barvy a jejich nastavení, Mixed font naskakování a obě písma, náhled i export
  - [x] Pohyblivé náhledy místo ikonek v Animaci (In / Out), přechodech a efektech (2026-12-03, stejná větev)
  - [ ] Otestovat na starším iPhonu: plynulé posouvání řad s náhledy
  - [ ] Stejné presety na Macu (zatím nestavět)
  - [x] Stejné presety na Androidu (2026-12-02, větev `claude/android-02-screens-v14`). Druhá verze presetů, Mluvené slovo barevně, Dvě písma a karty kreslené rendererem 2026-12-03 (Android 11, větev `claude/android-11-parita`)
- [x] BPM projektu (2026-12-02, nápad diváka): ruční tempo jako v DAW, tap tempo, první doba podle playheadu, takt, mřížka dob a taktů na timeline, přichytávání k ní (má přednost před dobami hudby). Výchozí vypnuto. Nástroj BPM v liště bez výběru a v panelu Beats.
  - [ ] Otestovat na iPhonu: zadat BPM ručně, vyťukat, První doba tady, mřížka při zoomu, přichytávání střihu, textu a zvuku, vypnout a zapnout
  - [ ] BPM projektu na Mac: zatím ne. Android: model, nástroj BPM, mřížka a přichytávání hotové 2026-12-02 (větev `claude/android-02-screens-v14`, sloučeno do v1.4)
- [x] Hlasitost v dB (2026-12-02, Krystof): -32 až +32 dB, výchozí 0 dB, přes 0 dB zesílení (fried audio), dvojklik vrátí 0 dB. Větev `ios-1.4-08-hlasitost-db`.
- [x] Tlačítko přechodu na střihu (2026-12-03, iOS 1.4 13, Krystof, větev `claude/ios-14-13-tlacitko-prechodu`, čeká na sloučení): bez výběru kulaté tlačítko na každém střihu hlavní stopy, šedé = přidá prolínačku a otevře panel, bílé = otevře přechod.
  - [ ] Otestovat na iPhonu: přidání, úprava, zoom ven (tlačítka mizí u úzkých klipů), Stack, trim a tažení klipů kolem tlačítka
  - [ ] Mac: zatím ne. Android hotovo 2026-12-03 (Android 11, větev `claude/android-11-parita`)
- [x] Oprava titulků "Operace zastavena" u klipu se Zvukem z videa a Titulky vedle Rozdělit (2026-12-03, iOS 1.4 11, větev `claude/ios-14-11-titulky-oprava`, čeká na sloučení). Opravu převzít i do `main` (1.3.3) a v1.5. Android opraveno stejně 2026-12-03 (Android 08, větev `claude/android-08-parita`).
  - [ ] Otestovat na iPhonu: klip, Stack, video vrstva a zvuk na +12 a +32 dB v náhledu i exportu, fade a Auto mix, starý projekt
  - [ ] Stejné na Macu (zatím nestavět)
  - [x] Android: dB posuvník -32 až +32 a zesílení nad 0 dB v náhledu i exportu (2026-12-02, větev `claude/android-02-screens-v14`)
- [ ] Další presety titulků (otázka pro všechny: "Animate by" Row / Word / Character?)
  - [ ] SUBS-01 Yellow Box
  - [ ] SUBS-02 Stacked Emphasis
  - [ ] SUBS-03 Box Karaoke
  - [ ] SUBS-04 VHS Retro
- [ ] TEXT-01 Snap Bar (v appce nesmí být jméno Snapchat)
- [ ] TXT-01 Styl jednotlivých písmen v textu (otázka: které vlastnosti jdou po písmenech, návrh je v backlogu)
- [ ] TXT-02 Animace textu Write on (otázka: nová volba "In" ve stávající záložce Animation, nebo vlastní sekce?)
- [ ] AUD-00 Záložka Effects v audio nástrojích
- [ ] AUD-01 Autotune (tvrdý, robotický, tónina se pozná sama)

Průběžně:
- [ ] Do `v1.4` slučovat opravy z `main`
- [ ] Android: novinky 1.4 portované jen zčásti. 2026-12-02 večer (větev `claude/android-03-parita`): Speech, nástroje Stacku, rychlost a reverse zvuku, Composite, Disable, Motion blur. 2026-12-02 noc (větev `claude/android-04-parita`, čeká na sloučení): Stabilize, Track na vrstvách, AutoZoom, Adjust a Filters pro vrstvy, adjustment layer, titulky pro vybrané klipy, importovaná a oblíbená písma, kreslený ořez. 2026-12-02 noc 2 (větev `claude/android-05-parita`, z android-04, čeká na sloučení): maska objektu (offline modely), Behind subject, video vrstvy a jejich výřez, překlad titulků offline, Track u klipu, písma a LUTy v .bbc. 2026-12-02 noc 3 (větev `claude/android-06-parita`, z v1.4, čeká na sloučení): Chroma key, Stack (maska, Stabilize, AutoZoom, Track, vrstvy, Open stack), tažení v náhledu, export výřezu a matte, filmové efekty a zrno / vinětace filtrů, Adjust Effects, vlastní filtry, ořez vrstev, keyframované barvy, plynulost pro Stacky a vrstvy, písmo na celou obrazovku, oprava času efektů u dalších klipů. 2026-12-03 (větev `claude/android-07-parita`, z v1.4, čeká na sloučení): Adjust Advanced (křivky, HSL), živý náhled posuvníků, Adjust pro Stack a s keyframy, menu filtru s posuvníky, ořez Stacku, pinStackLayers, look Stacku na jeho vrstvách, filmové efekty obrázkových vrstev, průhlednost a příchod / odchod klipu a Stacku, Stack Speed / Captions / Sound from video / Transition / Freeze, Slip vrstvy, Apply to (All + Pick clips) v dalších panelech, předvolby textu, délka klipu v Speed. Zbytek (malovaná maska, Smooth slow motion, prolnutí video vrstev a Enhance voice odložené) viz android.md. 2026-12-03 (větev `claude/android-08-parita`, z v1.4, čeká na sloučení): oprava titulků se Zvukem z videa, Pick clips u Mask / Motion blur / AutoZoom / Speech, Apply to u vrstev a zvuků, ořez Stacku na textech a obrázcích, barvy Stacku s keyframy na video vrstvách. 2026-12-03 (větev `claude/android-09-parita`, z v1.4, čeká na sloučení): Apply to výběrem vrstev a zvuků, Apply to u vzhledu vrstvy, ořez Stacku na video vrstvách, Export s vlastním nastavením, záložky v panelu textu. 2026-12-03 (větev `claude/android-10-parita`, z v1.4, čeká na sloučení): titulky jednoho klipu s výběrem stopy, styl titulků v sekcích, oprava křivek a HSL (nekreslily se), stabilizace Stacku u vrstev, export podle prvního klipu. 2026-12-03 (větev `claude/android-11-parita`, z v1.4, čeká na sloučení): panel titulků se záložkami a vlastními presety, presety titulků podruhé (Brainrot, Box highlight, Mixed font, Cinematic 2, Popping), Mluvené slovo barevně, Dvě písma, dlaždice animací, tlačítko přechodu na střihu, Titulky za Rozdělit, závěrečná karta, opravy pádu náhledu a titulků u klipu bez zvuku. 2026-12-04 (větev `claude/android-12-parita`, z v1.4, čeká na sloučení): Smooth slow motion, záře záložky Translate, Koupit a mít kartu vypnutou, Přidat zvuk, Knihovna zvuků (Bombo Library), v emulátoru ověřené titulky jednoho klipu s řečí a presety v náhledu. 2026-12-04 (větev `claude/android-13-parita`, z v1.4, čeká na sloučení): plus u řádku zvuku, HDR export, Smooth slow motion v náhledu ověřen

## Robo Proxy Music (ODLOŽENO 2026-12-03, kód je ve `v1.4` vypnutý přepínačem `MusicFeature.robo`)

Krystof 2026-12-03: "Robo music zatím vzdáme. Je to hodně práce a nikam to nevede." Zapnutí později: `MusicFeature.robo = true`, vrátit text mikrofonu a privacy (návrh v `docs/app-store.md`).

Zadání: Krystofův dokument "Bombocut Robo Proxy Music" a jeho upřesnění z 2026-12-02 (celá písnička, ne 30 s smyčka). Zatím jen iOS.

- [x] Celá písnička (2026-12-02, iOS 1.4 09): hledání Deezer + iTunes, `SongMap` (vyměnitelná vrstva časování: délka, BPM, první takt, části, důrazy, tónina), BPM z Deezeru ověřené analýzou ukázky (ukázka jen v temp, hned smazaná), struktura z časů LRCLIB (texty se hned zahodí) nebo odhad, robo stopa přes celou délku (8-bit, každý refrén stejná robo melodie, BOMBO před dropem, deterministická), části a doby na timeline, BPM projektu, výběr začátku písničky, posun rytmu, tap to sync, export bez robo stopy s info "pusť písničku od 0:47". Testy v `Tests/RoboSongTests.swift`.
- [x] Název a verze: "Music" / "Hudba", půjde do 1.4, výjimka z offline jen pro hledání (2026-12-02)
- [x] Shrnutí podmínek Deezer, iTunes, LRCLIB v `docs/music-zdroje.md`, zdroj uvedený pod výsledky, User-Agent pro LRCLIB (2026-12-02)
- [ ] Krystof: rozhodnout Deezer (písemný souhlas, nebo náhrada) a iTunes (jen metadata) podle `docs/music-zdroje.md`, ověřit licenci LRCLIB
- [ ] Krystof: potvrdit text do privacy.html a App Privacy štítek (návrh v `docs/app-store.md`, sekce Music), pak ho vložit
- [ ] Krystof: poslechnout a otestovat na iPhonu (Zvuk > Hudba)
- [ ] Zpřesnění časování (research hotový, měření v decisions.md 2026-12-02). Zdroj se vymění v `SongMapSource`, generátor, timeline a export zůstanou.
  - [x] ShazamKit u App ID `cz.krechler.bombocut` je zapnutý (ověřeno 2026-12-02 přes App Store Connect API: SHAZAM_KIT). Vypínač v kódu `RoboShazam.serviceOn`.
  - [x] ShazamKit v appce (2026-12-02, iOS 1.4 10): poloha ukázky v písničce (mřížka z ukázky přes celou písničku, `RoboAnalysis.placed`) a začátek poslechu (Poslouchej od kteréhokoli místa, přepínač "Rozpoznat písničku (potřebuje internet)"). Bez internetu nebo bez služby vše jede dál bez něj.
  - [x] Změřeno, odkud jsou ukázky (2026-12-02, simulátor): Deezer skoro vždy kolem 48 s písničky (9 z 10 poznáno), iTunes různě podle verze (10 z 10). Čísla v decisions.md.
  - [ ] Na iPhonu (TestFlight, podepsaný build) ověřit, že chyby 401 zmizí a jak přesně sedí `matchOffset` proti slyšené mřížce (research: možné zpoždění 1 až 3 s; kdyby ujížděl, přidat kontrolu proti taktům z LRCLIB)
  - [x] Lepší detektor dob a taktů (2026-12-02, iOS 1.4 10, větev `ios-robo-poslouchej`): Beat This! (malý model, MIT) v Core ML (`Models/BeatThis`, 10 MB), převod `bench/beatthis/convert.py`, měření `bench/beatthis/`. Fáze dob 10 z 10 písniček (starý detektor 9 z 10), takt 9 z 10; se simulovaným mikrofonem doby 10 z 10 (starý 7 z 10), takt 8 z 10. Tempo z ukázky do 0,2 BPM u všech 10. Napojené v `SongMapSource.withGrid` a `RoboAnalysis.placed` (mřížka z ukázky, až ShazamKit řekne, odkud ukázka je).
  - [ ] All-In-One (sekce z modelu): zatím ne, potřebuje rozdělení na stopy (Demucs, stovky MB). Sekce dál z LRCLIB + hlasitosti taktů při poslechu.
  - [x] Režim "Poslouchej" (2026-12-02, iOS 1.4 10): tlačítko "Poslouchej pravou písničku" v Music library (u připravené písničky) a v panelu robo písničky. Mikrofon jen do paměti (nikdy soubor), `.playAndRecord` + `.mixWithOthers` + `.measurement` (bez voice processing), Beat This! přes celou písničku, tempo z celé písničky, takty, velké momenty z hlasitosti taktů, nahrávka se zahodí hned po rozboru. Bez ShazamKitu se písnička pouští od začátku po Startu. Testy `Tests/ListenTests.swift`.
  - [x] Rychlé Poslouchej (2026-12-02, iOS 1.4 10, Krystofův feedback): poslech asi 10 s a sám skončí (ShazamKit, dvě shodné odpovědi, Beat This! z pár sekund, zbytek z mapy, tempo ze dvou míst v písničce). Nově Záznam obrazovky a Soubor s písničkou, přečte celou písničku za pár sekund i s velkými momenty. Měření v `docs/decisions.md`.
  - [x] Jen údaje z Deezeru a iTunes (2026-12-02, Krystof "b)"): ukázky se nestahují ani nerozebírají, tempo, doby, takty a tónina jen z Poslouchej, záznamu obrazovky nebo souboru. LRCLIB vypnutý přepínačem v kódu (`SongMapSource.lrclibOn`), části jsou obvyklé rozložení.
  - [ ] Krystof: rozhodnout o LRCLIB (zapnout jen po jasné licenci dat), o Deezeru (komerční souhlas) a o obalech
  - [ ] Krystof: vyzkoušet rychlé Poslouchej a záznam obrazovky na iPhonu (z jiného telefonu i ze Spotify v tomtéž iPhonu) na pár písničkách, jestli sedí doby a takty a jestli je to dost rychlé
  - [ ] Změřit Poslouchej na 10 písničkách z reproduktoru (skutečný mikrofon, jen na iPhonu)
- [ ] Před vydáním: podmínky Deezer API a LRCLIB pro komerční appku, právní kontrola
- [x] Slip (posun obsahu) u zvuků už existoval; u robo písničky s ním jede mřížka BPM (2026-12-02)
- [x] Bombo Library (AUD-04): hotová samostatně jako Knihovna zvuků (2026-12-03), už není záložka v Hudbě
- [ ] Fáze 3: u exportu s robo stopou end card nebo vodoznak? plnější robo paleta, robot hlas "verse / chorus / drop" na začátcích částí
- [ ] Android později (SongMap, struktura a syntéza jsou čistý kód bez UI, jde přenést)

## Android

Viz [android.md](android.md).

## iPad

- [ ] Nápad (Krystof, 2026-12-02, nestavět): iPad by měl mít layout spíš jako Mac verze než jako zvětšený iPhone: rozložení oken (panely, inspector, timeline), práce s myší a trackpadem, klávesové zkratky. iPhone zůstává jak je (magnetická hlavní stopa, vrstvy zvlášť, viz decisions 2026-12-02).

## macOS (větev `mac`, Mac práce na `mac-tracks`)

Plán a stav: [mac.md](mac.md). Mac Catalyst, ta samá appka postavená pro Mac (Apple Silicon, macOS 26+).

Větev `mac` od 2026-11-29 stojí na `v1.4` (Mac vyjde s 1.4).

- [x] Fáze 0 (2026-11-29): Mac build projde a appka na Mac Studiu běží, CI "Build Mac app"
- [ ] Fáze 1: Krystof projde appku na Macu (testovací build `BOMBOCUT/backups/mac-test/BOMBOCUT.app`)
- [x] Fáze 2 (noc 2026-11-29): myš a trackpad, menu, okno a texty, Finder a export do složky, panel vpravo, sandbox a `./upload.sh mac`. Blok 01 v session "Mac / 1.4 / 01", 02 až 05 v "Mac / 1.4 / Mac verze"
- [ ] Fáze 1 znovu s novým buildem: `BOMBOCUT/backups/mac-test/BOMBOCUT-noc.app`, seznam v [mac.md](mac.md)
- [ ] Fáze 3 kroky pro Krystofa (certifikát Mac Installer Distribution, platforma macOS v App Store Connect), seznam v [mac.md](mac.md). Hotovo: 01 myš, trackpad, J/K/L a menu File
- [x] Inbox 2026-11-30: stavový pruh dole (Dock) a velký přehrávač vlevo pro vertikální video (bloky 13 a 14 v [mac.md](mac.md)). Funkce stop (zámek, oko, Solo, Mute, hlasitost) zůstávají v bloku 06, čeká na rozhodnutí
- [x] Blok 15 (2026-11-30): lišta akcí na střed, skupiny s jemnými oddělovači, barvy skupin (Krystof: nechat), viz [mac.md](mac.md)
- [ ] Den 2026-11-30 (Claude samostatně): bloky 07 (hotovo), 08, 09, 10 a 06, plán v [mac.md](mac.md) (2d)
- [ ] Večer 2026-11-30: záložky workspace v horní liště s názvy (hotovo), 16 panely využijí místo (hotovo, zbytek v mac.md), 17 Asset browser s vlastní knihovnou obrázků a zvuků (hotovo), další blok 06 stopy ve vlastní session, viz [mac.md](mac.md) (2e)
- [x] Blok 19b timeline jako na desktopu (2026-12-01, větev `mac-tracks`): čas 0 vlevo, jezdící playhead, vyšší řady, titulky ve vlastním pásu, výška řad (Shift + kolečko od bloku 28), táhlo výšky timeline, větší hlavičky. Do `mac` spolu se stopami. Další: 22 graf editor, viz [mac.md](mac.md)
- [x] Blok 06 stopy V1, V2 na Macu (2026-11-30, větev `mac-tracks`): hlavičky řad vlevo od timeline, oko, zámek, Mute, Solo, hlasitost řady, stavy v projektu platí i na iPhonu. Sloučit do `mac` až po otestování `v1.4-tracks` (TestFlight 2611292005). Zbývá: Android stavy řad zatím ignoruje
- [x] MCP pro Clauda hotové 2026-11-30 (bloky 08 až 10, `Bombocut/MCP/`), čeká na vyzkoušení s Claude Desktop
- [ ] Inbox 2026-11-30 (4K monitor, "nedá se to používat"): blok 18 research a plán hotový (velikosti, jedno místo pro ovládání, timeline od levého kraje, onboarding v malém okně, graf editor), čekají 4 otázky na Krystofa. Blok 21 (scrub myší a Enter) hotový 2026-11-30. Další: 19a a 20, viz [mac.md](mac.md) (2f)
- [ ] Inbox 2026-12-01 ("daleko od použitelného"): blok 23 research s pravidly v číslech a návrhem graf editoru hotový, blok 24 KRITIK hotový (`scripts/mac-kritik.sh`, [mac-kritik.md](mac-kritik.md), první výsledek v [mac.md](mac.md)). Další: blok 25 doladění podle kritika (13" MacBook první), 19b timeline, 22 graf editor. Blok 27 Najít funkci (Shift+Space, víc klipů Cmd/Shift + klik) hotový 2026-12-01
- [x] Blok 28 (2026-12-02, `mac-tracks`, feedback Krystofa 2. 12.): timeline jako volný canvas (klip z V1 tažením do kterékoli stopy a video zpět do V1, bez "Do vrstvy"), náhledy ve všech stopách, zvuk každého videa jako propojený klip na vlastní řadě A1, A2..., kolečko Shift / Option / Control / do strany, plynulý zoom při přehrávání (měřeno `scripts/zoom-bench.sh`). Druhá dávka téže noci: přichytávání N, pruh Animace (přichytávání, šipky o snímek, přesná hodnota dvojklikem), graf Rychlosti bez uříznutých bodů, pravítko po zoomu. Vyzkoušet na Macu: tažení klipů mezi stopami, kolečko s klávesami, pravé tlačítko na zvuku, zoom při přehrávání, N, šipky a dvojklik v pruhu Animace. Seznam v [mac.md](mac.md)
- [x] Blok 29 (2026-12-02, `mac-tracks`, feedback Krystofa 2. 12.): Inspector vpravo, záložka Klip vlevo, sociální sítě a vodítka pod videem, pravé tlačítko všude, přetahování z prohlížeče na timeline a klipy, Vypnout samostatně a bez kategorie Ostatní. Vyzkoušet na Macu: pravé tlačítko a tažení (nástroje to neumí), seznam v [mac.md](mac.md)
- [x] Blok 31 BPM projektu na Macu (2026-12-02, `mac-tracks`): převzato z iOS 1.4 07, mřížka dob a taktů v timeline, přichytávání (i keyframy), sekce BPM projektu ve Vlastnostech. Vyzkoušet: seznam v [mac.md](mac.md). 
- [x] Blok 32 hlasitost v dB na Macu (2026-12-02, `mac-tracks`): převzato z iOS 1.4 08, Vlastnosti, panel Hlasitost a Zvuk v dB, GainTap ověřený v Mac Catalyst. Vyzkoušet: seznam v [mac.md](mac.md)
- [x] Blok 33 stopy jako DaVinci + barvy (2026-12-02, `mac-tracks`): barva stopy a klipu (16 barev), přejmenování stopy dvojklikem, hlasitost stopy do +32 dB, Option klik na M / S, Shift klik na zámek, pravé tlačítko na hlavičce. Vyzkoušet myší: seznam v [mac.md](mac.md) blok 33
- [x] Blok 34 Hudba na Macu (2026-12-03, `mac-tracks`): sloučená `v1.4` (Hudba, Robo písnička, Beat This!, presety titulků), záložka Hudba ve workspace, Poslouchej mikrofonem Macu (ShazamKit) a přetažením souboru z Finderu, mřížka BPM z robo písničky. Vyzkoušet myší a mikrofonem: seznam v [mac.md](mac.md) blok 34
- [x] Blok 35 Knihovna zvuků na Macu (2026-12-04, `mac-tracks`): sloučená `v1.4` (Bombo Library, Android 12 a 13), Hudba vypnutá jako na iPhonu (blok 34 odložený, kód zůstává), Přidat zvuk a Knihovna zvuků v liště a v menu Clip, záložka Zvuky (náhled, mezerník, dvojklik, přetažení, oblíbené, offline). Vyzkoušet: seznam v [mac.md](mac.md) blok 35.
- [x] Blok 30 písmo a úvodní obrazovky (2026-12-02, `mac-tracks`): jedna typografická škála a váha jako na iPhonu, volba velikosti ovládání při prvním otevření projektu (výchozí Normální), presety titulků i na novém Macu (render titulků ověřený proti iPhonu), desktopový domov s mřížkou projektů, úvod jedním stylem, kritik 3 kola. Viz [mac.md](mac.md) blok 30
- [ ] **MCP pro Clauda v Mac verzi** (původní zadání) (Krystof 2026-11-29, velmi důležité, zatím nestavět): Claude se připojí k běžící appce a ovládá střižnu. Jen Mac (rozhodnuto 2026-11-30). Plán a otázky v [mac.md](mac.md) (2c).
- [ ] Fáze 2b: video v jakékoli stopě = plnohodnotný klip, na iPhonu i Macu; overlay jen text a obrázky (rozhodnuto 2026-11-29, velké, viz mac.md)
- [ ] Fáze 3: vydání v App Store (stejná appka, Mac s vlastním nákupem)
- [x] Blok 07 nákup pro Mac (2026-11-30: kód, paywall, StoreKit testovací soubor, testy). Zbývá Krystof: ověřit u Applu, že Mac nákup v jednom záznamu projde, a založit 3 nákupy v App Store Connect (`mac` 24.99, `mac.upgrade` 14.99, `mac.trial` 0), viz [mac.md](mac.md)

## Nápady od uživatelů (nerozhodnuté)

- [x] LOG záznam (2026-11-29, uživatel, verze 1.4): hotové na `v1.4` (viz Další na řadě).

## Firemní verze (BOMBOCUT pro firmy)

Viz [business/README.md](business/README.md).

## Otevřené otázky

- [x] Cena je od 2026-11-29 9.99 (dřív 149 Kč), v docs i v kódu (náhradní text v `Purchases.swift` a `Purchases.kt`, testovací `Bombocut.storekit`).
- [ ] Time Machine na Mac Studiu nemá zálohovací disk (2026-11-29), `BOMBOCUT/assets/` a `backups/` nejsou zálohované.
