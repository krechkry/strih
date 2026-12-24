# Audio FX (1.6, AUD-00)

Nová sekce efektů na zvuk. Autotune v ní bude jen jeden z nich. Stav 2026-12-24: **efekty jsou hotové v kódu a mají ukázky k poslechu, v appce ještě nejsou.** Krystof 2026-12-24 vybral ze tří Komárů dva ("1 + 3 jsou super. Zachovej oba."), k ostatním efektům, jménu a obrazovce se ještě nevyjádřil. Obrazovka se staví až potom.

- Ukázky a kresba obrazovky: `assets/nahledy/audio-fx-2026-12/` (mimo git, začni souborem `00-vsechny-za-sebou.m4a`)
- Kód: `Bombocut/Engine/AudioFX/`, testy `Tests/AudioFXTests.swift`, zkoušení na Macu bez simulátoru `bench/audiofx/run.sh`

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
| Pod vodou | Underwater | Síla | Bubliny | Tlumené, vlní se, bublá |
| Za zdí | Next door | Síla | | Párty u sousedů |
| Robot | Robot | Síla | Jeden tón | Přesně Robo z Autotune |
| Kazeta | Cassette | Síla | Šum | Kolísá, šumí, občas vypadne |
| 8D | 8D | Síla | Rychlost | Krouží kolem hlavy, jen do sluchátek |
| Větrák | Fan | Síla | Rychlost | Mluvení do větráku |
| Koktání | Stutter | Síla | Délka kousku | Začátky slov se zaseknou, žádné slovo se neztratí a zvuk zůstane v čase |
| Výpadek proudu | Power cut | Jak dlouho to trvá | | Na konci klipu se zvuk zpomalí a zastaví |

Komár a Bzučák jsou v ukázkách pod čísly 01 a 03 (říká se jim tam Komár jedna a Komár tři), 02 se nepoužije. Větrák, Koktání a Výpadek proudu jsou tři nápady navíc. Jména, hlasy ani nahrávky skutečných lidí do appky, textů ani gitu nepatří.

## Obrazovka (návrh, čeká na schválení)

- **Jméno: Audio FX, česky i anglicky.** Efekty už v appce znamenají obraz a Zvukové efekty jsou záložka v Knihovně zvuků, Audio FX se neplete ani s jedním a vejde se pod ikonu. Kdyby chtěl Krystof české jméno, tak Efekty zvuku.
- V liště **jedno tlačítko místo Autotune**, na stejném místě ve zvukové skupině. Svítí, když je něco zapnuté. Pro klip, Stack i zvuk.
- Uvnitř **mřížka dlaždic po třech**, stejná jako u Efektů na obraz: ťuknutí zapne a hned kousek přehraje, další ťuknutí vypne. Víc zapnutých má čísla a tlačítko Pořadí. Nahoře Vše, Hlas, Prostor, Zařízení a srdíčko.
- **Posuvníky jsou rovnou nahoře**, vždycky toho efektu, na který se ťuklo naposledy. Nejsou schované pod Upravit, protože jsou nejvýš dva.
- Každý efekt si pamatuje poslední nastavení (platí i pro efekty na obraz).
- Hlas, Prostor, Zařízení: Hlas = Autotune, Komár, Bzučák, Výška hlasu, Robot, Větrák, Koktání. Prostor = Echo, Reverb, Pod vodou, Za zdí, 8D. Zařízení = Fried, Telefon, Megafon, Kazeta, Výpadek proudu.

## Jak se to zapojí do appky (další krok)

1. `AudioFXItem` (druh, dvě čísla 0 až 1) jako pole `audioFX` na klipu a na zvuku, vedle `speech`. Chybí, když není nic zapnuté. Starší verze pole nezná a přenese ho dál (`Extra`).
2. **Staré projekty:** Autotune zůstává, kde je (`SpeechFX.autotune`), i jeho kód a hotové soubory. Dlaždice ho jen zapíná a vypíná. Je vždycky první v pořadí, protože potřebuje čistý hlas.
3. Zvuk se vyrobí jednou a uloží jako dnes u Řeči (`SpeechCleanup`), náhled i export hrají stejný soubor. Vstup je už vyčištěný a naladěný hlas. Do jména souboru patří i `AudioFX.version`: zvednout, kdykoli má nějaký efekt znít jinak.
4. **Efekty bez dozvuku** se počítají z celého souboru, takže ořez ani rozdělení nepotřebuje nový výpočet a na střihu není slyšet šev. **Echo, Reverb, Za zdí, Megafon s ulicí a Výpadek proudu** (`placed`) se počítají jen z kousku, který klip opravdu hraje, jinak by se do klipu ozvalo slovo, které tam není. Po ořezu se vyrobí znovu. Hlasitost se měří vždycky na celém zdroji, aby všechny kousky rozstříhaného klipu byly stejně nahlas.
5. **Dozvuk za konec klipu:** `render` vrátí klip v původní délce a za ním dozvuk (`body` říká, kde začíná, nejvýš 8 s). Klip se neprodlouží. Dozvuk hraje na vlastní zvukové stopě přes to, co následuje. Klip s dozníváním (fade out) ho nemá. Na konci videa se dozvuk měkce usekne, video kvůli němu delší nebude.
6. **Dlouhé soubory se musí omezit, než to půjde na telefon.** Teď se počítá celý zdroj najednou a na minutu stereo zvuku to vezme až 330 MB paměti. Desetiminutový záběr by telefon neunesl. Počítat jen okolí klipu (třeba 10 s na každou stranu), nebo po kusech.
7. Zrychlený klip: efekt se počítá v čase zdroje, takže se s klipem zrychlí i ozvěna.

## Čísla (Mac Studio, 2026-12-24)

- **Rychlost na minutě stereo zvuku:** nejrychlejší Výpadek proudu 0,03 s, Echo 0,09 s, Fried 0,18 s, Reverb 0,18 až 0,25 s, Komár 0,42 s, Bzučák 0,44 s, nejpomalejší Výška hlasu nahoru 0,64 s. Klip, který z té minuty hraje jen 10 s, vyjde nejvýš asi na 1 s. Na iPhonu neměřeno.
- **Hlasitost** na třech hlasech (minus 13,8, minus 17,2 a minus 10,1 LUFS): výchozí i nejvyšší síla se od originálu liší nejvýš o 0,2 LU. Výjimky: Robot na hlasitém zpěvu o 0,5 LU tišší, Výpadek proudu na nejvyšší sílu o 0,45 LU tišší (konec klipu utichne).
- **Špičky** nikdy nad minus 1 dB. Fried má špičky kolem minus 9 až minus 13 dB, tedy níž než originál.
- Extrémně nahlas zmasterovaný vstup (kolem minus 9 LUFS): 8D a Větrák jsou naplno až o 3,6 LU tišší, protože se nesmí přebudit.
- Komár i Bzučák drží tón kolem 330 až 400 Hz, Komár je od tónu 2 až 9 centů.

## Neověřeno

- Krystof ukázky slyšel 2026-12-24 a vybral Komára a Bzučáka. K ostatním efektům ještě nic neřekl.
- Nic neběželo na iPhonu ani v simulátoru, neznáme rychlost ani paměť v telefonu.
- Android a Mac: kód je čistá matematika (jen Foundation). Komár, Bzučák a Robot si k tomu berou hledání tónů, Vocoder a Robo z Autotune. Mac si soubory vezme, jak jsou. Android je musí přepsat a ověřit proti společným číslům, ta se udělají až po výběru.
