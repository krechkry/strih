# Upscaler: průzkum pro 1.6

Průzkum 2026-12-23 (Krystof: "do 1.6 bych rád měl přímo v bombocutu upscaler", open source modely použitelné v naší appce, když to bude na mobil moc těžké, tak aspoň na Mac). Nic není postavené, modely nejsou stažené, čeká na Krystofovo ano. Čísla jsou z cizích stránek, u nás zatím nezměřená, pokud není napsáno jinak.

## Podmínky pro nás
Offline, žádný server, licence pro prodávanou appku pod GPLv3, malé do appky, nevymýšlet si věci v obličejích a textu, neblikat mezi snímky, zvládnout to na iPhonu.

## Kandidáti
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

## Co jsme zjistili sami (Mac Studio M2 Ultra, macOS 27.0.1)
- Apple Super Resolution: jen 4x, vstup nejvýš 1920 x 1080. Obraz na výšku (720 x 1280 i 1080 x 1920) odmítne, musel by se otočit o 90 stupňů. Model na Macu není stažený.
- Rychlá varianta od Applu (Low Latency): vstup nejvýš 720p a jen 1.5x, u menších i 2x. Na 4K nestačí.
- Obojí chce macOS 26 nebo iOS 26, my podporujeme iOS 18. Na iPhonu podle cizích projektů až od iPhonu 15 Pro, od Applu nepotvrzeno.

## Co čekat
- Pomůže u starých videí, 720p a 1080p záběrů ve 4K projektu, silných výřezů a GIFů. U dobrého záběru je rozdíl malý (v jednom měření jen o 7 až 16 % víc jemných detailů než obyčejné zvětšení). Neostrý nebo rozmazaný záběr neopraví.

## Návrh
- Nástroj **Zvětšit rozlišení** na klipu, vrstvě a fotce: 2x nebo 4x, posuvník Síla (míchání s originálem) a Odšumit. Počítá se jednou na pozadí a uloží se jako nový soubor, jako Pozpátku. Originál zůstává. Předem ukázka na jednom snímku a odhad času.
- **iPhone:** malý přibalený model, jen vybraný kousek klipu. Když měření ukáže, že se telefon přehřívá nebo je to moc pomalé, zůstane na fotkách a krátkých klipech, nebo jen na Macu.
- **Mac:** Real-ESRGAN vždycky, Apple jako rychlejší volba na macOS 26 a novějším.
- **Android:** až podle výsledku na iPhonu, stejný model přes ONNX.
- LOG a HDR: modely čekají běžný obraz, takže buď zvětšovat jen jas, nebo po převodu. Vyzkoušet.

## Další krok: srovnání
Stejné záběry (staré video, výřez ze 4K, obličej, text, listí, LOG, GIF) přes obyčejné zvětšení, PiperSR, Real-ESRGAN a Apple. Měřit čas, paměť, blikání, obrázky vedle sebe pro Krystofa. Potřebuje stáhnout PiperSR (0.9 MB, Hugging Face), Real-ESRGAN general-x4v3 (asi 5 MB, GitHub autorů) a model Applu (asi 66 MB, stáhne macOS).

## Zdroje
- Měření Apple, Real-ESRGAN a dalších na Macu: https://github.com/tsonubin/metafx-upscale
- PiperSR: https://huggingface.co/ModelPiper/PiperSR-2x
- Real-ESRGAN: https://github.com/xinntao/Real-ESRGAN, verze pro Apple https://huggingface.co/coreai-community/Real-ESRGAN-CoreAI
- SeedVR2: https://github.com/ByteDance-Seed/SeedVR, FlashVSR: https://github.com/OpenImagingLab/FlashVSR, RelayVSR: https://docs.comfy.org/tutorials/utility/relayvsr
- Apple na iPhonu (cizí projekt): https://github.com/zxiang739-lab/iOSq
