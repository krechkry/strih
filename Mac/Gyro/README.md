# Gyro ze Sony: čtečka a měření

Malý samostatný balíček (Mac / 2.0 / 04, 2026-12-23). Přečte z MP4 od Sony, jak se kamera hýbala, a změří, jak dobře to sedí na obraz. **Do appky zapojený není**, nic z něj se nepřibaluje.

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

Kolik otřesu v obraze zbude, když se pohyb kamery odečte (28 klipů z FX30, 24 / 30 / 60 fps). Méně je lépe, 100 % = nic se nezlepšilo.

| Jak bylo natočeno | Klipů | Jen gyro | Gyro + pohyb čipu | Rychlé chvění: jen gyro | Rychlé chvění: gyro + čip |
|---|---|---|---|---|---|
| Vypnuto, 18-105 G na 95 mm | 1 | 10 % | 10 % | 6 % | 6 % |
| Active, 18-105 G na 66 až 103 mm | 5 | 43 až 91 % | **3 až 9 %** | 65 až 154 % | **6 až 10 %** |
| Standard, objektiv bez vlastní stabilizace, 16,5 mm | 1 | 24 % | **9 %** | 34 % | **9 %** |
| Standard, ruční širokáč | 10 | 16 až 59 % | **10 až 36 %** | 20 až 80 % | **6 až 20 %** |
| Active, ruční širokáč | 4 | 21 až 72 % | **10 až 38 %** | 22 až 84 % | **10 až 30 %** |
| Standard, 18-105 G (objektiv mlčí) | 7 | 49 až 224 % | 49 až 223 % | 85 až 388 % | 85 až 387 % |

U širokáče je zbytek hlavně chůze: blízké věci se proti dálce posunou, a to gyro nemůže vědět.

- 18-105 G ve Standard: stabilizuje objektiv, čip se jen natáčí. Do souboru se o objektivu nenapíše nic. Gyro se tu nesmí použít, obraz spíš zhorší.
- 18-105 G v Active: objektiv stojí, všechno dělá čip a ten se zapisuje. Funguje. Obraz je o 12 % užší.
- Pozná se to ze souboru: tabulka `e416` má počet 0 (objektiv stojí), nebo 0xFFFFFFFF (hýbal se a neřekl jak). V kódu `Frame.lensShiftMissing`.

## Co je v souboru a jak se to čte
Popis značek je z `telemetry-parser` (MIT / Apache 2.0). Kód Gyroflow (GPLv3) jsme nečetli, osy a hodiny jsou zjištěné z obrazu.

- Osy: x doprava, y dolů, z od kamery do scény. Gyro otáčí kolem (-x, -y, z), 2000krát za sekundu, 65,5 dílku na stupeň za sekundu.
- Čip posunutý o +x posune obraz o -x, natočený o +r ho natočí o -r. Zápis asi každé 4 ms, posun v nanometrech, natočení v tisícinách stupně.
- Čas vzorku gyra = čas snímku + `e437` (asi -3 ms) + pořadí / 2000.
- Čas řádku = čas snímku + `e40c` - polovina expozice + doba čtení x řádek čipu + 0,746 ms. `e40c` je konec expozice prvního řádku. Celá výška čipu se čte 15,83 ms.
- **Nula gyra v souboru není.** V klidu ukazuje 1 až 3 stupně za sekundu a mění se s teplotou. Musí se odhadnout, tady z obrazu. Bez toho neví, co je klid, a stativ ujíždí.
- **Ohnisko:** kamera obraz z 18-105 G sama narovná a tím ho zvětší, skutečné ohnisko je asi 1,09krát delší než zapsané. Číslo vyjde z tabulky objektivu (`CameraPath.straightening`).
- Ruční objektiv ohnisko nezapíše, musí se zadat nebo změřit z obrazu (`gyro-check fit`).
- 60 fps s uzávěrkou 1/50: kamera každou expozici zapíše dvakrát, obraz je ve skutečnosti 30 fps. Pozná se podle `start`, který se střídá.
- `e300` je 1 u jediného klipu s vypnutou stabilizací, jinak 0.

## Pro hotovou funkci
1. Přečíst soubor. Když `lensShiftMissing`, gyro nepoužít a vzít motor z obrazu.
2. Nulu gyra a ohnisko ručního objektivu srovnat podle motoru z obrazu, stačí pár vteřin.
3. Klidnou dráhu hledat pro **obraz** (tělo a čip dohromady), ne pro tělo. Když dojde ořez, hladit na tom místě míň, ne se vracet k původnímu obrazu, otřes by se vrátil.
4. Kreslit po řádcích, náš Metal, stejně jako motor z obrazu.

## Co ověřené není
- Vypnutá stabilizace je v materiálu jen u jednoho klipu, navíc z ruky a zblízka. Stejná chůze vypnuto / Standard / Active natočená není.
- Objektiv, který svůj pohyb zapisuje: žádný v materiálu není, směr posunu (`lensShift`) je proto jen odhad.
- Jiné kamery, 120 fps, S&Q, Dynamic Active, vypnutá korekce zkreslení, vyrovnání horizontu z akcelerometru.
