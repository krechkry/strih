# Upscaler: průzkum a srovnání pro 1.6

Krystof 2026-12-23: "do 1.6 bych rád měl přímo v bombocutu upscaler", open source modely použitelné v naší appce, když to bude na mobil moc těžké, tak aspoň na Mac.

**Stav 2026-12-23: tři modely jsou vyzkoušené na skutečných záběrech na Macu a Krystof vybral: do 1.6 jen PiperSR. Real-ESRGAN se nepoužije vůbec, model Applu taky ne. V appce zatím není nic, modely nejsou v gitu.** Nástroj: [bench/upscaler](../bench/upscaler/README.md). Obrázky vedle sebe, videa a čísla jsou mimo git v `assets/nahledy/upscaler-2026-12/`.

## Výsledek srovnání (změřeno u nás)
Mac Studio M2 Ultra 64 GB, macOS 27.0.1. Měřeno ve 3 až 4 kolech, pokaždé v novém procesu. **Mac byl při tom vytížený jinou prací** (zátěž 4 až 61), časy se ale mezi koly lišily nejvýš o pár procent.

### Čas a paměť
Čas modelu na snímek, v závorce celý krok s kopírováním obrazu. 10 s klipu = 300 snímků, bez čtení a ukládání videa.

| Model | 1080p na 4K (2x) | 10 s klipu | 720p na 4x | 10 s klipu | Paměť nejvýš |
|---|---|---|---|---|---|
| PiperSR, grafika | 91 ms (103) | 31 s | 409 ms (466) | 2 min 20 s | 0,6 až 1,3 GB |
| PiperSR, neurální čip | 188 ms (203) | 61 s | 841 ms (897) | 4 min 29 s | 0,3 až 0,5 GB |
| Real-ESRGAN, grafika | 220 ms (294) | 88 s | 98 ms (120) | 36 s | 0,7 až 1,8 GB |
| Real-ESRGAN, neurální čip | 944 ms (1018) | 5 min 5 s | 280 ms (302) | 91 s | 0,5 až 1,3 GB |
| Apple Super Resolution | 343 ms (402) | 2 min | 162 ms (176) | 53 s | **3,1 až 6,9 GB** |

- PiperSR umí jen 2x, na 4x jede dvakrát. Real-ESRGAN a Apple umí jen 4x, na 2x se výsledek zmenší. 720p na 1440p (2x) dá PiperSR za 41 ms na grafice a 84 ms na neurálním čipu.
- 1080p je počítané modelem na celý snímek. Po dlaždicích 1280x720 je to 1,2 až 1,8krát pomalejší (dlaždice se překrývají), ale PiperSR i Real-ESRGAN na grafice berou jen 0,75 a 1,1 GB. Proto je i PiperSR na 4x pomalejší, než by musel být, druhý krok jel po dlaždicích.
- Paměť je to, co macOS připíše našemu programu. U neurálního čipu nemusí být vidět všechna.

### Podobnost s originálem
Ostrý 4K záběr se zmenšil, zvětšil zpátky a porovnal. Podobnost (SSIM) v procentech, v závorce kolik jemné kresby proti originálu. Víc než 100 % znamená, že model přidal, co tam nebylo.

| Záběr | Obyčejné zvětšení | PiperSR | Real-ESRGAN | Apple |
|---|---|---|---|---|
| Lidé v hale, 2x | 96,7 (74) | **96,9** (86) | 92,2 (139) | 92,0 (97) |
| Lidé v hale, 4x | 93,2 (51) | **93,4** (80) | 88,7 (180) | 90,2 (94) |
| Obličej zblízka, 4x | 96,3 (57) | **96,9** (105) | 93,5 (142) | 93,8 (101) |
| Text na papíře, 4x | 97,9 (66) | **98,4** (122) | 93,0 (382) | 97,2 (114) |
| Fotka auta s nápisem, 4x | 79,7 (39) | **87,3** (101) | 80,4 (115) | 85,0 (63) |
| Fotka keřů a plotu, 4x | 75,6 (40) | **82,9** (95) | 73,5 (119) | 80,9 (63) |
| Dřevo, 2x | 99,1 (58) | **99,2** (68) | 98,3 (44) | 96,8 (110) |
| Děrovaný plech v pohybu, 4x | 91,7 (50) | **93,8** (109) | 87,5 (186) | 90,3 (77) |
| Komprimované video, 4x | **96,9** (47) | 96,5 (82) | 96,1 (144) | 93,7 (141) |
| Komprimované video z ruky, 4x | 92,5 (33) | **92,6** (55) | 91,2 (126) | 91,1 (75) |

Podobnost trestá modely, které kreslí ostřejší obraz, než byl. Kdo chce hlavně čistý obraz, může mít radši Real-ESRGAN, i když má horší číslo.

### Blikání (videa 3 až 4 s)
Změna věcí větších než 4 body tam, kde scéna stojí, ve stupních 0 až 255. V závorce i s jemným zrnem.

| Video | Originál | Obyčejné | PiperSR | Real-ESRGAN | Apple |
|---|---|---|---|---|---|
| Obličej | 0,32 (0,60) | 0,32 (0,44) | 0,34 (0,57) | 0,35 (0,62) | 0,33 (0,72) |
| Plech v pohybu | 0,86 (2,61) | 0,81 (1,37) | 0,86 (1,64) | 0,52 (0,86) | 0,53 (1,14) |
| Komprimované | 0,70 (2,18) | 0,33 (0,45) | 0,34 (0,53) | 0,35 (0,58) | 0,37 (1,19) |

Viditelně nebliká žádný. Apple přidává do každého snímku jiné velmi jemné zrno (asi 1,4 stupně z 255), a to i do čistých ploch. Na 100 % ho skoro není vidět, komprese ho ale musí ukládat.

### Co je vidět na obrázcích
- **PiperSR** si nevymýšlí. Pleť, oči i písmena zůstávají, jen jsou ostřejší. Taky ale nic neuklidí: šum i kostičky z komprese zůstanou a hrany kostiček trochu zvýrazní. U GIFu nechá schodovité hrany.
- **Real-ESRGAN** dá nejčistší a na první pohled nejostřejší obraz, šum i kostičky zmizí. Cena: plastová pleť, překreslené zorničky a obočí, tmavší obrysy a světlé lemy kolem hran, z keřů je vzor jako na žirafě. Čitelná písmena drží, nečitelná překreslí v jiné tvary. Jednolitou barvu posune (žlutozelenou z naší GIF postavy z 232, 253, 110 na 237, 255, 113).
- **Apple** je mírný a přirozený, lehce odšumí. Na komprimovaném obličeji vypadá nejlíp ze tří. Obraz o chlup ztmaví (asi o 1 %).
- **Běžný dobrý 1080p záběr ve 4K:** rozdíl proti obyčejnému zvětšení je malý u všech. Silný výřez z trochu neostrého 4K záběru žádný model neopravil, jen Real-ESRGAN a Apple vyhladily šum.
- **S-Log3:** nejdřív převést na běžný obraz, pak zvětšit. PiperSR je to jedno (92,6 %, 92,6 %, jen jas 92,7 %). Real-ESRGAN (88,8 / 88,1 / 87,3 %) a hlavně Apple (87,9 / 80,8 / 81,5 %) jsou přímo z LOGu horší, Apple nechá v obraze tečkovanou mřížku.

### Pozor
Autorova verze PiperSR pro video (`PiperSR_2x_video_720p`) je jiná síť než verze pro fotky, je o 2 až 5 dB horší a posouvá barvy. Používáme váhy z verze pro fotky, složené do modelu na celý snímek (`convert_pipersr.py`).

## Rozhodnutí a doporučení
Krystof 2026-12-23: **do 1.6 jen PiperSR.** Real-ESRGAN nepoužívat vůbec, ani jako volbu "Vyčistit". Model Applu taky ne.

- **Mac:** PiperSR na grafice, 2x. Na 4x jede dvakrát.
- **iPhone:** PiperSR, 2x, na fotky a krátké klipy. Jestli tam bude, se rozhodne až po měření v telefonu.
- **S čím počítat:** PiperSR neodšumí a kostičky z komprese nechá, hrany kostiček trochu zvýrazní. U malých a hodně komprimovaných videí proto čekat ostřejší obraz, ne čistší. V appce to neslibovat.
- **Proč ne ostatní:** Real-ESRGAN dělá plastovou pleť, překresluje oči a nečitelná písmena a posouvá barvy. Apple chce macOS 26, umí jen 4x, bere 3 až 7 GB paměti a není rychlejší ani věrnější.

## iPhone: jen odhad, neověřeno
- PiperSR na neurálním čipu Macu: 84 ms na snímek 720p a 188 ms na 1080p. Neurální čip iPhonu 13 až 14 má podle tabulek stejný výkon jako ten v M2 (15,8 bilionu operací za sekundu, [M2](https://www.apple.com/newsroom/2022/06/apple-unveils-m2-with-breakthrough-performance-and-capabilities/), [A15](https://en.wikipedia.org/wiki/Apple_A15)), iPhone 15 Pro a novější asi dvojnásobný, u toho ale nevíme, jestli se projeví. M2 Ultra má čipy dva a předpokládáme, že jeden model používá jeden.
- Z toho **1080p na 4K asi 0,2 až 0,4 s na snímek, tedy 1 až 2 minuty na 10 s klipu**, 720p na 1440p asi polovina. Horní hranice počítá se zpomalením, když se telefon zahřeje.
- **Jak to změřit nejjednodušeji:** testovací build s jedním skrytým tlačítkem, které zvětší přibalený umělý klip (10 s, 1080p) a ukáže čas na snímek, čas na konci proti začátku (zahřívání) a paměť. Krystof ťukne a pošle screenshot. Druhá možnost bez kódu: iPhone kabelem k Macu a v Xcode u souboru modelu záložka Performance.

## Licence (ověřeno ze zdrojů, není to právní rada)
**PiperSR, váhy CC BY 4.0: přibalit do prodávané appky pod GPLv3 jde.**
- Autor píše, že váhy jsou na cokoliv včetně komerčního použití a k přibalení do appky ([Hugging Face](https://huggingface.co/ModelPiper/PiperSR-2x)). O App Store nepíše.
- FSF uvádí CC BY 4.0 jako slučitelnou se všemi verzemi GPL, jen ji nedoporučuje na samotný kód ([seznam licencí, #ccby](https://www.gnu.org/licenses/license-list.html#ccby), čteno ze [zrcadla](https://www.southampton.ac.uk/~qs2g22/mirror/www.gnu.org/licenses/license-list.html), protože gnu.org stažení odmítlo). Starší stránka Creative Commons z roku 2014 píše opak, je to pracovní text z doby přípravy verze 4.0.
- **Co uvést** v appce (Licence) i v repu: "PiperSR, Ben Racicot / ModelPiper, https://modelpiper.com", odkaz na https://creativecommons.org/licenses/by/4.0/ a že jsme model upravili (jiná velikost snímku, převod). Autorův text k uvedení: "Powered by PiperSR from ModelPiper". Zdroj: [MODEL_LICENSE](https://github.com/ModelPiper/PiperSR/blob/master/MODEL_LICENSE).
- Licence zakazuje přidat technickou ochranu, která by lidem bránila váhy dál používat ([CC BY 4.0, oddíl 2a5B](https://creativecommons.org/licenses/by/4.0/legalcode.en)). App Store appky balí do ochrany, proto dát stejné váhy volně i do našeho veřejného repa a odkázat na ně. Jestli to stačí, žádný zdroj výslovně neříká.
- **Kód PiperSR je pod AGPL-3.0, ten nepoužívat.** Náš převod a spouštění jsou vlastní.

**Real-ESRGAN, BSD-3-Clause: nepoužíváme, zůstává jen pro záznam.** Přibalit by šel, u vah je jedna nejasnost.
- BSD-3 je s GPL slučitelná (stejný seznam FSF, "Modified BSD"). Uvést "Copyright (c) 2021, Xintao Wang" a celý text licence, nepoužívat jejich jméno k propagaci ([LICENSE](https://github.com/xinntao/Real-ESRGAN/blob/master/LICENSE)).
- Licence je u celého repa, o hotových vahách zvlášť nemluví. Lidé se na to ptají ([677](https://github.com/xinntao/Real-ESRGAN/issues/677), [1016](https://github.com/xinntao/Real-ESRGAN/issues/1016), [1018](https://github.com/xinntao/Real-ESRGAN/issues/1018)), odpověď autora jsme nenašli. Qualcomm model vydává jako BSD-3 ([stránka](https://huggingface.co/qualcomm/Real-ESRGAN-General-x4v3)).

**Společné riziko:** oba modely se učily na obrázcích, které jejich vydavatelé dávají jen pro akademický výzkum: PiperSR na LSDIR a DIV2K, Real-ESRGAN podle svého návodu na DIV2K, Flickr2K a OST ([DIV2K](https://data.vision.ee.ethz.ch/cvl/DIV2K/), [LSDIR](https://ofsoundof.github.io/lsdir-data/), [návod](https://github.com/xinntao/Real-ESRGAN/blob/master/docs/Training.md)). Jestli se to přenáší na hotové váhy, autoři neřeší a nikde to není rozhodnuté. U PiperSR tahle nejistota zůstává i po výběru.

## Co se nepodařilo ověřit
- Rychlost, zahřívání a paměť na iPhonu.
- Tekoucí voda, zelené listí a tráva v pohybu a opravdu staré video: takové záběry jsme nenašli. Nahradila je fotka suchých keřů, děrovaný plech v pohybu, uměle zkomprimované záběry a stažené video ze sítě.
- Celý export i se čtením a ukládáním videa, a HDR.

---

# Původní průzkum
Čísla v téhle části jsou z cizích stránek, pokud není napsáno jinak. Kde se liší od měření nebo rozhodnutí výš, platí to nahoře.

### Podmínky pro nás
Offline, žádný server, licence pro prodávanou appku pod GPLv3, malé do appky, nevymýšlet si věci v obličejích a textu, neblikat mezi snímky, zvládnout to na iPhonu.

### Kandidáti
| Model | Licence | Velikost | Rychlost (cizí měření) | Verdikt |
|---|---|---|---|---|
| PiperSR-2x | CC BY 4.0 (uvést autora) | 0.9 MB | 2x: 720p na 1440p 14 snímků/s, 360p na 720p 44 snímků/s (M2 Max, neurální čip) | hlavní kandidát pro iPhone, má verzi pro video. Málo známý, kvalita se musí ověřit. Před přibalením ověřit i licenci vah vedle GPLv3 a App Store, stránka autora to neřeší |
| Real-ESRGAN general-x4v3 | BSD-3 | asi 5 MB | 4x: 720p na 4K 0.48 s na snímek (M5 Max) | hlavní open source kandidát, umí i odšumit. Jede snímek po snímku, v jednom měření ale blikal míň než Apple |
| Real-ESRGAN x4plus | BSD-3 | asi 60 MB | 6.4 s na snímek (M5 Max) | moc pomalý, nanejvýš na fotky |
| Apple Super Resolution (VideoToolbox) | není open source, zdarma v systému | 0 MB v appce, model asi 66 MB stáhne jednou systém od Applu | 4x: 720p na 4K 0.35 s na snímek (M5 Max) | kandidát pro Mac. Bere i předchozí snímek, takže drží v čase |
| SeedVR2 | Apache 2.0 | 3 a 7 miliard parametrů | autoři uvádějí grafiku H100 s 80 GB | ne, moc velký a nejvíc si vymýšlí |
| FlashVSR | Apache 2.0 | velký (difuzní) | na Macu 14 až 40 s na snímek | ne |
| RelayVSR | Apache 2.0 | přes 5 GB | na Macu nic nenalezeno | ne |

SPAN (Apache 2.0) je malý model na fotky, licence hotových vah není uvedená, proto stranou.

### Co jsme zjistili sami (Mac Studio M2 Ultra, macOS 27.0.1)
- Apple Super Resolution: jen 4x, vstup nejvýš 1920 x 1080. Obraz na výšku (720 x 1280 i 1080 x 1920) odmítne, musel by se otočit o 90 stupňů. Model je na Macu od 2026-12-23 stažený.
- Rychlá varianta od Applu (Low Latency): vstup nejvýš 720p a jen 1.5x, u menších i 2x. Na 4K nestačí.
- Obojí chce macOS 26 nebo iOS 26, my podporujeme iOS 18. Na iPhonu podle cizích projektů až od iPhonu 15 Pro, od Applu nepotvrzeno.

### Co čekat
- Pomůže u starých videí, 720p a 1080p záběrů ve 4K projektu, silných výřezů a GIFů. U dobrého záběru je rozdíl malý (v jednom měření jen o 7 až 16 % víc jemných detailů než obyčejné zvětšení). Neostrý nebo rozmazaný záběr neopraví.

### Návrh
- Nástroj **Zvětšit rozlišení** na klipu, vrstvě a fotce: 2x nebo 4x, posuvník Síla (míchání s originálem, zatím nezkoušené). Odšumit odpadá, PiperSR to neumí. Počítá se jednou na pozadí a uloží se jako nový soubor, jako Pozpátku. Originál zůstává. Předem ukázka na jednom snímku a odhad času.
- **iPhone:** malý přibalený model, jen vybraný kousek klipu. Když měření ukáže, že se telefon přehřívá nebo je to moc pomalé, zůstane na fotkách a krátkých klipech, nebo jen na Macu.
- **Mac:** PiperSR (původní návrh byl Real-ESRGAN a Apple, Krystof je 2026-12-23 vyřadil).
- **Android:** až podle výsledku na iPhonu, stejný model přes ONNX.
- LOG: nejdřív převést na běžný obraz, pak zvětšit (vyzkoušeno). HDR se ještě musí vyzkoušet.

### Zdroje původního průzkumu
- Měření Apple, Real-ESRGAN a dalších na Macu: https://github.com/tsonubin/metafx-upscale
- PiperSR: https://huggingface.co/ModelPiper/PiperSR-2x
- Real-ESRGAN: https://github.com/xinntao/Real-ESRGAN, verze pro Apple https://huggingface.co/coreai-community/Real-ESRGAN-CoreAI
- SeedVR2: https://github.com/ByteDance-Seed/SeedVR, FlashVSR: https://github.com/OpenImagingLab/FlashVSR, RelayVSR: https://docs.comfy.org/tutorials/utility/relayvsr
- Apple na iPhonu (cizí projekt): https://github.com/zxiang739-lab/iOSq
