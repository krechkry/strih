# Roadmap a aktuální stav

Poslední aktualizace: 2026-11-29 (plán 1.4 převzatý z claude.ai Projektu). Tady je vždy aktuální stav a otevřené úkoly. Hotové věci jdou do [changelog.md](changelog.md).

## 1.3.3 (větev `main`)

1.3.2 je venku v App Store (2026-11-30). Na `main` jdou teď jen drobné opravy do podverze 1.3.3 (zatím: malé iPhony SE a mini, pády na 4 GB iPhonech), novinky do 1.4. Stav 1.3.3 je v roadmapě na `main`.

## 1.4 (větev `v1.4`)

Velké novinky: Presets bundle (SUBS titulky, TEXT, TRANS přechody, EFF efekty), audio (Autotune, Bombo Library), texty a Stacky.
Podrobné zadání každé položky a technické poznámky: [1.4-backlog.md](1.4-backlog.md). Kódy (CAP-01 a další) odpovídají backlogu.
Plán: Krystof nejdřív otestuje novinky na iPhonu, pak se 1.4 vydá z `main` (1.3.2 už je venku, takže `v1.4` jde sloučit do `main`, až bude 1.4 otestovaná; opravy 1.3.3 z `main` se slučují do `v1.4`).

Hotovo na větvi (CI zelené):
- [x] CAP-01 Export titulků (SRT soubor nebo text)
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
- [ ] AUD-04 Bombo Library: hudba a zvukové efekty CC0 zdarma (otázka: hosting, návrh je veřejné repo `bombo-library` přes GitHub Pages; soubory musí stáhnout Krystof nebo GitHub Action)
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
- [ ] Presety titulků (otázka pro všechny: "Animate by" Row / Word / Character?)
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
- [ ] Android: novinky 1.4 zatím nejsou portované

## Android

Viz [android.md](android.md).

## macOS (větev `mac`)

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
