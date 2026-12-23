# Gyro ze Sony: čtečka a měření

Malý samostatný balíček (Mac / 2.0 / 04, 2026-12-23). Přečte z MP4 od Sony, jak se kamera hýbala, řekne, jestli má smysl klip podle toho stabilizovat, a změří, jak dobře to sedí na obraz. **Do appky zapojený není**, nic z něj se nepřibaluje.

Gyro v Bombocutu bude na tomhle vlastním výpočtu, Gyroflow se nepřibaluje. Schválil Krystof 2026-12-23 (`docs/decisions.md`).

- `Sources/SonyMotion/` čtečka a výpočet, tohle jednou použije appka. Žádné závislosti.
- `Sources/gyro-check/` měření, tabulky a ukázky, jen pro nás.
- `Tests/` zkoušky na vymyšlených datech, žádné záběry nepotřebují.

Záběry, snímky z nich ani naměřená data do gitu nepatří.

```bash
cd Mac/Gyro && swift test
```

```bash
cd Mac/Gyro && swift build -c release && $(swift build -c release --show-bin-path)/gyro-check
```

Druhý příkaz vypíše, co program umí. GitHub tenhle balíček sám nestaví ani nezkouší.

## Musí být stabilizace čipu vypnutá? Ne
Kamera pohyb čipu zapisuje a výpočet ho umí odečíst. Vadí něco jiného: **objektiv, který stabilizuje sám a svůj pohyb nezapíše.**

Kolik otřesu v obraze zbude, když se pohyb kamery odečte (88 klipů z FX30, 24 / 30 / 60 fps, prostřední klip a v závorce rozsah). Méně je lépe, 100 % = nic se nezlepšilo.

| Jak bylo natočeno | Klipů | Jen gyro | Gyro + pohyb čipu | Rychlé chvění: jen gyro | Rychlé chvění: gyro + čip |
|---|---|---|---|---|---|
| Vypnuto, 18-105 G na 95 mm | 1 | 10 % | 10 % | 6 % | 6 % |
| Active, 18-105 G na 40 až 103 mm | 14 | 62 % (21 až 170) | **15 % (3 až 53)** | 95 % (35 až 247) | **12 % (6 až 45)** |
| Standard, objektiv bez vlastní stabilizace, 16,5 mm | 1 | 24 % | **9 %** | 34 % | **9 %** |
| Standard, ruční 9 mm | 43 | 39 % (16 až 76) | **20 % (10 až 62)** | 42 % (18 až 106) | **15 % (6 až 43)** |
| Active, ruční 9 mm | 16 | 43 % (12 až 94) | **23 % (4 až 66)** | 65 % (22 až 135) | **18 % (8 až 57)** |
| Standard, 18-105 G (objektiv mlčí) | 13 | 92 % (28 až 224) | 92 % (28 až 223) | 112 % (44 až 388) | 112 % (44 až 387) |

- 18-105 G ve Standard: stabilizuje objektiv, čip se jen natáčí. Do souboru se o objektivu nenapíše nic. Gyro se tu nesmí použít, obraz spíš zhorší.
- 18-105 G v Active: objektiv stojí, všechno dělá čip a ten se zapisuje. Funguje. Obraz je o 12 % užší.
- Gyro nepozná posun kamery. Čím blíž jsou věci a čím víc se jde, tím víc toho zbude, to spraví jen motor z obrazu.
- Pozná se to ze souboru: tabulka `e416` má počet 0 (objektiv stojí), nebo 0xFFFFFFFF (hýbal se a neřekl jak). V kódu `Frame.lensShiftMissing`.

## Ruční širokáč 9 mm: Standard proti Active
Objektiv bez vlastní stabilizace, 59 klipů ze dvou dnů. **Active funguje taky.** Co čip udělal, je v souboru zapsané ve Standard i v Active. Jen podle gyra by Active opravdu nevyšel, čip se v něm hýbe víc.

Zbytek po narovnání se dá rozdělit na dvě věci: posun blízkých věcí proti dálce, protože kamera jde (paralaxa, to gyro nemůže vědět), a chybu samotného natočení. Prostřední klip, v závorce rozsah, procenta z otřesu v obraze:

| | Klipů | Zbude celkem | Z toho chyba natočení | Zbude na nejvzdálenější čtvrtině obrazu |
|---|---|---|---|---|
| Standard, chůze | 21 | 20 % (10 až 56) | 8 % (3 až 15) | 9 % (5 až 34) |
| Active, chůze | 9 | 27 % (12 až 67) | 9 % (6 až 21) | 12 % (5 až 36) |
| Standard, plynulá jízda z ruky | 17 | 19 % (13 až 62) | 4 % (2 až 9) | 8 % (3 až 25) |
| Active, plynulá jízda z ruky | 7 | 19 % (4 až 40) | 8 % (5 až 16) | 9 % (3 až 15) |
| Standard, ruka na místě | 5 | 32 % (14 až 51) | 4 % (2 až 10) | 10 % (4 až 20) |
| Active, ruka na místě | 0 | | | |

- Chyba natočení je v pixelech 4K obrazu 0,8 px ve Standard a 1,7 px v Active. Měření samo se plete o 0,4 až 0,9 px (zkouška na vymyšlené chůzi, `splittest`).
- **Active má háček, který v souboru není.** Kamera v něm celý snímek ještě překreslí, aby posun čipu vypadal jako otočení kamery, i v rozích. Bez téhle opravy je chyba dvojnásobná (4,0 px místo 1,7), nejvíc na krajích. Ve Standard to nedělá. Výpočet to umí (`shiftLooksLikeTurn`, zapne se sám podle výřezu 1,12). U delších objektivů je to pod rozlišením měření.
- Ohnisko z obrazu vychází 9,1 až 9,2 mm. Zkreslení objektivu je v rohu 0 až 2 %, na krajích je chyba stejná jako uprostřed. Žádná tabulka objektivu není potřeba.
- Rozdělení na chůzi a jízdu je podle kroků v akcelerometru, na místě podle prvního a posledního snímku. Rozdělení zbytku platí jen pro širokáč, na dlouhém ohnisku se posun a natočení nedají rozeznat.

## Doporučení pro appku
`GyroAdvice.of(soubor)` vrátí odpověď, důvod jednou větou česky a anglicky, čím klip stabilizovat, režim SteadyShot a co dělal objektiv. Rozhoduje, co je v souboru zapsané, ne název režimu.

| Co je v souboru | Odpověď | Čím |
|---|---|---|
| Stabilizace vypnutá, nebo jen čip a jeho pohyb je zapsaný | Doporučeno | gyro |
| Objektiv stabilizoval a mlčí (stačí jeden snímek) | Nejde | obraz |
| Kamera stabilizovala, ale o čipu nic nenapsala | Nejde | obraz |
| Žádná data z gyra (jiná kamera, iPhone, hotový export) | Nejde | obraz |
| Kamera se skoro nehnula (pod 2 px ve 4K, tolik je chyba výpočtu) | Není potřeba | nic |

Objektiv bez zapsaného ohniska je dál doporučený, jen si appka o ohnisko řekne (`needsFocal`).

Zkouška na všech 310 klipech: **75 doporučeno** (44 Standard, 30 Active, 1 vypnuto, u 59 se musí zadat ohnisko), **235 nejde** (všechno 18-105 G ve Standard), 0 není potřeba. Všech 75 doporučených je změřených proti obrazu a u všech se obraz zlepšil. Ze 235 zamítnutých je změřených 13: u 11 gyro rychlé chvění nezlepšilo nebo zhoršilo, u jednoho pomohlo o 15 % a jen u jednoho víc (zbylo 44 %). Šest hotových exportů bez dat dostalo správně "nejde".

### Návrh pro panel Stabilizace (zapojí se až s novým motorem)
- Volba "Podle čeho": **Automaticky** (výchozí), Gyro, Obraz. Automaticky vezme to, co vrátí `GyroAdvice.use`. Stabilizace samotná zůstává vypnutá, dokud ji člověk nezapne.
- Štítek vedle volby Gyro: Doporučeno (zelený), Není potřeba, Nejde (šedé, volba Gyro nejde vybrat).
- Pod tím jedna věta, proč, například "Stabilizoval i objektiv a jeho pohyb v souboru chybí. Použij stabilizaci z obrazu."
- Malým písmem, co se ze souboru zjistilo: "SteadyShot Standard, objektiv stabilizoval".
- Ručnímu objektivu přibude políčko "Ohnisko v mm" a appka si ho pamatuje.
- Klip bez gyra (iPhone, jiné kamery): štítek vůbec neukazovat, jen stabilizaci z obrazu.

## Co je v souboru a jak se to čte
Popis značek je z `telemetry-parser` (MIT / Apache 2.0). Kód Gyroflow (GPLv3) jsme nečetli, osy a hodiny jsou zjištěné z obrazu.

- Osy: x doprava, y dolů, z od kamery do scény. Gyro otáčí kolem (-x, -y, z), 2000krát za sekundu, 65,5 dílku na stupeň za sekundu.
- Čip posunutý o +x posune obraz o -x, natočený o +r ho natočí o -r. Zápis asi každé 4 ms, posun v nanometrech, natočení v tisícinách stupně.
- Čas vzorku gyra = čas snímku + `e437` (asi -3 ms) + pořadí / 2000.
- Čas řádku = čas snímku + `e40c` - polovina expozice + doba čtení x řádek čipu + 0,746 ms. `e40c` je konec expozice prvního řádku. Celá výška čipu se čte 15,83 ms.
- **Nula gyra v souboru není.** V klidu ukazuje 1 až 3 stupně za sekundu a mění se s teplotou. Musí se odhadnout, tady z obrazu. Bez toho neví, co je klid, a stativ ujíždí.
- **Ohnisko:** kamera obraz z 18-105 G sama narovná a tím ho zvětší, skutečné ohnisko je asi 1,09krát delší než zapsané. Číslo vyjde z tabulky objektivu (`CameraPath.straightening`).
- Ruční objektiv ohnisko nezapíše, musí se zadat nebo změřit z obrazu (`gyro-check lens`).
- 60 fps s uzávěrkou 1/50: kamera každou expozici zapíše dvakrát, obraz je ve skutečnosti 30 fps. Pozná se podle `start`, který se střídá.
- `e300` je 1 u jediného klipu s vypnutou stabilizací, jinak 0.

## Pro hotovou funkci
1. Zeptat se `GyroAdvice`. Když gyro nejde, vzít motor z obrazu.
2. Nulu gyra a ohnisko ručního objektivu srovnat podle motoru z obrazu, stačí pár vteřin.
3. Klidnou dráhu hledat pro **obraz** (tělo a čip dohromady), ne pro tělo. Když dojde ořez, hladit na tom místě míň, ne se vracet k původnímu obrazu, otřes by se vrátil.
4. Kreslit po řádcích, náš Metal, stejně jako motor z obrazu.

## Co ověřené není
- Klip ze stativu v materiálu není. Hranice 2 px je z chyby výpočtu, ne ze zkoušky.
- Ruční 9 mm s vypnutou stabilizací a Active s rukou na místě v materiálu nejsou. Standard a Active se neporovnávaly na stejné chůzi, jen ve stejných místnostech.
- Jak přesně kamera v Active obraz překresluje, je odvozené z obrazu na jednom objektivu. S jakým ohniskem počítá, se přesně zjistit nedá (sedí 8 až 9,2 mm).
- Vypnutá stabilizace je v materiálu jen u jednoho klipu, navíc z ruky a zblízka. Stejná chůze vypnuto / Standard / Active natočená není.
- Objektiv, který svůj pohyb zapisuje: žádný v materiálu není, směr posunu (`lensShift`) je proto jen odhad.
- Jiné kamery, 120 fps, S&Q, Dynamic Active, vypnutá korekce zkreslení, vyrovnání horizontu z akcelerometru.
