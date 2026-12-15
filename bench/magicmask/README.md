# Magic Mask: měření modelů (2026-12-13)

Cíl: maska jako Magic Mask v DaVinci Resolve. Ťuknutí nebo tah na objekt, objekt se sleduje celým klipem
s pamětí mezi snímky (zmizí za stromem nebo ze záběru a zase se najde). Model je volitelné stažení
pro pokročilé, nic neopouští telefon. Bez stažení zůstává dnešní Custom maska přes Apple Vision.

Tady se jen měřilo. Stavět se bude až po Krystofově ano.

## Doporučení v kostce

- **Model: EdgeTAM** (Meta, Apache 2.0), Core ML ve fp16, bez dalšího zmenšování.
- **Stažení: asi 26 MB** (zip), po rozbalení 34 MB. Nejmenší ze všech.
- **Rychlost:** Mac Studio 30 ms na snímek (GPU). Odhad iPhone 15 Pro a novější 60 až 100 ms na snímek,
  tedy 10 až 16 snímků za sekundu. Klip 10 s (300 snímků) se zanalyzuje asi za 20 až 30 s.
- **Kvalita:** když dostane správnou masku na prvním snímku, drží objekt na 94 ze 100 (dnešní Custom maska 55),
  objekt, který zmizí a vrátí se, najde znovu, nikde ho neztratil.
- **Náhled vs export:** jako dnešní "followování" Custom masky. Jednou se klip zanalyzuje (pruh s průběhem),
  masky se uloží do cache a náhled i export je berou z ní. Živě při přehrávání to nepoběží.
- **Ovládání:** jedno ťuknutí nestačí. Malé modely často vyberou jen část (dres místo cyklisty) nebo pozadí.
  Před sledováním je potřeba ukázat masku na prvním snímku a nechat doladit tahem plus / minus
  (stejně jako se dnes maluje Custom maska). Pak sledování funguje výborně.
- **Záloha:** EfficientTAM-Ti 512 (Apache 2.0), dvakrát rychlejší na GPU (15 ms na Macu), o kousek horší
  kvalita (90,5) a hrubší okraje (pracuje v 512 px). Hodí se, kdyby EdgeTAM na starším iPhonu nestíhal.

## Kandidáti

| Model | Kdo, licence | Poznámka |
|---|---|---|
| EdgeTAM | Meta, Apache 2.0 (2025) | SAM 2 pro telefony: malý enkodér (RepViT) a "perceiver", který paměť každého snímku zhustí na 512 bodů. Autoři uvádějí 16 snímků/s na iPhonu 15 Pro Max. |
| EfficientTAM (Ti, S, verze 1024 a 512 px) | Meta, Apache 2.0 (ICCV 2025) | Novější soupeř: obyčejný malý ViT, autoři uvádějí asi 28 snímků/s na iPhonu 15 Pro Max a lepší kvalitu než EdgeTAM. |
| SAM 2.1 tiny a small | Meta, Apache 2.0 (2024) | Originál. Apple má na Hugging Face hotové Core ML převody, ale jen na obrázky (bez paměti pro video), proto převod vlastní. |

Novější věci z roku 2026 (MobileSAM2, Efficient-SAM2, TinySAM 2) zatím nemají vydané váhy
s jasnou licencí nebo nejsou pro telefon, proto nejsou v měření (zadání: nejvýš 3 kandidáti).

## Co se měřilo a jak

1. **Převod do Core ML** (`export_coreml.py`). Každý model se rozdělí na 4 části, které appka volá po sobě:
   enkodér obrázku, paměťová pozornost (spojí aktuální snímek s pamětí), dekodér masky, enkodér paměti
   (EdgeTAM má navíc perceiver). Tvary jsou z ustáleného stavu po 30 snímcích (plná paměť: 7 snímků
   a 16 ukazatelů na objekt). Každá část se ověřila proti originálu v PyTorch: shoda výstupů 0,9998 až 1,0.
   RoPE v paměťové pozornosti používá komplexní čísla, která Core ML nemá. Skript je počítá přes cos a sin.
2. **Rychlost a paměť** (`measure.py`): Mac Studio M2 Ultra, Core ML, fp16, cíl iOS 18.
   Medián z 20 volání. Jednotky: ANE (Neural Engine), GPU, ALL (nechá rozhodnout Core ML), CPU.
3. **Kvalita** (`track.py`, `compare.py`): 5 klipů po 180 snímcích, ukázková videa z repa EdgeTAM:
   tanečník (osoba, rychlý pohyb, další lidi okolo), cyklista (kolo), motorkář ve skoku (rychlý pohyb,
   protisvětlo), schovávaná (kluk zaleze za strom a zase vyleze), pes (výřez kamery odjede, pes je
   50 snímků mimo záběr a pak se vrátí). Srovnání s nejlepším modelem rodiny (SAM 2.1 Large) jako referencí.
   J = překryv masky s referencí v procentech (100 = stejné). "Ztraceno" = snímky, kde reference objekt má
   a model ne.
4. **Dnešní Custom maska** (`vision_baseline.swift`): Apple Vision rozdělí každý snímek na objekty,
   ťuknutí vybere jeden a do dalšího snímku se jde podle překryvu (zjednodušený `PickFollower`).

## Výsledky

### Rychlost na Macu (ms na jeden sledovaný snímek, všechny části dohromady)

| Model | Velikost (MB, fp16) | zip ke stažení | GPU | ANE | ALL | CPU | paměť navíc (GPU) |
|---|---|---|---|---|---|---|---|
| **EdgeTAM** | 33,6 | **25,6** | **29,8** | 76,4 | 39,2 | 129,7 | 290 MB |
| EfficientTAM-Ti 512 | 40,6 | 32,8 | **15,3** | 220,6 | 26,1 | 70,7 | 150 MB |
| EfficientTAM-Ti | 55,2 | 33,1 | 80,2 | 1742 | 160,4 | 470,6 | 270 MB |
| EfficientTAM-S | 87,6 | | 94,8 | 1868 | 274,9 | 552,2 | 310 MB |
| SAM 2.1 tiny | 109,9 | 83,8 | 99,4 | nedoběhlo | | 574,8 | 400 MB |
| SAM 2.1 small | 124,1 | | 105,2 | nedoběhlo | | 593,0 | 410 MB |
| Custom maska (Vision, dnes) | v iOS | 0 | 23 ms celé (512 px) | | | | |

Rozpis po částech je v `results/coreml.json`. Co z toho plyne:

- Na velikosti paměti (kolik bodů si model pamatuje) záleží nejvíc. SAM 2.1 a EfficientTAM v plném
  rozlišení drží 28 736 bodů paměti, EdgeTAM jen 3 648. Proto je EdgeTAM jediný, který v 1024 px
  zvládá i ANE (Neural Engine). Ostatní na ANE trvají sekundy.
- SAM 2.1 (enkodér Hiera): kompilátor pro Neural Engine nedoběhl ani za 50 minut. Pro appku nepoužitelné.
- EdgeTAM na ANE: enkodér 15 ms, paměťová pozornost 50 ms (na GPU 10 ms). Nejlíp vychází mix:
  enkodér, dekodér a enkodér paměti na ANE, paměťová pozornost na GPU.
- **Zmenšení vah (8bit, 6bit, 4bit)** zmenší stažení, ale nezrychlí (na GPU je 8bit spíš pomalejší).
  U EdgeTAM 6bit a 4bit rozbijí enkodér (shoda 0,32 a 0,23) a 8bit perceiver padá na GPU.
  EdgeTAM má i ve fp16 jen 26 MB zip, takže zmenšovat nemá smysl.

### Kvalita (J, průměr 5 klipů, víc je líp)

| Model | Stejná maska na 1. snímku (čisté sledování) | Ztraceno snímků (z 900) | Jedno ťuknutí |
|---|---|---|---|
| EfficientTAM-S | **95,9** | 0 | 80,5 |
| **EdgeTAM** | **93,9** | **0** | 35,4 |
| EfficientTAM-Ti | 91,9 | 3 | 45,2 |
| EfficientTAM-Ti 512 | 90,5 | 2 | 49,3 |
| SAM 2.1 small | 89,4 | 1 | 45,8 |
| SAM 2.1 tiny | 76,3 | 68 | 47,6 |
| Custom maska (Vision, dnes) | 55,2 | 113 | 55,2 |

Po klipech (stejná maska na 1. snímku):

| Klip | Vision dnes | EdgeTAM | EffTAM-Ti 512 | EffTAM-S | SAM 2.1 small |
|---|---|---|---|---|---|
| tanečník | 85,4 | 97,5 | 84,1 | 98,3 | 87,9 |
| cyklista | 40,6 | 95,7 | 94,4 | 95,3 | 88,9 |
| schovávaná | 7,7 | 93,0 | 91,2 | 94,8 | 86,7 |
| motorkář | 65,5 | 88,7 | 89,9 | 95,8 | 93,0 |
| pes mimo záběr | 76,8 | 94,8 | 92,9 | 95,5 | 90,4 |

Náhledy (řádek = model, 6 snímků z klipu, zelená = maska):
`results/preview_mask_*.jpg` (stejná startovní maska) a `results/preview_tap_19_cyclist.jpg`,
`results/preview_tap_12_hideandseek.jpg` (jedno ťuknutí: malé modely vezmou dres nebo trávu).

Co je vidět v náhledech:
- Dnešní Custom maska při schovávané přeskočí na tátu, protože kluk za stromem zmizí a Vision vezme
  nejbližší objekt. U cyklisty bere i kolo, které reference nebere (proto nízké J, maska ale není špatná).
- Všechny modely s pamětí psa i kluka po návratu znovu chytí a když jsou pryč, masku nechají prázdnou.
- Jedno ťuknutí: varianta "ze 3 návrhů vezmi největší" (`results/quality_whole.json`) spraví tanečníka
  (EdgeTAM 97,6), ale u schovávané vezme celou trávu. Takže výběr na prvním snímku musí potvrdit člověk.

**Pozor na srovnání:** reference je taky model (SAM 2.1 Large), ne ruční maska. Na pořadí to nic nemění,
EdgeTAM a EfficientTAM vyšly líp než menší SAM 2.1 ze stejné rodiny jako reference.

## Odhad pro iPhone

- **Neural Engine** iPhonu 15 Pro a novějších je zhruba stejně rychlý jako jedno ANE v M2 Ultra.
  ANE čísla z Macu platí asi 1:1.
- **GPU** iPhonu je 5 až 8krát slabší než GPU Mac Studia.
- EdgeTAM: enkodér a ostatní na ANE asi 25 ms, paměťová pozornost na GPU asi 50 až 70 ms, celkem
  **60 až 100 ms na snímek** (10 až 16 snímků/s). Sedí s tím, co uvádějí autoři (16 snímků/s na 15 Pro Max).
- Starší iPhony (A15, A16): odhad 2krát pomalejší. Pro ně může být lepší EfficientTAM-Ti 512.
- **Export:** analýza běží jednou, při exportu se masky jen čtou. Klip 10 s v 30 fps je asi 20 až 30 s
  analýzy. Při sledování v 15 fps (jako dnešní Custom maska) a dopočtení mezisnímků polovina.
- **Maska má 256 × 256 bodů** (výstup dekodéru) a zvětšuje se na video. Pro 4K export bude potřeba
  jemnější okraj (dnešní `refine` s feather, případně zpřesnění okraje podle obrazu).

**Co musí ověřit reálný iPhone:**
1. Doba kompilace modelu při prvním načtení (na Macu se samostatně neměřila, u SAM 2.1 pro ANE nedoběhla).
   Kompiluje se jednou, pak je v cache.
2. Skutečné ms na snímek pro ANE, GPU a mix (enkodér ANE + paměťová pozornost GPU).
3. Paměť: na Macu proces přidá asi 290 MB. Na iPhonu hlídat, aby s náhledem a dekódováním videa
   nespadl na limit (hlavně starší iPhony se 6 GB).
4. Zahřátí a baterie při dlouhém klipu (minuta a víc).

**Rychlá testovací obrazovka (popis, nestavět):** skrytá položka v Nastavení (jako dnešní ladicí věci),
vybere stažený model, pustí na 30 snímků přibaleného testovacího klipu sledování s jednotkou ANE, GPU
a mix a ukáže tabulku: načtení (ms), ms na snímek po částech, celkem, špičková paměť
(`os_proc_available_memory`), a jednu masku na posledním snímku pro kontrolu. Tlačítko "Kopírovat
výsledky" pro poslání sem. Asi 150 řádků SwiftUI, Core ML volání stejná jako v ostré funkci.

## Hosting stažení (návrh)

Stejně jako Bombo Library a stahování modelu na titulky:
- Veřejné repo, třeba `krechkry/bombo-models`, a soubor jako **GitHub Release asset**
  (`edgetam-coreml-fp16.zip`, 26 MB, Pages ani Git LFS netřeba, limit release souboru je 2 GB).
- Vedle něj `manifest.json`: verze, URL, velikost, **SHA-256**, licence, odkaz na zdroj.
  Aktuální zip z tohoto měření: SHA-256
  `38fc9448e1d141d83c0d7d9e0d38b0e9f22212baf53798b75cfb24440c9f6a75` (bude jiný po finálním převodu).
- V appce třetí `DownloadSpec` v existujícím `ModelDownload.swift` (stahování na pozadí, po kouscích,
  kontrola velikosti a SHA-256, pauza a pokračování). Hotové soubory do Application Support.
- Do zipu i do repa přibalit `LICENSE` (Apache 2.0) a `NOTICE` s větou, že jde o převod do Core ML.
- Privacy: jen obyčejné stažení souboru z GitHubu, nic o uživateli (stejný bod jako u knihovny).

## Licence pro titulky (Credits)

Do obrazovky licencí v appce:

> Magic Mask uses EdgeTAM by Meta Platforms, Inc. (https://github.com/facebookresearch/EdgeTAM),
> licensed under the Apache License 2.0. The model was converted to Core ML for BOMBOCUT.
> Copyright (c) Meta Platforms, Inc. and affiliates.

Plný text Apache 2.0 je v repu EdgeTAM (`LICENSE`). Kdyby se použil i EfficientTAM, stejná věta s
https://github.com/yformer/EfficientTAM. Licence dovoluje volné použití v placené appce i úpravy,
podmínka je přiložit licenci a uvést změny.

## Postaveno (2026-12-13, Krystof: "Postav to")

Magická maska je v appce (`Bombocut/Engine/MagicMask.swift`, `MagicTracker.swift`, panel Maska). Model pro appku
dělá `app_models.py`: EdgeTAM ve 4 částech (enkodér, hlavy masky, enkodér paměti, paměťová pozornost), paměť
s pevným místem na 7 snímků a 16 ukazatelů (prázdná místa vypne bias). Kontroly:
- Python smyčka (stejná jako Swift) proti originálu Meta: 99,99 % stejné masky (tap i tah s mínusem).
- Stejná smyčka na Core ML částech: tanečník 99,9 %, pes mimo záběr 99,6 %, schovávaná 98 %.
- Swift `MagicTracker` na Macu se skutečnými Core ML modely: 97,7 až 98,4 %, asi 60 ms na snímek.
Zip ke stažení (`edgetam-v1.zip`, 28,3 MB) a `manifest.json` jsou mimo git v
`BOMBOCUT/assets/models/magicmask/release/`, obsah repa `krechkry/bombo-models` v `bombo-models-repo/`.

## Soubory

- `track.py` sledování přes PyTorch (kvalita), `vision_baseline.swift` dnešní Custom maska
- `export_coreml.py` převod do Core ML (5 částí, kontrola proti PyTorch)
- `measure.py` rychlost, paměť, zmenšené varianty
- `compare.py` srovnání s referencí a náhledy
- `app_models.py` modely pro appku (`export`) a kontrola smyčky proti originálu (`check`)
- `results/` čísla (`coreml.json`, `quality_*.json`) a náhledy

Mimo git (`BOMBOCUT/assets/models/magicmask/`): `ckpt/` původní váhy, `coreml/` převedené modely
všech variant, `edgetam-coreml-fp16.zip` kandidát ke stažení.

Jak to zopakovat: Python 3.11 venv, `torch==2.7.0 torchvision==0.22.0 coremltools==9.0 timm hydra-core
iopath opencv-python-headless scikit-learn`, klony repo EdgeTAM, EfficientTAM a sam2 do složky v
`MM_SRC`, váhy do `MM_CKPT`. Pořadí: `track.py` (každý model a klip), `vision_baseline.swift`,
`compare.py`, `export_coreml.py`, `measure.py speed / memory / compress`.
