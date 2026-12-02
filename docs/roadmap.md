# Roadmap a aktuální stav

Poslední aktualizace: 2026-12-02 (větev `claude/ios-15-08-helper-obrazovka` z `v1.5`, Helper blok 08). Tady je vždy aktuální stav a otevřené úkoly. Hotové věci jdou do [changelog.md](changelog.md).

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

Čeká na Krystofa:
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

## 1.5 (větev `v1.5`)

Založená 2026-11-30 z `v1.4`. První velká věc: Helper. Plán a stav bloků: [helper.md](helper.md).

- [x] Helper 01: kulička, ztlumení, kotvy, průvodce krok po kroku, `?` vpravo nahoře, 10 průvodců s hledáním (2026-11-30)
- [x] Helper 02: znalostní báze generovaná z kódu a textů (123 položek), hledání s "Ukaž mi", kontrola báze a kotev v CI (2026-11-30)
- [x] Helper 03: otázky vlastními slovy přes Apple Foundation Models (iPhone 15 Pro a novější), česky připravené odpovědi (Apple Intelligence češtinu neumí) (2026-11-30)
- [x] Helper 04: hlas, poslouchá (offline rozpoznání řeči, mikrofon v poli) i mluví (hlasy systému, dá se vypnout) (2026-11-30)
- [x] Helper 05: průvodce učí a nerozbije se (feedback z TestFlightu 2611302157): bez "Další" u kroků s akcí, radostný poskok a sám dál, ťuká se jen na ukázanou věc, nový projekt přes Fotky i Soubory, zvýraznění klipů, rady podle obrazovky, karta nad klávesnicí (2026-12-01)
- [x] Helper 06: prohlídka domovské obrazovky sama při prvním spuštění (a jednou po updatu), jde přeskočit; Helper sám otevře Nastavení, Úložiště, Export a panel Efekty, "Vezmi mě tam"; průvodci Nastavení a Uvolnit místo (2026-12-01)
- [x] Helper 07: kulička naznačí gesto: posun jezdí jako prst, pinch se rozdělí na dvě půlky, ťuknutí a podržení zamáčkne; Snížit pohyb jen značka (2026-12-01)
- [x] Helper 08: průvodce drží obrazovku (feedback z TestFlightu 2612012302): kroky s akcí bez "Další", tvrdé zamčení mimo ukázanou věc, krok jen na své obrazovce (jinak pauza a "Vezmi mě zpátky"), bublina z kuličky s ocáskem a limetkovým obrysem, úvod jako vedená prohlídka Úložiště a Nastavení, širší prohlídky (Střih a trimování, Rychlost a čas, Titulky a text, Zvuk a hudba, Vzhled, Export a sdílení). Ve větvi `claude/ios-15-08-helper-obrazovka`, do `v1.5` až po Krystofově ano (2026-12-02)
- [ ] Helper 09: doladění (kotvy v panelech, popisy panelů v bázi) a Android

Čeká na Krystofa:
- [ ] Otestovat Helper 01 až 04 na iPhonu: TestFlight build 2611302157 (2026-11-30, v TestFlightu vedený jako 1.4, protože `v1.5` ještě nezvedla číslo verze). Seznamy "Na iPhonu vyzkoušet" v [helper.md](helper.md)

Průběžně:
- [ ] Do `v1.5` slučovat `v1.4` (a opravy z `main`)

## Android

Viz [android.md](android.md).

## macOS

- [ ] Zpětná vazba od uživatele (2026-11-29): appka na MacBooku. Nejrychlejší cesta: iPhone/iPad appka na Macu s Apple čipem ("Designed for iPad"). Krystof v App Store Connect (Pricing and Availability) zkontroluje, že je dostupnost na Macu zapnutá. Pak vyzkoušet na Macu: import z Fotek a Souborů, export, klávesové zkratky, velikost okna. Vlastní Mac verze zatím ne.

## Nápady od uživatelů (nerozhodnuté)

- [x] LOG záznam (2026-11-29, uživatel, verze 1.4): hotové na `v1.4` (viz Další na řadě).

## Firemní verze (BOMBOCUT pro firmy)

Viz [business/README.md](business/README.md).

## Otevřené otázky

- [x] Cena je od 2026-11-29 9.99 (dřív 149 Kč), v docs i v kódu (náhradní text v `Purchases.swift` a `Purchases.kt`, testovací `Bombocut.storekit`).
- [ ] Time Machine na Mac Studiu nemá zálohovací disk (2026-11-29), `BOMBOCUT/assets/` a `backups/` nejsou zálohované.
