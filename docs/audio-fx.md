# Audio FX (1.6, AUD-00)

Sekce efektů na zvuk. Autotune je v ní jeden z nich. Stav 2026-12-24: **efekty i obrazovka jsou v appce na `v1.6`, v TestFlightu ještě ne.** Krystof 2026-12-24 vybral ze tří Komárů dva ("1 + 3 jsou super. Zachovej oba.") a pak schválil všechny efekty, jméno i obrazovku ("Ano.").

- Ukázky a kresba obrazovky: `assets/nahledy/audio-fx-2026-12/` (mimo git, začni souborem `00-vsechny-za-sebou.m4a`)
- Zvuk: `Bombocut/Engine/AudioFX/` (čistá matematika), testy `Tests/AudioFXTests.swift`, zkoušení na Macu bez simulátoru `bench/audiofx/run.sh`
- Appka: `Engine/AudioFXSound.swift` (co se pro klip vyrobí a kde to leží), `Model/AudioFXLibrary.swift` (jména, ikony, kategorie, posuvníky), `Editor/AudioFXSheet.swift` (panel a Pořadí), testy `Tests/AudioFXAppTests.swift`

## Efekty

Každý má jeden hlavní posuvník a nejvýš jeden další.

| Efekt | Anglicky | Hlavní posuvník | Druhý posuvník | Co dělá |
|---|---|---|---|---|
| Autotune | Autotune | Vocoder | Robo, tónina | Beze změny, jen dostane dlaždici |
| Komár | Mosquito | Síla | Výška | Tvůj hlas jako komár u ucha: malý, vysoký, nosový, natvrdo na tónech |
| Bzučák | Buzzer | Síla | Výška | Místo hlasivek bzučí syntezátor a tvoje slova ho tvarují |
| Fried | Fried | Síla | Basy | Přebuzené do krajnosti, ale stejně hlasité jako předtím |
| Echo | Echo | Síla | Čas (0,07 až 0,75 s) | Opakování zleva doprava |
| Reverb | Reverb | Síla | Velikost: pokoj, hala, kostel | Dozvuk místnosti |
| Výška hlasu | Pitch | O oktávu dolů až nahoru | Přirozeně | Délka se nemění. Přirozeně: stejný člověk, jen výš nebo níž |
| Telefon | Phone | Síla | | Stará linka |
| Megafon | Megaphone | Síla | Ulice | Trychtýř a ozvěna od domů |
| Pod vodou | Underwater | Síla | | Tlumené a vlní se (bubliny pryč, Krystof 2026-12-25) |
| Za zdí | Next door | Síla | | Párty u sousedů |
| Robot | Robot | Síla | Jeden tón (přepínač) | Přesně Robo z Autotune |
| Kazeta | Cassette | Síla | Šum | Kolísá, šumí, občas vypadne |
| 8D | 8D | Síla | Rychlost | Krouží kolem hlavy, jen do sluchátek |
| Větrák | Fan | Síla | Rychlost | Mluvení do větráku |
| Koktání | Stutter | Síla | Délka kousku | Začátky slov se zaseknou, žádné slovo se neztratí a zvuk zůstane v čase |
| Výpadek proudu | Power cut | Jak dlouho to trvá | Náběh, Ukončení, Obojí | Na konci klipu se zvuk zpomalí a zastaví, na začátku se rozjede ze stání |
| Panning | Panning | Vlevo, střed, vpravo | | Celý zvuk na jednu stranu. Efekty za ním, které dělají jeden zvuk z obou stran, se udělají před ním (`AudioFX.panned`) |

Komár a Bzučák jsou v ukázkách pod čísly 01 a 03 (říká se jim tam Komár jedna a Komár tři), 02 se nepoužije. Větrák, Koktání a Výpadek proudu jsou tři nápady navíc. Jména, hlasy ani nahrávky skutečných lidí do appky, textů ani gitu nepatří.

## Obrazovka

- **Jméno: Audio FX, česky i anglicky.** Efekty už v appce znamenají obraz a Zvukové efekty jsou záložka v Knihovně zvuků.
- V liště **jedno tlačítko místo Autotune**, na stejném místě ve zvukové skupině. Svítí, když je něco zapnuté. Pro klip, Stack, zvuk a video ve vrstvě (tam nově).
- Uvnitř **mřížka dlaždic po třech**: ťuknutí zapne a hned přehraje, další ťuknutí vypne. Zapnuté mají číslo, od dvou je nahoře tlačítko Pořadí. Vše, Hlas, Prostor, Zařízení a srdíčko.
- **Posuvníky jsou nahoře**, vždycky toho efektu, na který se ťuklo naposledy, a zůstanou tam, i když se mřížka posouvá. Karta má stálou výšku, aby dlaždice pod prstem neuskočila. Zvuk se vyrobí znovu, až prst posuvník pustí.
- **Přehrání:** kousek do 20 s od začátku a dokola, delší od místa, kde je čára. Začne, až je zvuk hotový.
- Každý efekt si pamatuje poslední nastavení (platí i pro efekty na obraz).
- Stack nastaví všechny svoje klipy, každému nechá jeho čištění řeči.
- Hlas = Autotune, Komár, Bzučák, Výška hlasu, Robot, Větrák, Koktání. Prostor = Echo, Reverb, Pod vodou, Za zdí, 8D, Panning. Zařízení = Fried, Telefon, Megafon, Kazeta, Výpadek proudu.

## Jak je to zapojené

1. `AudioFXItem` (druh, dvě čísla 0 až 1) je v poli `audioFX` na klipu, zvuku a vrstvě, vedle `speech`. Chybí, když není nic zapnuté. Vrstva má nově i `speech` (jen Autotune). Neznámý efekt z novější verze zůstane na svém místě, nehraje a v panelu není vidět.
2. **Staré projekty:** Autotune zůstává, kde byl (`SpeechFX.autotune`), i jeho kód a jména hotových souborů. Vždycky první v pořadí, potřebuje čistý hlas.
3. Zvuk se vyrobí jednou jako u Řeči (`SpeechCleanup`), náhled i export hrají stejný soubor. Vstup je už vyčištěný a naladěný hlas. Do jména souboru patří i `AudioFX.version`: zvednout, kdykoli má nějaký efekt znít jinak.
4. **Efekty bez dozvuku** se počítají z celého souboru (nad 90 s z minut kolem klipu), takže ořez ani rozdělení nepotřebuje nový výpočet a na střihu není slyšet šev. **Echo, Reverb, Za zdí, Megafon s ulicí a Výpadek proudu** (`placed`) se počítají jen z kousku, který klip opravdu hraje, jinak by se do klipu ozvalo slovo, které tam není. Po ořezu se vyrobí znovu.
5. **Dozvuk za konec klipu** (nejvýš 8 s) hraje na vlastní zvukové stopě přes to, co následuje. Není u klipu s dozníváním a pod přechodem. Na konci videa se usekne, video kvůli němu delší nebude.
6. **Dlouhé soubory** jdou efekty po kouscích (`FXTape`): do 30 s v paměti, delší v dočasném souboru.
7. Zrychlený klip: efekt se počítá v čase zdroje, takže se s klipem zrychlí i ozvěna.
8. Když se klip prodlouží a hned pustí, hraje chvilku bez efektu. Jakmile je zvuk hotový, naskočí i během přehrávání.

## Čísla (Mac Studio, 2026-12-24)

- **Paměť na deseti minutách stereo zvuku:** 25 až 149 MB (Bzučák 149, Reverb jako kostel 117, Robot 113, Komár 96, většina 40 až 95). Předtím jedna minuta brala 333 MB. Výpočet trval 0,5 až 10 s.
- **Rychlost na minutě stereo zvuku:** nejrychlejší Výpadek proudu 0,03 s, Echo 0,09 s, Fried 0,18 s, Reverb 0,18 až 0,25 s, Komár 0,42 s, Bzučák 0,44 s, nejpomalejší Výška hlasu nahoru 0,64 s. Klip, který z té minuty hraje jen 10 s, vyjde nejvýš asi na 1 s. Na iPhonu neměřeno.
- **Hlasitost** na třech hlasech (minus 13,8, minus 17,2 a minus 10,1 LUFS): výchozí i nejvyšší síla se od originálu liší nejvýš o 0,2 LU. Výjimky: Robot na hlasitém zpěvu o 0,5 LU tišší, Výpadek proudu na nejvyšší sílu o 0,45 LU tišší (konec klipu utichne).
- **Špičky** nikdy nad minus 1 dB. Fried má špičky kolem minus 9 až minus 13 dB, tedy níž než originál.
- Extrémně nahlas zmasterovaný vstup (kolem minus 9 LUFS): 8D a Větrák jsou naplno až o 3,6 LU tišší, protože se nesmí přebudit.
- Komár i Bzučák drží tón kolem 330 až 400 Hz, Komár je od tónu 2 až 9 centů.

## Co vyzkoušet na iPhonu

- Klip s řečí, Audio FX, ťukat na efekty: hned hrají, dalším ťuknutím se vypnou. Jak dlouho trvá, než začnou hrát (na Macu do sekundy).
- Komár, Bzučák, Fried a Echo za sebou, přeházet v Pořadí, jedno Zpět vrátí jeden krok.
- Echo a Reverb na klipu před střihem: dozní do dalšího klipu. S dozníváním (Fades) ne.
- Rozdělit klip s efektem, zkrátit ho, zrychlit, zduplikovat, zkopírovat jako překrytí: efekt zůstane a na střihu nelupne.
- Písnička přes dvě minuty a dlouhá nahrávka (deset minut a víc): appka nespadne a telefon se nezasekne.
- Stack, video ve vrstvě (zapnout mu zvuk) a Použít na > Všechny klipy.
- Export musí znít stejně jako náhled.
- Starší projekt s Autotune: zní stejně, v liště svítí Audio FX a uvnitř svítí dlaždice Autotune.
- 8D ve sluchátkách.
- Panning ve sluchátkách, sám a se Za zdí, v obou pořadích. Na reproduktoru iPhonu naležato.
- Výpadek proudu: Náběh, Ukončení, Obojí, i na krátkém klipu.
- Zeptat se Bomba: "echo", "komár", "autotune".

## Neověřeno

- Rychlost, paměť a zahřívání ve skutečném iPhonu. Měřeno jen na Mac Studiu.
- Ťukání prstem. Panel je prohlédnutý na snímcích z appky (česky i anglicky, malý displej, velké písmo) a to, co dlaždice, posuvníky a Pořadí dělají, hlídají testy. Naživo ho ještě nikdo neproklikal: nové simulátory se 2026-12-24 na Mac Studiu zasekávaly při startu.
- Android a Mac: kód je čistá matematika (jen Foundation). Komár, Bzučák a Robot si k tomu berou hledání tónů, Vocoder a Robo z Autotune. Mac si soubory vezme, jak jsou. Android je musí přepsat, co přesně je v [android.md](android.md).
