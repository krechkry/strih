# Stabilizace: průzkum a zadání

Průzkum 2026-12-23 (Krystof: "lepší stabilizaci, která funguje stejně dobře jako DaVinci", do všech platforem, na Macu navíc gyro). Krystof schválil 2026-12-23, patří až do 1.6. Motor z obrazu je hotový na `v1.6` (iOS / 1.6 / 01, část [Motor A](#motor-a-jak-funguje-ios--16--01-2026-12-23-na-v16)), na iPhonu ho zatím nikdo nezkoušel. Test gyra dělá Mac / 2.0 / 04.

## Proč byla stabilizace do 1.5.2 slabá (přečteno z kódu)
Měření `Analyzer.cameraPath` a `CameraMotion`, vyhlazení `Stabilization.curve` (`Model/Motion.swift`), kreslení `FrameCompositor.placement`.
1. Opravuje jen posun, natočení a zoom. Neumí perspektivu ani rolling shutter (obraz se vlní jako želé).
2. Měří na obrazu 480 bodů a nejvýš 30krát za sekundu. U 60 fps se každý druhý snímek jen dopočítá.
3. Vyhlazení je obyčejné zprůměrování (Gauss). Obraz pluje, místo aby stál nebo jel rovně. Když otřes přesáhne povolený zoom, oprava zeslábne a otřes se vrátí zrovna v nejhorším místě.
4. Pohyb se sčítá snímek po snímku, takže se sčítá i chyba. Režim Zamknout proto časem ujíždí.
5. Jeden stálý zoom na celý klip podle nejhoršího okamžiku.
Dobré a zůstává: pohyblivé věci v záběru se do pohybu kamery nepočítají (RANSAC), střihy uvnitř Stacku, stabilizace na objekt.

## Jak to dělají ostatní
| Program | Režimy | Co si vzít |
|---|---|---|
| DaVinci Resolve | Perspective (posun, natočení, zoom, perspektiva), Similarity (posun, natočení, zoom, když Perspective kazí obraz), Translation (jen posun), Camera Lock (stativ). Zoom, Cropping Ratio (jak moc se smí ořezávat, tím i jak silně se stabilizuje), Smooth, Strength | tyhle režimy a posuvníky |
| Final Cut Pro | Automatic, InertiaCam (záběry s jízdou a zoomem, stativ se nabídne, jen když dává smysl), SmoothCam (zvlášť posun, natočení, měřítko). Rolling shutter zvlášť | automatika, která režim vybere sama |
| Premiere Warp Stabilizer | Position, + Scale a Rotation, Perspective, Subspace Warp (ohýbá různé části obrazu zvlášť), Rolling Shutter Ripple | Subspace Warp NE, dělá gumový obraz. Oprava rolling shutteru ano |
| Gyroflow | pohyb z gyroskopu kamery, objektiv, rolling shutter po řádcích, vyrovnaný horizont, plynulý ořez. Od 1.7.0 umí i měřit z obrazu | základ pro Mac |

Názory na DaVinci proti gyru (diskuse DPReview, jen úryvky z hledání): DaVinci je z obrazu překvapivě dobrý, gyro výrazně lepší na chůzi a složitější pohyby. Srovnávací články jsou většinou reklamní, brát s rezervou.

## Motor A: jak funguje (iOS / 1.6 / 01, 2026-12-23, na `v1.6`)

**Měření** (`Engine/SteadyTracker.swift`, `SteadyReader.swift`): každý snímek, obraz 960 bodů, LOG se před měřením roztáhne na plný kontrast. Body se hledají podle vzoru z klíčového snímku, takže se chyba nesčítá snímek po snímku. Pohyb s perspektivou se počítá z toho, kam se posunuly od minulého snímku (od 2026-12-25, viz [níž](#co-ukázal-první-build-na-iphonu-2026-12-25)). Počítá se dvakrát: přísně (lidé a věci, které se hýbou jinak než pozadí, vypadnou) a pro celý obraz stejně. Pro každý záběr se vezme ten, po kterém je obraz klidnější ve všech místech. Rolling shutter (jak dlouho čip čte snímek) se pozná z toho, jak se obraz zkosí, když kamera změní rychlost. Zkosení jsou dvě a každé samo dá odpověď: platí, jen když se shodnou. Když ne, nic se nerovná a vlnění jde zapnout ručně. Snímky, které jsou v záběru dvakrát (24 v 30, dlouhá závěrka u 60 fps), pozná a rychlost počítá jen ze skutečných.

**Dráha** (`Model/SteadyCurve.swift`, `SteadyPath.swift`): představa je tuhá napnutá struna v tunelu. Tunel je v každém okamžiku tak široký, kolik oprava smí, aby nebyl vidět okraj. Struna v něm drží co nejrovněji a ohne se, jen když musí, proto oprava uprostřed otřesu nezeslábne. Tvar obrazu (zoom, zkosení, náklon) se uklidňuje zvlášť a předem, aby se obraz neohýbal jen kvůli místu.

**Zoom:** stálý je jeden pro celý změřený kus klipu. Neřídí se dnešním ořezem klipu, jinak by po rozdělení měla každá půlka jiný zoom a na střihu by to skočilo. Po zkrácení klipu proto pomůže Analyzovat znovu. Plynulý se mění pomalu a nikdy není menší, než kolik snímek potřebuje.

**Automaticky** vybere Stativ, když kamera stála a jen se chvěla, Bez perspektivy, když se obraz měřil špatně, jinak Perspektivu.

**Kreslení** (`Engine/SteadyRenderer.swift`): jeden průchod na grafickém čipu, stejný v náhledu, exportu, u vrstev, Stacků i masek. Oprava patří přesně tomu snímku, který je na obrazovce (testy na 23.976, 30 a 59.94 fps, s ořezem i rychlostí).

**V projektu:** naměřený pohyb se ukládá celý, takže změna režimu nebo posuvníku nepotřebuje novou analýzu (10 minut při 60 fps má asi 2 MB). Vedle něj zůstává i stará dráha: 1.5.2 a Android otevřou projekt z 1.6 a stabilizují ho postaru. Starý záznam se kreslí starým kódem beze změny, dokud člověk nedá Analyzovat znovu.

**Rychlost a paměť (Mac Studio, na iPhonu neměřeno):** 4K 10 bitů i s dekódováním 5 až 9 ms na snímek (dřív 9 až 15). Paměť při analýze 4K do 100 MB. Dráha pro klip 15 s za 0,05 s, pro 10 minut při 60 fps za 1,5 až 4 s a 140 MB.

### Čísla
Změřeno z hotového obrazu nezávislým měřením, body z výšky 1080. Otřes = kolik se obraz chvěje kolem klidné dráhy, škubání = náhlé změny rychlosti. Dřívější má svoje výchozí nastavení (zoom do 15 %), nová taky (do 25 %, bere jen kolik potřebuje).

| Záběr | Otřes originál / dřív / teď | Škubání originál / dřív / teď | Zoom dřív / teď |
|---|---|---|---|
| tele z ruky, stojí | 20.4 / 7.0 / 2.3 | 7.9 / 5.5 / 1.2 | 15 / 25 % |
| široký, chůze | 14.6 / 4.2 / 3.8 | 0.7 / 0.8 / 0.4 | 13 / 17 % |
| široký, dílna | 6.3 / 2.3 / 1.5 | 1.4 / 0.6 / 0.25 | 15 / 21 % |
| tele, chůze | 41.0 / 24.7 / 7.2 | 2.2 / 1.8 / 0.6 | 15 / 25 % |
| tele, silný otřes | 44.8 / 28.5 / 13.9 | 9.5 / 12.1 / 2.0 | 15 / 25 % |
| tele, chůze, nejtěžší | 55.9 / 46.0 / 38.6 | 3.7 / 3.3 / 3.6 | 15 / 25 % |

- Část zlepšení dělá větší výchozí zoom. Při stejných 15 % zbude na lehčích záběrech asi polovina otřesu proti dřívějšku, na nejtěžších zhruba stejně, ale bez cukání.

**Větší vzorek (2026-12-23 večer, 74 záběrů z FX30: 58 ručním širokáčem 9 mm, 16 delším sklem).** Prostřední hodnoty, body z výšky 1080, originál / dřív / teď:

| | Otřes | Škubání | Zoom dřív / teď | Teď je lepší než dřív |
|---|---|---|---|---|
| všechny, z hotového obrazu | 6.3 / 2.1 / 1.7 | 1.3 / 1.1 / 0.3 | 8 / 10 % | otřes 58 ze 74, škubání 71 ze 74 |
| široké | 5.5 / 1.9 / 1.5 | 1.0 / 0.8 / 0.3 | 7 / 8 % | otřes 45 z 58, škubání 55 z 58 |
| delší sklo | 36.3 / 11.6 / 9.1 | 3.5 / 3.3 / 1.1 | 15 / 25 % | otřes 13 z 16, škubání 16 z 16 |
| vzdálené věci podle gyra | 5.6 / 3.2 / 2.7 | neporovnáváme | | otřes 67 ze 74 |

- **Největší zisk je cukání, ne celkový otřes.** Na lehčích záběrech už dřívější stabilizace otřes zmenšila dost, jen přitom škubala.
- **Na 16 ze 74 záběrů zbylo otřesu o něco víc než dřív.** Většinou je to chůze se širokáčem: nová drží vzdálené věci, dřívější průměrovala blízké i vzdálené. Obojí naráz jedna oprava na snímek neumí. Na 3 záběrech je o něco víc škubání (dva jsou skoro nehybné a jde o zlomky bodu).
- **Měření pohybu proti gyru:** rozdíl je typicky 2 body na snímek (desetina záběrů pod 0.6, desetina nad 4.8), u klipů v Active 0.8. Je v tom i posun blízkých věcí, o kterém gyro neví, takže to není čistá chyba motoru. Dřív tu stálo 0.3 až 1.5, to platilo pro menší a lehčí vzorek a po jednotlivých složkách pohybu.
- **Doba čtení čipu:** motor ji od 2026-12-25 pozná na 73 ze 75 záběrů a ani jednou špatně (v prvním buildu na 51, jednou špatně), vychází asi o 14 % kratší než podle gyra (opravdu je 14 až 16 ms). Když ji nepozná, nechá obraz být a jde zapnout ručně.
- (Tabulky výš jsou z prvního buildu. Novější čísla jsou v další části.)
- S DaVinci zatím nikdo neporovnal.

### Co ukázal první build na iPhonu (2026-12-25)
Krystof natočil sestřih z ruky při chůzi (iPhone na výšku, Blackmagic Camera, bez vnitřní stabilizace) a napsal, že obraz strašně vlní a appka tvrdí, že žádné vlnění není.

- **To, co viděl, nebylo řádkové čtení, ale moje měření.** Klíčový snímek byl starý i několik vteřin. Při chůzi se mezitím všechno mimo jednu rovinu posune, body na stromech tak vypadaly jako pohybující se věci a pohyb se počítal jen z cesty. Stromy se pak proti cestě houpaly. Důkaz: řádkové čtení 0 až 14 ms na obrazu nezmění nic měřitelného, kdežto jiné měření ano.
- **Řádkové čtení tam přitom je,** jen ho měření přehlédlo. Při chůzi kolem věcí se obraz pomalu naklání sám, mnohem víc než od čtení snímače. Teď se hledá jen v rychlé části naklánění (rychlejší než zhruba 0,07 s) a musí se na něm shodnout obě nezávislá zkosení.
- Změřeno na čtyřech originálech (iPhone 16 Pro, 4K, bez vnitřní stabilizace), stejné hodnoty vyjdou i z exportu zmenšeného na 720p a na už stabilizovaném videu se nenajde nic:

| Objektiv | Čtení na výšku obrazu | Největší naklonění v záběru |
|---|---|---|
| 13 mm | 5,6 ms | 0,6 stupně |
| 48 mm, cesta v lese | 8,5 ms | 0,2 stupně |
| 48 mm, druhý záběr | 3,1 ms | 0,7 stupně |
| 120 mm | 9,5 ms | 0,2 stupně |

- Dlouhé ohnisko tedy strop (60 ms) ani práh nezlobí. Naklonění je malé, vidět je hlavně při švenku. Houpání, které Krystof viděl, dělala chyba měření popsaná výš.
- V druhé půlce cesty kamera rychle švenkuje do strany a zpátky. To je záměrný pohyb, stabilizace ho nechá.

| Cesta v lese, originál 4K, prvních 5 s, Hladkost 50 | První build | Teď |
|---|---|---|
| zbylý otřes, průměr přes celý obraz | 2.6 | 2.2 |
| zbylý otřes v nejhorším místě (větve vlevo nahoře) | 4.9 | 3.7 |
| škubání | 0.38 | 0.28 |
| vlnění poznané na záběrech | 2 ze 4 | 4 ze 4 |

| 74 záběrů z FX30, prostřední hodnoty, Hladkost 50 | První build | Teď |
|---|---|---|
| rychlé vlnění uvnitř obrazu | 0.29 | 0.21 (lepší na většině záběrů, u samotného nového měření 61 ze 74) |
| škubání | 0.29 | 0.23 |
| otřes | 1.70 | 1.57 |
| doba čtení čipu poznaná správně / špatně (75 záběrů) | 51 / 1 | 73 / 0 |

- Falešné nálezy: na 2400 umělých záběrech bez vlnění si ho pravidlo vymyslelo jednou. Mírnější varianta v 1 ze 100, proto není.
- **Výchozí Hladkost je 15** (Krystof: 50 je "hrozně moc, spíš bych to viděl tak na 15"). Co to dělá, prostřední hodnoty ze 74 záběrů:

| | Originál | Dřív (1.5.2) | Hladkost 15 | Hladkost 30 | Hladkost 50 |
|---|---|---|---|---|---|
| otřes | 6.4 | 2.1 | 3.0 | 2.3 | 1.6 |
| škubání | 1.3 | 1.1 | 0.25 | 0.25 | 0.23 |
| zoom | | 8 % | 5 % | 6 % | 10 % |

- S 15 je zoom poloviční a kamera se hýbe volněji, ale zbude dvakrát víc otřesu než s 50 a na 55 ze 74 záběrů i víc než s 1.5.2. Nejvíc je to znát při chůzi: na Krystofově první cestě 8.0 místo 1.8, a zoom tam stejně zůstane na 25 %. Cuká pořád mnohem míň než 1.5.2.
- **Na objekt nedržel nikdy, ani v 1.5.** Dráha objektu se vyhlazovala přes 0,8 s, takže otřes ruky nesledoval, a zoom šel kolem středu obrazu a objekt odsouval. Na záběru s rybníkem: v originálu se keřík houpal o 110 bodů (z 1920), dřív o 90, teď o 10. Zoom 65 %. Oprava patří přesně tomu snímku, který je na obrazovce, takže objekt stojí i u 24 snímků v exportu 30, u 60 fps a ve zpomalení (testy). Zbylých 10 je nepřesnost sledování (rychlá metoda), pomoct má nové sledování z iOS 1.6 06.

### Menší výchozí zoom (2026-12-26)
Krystof: "U většiny klipů je to hrozně moc a stabilizace je dostatečná i na 5-10%." Výchozí Max zoom je **10 %** (byl 25). Posuvník jde dál do 50 % a vždycky se vezme jen tolik, kolik záběr potřebuje. Uložené klipy mají dál svoje číslo.

74 záběrů z FX30, Hladkost 15, body z výšky 1080 (měřeno pohybem, který změřil motor, ne z hotového obrazu). Nejhorší půlvteřina = nejvíc škubání v kterékoli půlvteřině klipu:

| Max zoom | Originál | 5 % | 8 % | 10 % | 15 % | 25 % |
|---|---|---|---|---|---|---|
| otřes, prostřední záběr | 6.0 | 3.1 | 3.0 | 3.0 | 3.0 | 3.0 |
| otřes, těžké záběry (horní desetina) | 24.8 | 19.9 | 16.9 | 15.9 | 13.2 | 11.6 |
| škubání, prostřední | 1.10 | 0.06 | 0.05 | 0.05 | 0.05 | 0.05 |
| škubání, těžké | 3.6 | 1.1 | 0.8 | 0.5 | 0.3 | 0.3 |
| nejhorší půlvteřina, těžké | 9.9 | 3.8 | 2.7 | 1.8 | 0.9 | 0.8 |
| záběrů, které narazí na strop | | 37 | 24 | 20 | 13 | 7 |

Čtyři originály z iPhonu, škubání stejným měřením:

| Záběr | Originál | 5 % | 8 % | 10 % | 25 % |
|---|---|---|---|---|---|
| 48 mm, cesta v lese | 6.4 | 1.1 | 0.8 | 0.8 | 0.6 |
| 13 mm | 6.8 | 1.9 | 1.5 | 1.3 | 0.9 |
| 48 mm, druhý záběr | 11.0 | 6.7 | 5.8 | 5.1 | 3.0 |
| 120 mm | 12.7 | 2.0 | 1.2 | 1.1 | 0.7 |

- **Proč 10 a ne 8:** na širokáči je to stejné, ale na delším skle je s 8 % o sedminu víc otřesu (11.3 proti 9.8) a klipy z iPhonu škubou o 9 až 16 % víc.
- **Cukání menší strop nevrátil.** Ani jeden ze 78 klipů neškube víc než originál, ani v nejhorší půlvteřině. Přeměřeno u klipů z iPhonu i z hotového obrazu: škubání s 10 % je na dvou ze čtyř menší než s 25 %, na dvou větší, a všude menší než v originálu.
- **Cena:** těžké záběry (dlouhé sklo při chůzi, prudké švenky) mají asi o třetinu víc otřesu než s 25 %. Tam pomůže posuvník.
- **Na objekt strop nemá a zůstává.** Zoom je tam přesně tak velký, aby objekt stál a nebylo vidět okraj. Rybník potřebuje 65 %, protože se objekt v záběru posune o dvě pětiny šířky. S 10 % se vejde devět setin, takže by se objekt víc než ze tří čtvrtin hýbal dál.
- Gyro, Stack a vrstvy jedou podle stejné výchozí hodnoty (`SteadySettings.maxZoom`).
- **Panel bez vět:** oranžové upozornění a vysvětlivky pod režimy jsou pryč, kolik se opravdu přibližuje, ukazuje malé číslo u posuvníku. Věta zůstala jen tam, kde něco nejde.

### Korekce blikání (2026-12-26)
Po stabilizaci bliká ostrost: ruka některé snímky rozmaže a jiné ne, v originálu to schová otřes. Přepínač Korekce blikání (Flicker correction, výchozí vypnuto) to srovná. Skok ostrosti mezi sousedními snímky, měřeno v hotovém exportu z appky:

| Záběr z iPhonu | Export | Bez | S vyrovnáním |
|---|---|---|---|
| silnice | 4K | 26.7 % | 11.1 % |
| silnice | 1080p | 22.0 % | 8.2 % |
| voda, dlouhé sklo | 4K | 73.3 % | 27.1 % |
| voda, dlouhé sklo | 1080p | 66.1 % | 22.4 % |

- **Jak:** `Model/SteadyEven.swift` (`EvenPlan`) rozhodne bez obrazů, který snímek si půjčuje od kterého, jak se mezi nimi obraz pohnul, kde se začíná znovu a o kolik se který zjemní. `Engine/SteadyEvener.swift` to udělá s obrazy na grafice, `Engine/EvenFrames.swift` to zapojí do střihu, exportu části a zastaveného náhledu.
- **Kolik ostrosti má každý snímek,** se zapíše při analýze (`StabMotion.sharp`, dva bajty na snímek). Zapnuto je `Stabilization.evenSharp`. Starší verze obojí přejdou.
- **Půjčení:** z minulého hotového snímku, srovnaného podle změřeného pohybu a po kouscích doladěného. Jen tam, kde sedí tón i hrubší kresba a kde ho má minulý snímek víc. Kde pohyb nešel změřit, nepůjčuje se nic (může tam být nepoznaný střih).
- **Pevné začátky stojí málo:** silnice 9.0 % proti 8.8 % bez nich, voda 22.2 proti 22.1 %.
- **Čas na Macu Studiu (simulátor, bez kódování videa):** snímek 4K exportu 8.0 bez a 11.5 ms s vyrovnáním, náhled 1080p 5.2 a 8.8 ms. Samotná grafika 1.5 ms ve 4K, paměť 47 MB ve 4K a 22 MB v 1080p, v náhledu k tomu pár posledních snímků po 8 MB. **Na iPhonu neměřeno.**
- **Kde nepomůže:** prudký švenk (rozmazané jsou všechny snímky), nový kraj obrazu a první snímky po střihu. Voda bliká dál jasem (přepálené odlesky, 4.7 %).
- Záběry s průhledností (ProRes 4444, HEVC s alfou) se nevyrovnávají. Záběry nad 4K se počítají ve velikosti 4K.
- LOG a HDR mají stejný postup s přísnější tónovou maskou, vyzkoušené jen na umělých záběrech.
- Testy: `EvenSharpTests`.

### Okraje (2026-12-25, po druhém buildu)
Stabilizovaný klip je vždycky čistý obdélník, ať je zmenšený, posunutý, otočený nebo ve 3D: `SteadyRenderer.render` (kreslí větší rám a pak ořízne, za krajem záběru průhledno), `SteadyWarp.fillsPicture` (přesná kontrola každého snímku na konci `StabMotion.steady`) a u Na objekt `placement(...).held` (objekt se drží uvnitř vlastního rámu klipu). Hlídá to `Tests/SteadyEdgesTests.swift` přes celou appku: klip, všechny režimy, vrstva, Stack, Na objekt, 3D, náhled i export.

### Kde je to slabé
- Na objekt: když se vybere uprostřed snímku, může být v místě výběru drobný skok o jeden snímek otřesu (sledování dopředu začíná až dalším snímkem).
- Chůze s dlouhým sklem: otřes je větší než místo, které dá zoom. Pomůže větší Max zoom (jde do 50 %).
- Široký záběr při chůzi: blízké a vzdálené věci se hýbou různě, kousek plavání zůstane. Od 2026-12-25 je menší a rozložené po celém obraze.
- Prudké švenky uprostřed chůze: tam se obraz pořád pohne víc, než zoom dovolí.
- Hodně přiblížený záběr s velkým pohybem (tři klipy ze 74): pohyb je mnohem větší než povolený zoom, otřes nezmenší dřívější ani nová, nová jen cuká asi o polovinu míň.
- Snímky rozmazané prudkým trhnutím: obraz se srovná, rozmazání zůstane.
- Detail jen se svislými pruhy nebo prázdná stěna: není podle čeho měřit.
- Stativ u kamery, která se opravdu posouvala: obraz se může viditelně naklonit. Automaticky ho v takovém záběru nevybere.
- Stack se měří 30krát (nebo 60krát) za sekundu a vlnění se u něj nerovná. Export v jiné frekvenci opravu dopočítá mezi snímky.
- Pozpátku stabilizaci pořád zahodí, je potřeba nová analýza (jako dřív).

### Patenty (hledání podle textů nároků, není to právní rada, před vydáním ověřit)
- **US 8,531,535** (Google, "L1 optimal camera paths", do 2031): nároky chtějí vážený součet první, druhé i třetí derivace dráhy a omezení ořezem. Náš postup nemá třetí derivaci, absolutní hodnoty ani lineární program. Je to kvadratická úloha (struna) se dvěma členy.
- **US 8,860,825 a US 9,635,261** (Google, do 2033): směs homografií pro skupiny řádků. My máme jeden pohyb na snímek a jednu dobu čtení pro celý klip.
- **US 9,554,043 a EP 2805482** (dynamický ořez, do 2032): zkouší postupně menší ořezy a vybírá podle plynulosti dráhy. My žádné velikosti nezkoušíme: plynulý zoom je jen klidná čára nad tím, kolik snímky potřebují. **Zoom proto nikdy nevybírat zkoušením několika ořezů podle toho, jak hladká dráha vyjde.**
- **US 8,872,928** (Adobe, subspace warp, do 2033): obraz neohýbáme po částech.

### Měřicí nástroj
`bench/stabilization/build.sh` sestaví `stabbench` (jen Mac, není v appce): `synth` umělé záběry se známým otřesem, `clip` skutečný klip (s `--truth` proti gyru, s `--far` kolik se chvějí vzdálené věci podle gyra, s `--blind` z hotového obrazu), `video` srovnání vedle sebe. Záběry ani čísla z klientských klipů do gitu nepatří.

### Pro Android
`shared/parity/stabilizer.json` (píše `ParityFixtures.testWriteStabilizer`): matematika, uložený záznam, řešení dráhy, všechny režimy, kreslení jednotlivých bodů a měření na umělém obrazu. Matematika je schválně v obyčejných číslech bez knihoven Applu, aby šla přepsat řádek po řádku. `android/` zatím beze změny: projekt z 1.6 otevře a stabilizuje postaru. Nová pole od 2026-12-25: `motion.guess` (odhad čtení čipu pro ruční zapnutí, `[0, 0]` = není co rovnat) a `tracking.hold` (objekt opravdu stojí: jak dlouho trvá snímek záběru, u Stacku kde jsou střihy, viz `TrackCurve.held` a `FrameCompositor.following`). Android je nese s sebou a objekt drží postaru.

## Zadání A: nový motor z obrazu (iPhone, Mac, Android), hotové pro iPhone
- **Měření:** všechny snímky, větší obraz (vyzkoušet 960 bodů), body sledované přes víc snímků, ne jen mezi dvěma sousedy (Zamknout pak neujíždí). LOG před měřením zkontrastnit. Perspektiva (homografie) a odhad rolling shutteru po řádcích.
- **Dráha:** hledá se klidná dráha kamery, která se po celou dobu vejde do povoleného zoomu: kamera stojí, jede rovně, nebo se plynule rozjede a zastaví. Žádné zeslabení opravy uprostřed otřesu. Záměrná jízda, orbit a panning zůstanou. Pozor na patenty Googlu na výpočet "L1 optimal camera paths" (US 8,531,535 a příbuzné): použít jiný postup a před vydáním to prověřit.
- **Režimy:** Automaticky (výchozí, vybere podle naměřeného pohybu a nejmenšího zkreslení), Perspektiva, Posun + natočení + zoom, Jen posun, Stativ, Na objekt (už máme).
- **Posuvníky:** Síla, Hladkost, Max zoom. Zoom stálý nebo plynulý. Přepínač Opravit vlnění (rolling shutter).
- Staré projekty vypadají pořád stejně, dokud je člověk nepřeměří. Stejná matematika na všech platformách, parity fixtures.
- Kreslení: perspektiva a řádky přes Metal, stejně v náhledu i exportu, sedět musí i masky, tracking a vrstvy (`CutMasks`, `OverlayRenderer`).

## Zadání B: gyro na Macu
- Ověřeno: zkušební záběry ze Sony FX30 mají v sobě gyro asi 2000krát za sekundu, akcelerometr, pohyb stabilizovaného snímače (IBIS), zkreslení objektivu a dobu čtení snímku. Pro ně není potřeba žádný další soubor ani kalibrace.
- **Musí být stabilizace čipu (IBIS) vypnutá? Ne.** Změřeno 2026-12-23 na 28 záběrech z FX30 (Mac / 2.0 / 04): kamera pohyb čipu zapisuje, po jeho odečtení zbude na dlouhém konci 3 až 9 % otřesu, s vypnutou stabilizací 10 %.
- **Překáží objektiv.** Sony 18-105 G v režimu Standard stabilizuje sám a jeho pohyb v souboru chybí, gyro tam nepomůže nebo škodí (zbude 49 až 224 % otřesu). V režimu Active i s vypnutou stabilizací to funguje. Appka takový klip pozná ze souboru a má u něj použít motor z obrazu. Rada pro natáčení: s tímhle objektivem Active nebo vypnuto. Vypnutý režim je změřený jen na jednom klipu, stejná chůze ve všech třech režimech zatím ne.
- **Rozhodnuto 2026-12-23 (Krystof): vlastní výpočet ve Swiftu, Gyroflow se nepřibaluje.** Pro Sony v testu funguje a appku nezvětší. S Gyroflow zatím přímo porovnaný není, porovnání na stejných záběrech dělá Mac / 2.0 / 04. Kdyby Gyroflow vyšel znatelně lépe, rozhodnutí se znovu otevře. Jiné kamery (GoPro, DJI, Insta360) zatím ne.
- **Appka gyro doporučí, jen když dává smysl (Krystof 2026-12-23).** Z klipu pozná režim SteadyShot a jestli stabilizoval objektiv, řekne to jednou větou a jinak nabídne motor z obrazu. Zapnutý SteadyShot sám nevadí, vadí objektiv, který svůj pohyb nezapsal. Pravidlo a další test na ručním širokáči 9 mm (Standard i Active) dělá Mac / 2.0 / 04.
- Použít jen výpočet (matice po řádcích), kreslit naším Metalem. Vše offline, profily objektivů přibalené.
- V appce: když klip gyro má, Automaticky ho použije samo a panel ukáže štítek Gyro. Navíc Vyrovnat horizont. Když ho nemá (běžné video z iPhonu, Nikon, Panasonic, Fujifilm), jede motor A.
- Stabilizace neodstraní rozmazání z otřesu, to je v obraze napořád.

### Na iPhonu (iOS 1.6 08, 2026-12-26)
- Stejná volba jako na Macu: Podle čeho (Automaticky / Gyro / Obraz), štítek (věta proč jen když gyro použít nejde, od 2026-12-26) a Ohnisko, když ho objektiv nezapsal. Panel je `GyroPart` v `Bombocut/Editor/GyroEdits.swift`, přepínání `EditorModel.setSteadyBy` a `setSteadyLens`, čtení po analýze `SteadyBy.lined`.
- Do projektu přibyla dvě nepovinná pole, `Stabilization.gyro` a `StabMotion.within`. Klip bez gyra je nemá a uloží se stejně jako dřív.
- Hlídá to `Tests/GyroPanelTests.swift` přes celý editor (měření, volba před ním i po něm, Zpět, Zrušit, posuvník držený při čtení, ohnisko, kopie, půlka, vrstva, uložení, starší projekt, Stack, export) a `Tests/GyroSteadyTests.swift` (samotný výpočet).
- **Neměřené na telefonu:** čas, paměť a zahřátí. Na Mac Studiu 15 s záběru 0,1 s a 7 MB, 10 minut 3,6 s a 115 MB, 30 minut 11 s a 335 MB.
- Gyro přežije jen v původním souboru. Import ze Souborů i z Fotek ho kopíruje celý, video protažené jinou appkou (export, zmenšení) ho už nemá.

## Jak se pozná, že je to dobré
- Gyro v záběrech je přesný záznam skutečného pohybu kamery. Motor A se na nich dá změřit číslem, bez dívání: jak přesně trefil pohyb a kolik otřesu zbylo.
- Sada záběrů: chůze, ruka na místě, jízda, orbit, panning, detail s mělkou ostrostí, lidé přes půl obrazu, tma, LOG, 24 / 30 / 60 fps, iPhone.
- Srovnání vedle sebe: originál, dnešní, nová, DaVinci. Poslední slovo má Krystof.
- Záběry a snímky z nich nikdy do gitu.

## Pořadí
1. Měřicí sada a nový motor A ve sdíleném Swift kódu, první srovnání vedle sebe. Hotovo 2026-12-23.
2. Panel s režimy na iPhonu (hotovo 2026-12-23) a na Macu.
3. Gyro na Macu (Mac / 2.0 / 18) a na iPhonu (iOS 1.6 08, hotovo 2026-12-26).
4. Android podle stejných fixtures (`shared/parity/stabilizer.json` je připravený).

## Zdroje
- DaVinci: https://borisfx.com/blog/how-to-stabilize-video-in-davinci-resolve/
- Final Cut Pro: https://support.apple.com/guide/final-cut-pro/verbacf92b/mac
- Premiere: https://helpx.adobe.com/premiere/desktop/add-video-effects/commonly-used-effects/warp-stabilizer-settings.html
- Gyroflow: https://github.com/gyroflow/gyroflow, Sony https://docs.gyroflow.xyz/app/getting-started/supported-cameras/sony, měření z obrazu https://docs.gyroflow.xyz/app/advanced-usage/input-data.md
- Čtečka dat: https://github.com/AdrianEddy/telemetry-parser, objektivy https://github.com/gyroflow/lens_profiles
- DaVinci proti gyru: https://www.dpreview.com/forums/threads/how-good-is-digital-stabilization-in-post-without-gyro-info-comparing-davinci-resolve-stabilization-and-gyro-informed-gyro-stabilization.4829766/
- Dráhy kamery: https://research.google/pubs/auto-directed-video-stabilization-with-robust-l1-optimal-camera-paths/
