# Android

Kód je ve složce `android/` (Kotlin, Media3), sdílené testovací fixtures v `shared/`. iPhone appka je vzor, Android ji kopíruje soubor po souboru.

- Podrobný stav každého souboru: [../android/PORTING.md](../android/PORTING.md) (Swift soubor, jeho Kotlin dvojče, iOS commit, stav).
- Kredity modelů: [../android/model-credits.md](../android/model-credits.md).
- CI: `.github/workflows/android.yml`, `android-captions.yml`, `parity.yml` (parity testy hlídají, že Android počítá stejně jako iOS).
- Google Play (účet, test, texty do obchodu, co chybí v buildu): [google-play.md](google-play.md).
- Nákup: Play Billing, trial drží telefon (Play má trial jen pro předplatné), jednorázový produkt `cz.krechler.bombocut.full`.

Plán Androidu (`android-plan.md`) a test titulků (`android-captions-real-test.md`) jsou v claude.ai Projektu. Až budou v `project-docs/`, shrnout sem.

## Parita s iOS 1.5.2: soupis rozdílů (2026-12-22, `v1.5` 8b9bb69e, doplněno 2026-12-23 o iOS 1.5.2 40 a 41)
Zdroj: porovnání skutečného kódu obou appek, `docs/changelog.md` a předávacích poznámek iOS 1.5 až 1.5.2. Cesty iOS jsou pod `Bombocut/`, Android pod `android/app/src/main/java/cz/krechler/bombocut/`.
Velikost: S = do hodiny, M = půl dne, L = den a víc lidské práce. Stav: `chybí`, `část` (něco je), `hotovo` (postavené a zkoušené testy nebo na emulátoru, ne na telefonu), `jinak` (na Androidu jinou cestou, důvod je v řádku).
Pořadí stavby: M (projekt z iPhonu se otevře špatně nebo ztratí data), N (novinky 1.5.2), pak R, V, T, E, H, Z, C, B.

Sloupec "Android dnes" říká, jak to bylo při soupisu 22. 12. Co je hotové a čím se to liší od iPhonu, je pod tabulkami v části "Co je na Androidu jinak".

### M: projekt z iPhonu a data
| Kód | Funkce | iOS soubor | Android dnes | Vel. | Stav |
|---|---|---|---|---|---|
| M-01 | Efekty Gaussian Blur, Invert Color, Wiggle a nová pole VHS v uloženém projektu | Model/ClipFX.swift | efekt se při uložení smazal ze souboru | S | hotovo |
| M-02 | Roztažení, kotva a 3D mezi klíčovými snímky | Model/Models.swift, Look.swift | `Look.lerp` nese jen x, y, zoom, rotaci, nový klíčový snímek zbytek ztratí | S | hotovo |
| M-03 | De-squeeze, Spin, Area, nota u beatů přežijí rozdělení a duplikaci | struktury se kopírují celé | nové id = neznámá pole pryč | S | hotovo |
| M-04 | Maska typu Magic Mask zůstane v souboru (nástroj je do 1.6 skrytý) | Model/Motion.swift | při uložení se přepíše na Osobu | S | hotovo |
| M-05 | Neznámá pole v seznamu dalších efektů | - | párují se podle pořadí, po změně pořadí skončí jinde | S | hotovo |
| M-06 | Ořez začátku a konce videa ve vrstvě | Editor/EditorModel.swift overlayTimingCore | záběr se posune, klíčové snímky ujedou, konec jde za délku záběru | S | hotovo |
| M-07 | Chybějící soubor klipu: tmavý obraz "Clip missing", zbytek hraje a exportuje | Engine/MissingClip.swift | celý projekt nehraje | M | hotovo |
| M-08 | Klipy pozpátku v .bbc (iOS je vynechá a po otevření udělá znovu) | Model/ProjectFile.swift | klip chybí | M | hotovo |
| M-09 | Přechod nebo vrstva AutoMix s novou hodnotou z budoucí verze neskryje projekt | `try?` | projekt zmizí ze seznamu | S | hotovo |
| M-10 | Staré robo skladby se nehrají (iOS je při otevření odebere) | Engine/MusicFeature.swift | hrají | S | hotovo |
| M-11 | Zavřený Stack se při přesunu nerozpadne | Editor/TimelineView.swift | klip ze Stacku vypadne | M | hotovo |
| M-12 | Klip s křivkou, Fill, ztlumení a rychlost v posuvnících vrstvy píšou do klíčového snímku | Editor/TransformEdits.swift | Opacity a Scale vrstvy píšou mimo klíčový snímek, nic se nezmění | S | hotovo |
| M-13 | Projekt z novější verze: jen k prohlížení, nebo Upravit kopii, originál se nikdy nepřepíše. Projekt nese `format` a `needs` | Model/ProjectFormat.swift, Home/NewerProject.swift | upravoval se a neznámé věci zmizely | L | hotovo |
| M-14 | Neznámá pole v každém objektu (i slova, styly, keyframy, efekty) přežijí otevření, střih, kopii, Zpět, uložení i .bbc. Známé pole s neznámou hodnotou se vrátí do souboru | Model/KeepUnknown.swift | jen klipy, vrstvy, zvuky a Stacky | L | hotovo |
| M-15 | Video, které projekt jmenuje kdekoli (i v neznámém poli), se nesmaže. Projekt, který nejde přečíst, je vidět na Domů | Model/Storage.swift, Model/ProjectFile.swift | úklid ho mohl smazat, projekt ze seznamu zmizel | M | hotovo |
| M-16 | Styly titulků, texty, filtry a sady efektů se čtou po jedné, nečitelná zůstane v souboru | Model/SyncedLists.swift | jedna nečitelná vyprázdnila celý seznam | S | hotovo |

### N: novinky 1.5.2
| Kód | Funkce | iOS soubor | Android dnes | Vel. | Stav |
|---|---|---|---|---|---|
| N-01 | Rozmazání (Gaussian Blur) | Engine/FXRenderer.swift | - | M | hotovo |
| N-02 | Převrátit barvy (R, G, B) | Engine/FXRenderer.swift | - | S | hotovo |
| N-03 | Wiggle | Engine/WiggleRenderer.swift | - | M | hotovo |
| N-04 | Nové VHS (páska, písmo, datum natočení záběru) | Engine/VHSRenderer.swift, VHSFont, RecordedDate | starý vzhled | L | hotovo |
| N-05 | Efekty na vrstvách s průhledností bez okrajů | Engine/LayerAlpha.swift | tmavý lem, jiný výpočet na procesoru | L | hotovo |
| N-06 | Stín na zemi z celé vrstvy i mimo obraz | Engine/FXRenderer.swift | jen z viditelné části | M | hotovo |
| N-07 | Uložené skupiny efektů v Oblíbených | Model/FXFavoriteStacks.swift | - | M | hotovo |
| N-08 | Vrstva úprav: oblast (obdélník, elipsa, lidé, subjekt), okraj, obrátit, Track | Model/AdjustArea.swift, Engine/AdjustmentFX.swift, Editor/AdjustAreaSheet.swift | - | L | hotovo |
| N-09 | Vrstva úprav: Cenzura 1 a 2, Stop motion, Dlouhá závěrka | Engine/AdjustmentFX.swift | nic se nekreslí, tvář je vidět | L | hotovo |
| N-10 | Křivková maska: kreslení, body, zavření, bod na čáru, dvojťuk odebere | Model/CurveMask.swift, Editor/CropSheet.swift | kreslení se zavře po zvednutí, táhnou se body | M | hotovo |
| N-11 | Lupa v náhledu kolem prstů, posun dvěma prsty | Editor/ViewZoom.swift | - | M | hotovo |
| N-12 | Základní GIFy kreslené v kódu (`basic.*`) | Engine/BasicGifs.swift | vrstva se vůbec nekreslí | L | hotovo |
| N-13 | Panel GIFů: Moje, Oblíbené, Bombo, Základní, srdíčka | Model/GifLibrary.swift | seznam samolepek | M | hotovo |
| N-14 | Vlastní GIFy a "Vytvořit vlastní" | Model/MyGifs.swift, Engine/GifMaker.swift, Editor/GifMakerSheet.swift | - | L | hotovo |
| N-15 | Výběr klipů přejetím, podržet a sjet, haptika | Editor/TimelineView.swift | jen ťukání | M | hotovo |
| N-16 | Členové Stacku jen přes Vrstvy, bez "Join stack" | Editor/StackEdits.swift | jen vrstvy, tlačítko zůstává | M | hotovo |
| N-17 | Odebrat ticho: nový panel, kolečko s čísly, Sloučit do Stacku | Editor/SilenceSheet.swift | starý panel, bez spousty voleb | M | hotovo |
| N-18 | Přichytávání přesně na hrany klipů | Model/TimelineSnap.swift | hrubé, bez čáry a ťuku | M | hotovo |
| N-19 | Velká plocha tlačítka přechodu | Editor/TimelineView.swift CutButtons | 38 dp | S | hotovo |
| N-20 | LOG při importu: rozpoznat a zeptat se | Home/LogFootage.swift | - | M | hotovo |
| N-21 | Sony S-Log3: poznat při importu, převod podle Sony, filtry v záložce LOG, formát kamery, který telefon neumí | Import/SonyLog.swift, Model/SLog3.swift, Import/CameraVideo.swift | - | M | hotovo |
| N-22 | LOG a kontrola formátu i u videa přidaného jako vrstva nebo vloženého ze schránky | Home/LogFootage.swift | jen u klipů | S | hotovo |

### R: vykreslování
| Kód | Funkce | iOS soubor | Android dnes | Vel. | Stav |
|---|---|---|---|---|---|
| R-01 | 3D (náklon, hloubka, perspektiva, zadní strana) a kotva | Model/Card3D.swift, Engine/FrameCompositor.swift | nekreslí se, obraz je plochý | L | hotovo |
| R-02 | Roztažení X/Y na vrstvách a na vrstvách ve Stacku | Engine/OverlayRenderer.swift | jen klipy a Stack | M | hotovo |
| R-03 | De-squeeze (anamorfní záběry) | Editor/TransformEdits.swift | zmáčknuté | M | hotovo |
| R-04 | Spin-That-Shit | Model/Spin.swift | - | M | hotovo |
| R-05 | Pořadí vrstev podle řádků (video nad textem), vrstva úprav mění jen to pod sebou, prolnutí video vrstev | Engine/OverlayRenderer.swift | videa vždy pod texty, prolnutí videa jako Normální | L | hotovo |
| R-06 | Titulky nad vrstvami | Engine/FrameCompositor.swift | pod texty a obrázky | S | hotovo |
| R-07 | Samolepka s prolnutím | Engine/OverlayRenderer.swift | zmizí | S | hotovo |
| R-08 | Cenzura obličejů, lidí a očí na obrázku ve vrstvě | Engine/OverlayRenderer.swift | necenzurováno | M | hotovo |
| R-09 | Vrstva za subjektem i pro video vrstvu | Engine/OverlayRenderer.swift | jen texty a obrázky | M | hotovo |
| R-10 | Vrstva úprav: filmové efekty (vinětace, zrno, záře) | Engine/OverlayRenderer.swift | jen barvy | S | hotovo |
| R-11 | Otřesy kamery: motion blur na vrstvách, okraje pozadím projektu | Engine/FXRenderer.swift | část | S | hotovo |
| R-12 | Filmové efekty na textu, Upravit a Filtr na samolepce | Engine/OverlayRenderer.swift | - | S | hotovo |
| R-13 | Obrázek z fotky otočené značkou EXIF | Engine/OverlayRenderer.swift | na boku | S | hotovo |
| R-14 | Přechody Flash, Shake, Light Leak, Glitch: tvrdý střih | Engine/CutStyleRenderer.swift | přes prolnutí | M | hotovo |
| R-15 | Subject Slide In | Engine/CutStyleRenderer.swift | posune se celý klip | L | hotovo |
| R-16 | Flash Mask: náběh, klip bez postavy, živá maska po střihu | Engine/CutStyleRenderer.swift | posuvník nic, bílý ovál | S | hotovo |
| R-17 | Červený snímek před Negativem | Engine/CutStyleRenderer.swift InvertCut | nutno ověřit | S | hotovo |
| R-18 | Zoom a pop pod plnou velikost: zrcadlené okraje | Engine/FrameCompositor.swift | černý okraj | S | hotovo |
| R-19 | Vzhled přechodu jen na klipech, ne na vrstvách nad nimi | Engine/FrameCompositor.swift | bliká i video vrstva | M | hotovo |
| R-20 | Stack: efekty, animace, maska a Track i na jeho vrstvách, motion blur pohybu Stacku | Engine/FrameCompositor.swift | jen poloha a barvy | L | hotovo |
| R-21 | Efekty klipu v pořadí na hotovém obraze | Engine/FrameCompositor.swift | část před umístěním | M | hotovo |
| R-22 | Klíčované filmové efekty se mění v čase | Engine/FrameCompositor.swift | hodnota ze začátku klipu | S | hotovo |
| R-23 | Smooth Cut, plynulé zpomalení, motion blur | Apple optický tok | prolnutí snímků | L | jinak: Apple framework (VTFrameProcessor), na Androidu není |
| R-24 | Vestavěná písma titulků | systémová písma Applu | nejbližší písmo telefonu | S | jinak: písma Applu se nesmí přibalit |

### V: náhled
| Kód | Funkce | iOS soubor | Android dnes | Vel. | Stav |
|---|---|---|---|---|---|
| V-01 | Prsty na obraze: posun, zoom, otočení klipu, vrstvy, Stacku i titulků, čáry a čísla | Editor/Preview.swift, EditorModel.swift | - | L | hotovo |
| V-02 | Ťuk na obraz = Play, ťuk na vybraný text = psaní | Editor/Preview.swift | - | S | hotovo |
| V-03 | Přehrávač přes celou obrazovku | Editor/Preview.swift | - | M | hotovo |
| V-04 | Otevřený panel: přejetí po obraze posouvá čas uvnitř položky, Play dokola | Editor/Preview.swift | - | M | hotovo |
| V-05 | Před a po (podržet oko) | Editor/Preview.swift | - | S | hotovo |
| V-06 | Rámeček kolem vybrané věci | Editor/Preview.swift | - | S | hotovo |
| V-07 | Lupa u kapátka | Editor/Preview.swift | - | S | hotovo |
| V-08 | AutoZoom rámečky: čáry, rohy, popisky | Editor/Preview.swift | část | S | hotovo |
| V-09 | Track: úprava rámečku, Znovu, oprava ztraceného | Editor/EditorView.swift | začne hned po ťuknutí | M | hotovo |
| V-10 | Rozložení sociálních sítí a vodítka: vypínač, podržet | Editor/EditorView.swift | jen přepínání | S | hotovo |
| V-11 | Prohlížeč ořezu (snímek hrany v náhledu) | Editor/Preview.swift | - | M | hotovo |
| V-12 | Obraz po Rozdělit a po smazání ukazuje čas přehrávací hlavy | na iPhonu chyba není | obraz ze špatného místa, někdy o vteřiny dál, nebo jen barva pozadí | M | hotovo |

### T: timeline
| Kód | Funkce | iOS soubor | Android dnes | Vel. | Stav |
|---|---|---|---|---|---|
| T-01 | Zvukové vlny na klipech, zvucích a video vrstvách | Editor/TimelineView.swift | nikde | M | hotovo |
| T-02 | Roll (podržet hranu a posunout střih) | Editor/TimelineView.swift | - | M | hotovo |
| T-03 | Napsat přesnou délku druhým prstem | Editor/EditorModel.swift | - | M | hotovo |
| T-04 | Ořez: o kolik, pruh, červená na konci záběru, playhead na hranu | Editor/TimelineView.swift | - | S | hotovo |
| T-05 | Posun po celých snímcích, setrvačnost, rolování u kraje | Editor/TimelineView.swift | část | M | hotovo |
| T-06 | Fade, časy na pravítku, značky ztlumení a délky | Editor/TimelineView.swift | část | S | hotovo |
| T-07 | Stack: rámeček, zámek, klíčové snímky, ořez zavřeného | Editor/TimelineView.swift | jen pruh | M | hotovo |
| T-08 | Přesun klipu: timeline se oddálí, ostatní uhnou | Editor/TimelineView.swift | klip jen plave | M | hotovo |
| T-09 | Vrstva nahoru a dolů do jiného řádku, podržet a táhnout | Editor/TimelineView.swift | - | M | hotovo |
| T-10 | Barvy vrstev, smyčky GIFu, uříznutá část | Editor/TimelineView.swift | šedé | S | hotovo |
| T-11 | Rychlá nabídka nad klipem a Stackem | Editor/TimelineView.swift | - | M | hotovo |
| T-12 | Titulky: posun a ořez řádku, vytáhnout jako text, slova v čase | Editor/TimelineView.swift | - | M | hotovo |
| T-13 | Slip přímo na pásu | Editor/TimelineView.swift | posuvník v panelu | S | hotovo |
| T-14 | Ťuk na kosočtverec skočí na klíčový snímek, značka vypnutého, beaty | Editor/TimelineView.swift | - | S | hotovo |
| T-15 | Klávesové zkratky a myš | Editor/EditorView.swift | - | M | hotovo |
| T-16 | Titulky, vrstvy a zvuky drží po střihu na svém záběru, zvětšené slovo zůstane zvětšené | Model/FollowFootage.swift | řádek končil střihem, zvětšení se ztratilo | M | hotovo |
| T-17 | Dlouhý klip se s kratším sousedem prohodí až za jeho půlkou | Editor/TimelineMoves.swift | hned po podržení | S | hotovo |
| T-18 | Rychlý Stack: keyframy, Track a stabilizace samotného Stacku zůstanou na svých momentech, když klip přibude nebo odejde | Editor/StackEdits.swift | posunuly se | S | hotovo |

### E: panely
| Kód | Funkce | iOS soubor | Android dnes | Vel. | Stav |
|---|---|---|---|---|---|
| E-01 | Transform na vrstvě: X, Y, rotace, roztažení, Fill, 3D, kotva, zrcadlo | Editor/TransformSheet.swift, ThreeDSheet.swift | jen Opacity a Scale | L | hotovo |
| E-02 | AutoZoom panel na vrstvě | Editor/EasingSheet.swift | kreslí se, panel chybí | S | hotovo |
| E-03 | Posuvníky mění obraz živě, ťuk na číslo = psaní | Editor/TransformSheet.swift | až po zvednutí | S | hotovo |
| E-04 | Stack Transform: klíčové snímky, vynulování | Editor/TransformSheet.swift | - | S | hotovo |
| E-05 | Zavřít panel ťuknutím vedle, Zpět u panelu, vložit ze schránky | Editor/EditorView.swift | - | M | hotovo |
| E-06 | Crop: Vynulovat, mřížka, obrys celého obrazu | Editor/CropSheet.swift | - | S | hotovo |
| E-07 | Rychlost: bod na playheadu, popisky, dvojťuk | Editor/SpeedSheet.swift | - | S | hotovo |
| E-08 | Zvuk z videa i u klipu s křivkou rychlosti | Editor/EditorView.swift | tlačítko skryté | M | hotovo |
| E-09 | Lišta výběru: Vše, počet, "This one can't take it." | Editor/EditorView.swift | část | S | hotovo |
| E-10 | Zrušit Pozpátku, mazání titulků řádek nebo stopa, podržet + Overlay | Editor/EditorView.swift | - | S | hotovo |
| E-11 | Basic a Advanced | Home/UIMode.swift | vždy vše | M | hotovo |
| E-12 | Oblast v liště vedle Track a v jeho barvě, nápověda při výběru místa mluví o oblasti | Editor/ToolGroups.swift | na konci bez barvy | S | hotovo |

### H: domů, nastavení, import, export
| Kód | Funkce | iOS soubor | Android dnes | Vel. | Stav |
|---|---|---|---|---|---|
| H-01 | Obrazovka Nastavení (jazyk, výchozí hodnoty, jazyky titulků, o aplikaci) | Home/UIMode.swift, DefaultsSettings.swift, AboutView.swift | jen Úložiště | L | hotovo |
| H-02 | Úvod při prvním spuštění | Home/Onboarding.swift | jen nákup | M | hotovo |
| H-03 | .bbc: procenta, zrušit, málo místa, poškozený soubor, plný disk | Model/ProjectFile.swift, Storage.swift | nejspíš spadne | M | hotovo |
| H-04 | .bbc z e-mailu a Souborů (Otevřít v), víc najednou, sdílet víc projektů | Home/HomeView.swift | jen jedno tlačítko | M | hotovo |
| H-05 | "Missing: n", řazení si pamatuje, čekání na síť | Home/HomeView.swift | - | S | hotovo |
| H-06 | Import: postup u každého souboru, zrušit, co se nepovedlo, duplikáty | Home/ImportWait.swift, Import/ | v editoru nic | M | hotovo |
| H-07 | Vlastní galerie | Home/MediaPicker.swift | systémový výběr | L | jinak: Google Play nepovoluje plný přístup ke galerii, když stačí systémový výběr |
| H-08 | Staré formáty kamer (.mts, .avi, .mkv, .webm) | Import/ | co umí telefon | L | jinak: viz rozhodnutí |
| H-09 | Export: obrazovka nezhasne, Zpět ho nezruší | Editor/Sheets.swift | zhasne, zruší | S | hotovo |
| H-10 | Export: hotovo se Sdílet, postup s kroky, chyba s radou, zaseknutý export, psaný datový tok | Editor/Sheets.swift, Engine/Exporter.swift | pruh a procenta | M | hotovo |
| H-11 | Úložiště: Vyčistit vše, nepoužitá videa, úklid po startu | Home/StorageView.swift | část | M | hotovo |
| H-12 | Lehké přehrávací kopie, šetřič baterie, hudba z jiných appek | Home/UIMode.swift | - | L | hotovo |
| H-13 | iCloud, světlé .bbc z iCloud Photos, Nedávno smazané | - | - | - | jinak: jen Apple |
| H-14 | České tvary počtů (4 klipy, 5 klipů) | na iPhonu zatím chybí | "4 klipů" | S | hotovo, jen Android |

### Z: zvuk
| Kód | Funkce | iOS soubor | Android dnes | Vel. | Stav |
|---|---|---|---|---|---|
| Z-01 | Knihovna zvuků v2: okno Hudba a Efekty, kategorie, srdíčka | Editor/, poznámka knihovna-v2 | stará | L | hotovo |
| Z-02 | Beaty: nota u zvuku, pruh se značkami, BPM | Editor/BeatsSheet.swift | jen zapnuto a vypnuto | S | hotovo |
| Z-03 | BPM projektu: psaní, nota, posun, BPM z hudby | Editor/BeatsSheet.swift | část | S | hotovo |
| Z-04 | Auto Mix: vypnuté zvuky vynechat, pamatovat platformu | Editor/AutoMixSheet.swift | část | S | hotovo |
| Z-05 | Voiceover: rostoucí pruh, 3-2-1, uložit při hovoru | Editor/VoiceoverEdits.swift | část | M | hotovo |
| Z-06 | Fade zvuku do 5 s | Editor/MotionBlurSheet.swift | do 3 s | S | hotovo |
| Z-07 | Čištění hluku DeepFilterNet3, Audio Mix, Enhance | - | GTCRN | - | jinak: rozhodnuto dřív (docs/decisions.md) |

### C: titulky
| Kód | Funkce | iOS soubor | Android dnes | Vel. | Stav |
|---|---|---|---|---|---|
| C-01 | SRT: odhad jazyka | Model/CaptionImport.swift | jazyk stopy | S | hotovo |
| C-02 | VHS titulky: měkké rozmazání | Engine/CaptionRenderer.swift | - | S | hotovo |
| C-03 | Titulky na obraze kdykoli jsou vybrané, s rotací | Editor/Preview.swift | jen v panelu | S | hotovo |
| C-04 | Nejistá slova podle slovníku | Engine/Speech.swift | - | L | jinak: model na Androidu nedává jistotu po slovech |

### B: Bombo
| Kód | Funkce | iOS soubor | Android dnes | Vel. | Stav |
|---|---|---|---|---|---|
| B-01 | Průvodce Bombo: tlačítko, uvítání, hledání, hotové odpovědi, ukázky v appce | Helper/ (14 souborů, 5 184 řádků, Knowledge.json) | - | L | hotovo |
| B-02 | Volné odpovědi | Helper/HelperAsk.swift | - | - | jinak: Apple Intelligence |

### Co je na Androidu jinak (a proč)
- Obraz skládá jeden vlastní vykreslovač v OpenGL (`engine/Stage*.kt`), stejné kroky ve stejném pořadí jako iOS `FrameCompositor`. Srovnané snímek po snímku se stejným projektem vykresleným iOS kódem na Macu: běžný rozdíl do 3 z 255 (dělá ho převod barev videa).
- Obličeje a oči hledá Android přibaleným modelem BlazeFace (`engine/FaceFinder.kt`, 213 KB, běží v telefonu), Apple Vision tu není. Podívá se na celý snímek, na jeho výřezy se zrcadleným okrajem a pak zblízka na každý nález. Změřeno 2026-12-23 na volných fotkách NASA proti Apple Vision, 36 obličejů: dřívější nástroj telefonu našel 14, BlazeFace 36. Nakloněné o 45 stupňů 0 a 32, ztmavené 12 a 32, šedé jako LOG 13 a 36, rozmazané pohybem 9 a 23. Hodně rozostřený nebo zakrytý obličej může minout, před exportem cenzuru vždy pustit.
- Lidi, hlavní objekt a obličeje pod vrstvou úprav hledá náhled při přehrávání na pozadí, takže maska jde o chvilku pozadu. V pauze a v exportu sedí na snímek.
- Smooth Cut, plynulé zpomalení a Motion blur klipu: bez optického toku od Applu, míchají se snímky (R-23).
- Únik světla se počítá ve čtvrtinovém rozlišení (stejný vzhled, rychlejší).
- Výchozí písmo je písmo telefonu (R-24).
- Bombo nemá volné odpovědi (B-02), průvodce přeskočí krok, jehož ovládání Android nemá.
- Cenzura hledá obličeje a oči jedním průchodem, uloží obojí najednou. "Hlavní objekt" hledá vlastní model Androidu, výřez se může od iPhonu lišit.
- HDR export: na iPhonu je v HDR klíčovaný klip ze čtvrtiny průhledný a VHS o čtvrtinu tmavší než v náhledu (chyba iOS), Android drží vzhled z náhledu.
- Lehká kopie 10bitového záběru pro náhled je osmibitová (na iOS desetibitová), export jede z originálu.
- Import videí je přes systémový výběr (H-07), iCloud věci nejsou (H-13), HDR klipy nedostávají lehkou kopii.

## Skupina a timeline podle iOS 1.6 05 (2026-12-24)

- [x] **Skupina z jakýchkoliv dvou médií:** `Project.stackOf` (`model/Stack.kt`), tlačítko podle `stackableCount`, Vše vybere u jednoho klipu i vrstvy.
- [x] **Timeline začíná a končí textem, fotkou, videem nebo GIFem:** `model/Gap.kt` (stejná pravidla jako `Bombocut/Model/Gap.swift`), společná čísla `shared/parity/gaps.json`, `GapParityTest` a `GapTest`. Prázdné místo se kreslí v `TimelineBlocks.kt` (`GapBlock`), vybírá se ťuknutím, Bez mezery nebo koš ho zavře. Prázdný projekt na Domů.
- **Jinak než na iPhonu:** vybraná mezera se drží zvlášť (`gapID`, `selectedGap`), ne ve `selectedClipID`, aby na ni nesáhl žádný nástroj klipu. Mezeru přehrává stejný náhradní klip jako chybějící video, vypnutý, takže je vidět jen pozadí.
- **Zkoušeno v emulátoru:** projekt s mezerami jako z Macu (délka, počet klipů, nic nechybí), výběr a zavření mezery, vytažení textu před první klip prstem, export do souboru (titul na pozadí, pak klipy).

## Převzít z iOS 1.6: drobnosti z Macu (2026-12-25)
- [ ] Stabilizace Na objekt: Android objekt drží postaru (vyhlazená dráha, zoom kolem středu). Nové držení je v iOS `FrameCompositor.following` a `Tracking.curve` (`hold`), pole nese s sebou.
- Na Androidu už je: konec věty a začátek další u jednořádkových titulků nejsou spolu (`CaptionCutter.kt`, `CaptionSentencesTest`).
- Ověřit a případně převzít: titulky po Odstranit ticho (slovo, které začíná kousek v pauze, zůstane, `CaptionPauses.swift`), vlastní hlasitost závěrečné karty (`CompositionBuilder.swift`), věc přilepená na Macu k videu na vyšší stopě (`Pin.swift`, `LayerClip.swift`).

## Převzít z iOS 1.6: víc timelin z Macu (2026-12-24)

- [ ] Projekt z Macu s víc timelinami: Android ukáže první, ostatní nese s sebou jako pole, které nezná, a jejich soubory při úklidu poznává podle jména. Chybí jen řádek "Další timeliny na Macu" v seznamu a převzetí `Bombocut/Model/Timelines.swift` (velikost projektu a chybějící soubory ze všech timelin).

## Převzít z iOS 1.6: křížky a fajfky (2026-12-24)

- [ ] Jedno tlačítko pro zavření panelů a menu: tmavé skleněné kolečko, tenký okraj, limetková ikona. V panelu 36, na celé obrazovce 44, dotyk vždy aspoň 44 (na Androidu 48).
- [ ] Křížek, když zavření nic nepotvrdí, fajfka, když změny už platí. Ikona se přepne, jakmile jsou titulky, stabilizace, tracking nebo Auto Mix hotové. Celá tabulka je v [decisions.md](decisions.md), 2026-12-24. Pravidlo v kódu: `EditorSheet.end` v `Bombocut/App/EndButton.swift`.
- [ ] TalkBack čte Zavřít, nebo Hotovo. Bombo u panelu s křížkem říká "Ťukni na křížek", texty už jsou ve společném `Localizable.xcstrings`. Staré texty "Tap Done to close Storage." a "Tap Done to close Settings." v něm zůstaly jen kvůli Androidu, pak je smazat.
- [ ] Ikony u Stacku: Vrstvy mají malé plus vpravo nahoře, Otevřít skupinu má vrchní vrstvu pootevřenou (vlevo leží, vpravo je nahoře). Body kresby jsou v `Bombocut/Editor/StackIcons.swift`. V liště i v rychlé nabídce, Zavřít skupinu, Stack a Odskupit beze změny.

## Převzít z iOS 1.6: rozmazané video a Záře v Pozadí (iOS 1.6 19, 2026-12-27)
Do té doby Android projekt s nimi (`background.blur`, `background.glow`) otevře jen k prohlížení nebo jako kopii. Pravidla jsou v [decisions.md](decisions.md).
- [ ] **Pole** `backdrop` v projektu: `kind` (`color`, `blur`, `glow`), `blur` 0 až 1, `zoom` 1 až 3, `reach` 0 až 1, výchozí 0,5, 1 a 0,5. Samé výchozí = pole chybí. Obě jména do `ProjectFormat.supported` a `needed`
- [ ] **Čísla** v `Model/Backdrop.swift`: rozmazání, dosah, zhasínání (`strength`) a okamžiky, ze kterých se míchá klid v čase (`moments`)
- [ ] **Kreslení** podle `Engine/BackdropRenderer.swift`, malé obrázky barev podle `Engine/GlowSamples.swift`, zapojení ve `FrameCompositor.clipImage` a `stackLayer`. Testy podle `BackdropTests`
- [ ] Panel: šedý přepínač Barva, Rozmazané video, Záře
- [ ] Bombo je zatím na Androidu nenabízí, po převzetí upravit `beforeColorLayer` v `HelperKnowledge.kt` a řádek v `HelperTest`

## Převzít z iOS 1.6: písma (iOS 1.6 18, 2026-12-27)
Pravidla jsou v [decisions.md](decisions.md), iOS kód v `Model/FontCatalog.swift`, `Editor/FontSearch.swift` a `Editor/FontPicker.swift`.
- [ ] Import: známé písmo vybrat (PostScript jméno, řez ve `fvar`, tabulka `legacy`), stejné jméno souboru s jiným písmem nepřeskočit potichu, krátké hlášky. Testy podle `FontImportTests`
- [ ] Hledání podle názvu ve všech písmech naráz i s řezem ("figtree extrabold"). Výpočet je celý ve `FontSearch.find`, testy podle `FontSearchTests`
- [ ] Knihovna písem vytažená nahoru skoro na celou obrazovku, po výběru písma zase malá
- [ ] Bombo hledání zatím na Androidu nenabízí, po převzetí smazat `findsFonts` v `HelperKnowledge.kt` a jeho řádek v `HelperTest`

## Převzít z iOS 1.6: Přidat u titulků (iOS 1.6 17, 2026-12-27)
Tlačítko Přidat hned za Rozdělit vloží na bílou čáru prázdný titulek a otevře psaní. Pravidla jsou v [decisions.md](decisions.md).
- [ ] Výpočet podle `Model/Captions.swift`: `freePlace`, `addBlank`, `keep` (nové nařezání a překlad nesmí prázdný titulek smazat) a `isBlank` (nekreslí se, není v SRT). Testy podle `AddCaptionTests`
- [ ] Tlačítko v liště titulků, šedé, když není místo. "Add" patří v `ToolGroups.kt` k `cut`
- [ ] Bombo ho zatím na Androidu nenabízí, po převzetí smazat `addsCaption` v `HelperKnowledge.kt` a jeho řádek v `HelperTest`

## Převzít z iOS 1.6: barevná kolečka (iOS 1.6 16, 2026-12-27)
Do té doby Android projekt s kolečky (`adjust.wheels`) otevře jen k prohlížení nebo jako kopii a kolečka nenakreslí.
- [ ] **Pole** `wheels` v Úpravách: devět čísel, x, y a jas Stínů, pak Středních tónů, pak Světel. Barva je bod v kruhu o poloměru 1, úhel je odstín (0 červená, 60 žlutá, 120 zelená). Samé nuly = pole chybí. Mezi keyframy se míchá číslo po čísle. `adjust.wheels` do `ProjectFormat.supported` a do `needed` (klip, vrstva, skupina, keyframe i uložený look ve filtru).
- [ ] **Výpočet** (`Bombocut/Model/ColorWheels.swift`, `WheelMath`): převzít řádek po řádku, v sRGB, bez ořezu na 0 až 1. Shodu hlídat proti `shared/parity/wheels.json`.
- [ ] **Vykreslení** (`EffectsRenderer.wheels`): třetí krok po křivkách a HSL. U LOG záběru s filtrem, který převádí, až po něm. Neutrální kolečka = žádný krok.
- [ ] **Panel** (`Bombocut/Editor/ColorWheelPad.swift`): třetí volba Kolečka, tři kolečka vedle sebe s posuvníkem jasu, tažení podle `WheelDrag`, značka na Křivky, HSL a Kolečka, když je tam něco změněné.
- [ ] **Bombo:** po přenesení smazat `beforeWheels` v `helper/HelperKnowledge.kt`.
- Rychlá kontrola: stejné případy jako `Tests/ColorWheelsTests.swift`.

## Převzít z iOS 1.6: Úpravy na LOG záběrech (iOS 1.6 04, 2026-12-24)
Na iPhonu je to na `v1.6`. Rozhodnutí a důvody: [decisions.md](decisions.md).
Dokud to Android nemá, projekt z iPhonu otevře a pole `math` a `log` v něm nechá (neznámá pole přežijí), jen Úpravy na LOG klipu nakreslí postaru, takže vypadají jinak než na iPhonu.
- [ ] **Výpočet** (`Model/LogCurve.swift`, hlavně `LogMath`): přepsat do Kotlinu a shodu hlídat proti `shared/parity/loggrade.json`. `curves` jsou křivky Apple Logu a S-Log3 tam a zpátky, `output` celé Úpravy na logu, `beforeFilter` to, co jde do LOG filtru nebo LUTu. Sytost a HSL pak až po něm, stejně jako u běžného záběru (`colors.json`).
- [ ] **Vykreslení** (`Engine/LogGrade.swift`): shader světla scény v plovoucí čárce, pak tabulka tónů pro rozsah -0,5 až 2. Nic mezi kroky neuříznout na 0 až 1, jinak se přepal nevrátí.
- [ ] **Projekt:** `math` v Úpravách (chybí = starý výpočet, zapsat 2 jen u nastavených barev), `log` na klipu a vrstvě (`appleLog`, `sLog3`, `sGamut3`), srovnání po každé úpravě (`Effects.settle`): jeden starý keyframe = celý klip postaru.
- [ ] **Přesnost:** Apple Log číst v 10 bitech jako S-Log3 a kopii pro náhled dělat desetibitovou (dnes je na Androidu osmibitová i u S-Log3).
- Rychlá kontrola proti iPhonu: záběr s přepáleným oknem, LOG filtr, Expozice -100. Venku se musí vrátit kresba.

## Převzít z iOS 1.6: Audio FX (iOS 1.6 02, 2026-12-24)

Dokud to Android nemá, projekt s Audio FX otevře, uloží i pošle dál beze ztráty (`KeepUnknown`, hlídají to `shared/parity/projects.json` a `shared/projects`), jen v něm efekty nehrají. Jak to má fungovat, je v [audio-fx.md](audio-fx.md).

- [ ] **Model:** pole `audioFX` na klipu, vrstvě a zvuku: seznam `{"kind", "amount", "second"}`, čísla 0 až 1, pořadí = pořadí efektů. Vrstva má nově i `speech` (jen Autotune). Pole chybí, když není nic zapnuté. Neznámý `kind` zůstane na svém místě, nehraje a neukazuje se (`Model/AudioFXLibrary.swift`, `reordered`).
- [ ] **Zvuk:** přepsat `Engine/AudioFX/*.swift` (jen početní operace nad poli vzorků, nic z iOS) do Kotlinu a porovnat s iPhonem na stejném vstupu. Společná čísla do `shared/parity` ještě nejsou, udělají se s portem. Hledání tónů, Vocoder a Robo už Android má z Autotune.
- [ ] **Výroba:** jako u Řeči jeden soubor na (soubor, řeč, efekty, `AudioFX.version`), efekty až po Autotune (`Engine/AudioFXSound.swift`). Echo, Reverb, Za zdí, Megafon s ulicí a Výpadek proudu jen z kousku, který klip hraje, ostatní z celého souboru, u delších než 90 s z minut kolem klipu.
- [ ] **Paměť:** zpracovávat po kouscích (`AudioFXTape.swift`), ne celý zvuk najednou.
- [ ] **Dozvuk** za koncem klipu na vlastní zvukové stopě (`CompositionBuilder.swift`, `Tails`). Ne u klipu s dozníváním, ne pod přechodem, ne za konec videa.
- [ ] **Panel** (`Editor/AudioFXSheet.swift`): jedno tlačítko Audio FX (skupina zvuk) místo Autotune u klipu, Stacku, zvuku a nově u videa ve vrstvě. Autotune je první dlaždice a vždycky první v pořadí. Ťuknutí zapne a hned přehraje, další vypne. Posuvníky posledního efektu nahoře, čísla pořadí, Pořadí, Vše / Hlas / Prostor / Zařízení / Oblíbené, poslední nastavení každého efektu, Použít na. Nic nesmí blokovat střih.
- [ ] **Změny z iOS 1.6 07 (2026-12-25):** Robot má místo druhého posuvníku přepínač (`second` nad 0.5 = ano), Výpadek proudu volbu Náběh 0.5, Ukončení 0, Obojí 1 (`Brake.Place`), Pod vodou nemá druhý posuvník a `second` nečte, nový efekt `pan` (`Pan`, `AudioFX.panned`).
- [ ] **Texty** jsou v `Localizable.xcstrings` (česky i anglicky).
- [ ] **Bombo:** znalosti jsou společné s iPhonem (`Helper/Knowledge.json`). Dokud Android Audio FX nemá, `HelperKnowledge.beforeAudioFX` z nich nechá jen Autotune na jeho starém tlačítku. S portem tuhle funkci smazat a v prohlídce Zvuk a hudba přepsat krok Autotune na Audio FX.
- Rychlá kontrola proti iPhonu: klip s řečí, Audio FX, Echo. Opakuje se i po konci klipu, v náhledu i v exportu stejně.

## Převzít z iOS 1.6: spodní lišta (iOS 1.6 07, 2026-12-25)
- [ ] **Split vlevo:** u vybraného klipu, Stacku, textu, vrstvy, vrstvy úprav, zvuku a titulků zůstává na levém konci, ostatní nástroje jezdí pod ním s měkkým okrajem, který se ukáže, až je lišta posunutá. Bez výběru se posouvá všechno.
- [ ] **Lišta si pamatuje, kde skončila,** zvlášť pro každý druh věci: z klipu na klip zůstává, po ťuknutí mimo 15 sekund (`Editor/ToolBar.swift`, pravidla hlídá `ToolBarTests`).
- [ ] **Míry** (`ToolBarSize`): Split 48 s okrajem 6, měkký přechod 12, koš 38, plocha pro ťuknutí aspoň 44 x 44.
- [ ] **Zapnutý nástroj** místo limetkové: podložka 60 x 54, rohy 13, barva kategorie 12 %, ikona i text 55 % cesty od barvy kategorie k bílé, bílé nástroje bílou (`ToolGroup.lit`). Pro čtečku obrazovky je vybraný. Štítek NOVÉ podložku nepřekrývá.

## Převzít z iOS 1.6: Zpět po zavření projektu (iOS 1.6 08, 2026-12-26)
- [ ] **Historie zavřených projektů:** `undoStack` a `redoStack` z `editor/EditorModel.kt` při zavření odložit k `ProjectStore` na 5 minut, nejvýš tři projekty, jen v paměti (`Bombocut/Model/ClosedHistory.swift`). Čas měřit přes `SystemClock.elapsedRealtime()`, ne hodinami telefonu.
- [ ] **Vrátit jen k přesně stejnému projektu,** jinak zahodit. Pozdní práce zavřeného editoru je další krok, nové jméno z Domů ne. Kopie nic, smazaný projekt hned pryč, cvičný projekt nic nedrží.
- [ ] **Úklid médií** (`cleanupMedia` a nepoužitá videa v Úložišti): soubory z těch historií nechat a uklidit je, až historie skončí.
- [ ] **Málo paměti:** v `onTrimMemory` historii zavřených projektů pustit.
- Rychlá kontrola: stejné případy jako `Tests/ClosedHistoryTests.swift`.

## Převzít z iOS 1.6: Korekce blikání (iOS 1.6 01, 2026-12-26)
Až po přepsání nového stabilizátoru, bez něj není podle čeho. Do té doby Android projekt otevře a hraje bez vyrovnání.
- [ ] **Uložená data nechat být:** `Stabilization.evenSharp` a `StabMotion.sharp` při uložení neztratit.
- [ ] **Plán** (`Bombocut/Model/SteadyEven.swift`) přepsat řádek po řádku, jsou to obyčejná čísla.
- [ ] **Obrazy** (`Bombocut/Engine/SteadyEvener.swift`): deset malých výpočtů v textu pro Metal, na Androidu GLES 3.1 nebo Vulkan. Mění se jen záběr před stabilizací.
- [ ] **Export části** musí přečíst i snímky před ní (`EvenPlan.lead`), jinak vyjde jinak než celé video.
- Rychlá kontrola: stejné případy jako `Tests/EvenSharpTests.swift`.

## Převzít z iOS 1.6: barevná vrstva a Nahradit u GIFu (iOS 1.6 10, 2026-12-26)
- [ ] **Barevná vrstva:** druh `sticker` s id `solid` a barvou. Dnes ji Android přečte a uloží, ale nenakreslí (`Stickers.kt` id nezná). Nakreslit plochu barvy přes celé plátno, základní velikost vrstvy je celé plátno (`baseFraction` 1 x 1, ne 70 %), bez de-squeeze. Název Barva, nástroj Barva, Vyplnit.
- [ ] **Tlačítko Přidat barevnou vrstvu** v panelu Pozadí, bez vysvětlující věty: limetková, na místě přehrávací hlavy, panel Barva se otevře. Kapátko vrstvu po dobu výběru schová.
- [ ] **Nahradit** u GIFu hned za Rozdělit (skupina střihu). Pravidla, co zůstane a jak se přepočítá velikost, jsou v `Bombocut/Model/GifReplace.swift` (`Overlay.showing`), jeden krok Zpět v `EditorModel.swapGif`.
- [ ] **Bombo:** po přenesení smazat `beforeColorLayer` v `helper/HelperKnowledge.kt`, do té doby o obou novinkách na Androidu mlčí.
- [ ] **Nová pole vrstvy** `gif` (id dlaždice z knihovny) a `gifColor` (barva kresleného GIFu, než ho nahradil GIF bez barvy).
- Rychlá kontrola: stejné případy jako `Tests/GifReplaceTests.swift` a `Tests/SolidLayerTests.swift`.

## Převzít z iOS 1.6: Text jako Titulky (iOS 1.6 15, 2026-12-27)
Do té doby Android projekt otevře a uloží bez ztráty, text s animací ukáže v klidu a celý. Slova nad sebou, VHS a počet slov u textu nekreslí.
- [ ] **Pole:** ve stylu `motion` (`anim`, `pace` slov za vteřinu, `lines`, `chars`) a na vrstvě `textWords` (`starts`, `length`, `big`, `offset`, `span`). Bez `motion` kreslit text přesně jako dosud, i když má ve stylu `stacked`, `vhs` nebo `anim`. `anim` ve stylu textu nechat `none`, animace je v `motion.anim`.
- [ ] **Výpočet** `Bombocut/Model/TextMotion.swift` řádek po řádku: `TextPlan` (části, časy slov), `asText`, `editText`, `wear` (preset z titulků), `retype`, `moveWords` (Rozdělit a zkrácení).
- [ ] **Kreslení** částí stejnou cestou jako titulky (`CaptionRenderer.text`). Rámeček výběru podle právě ukázané části.
- [ ] **Panel:** Text, Styl, Presety, sekce společné s titulky, tříbokový přepínač řádků, kolečka, Tempo. Bez vysvětlujících vět.
- [ ] **Titulek do vrstev** si nechá animaci a časy slov.
- [ ] **Bombo:** po přenesení smazat `beforeTextMotion` v `helper/HelperKnowledge.kt` a z katalogu staré texty "A preset holds the whole look of the text..." a "Type your text. Font, color and animation are right here...".
- Rychlá kontrola: stejné případy jako `Tests/TextMotionTests.swift`.

## Převzít z iOS 1.6: titulky, nejvyšší počet slov (iOS 1.6 15, 2026-12-27)
Pole se na Androidu neztratí (`KeepUnknown`), titulky z iPhonu ukáže nařezané správně. Dokud ho nezná, nový řez na Androidu limit nedodrží a mezi navazujícími titulky stmívá.
- [ ] **Pole** `maxWords` ve stylu titulků (1 až 10, chybí = bez omezení). Řez v `Bombocut/Model/Captions.swift`: `Limits.words`, `counts` (co je slovo), `hold` (časy bez blikání), `limited` (řádek ze SRT nebo poslechnutý znovu), `cutAgain` (vypnuté a zapnuté řádky se nespojí), `remapped` a `joins`.
- [ ] **Kreslení:** kde titulky navazují (`joins`), nestmívat. Psací stroj s limitem ukáže první písmeno hned, Slova nahoru začnou o 1/60 s dál.
- [ ] **Překlad** s limitem nařezat znovu, ne po řádcích (`CaptionTranslate.captions(timedBy:)`).
- [ ] **Panel:** dvě kolečka s názvem v Layoutu, bez omezení je ∞.
- [ ] **Bombo:** po přenesení smazat `beforeWordLimit` v `helper/HelperKnowledge.kt`.
- Rychlá kontrola: stejné případy jako `Tests/CaptionWordLimitTests.swift`.

## Převzít z iOS 1.6: barvy GIFů (iOS 1.6 14, 2026-12-27)
- [ ] **Tlumené barvy a výchozí barva kresleného GIFu:** šest barev, bílá a černá místo limetkové, první ťuknutí se zeptá, podržení mění výchozí (místo nabídky s Oblíbenými), dlaždice ve své barvě, Nahradit podle ní. Barvy, klíč `gifColors` a barva dlaždice bez výchozí (FNV-1a z id) jsou v `Bombocut/Model/GifColors.swift`, chování v [decisions.md](decisions.md), kontrola podle `Tests/GifColorTests.swift`. Po přenesení smazat `beforeGifColors` v `helper/HelperKnowledge.kt` a z katalogu starý text "No favorite GIFs yet. Tap the heart on a GIF (or hold it)...".

## Převzít z iOS 1.6: Textura papíru (iOS 1.6 09, 2026-12-26)
Android efekt zatím nemá vůbec (viz roadmap, `fx.paper`), projekt s ním otevře jen k prohlížení. Až se bude stavět, rovnou obojí:
- [ ] **Dvě sady fotek:** pole `family` v efektu chybí = tři listy z 1.5.2 (`clean-1.jpg`, 2048 bodů, posun, zrcadlení, otočení 45°), `2` = pět podobných (`clean-b1.jpg`, 1536 bodů). Který list kde leží, je v `Bombocut/Model/PaperFX.swift` (`sheet`), čísla ke kontrole v `Tests/PaperFXTests.swift`.
- [ ] **Nový efekt:** `family` 2, Náhodné otočení 0. Zapamatované nastavení bez `family` dostane nové listy a otočení 0 (`PaperFX.last`).
- [ ] **Paměť:** hotové fotky držet nejvýš do 51 MB, nejdéle nepoužitá jde pryč (`PaperRenderer.photo`).

## Převzít z iOS 1.6: Rybí oko a Zkreslení objektivu (iOS 1.6 12, 2026-12-26)
Do té doby Android projekt s nimi otevře jen k prohlížení nebo jako kopii (`fx.fisheye`, `fx.lensDistortion`).
- [ ] **Výpočet** (`Bombocut/Model/LensFX.swift`): `LensBend` a `LensFrame` řádek po řádku, jsou to obyčejná čísla. Stejný vzorec má shader v `Bombocut/Engine/LensRenderer.swift` (`bombobend`, `bombolens`), jde skoro beze změny do GLSL. Kousek s HLG jen pro HDR export.
- [ ] **Kde:** při pokládání klipu, vrstvy a Stacku na plátno, po ořezu a stabilizaci, před VHS a dalšími efekty. Na vrstvě úprav po Třesení kamery. Shader čte přímo ze záběru, ne z hotového snímku.
- [ ] **Druhy** `lensDistortion` (nastavení v poli `distortion`: `amount`, `fringe`, `hideEdges`) a `fisheye` (`amount`, `size`, `softness`, `shade`, `fringe`), oba do `ProjectFormat.supported`. Kategorie Kamera, Rybí oko i Retro.
- [ ] **Průhledné vrstvy** (`Overlay.bendsAsShape`): bez kruhu, ohne se i obrys, v panelu jen Zkreslení a Barevný lem.
- [ ] **Bombo:** po přenesení smazat `beforeLenses` v `helper/HelperKnowledge.kt`.
- Rychlá kontrola: stejné případy jako `Tests/LensFXTests.swift`.

## Stack se jmenuje Group / Skupina (iOS 1.6 13, 2026-12-27): hotovo
- [x] Texty, Helper, hledání podle starého slova a testy přejmenované zároveň s iPhonem. Kotvy (`HelperAnchor.tool`), soubory projektů a uložená nastavení mají stará jména.
- Mac 2.0 to má převzít taky: texty z `Localizable.xcstrings`, `HelperAnchor.before`, pole `also` v `Knowledge.json`.

## Převzít z iOS 1.6: Odstranit ticho, Auto a Ručně (iOS 1.6 13, 2026-12-27)
- [ ] Šedý přepínač Auto / Ručně pod obrázkem zvuku. Auto = výchozí nastavení bez koleček, Ručně = kolečka s vlastními uloženými hodnotami (ukládají se hned). Ticho pod je posuvník (-70 až -10 dB), dvojité ťuknutí vrátí Auto. Nechat před řečí a po řeči vedle sebe. Volba se pamatuje, kdo má vlastní hodnoty, začne v Ručně (`Engine/Silence.swift` `Settings.used`, `manual`, `Editor/SilenceSheet.swift`).
- [ ] **Bombo:** po přenesení smazat `beforeSilenceModes` v `helper/HelperKnowledge.kt`.
- Rychlá kontrola: `Tests/SilenceTests.swift`.

## Převzít z iOS 1.6: kreslená maska z víc tvarů (iOS 1.6 13, 2026-12-26)
Do té doby Android projekt s více tvary (`crop.shapes`) nebo s posunutou hranou (`crop.grow`) otevře jen k prohlížení nebo jako kopii. Ukáže první tvar a hranu bez posunu.
- [ ] **Pole** `moreShapes` v `CropRect`: `[{points, closed, hole?}]`, další tvary za prvním. `hole: true` je díra v posledním tvaru před ní, který díra není. Bod má nové `corner: true` (roh v Plynule). První zůstává v `points` a `closed`. Bez dalších tvarů pole chybí. `crop.shapes` do `ProjectFormat.supported` a do `needed`, když je vidět víc nakreslených tvarů nebo roh v Plynule (`CropRect.needsShapes`).
- [ ] **Vykreslení** (`CropCurve.mask`, `CropMask`): každý tvar vyplnit zvlášť a vzít větší hodnotu, až potom měkký okraj a Obrátit. Díra se vyřízne jen ze svého tvaru. Nesčítat tvary do jedné výplně ze sudého a lichého počtu, udělala by díru.
- [ ] **Spojení protnutých tvarů** (`Bombocut/Model/CurveMerge.swift`): čistá matematika, převzít řádek po řádku. Volá se po každé změně (`Keyframed.mergeCurve`) v tomtéž kroku Zpět.
- [ ] **Přelévání** po tvarech, **přidání a smazání** na všech keyframech masky (`Bombocut/Model/CropShapes.swift`, `editCurve`, `clearCurve`).
- [ ] **Dotyky** (`Bombocut/Model/CurveMask.swift`, `CurveFinger`): stejná pravidla ťuknutí, tažení a druhého prstu. Kreslení čáry a bodů je v `Bombocut/Editor/CurveEditor.swift`.
- [ ] **Zúžit / rozšířit** (2026-12-27): pole `grow` v `CropRect` (-1...1, na nule chybí), `crop.grow` do `supported` a `needed` (`CropRect.needsGrow`), posuvník pod Měkkým okrajem u Křivky a Elipsy. Výpočet `Bombocut/Model/MaskGrow.swift` je čistá matematika nad polem pixelů, převzít řádek po řádku a pustit před rozmazáním okraje. Elipsa přes `CropEllipse.grown`. Resetovat vrátí i posun. Kontrola: `Tests/MaskGrowTests.swift`.
- [ ] **Šedé přepínače:** Kreslit / Body a Sekaně / Plynule jako šedý dvoustranný přepínač pod sebou, věta s nápovědou pod nadpisem panelu (`CropSheet.swift`).
- [ ] **Bombo:** po přenesení smazat `beforeMoreShapes` v `helper/HelperKnowledge.kt`.
- Rychlá kontrola: stejné případy jako `Tests/CropShapesTests.swift`.

## Převzít z iOS 1.6: keyframy podle funkcí (iOS 1.6 11, 2026-12-26)
Dokud to Android nemá, projekt otevře, hraje společné `keyframes` (u vrstvy `keys`) a pole `groupKeys` nese s sebou. Hlídá to případ `group-keyframes` ve `shared/parity/projects.json`. Když tady někdo keyframy změní, iPhone pozná, že seznamy nesedí, a vezme si ten společný.
- [ ] **Model** (`Bombocut/Model/Keyframes.swift`): skupiny `move`, `adjust` (barvy a průhlednost, u vrstvy jen průhlednost) a `crop`, jeden seznam seřazený podle času. Čtení: `groupKeys` platí, jen když z něj vyjde stejný společný seznam jako v souboru (`takeKeyframes`), jinak společný rozdělit (`SharedKeyframe.split`). Zápis obou seznamů (`merge`, `ownKeyframes`).
- [ ] **Úpravy:** změna zapisuje jen do skupiny, která se opravdu změnila (`editLook`, `editCrop`). Rozdělení, zkrácení, Pozpátku, rychlost, Nahradit, Kopírovat jako vrstvu a Použít na po skupinách.
- [ ] **Editor:** kosočtverec, šipky a Plynulost podle otevřeného panelu (`EditorModel.keyGroup`), bez panelu Transformace. Tlačítko Plynulost vedle šipek. Zrcadlit platí pro celý klip.
- [ ] **Časová osa:** `Editor/KeyMarks.swift`, otevřená skupina plná, ostatní menší a tlumené, ve stejném čase vedle sebe.
- [ ] **Bombo:** průvodce Keyframy a text panelu Oblast podle iPhonu (nové texty už jsou v `Localizable.xcstrings`, staré tam zůstaly jen kvůli Androidu), pak smazat `HelperKnowledge.ownKeyframes`.
- Rychlá kontrola: stejné případy jako `Tests/GroupKeyframesTests.swift`.

## Potřebuje skutečný telefon (jediný seznam, 2026-12-23)
Krystof zatím Android telefon nemá, takže se všechno zkouší jen na emulátoru. **Nic z tohoto seznamu není ověřené.** Bod se odškrtne až po zkoušce na skutečném telefonu, s modelem telefonu a datem. Nové body patří sem, nikam jinam.

Proč emulátor nestačí: obraz mu počítá Mac (o rychlosti a zahřívání nic neřekne), nemá HDR ani desetibitové video, nemá haptiku, dva prsty jen těžko, B-snímky řadí špatně a HEVC umí zapsat jen malé.

**Instalace**: `Bombocut-Android-1.5.2-01-opravy-2026-12-23.apk` (složka `backups/` vedle repa). Když telefon hlásí, že aplikaci nejde nainstalovat, má v sobě verzi podepsanou jiným klíčem: nejdřív z ní ulož projekty (Sdílet .bbc), pak ji odinstaluj a nainstaluj novou. Odinstalace projekty smaže.

**Jaký telefon**: hlavní Google Pixel 8 (stačí z druhé ruky): natáčí desetibitové HDR, má 8 GB paměti a dlouho dostává nový Android. K němu si půjčit levný Samsung Galaxy A (třída A16 / A17): nejprodávanější Android telefon roku 2025, ukáže přehrávání a export na slabém telefonu. Sony S-Log3 a Apple Log telefon nenatočí, stačí do něj zkopírovat záběr z kamery a z iPhonu.

**Rychlost exportu**
- [ ] 1. Export v 1080p a ve 4K, H.264 i HEVC: jak dlouho trvá, video má všechny snímky (30 i 60), zvuk sedí, ve 4K appka nespadne na paměť.
- [ ] 2. Export záběru z iPhonu (B-snímky, emulátor jen 15 snímků za sekundu), export s přechody, video vrstvou a skupinou.
- [ ] 3. Export části: má se jen ustřihnout z hotového videa. Na místě, kde se spojuje, obraz necukne a nezmění barvu.

**Přehrávání pod zátěží**
- [ ] 4. Pět a víc klipů s přechody a jednou video vrstvou, Play od začátku do konce: náhled nezamrzne, je plynulý, zvuk sedí (u zrychlených klipů hlídat zpoždění asi 45 ms). Totéž se 4K záběry (poprvé se udělá lehká kopie).
- [ ] 5. Prst na timeline: obraz jde za prstem. Posuvník v Úpravách, Efektech a Transformu: obraz se mění, zatímco táhneš.
- [ ] 6. Náročné efekty při přehrávání: Dadcam, VHS, Dlouhá závěrka, Rozmazání objektivu, Helios, filmové efekty, zrno, plynulé zpomalení, Motion blur.
- [ ] 7. Náhled během analýzy (Stabilizace, Track) a po ní, a po Vypnout, Composite a Řeč: obraz se překreslí a nehlásí chybu.
- [ ] 8. Zahřívání a baterie při delší práci. Šetřič baterie, telefon s málo pamětí (pod 6,5 GB má šetřič zapnutý od začátku).

**Dva prsty a dotyk**
- [ ] 9. Na náhledu dvěma prsty zvětši a otoč klip, vrstvu, skupinu a titulky, čáry na přichycení. Dva prsty mimo výběr = zoom, dvojťuk = celá obrazovka, otočení telefonu v ní.
- [ ] 10. Timeline s 15 a víc klipy: zoom dvěma prsty (i za přehrávání), posouvání, podržení a přesun (dlouhý klip vedle krátkého), výběr přejetím, posun střihu, slip.
- [ ] 11. Malování masky prstem (tah, ťuk = tečka), posun videa pod prstem v Transformu, trackball, Spin s poslechem hudby.

**Haptika**
- [ ] 12. Cvaknutí při přichycení na okraj klipu, jemný tik u ostatních okrajů, při výběru přejetím a u posuvníků.

**HDR a LOG ze skutečné kamery**
- [ ] 13. HDR záběr z telefonu: v náhledu i v běžném exportu normální barvy, ne vybledlé.
- [ ] 14. Export HDR: na HDR displeji svítí světla. HDR záběr sám, s přechodem, s běžným klipem a s textem. Klíčování, VHS, měkký ořez, vyříznutá postava a Převrátit barvy vypadají v HDR exportu stejně jako v náhledu. Když telefon HDR neumí, export to napíše.
- [ ] 15. Sony S-Log3 (HEVC 4:2:0 10 bitů): po importu přijde dotaz, Převést dá normální barvy, na obloze nejsou schody. XAVC S 4:2:2: buď hraje, nebo ho import vynechá a napíše proč.
- [ ] 16. LOG záběr z iPhonu (Apple Log) ve stejném importu se Sony: jeden dotaz pro oba. Totéž video přidané jako vrstva: stejný dotaz, Převést dá filtr vrstvě.

**Cenzura, sledování, masky (rychlost a skutečné záběry)**
- [ ] 17. Cenzura 1, Cenzurovat obličeje, a Cenzura 2 na oči: dvě tváře v pohybu, otočená hlava, tvář na kraji. Jak dlouho hledání trvá, Zrušit funguje. Před exportem vždy pustit celé.
- [ ] 18. Vrstva úprav: Oblast, elipsa, Track na věc, která se hýbe. Oblast Lidé a Cenzura obličejů při přehrávání (maska jde o chvilku pozadu, v exportu sedí).
- [ ] 19. Maska Lidé, Hlavní objekt a malovaná maska: rychlost (emulátor: 3 s klipu asi 40 s u malované), sedí i na videu na výšku.
- [ ] 20. Stabilizace, Track a AutoZoom na záběru z ruky, Chroma Key s kapátkem na skutečném zeleném plátně.
- [ ] 21. Vytvořit vlastní GIF z videa: jak dlouho to trvá a jestli se telefon nehřeje.

**Zvuk a řeč**
- [ ] 22. Titulky na skutečné řeči (čeština s angličtinou): rychlost, přesnost, překlad.
- [ ] 23. Voiceover se skutečným hlasem, ve sluchátkách i bez, příchozí hovor uprostřed.
- [ ] 24. Autotune, Vocoder, Robo a čištění řeči poslechem, i na klipu přes 3 minuty (paměť).
- [ ] 25. Auto Mix, Beaty z hudby, Knihovna zvuků poslechem. Bombo hlasem (Android 12 a novější).

**Systém a displej**
- [ ] 26. Projekt .bbc poslaný z iPhonu (vrstvy, přechod, efekty, titulky): otevře se ťuknutím, vypadá stejně, nic nechybí. Sdílení .bbc zpátky. Projekt z novější verze appky (až nějaká bude): jen k prohlížení, Upravit kopii, originál beze změny.
- [ ] 27. Malý displej: panely Rychlost, Ořez, Titulky a Text, psaní do titulku. Video zůstane celé nad panelem, nic není useknuté. Bombovi průvodci.
- [ ] 28. Vložit obrázek z Fotek a z jiné appky, Spotify na pozadí při otevření appky.
- [ ] 29. Nákup a zkušební doba přes Google Play (až bude appka v testu na Play): koupit z domovské obrazovky, z úvodu i ze stránky exportu. Vrátit peníze v Play Console: po otevření s internetem se appka zamkne, bez internetu ne. Čekající platba nic neodemkne. Odinstalovat a nainstalovat znovu se stejným Google účtem: týden nezačne od začátku.

**Starší nálezy z emulátoru, kde náhled stál (dnešní vykreslovač je nový, potvrdit)**
- [ ] 30. Obraz po rozdělení klipu a po smazání kousku ukazuje čas přehrávací hlavy, i u zrychlených a zpomalených klipů a u 24, 25 a 60 snímků (příčina opravena 2026-12-23, na emulátoru 9 z 9). Play přes takový střih: zvuk nepraskne a sedí. Dadcam jen na druhém klipu skupiny je jen na něm. Video vrstva zčásti mimo obraz má správnou velikost.
- [ ] 31. V náhledu: presety a animace titulků, přechod Maska osoby, zrcadlená skupina s textem a video vrstvou, ořez skupiny při pohybu, průhlednost textu a klipu.

**1.6: skupina a začátek a konec timeline (2026-12-24)**
- [ ] 32. Text podržet a vytáhnout před první klip a GIF za poslední: na kraji videa se nejdřív zastaví, pak jde dál, je cítit ťuknutí, limetkový rámeček ukazuje novou mezeru. Rychlé přitažení na začátek nic neposune. Potáhnout ven i za levou a pravou úchytku textu.
- [ ] 33. Přehrát video, které začíná titulem na pozadí: hned od začátku, přechod z titulu do prvního klipu bez zaseknutí, hudba pod ním sedí.
- [ ] 34. Prázdný projekt, začít textem, přidat klip, exportovat. Totéž video, které končí GIFem.
- [ ] 35. Skupina z jednoho klipu a textu a ze dvou GIFů.

**Ostrý build z Google Play (Android 1.5.2 03, 2027-01-02)**
Zmenšený kód (R8) je jiný build než dosavadní APK. Na emulátoru prošel, seznam je v [google-play.md](google-play.md), část Build pro první test.
- [ ] 36. Celá cesta v buildu z Google Play: import, titulky, překlad, maska, čištění řeči, GIF, písmo, efekt, přechod, export, `.bbc`. Hlavně na starším telefonu (Android 10 nebo 11), tam zmenšený build neběžel vůbec.
- [ ] 37. Paměť na telefonu se 4 až 8 GB: titulky a hned po nich maska na 4K klipu, appka nespadne. Hranice Googlu jsou 2 a 2,25 GB.
- [ ] 38. Ikona na ploše: kulatá, hranatá (Samsung) i jednobarevná (Material You). Hodiny a baterie jsou čitelné ve světlém i tmavém režimu.
- [ ] 39. Text, titulky a GIF na klipu s maskou postavy: správné barvy, žádný černý box, v náhledu i v exportu.

## Noční test 2026-12-16 (Android 1.5 02, `v1.5`)
Podrobně: [android-test-2026-12-16.md](android-test-2026-12-16.md). Ráno 16. 12.: panely jako iOS (video celé nad panelem, malý panel při psaní), živé barvy a tloušťka písma titulků, nabídka barvy přes panel, názvy stop v exportu titulků. Titulky srovnané se stejným iOS modelem na Macu.
- Posuvníky: jeden `editor/RoundSlider.kt` (kopie iOS BSlider), nové posuvníky jen přes `BSlider` nebo `RoundSlider`.
- Titulky (`engine/Transcriber.kt`): beam search (4 cesty), samostatná mezera začíná slovo, čísla zvlášť, kontrola písma podle jazyka, řeč bez slov poslechnutá znovu (přepínání jazyků). Slova nahoru, nová stopa podle iOS CaptionPrefs, stránka generování jako iOS.
- Export: upozornění, když kodér telefonu zapsal menší video.
## Co vyzkoušet: Android 1.5 efekty (2026-12-15 noc, ve `v1.5`)
1. Efekty na klipu: ťukni Nízká kvalita, pak Dadcam. Dlaždice mají čísla 1 a 2, nahoře Pořadí. V Pořadí šipkami prohoď, mínus jeden odebere. Zpět vrátí.
2. Rozmazání objektivu: Síla nahoru, Lamely 5 až 9 a Kulatá na záběru se světly (večerní ulice). Použít subjekt: osoba zůstane ostrá (poprvé chvíli trvá maska).
3. Helios: ostrý střed, okraje rozmazané, ovály podél kruhů. Ostrá oblast a Vír.
4. Nízká kvalita na klipu a stejně nastavená na textu nad ním: kostičky stejně velké.
5. Cenzura: Elipsa, posuvníky ji posuň na obličej, Sledovat oblast, Analyzovat, Play: elipsa jde s obličejem. Cenzurovat obličeje, Rozmazat jen oči, Cenzurovat lidi.
6. Cenzura 2: Najít oči znovu, pruh přes oči sedí a natáčí se s hlavou. Tloušťka, šířka, barva.
7. Stín na zemi na zmenšeném klipu (Transform menší) a na textu: Dopředu / Dozadu, úhel, délka.
8. Dadcam: posuvník Rozlišení skáče 144p až 720p.
9. Vrstva úprav s Nízkou kvalitou: všechno pod ní je rozkostičkované jen po její délku. Stack s Dadcam a Stínem.
10. Chroma Key: vlastní tlačítko vedle Masky, v Masce už není.
11. Nic nevybrané: vedle Play dvě značky. Začátek, posuň playhead, Konec. Na pravítku čárkovaná čára, mimo část ztmavené. Značky táhni, přichytí se na střih. Export: oranžová poznámka, otázka Exportovat část / celé / Zrušit. Video má jen tu část (a kartu).
12. Projekt z iPhonu s těmihle efekty otevři na Androidu a zase ulož: na iPhonu se otevře stejně.
13. Nic nevybrané, Samolepky: nahoře Tančící (hýbou se), pod nimi samolepky. Přidej zelenýho týpka a jeden tanec, Play: hýbou se. Barva u vybrané samolepky.
14. GIF z Fotek jako překrytí: hýbe se, v timeline náhled a popisek GIF.
15. Efekty a Přechody: řádek Oblíbené, Vše, kategorie; srdíčko (nebo podržet), oblíbené zůstanou i v jiném projektu.
16. Kulaté tlačítko na střihu: panel na Žádný, nic se nepřidá.
17. Cenzura Elipsa: v náhledu limetkový rámeček, táhni ho a rohy.
18. Cenzura: Sledovat oblast, Vybrat, co sledovat: bílý čárkovaný rámeček, dej ho na obličej, Analyzovat, Play.
19. Otřesy kamery: posuvník Motion blur, na Zemětřesení je rozmazání vidět.
20. Lišta klipu: Zmrazit, Pozpátku, Kopírovat jako překrytí jsou na konci (před Vypnout).
21. Klip vedle skupiny: Přidat do skupiny, klipy mezi se přidají taky. Klip ze středu skupiny do nové skupiny: stará se rozdělí na dvě.
22. Nic nevybrané, Skupina, ťukni dva texty, ✓: skupina jen z vrstev, Transformace je posune / zmenší spolu, ťuk na text vybere skupinu.
23. Efekty na klipu, Kopírovat na > Všechny vrstvy úprav / Všechny skupiny: co jde, se zkopíruje, zbytek hláška.
24. Export části: nastav Začátek a Konec uprostřed klipu, export s koncovou kartou. Za částí hned karta, celé video jen část a karta.
25. Fotka v hlavní stopě: Maska (Osoba nebo Hlavní objekt), pozadí ztmavit. Pak Track, ťukni na objekt.
26. Text: Upravit, posuň Teplotu nebo Expozici, text změní barvu.
27. Dvě vrstvy do skupiny (Stack jen z vrstev), Efekty, Nízká kvalita: obě vrstvy dostanou efekt.

Ověřeno v emulátoru i body 13 a 14 (i v exportu), 15, 17, 18 (analýza doběhla), 19, Použít subjekt u Rozmazání objektivu (postava ostrá). Neověřeno: hledání obličejů a očí na skutečném záběru s obličejem (testovací záběry žádný nemají), GIF vrstva z iPhonu (video s průhledností).

Ověřeno v emulátoru (vlastní kopie bombocut-36): body 1 (náhled), 2 a 3 bez světel, 4, 6 z připravené analýzy, 7, 9, 10, 11 včetně exportu (3 s + karta). Neověřeno: analýza obličejů a sledování oblasti na skutečném záběru, rychlost na telefonu, Použít subjekt.

## Co vyzkoušet: Android 1.4.1 (2026-12-12, větev `claude/android-141-01-parita-af5add`)
1. Použít na: projekt se třemi klipy se zvukem. U jednoho stáhni Hlasitost na nulu, Použít na > Všechny klipy, Play. Všechny mlčí a hláška řekla 2 klipy. Ťukni znovu: "Beze změny". Zpět vrátí všechny najednou.
2. To samé zkus během přehrávání a u videa v horní stopě (Hlasitost, Rychlost).
3. Filtr: klip bez filtru, ostatní s filtrem, Filtry > Použít na > Všechny klipy. Filtry zmizí.
4. Přechod: otevři přechod na střihu, Použít na > Vybrat střihy. Na střizích jsou čárkované rámečky, ťukni na dva, Hotovo, Play: přechody hrají.
5. Vjezd postavy: čtyři dlaždice (nahoru, dolů, doleva, doprava). Dej jeden na všechny střihy a pusť, starý klip nikde nezčerná.
6. Crop na klipu: táhni hranu, roh i celý rámeček. U středu a okrajů se lehce přichytí a ukáže čáru. Zkus i Elipsu a Křivku.
7. Klíčové snímky cropu: v panelu Crop ťukni na kosočtverec. Panel se složí, posuň timeline, změň crop v obraze, zase posuň. Ťuknutí na Crop nebo tah nahoru vrátí celý panel. Play: crop se plynule mění.
8. Totéž na obrázku a na videu v horní stopě, pak Použít na > Všechna překrytí.
9. Efekty: vyber obrázek, video nahoře a text, ťukni na Efekty. Text nemá VHS a Dadcam. Zkus Stín, VHS, Stop motion na pohybu a Použít na.
10. Titulky pro klip: projekt s titulky, vyber krátký klip s řečí, Titulky. Stopy jsou pod sebou ve svém stylu, Export je šedý. Vyber Nová stopa a vygeneruj: první slovo nechybí a titulky končí s klipem. Při generování zkus Zrušit a hned znovu Generovat.
11. Domovská obrazovka: podrž projekt, Duplikovat. Uprav kopii, smaž původní, kopie se pořád přehraje.
12. Dlouhý projekt s hodně střihy, přiblížit timeline, Play: plynulé, telefon se nehřeje víc než dřív.
13. Za přehrávání smaž vybraný klip: hraje dál od střihu. Zastav, smaž klip, hned Play: od střihu, ne od začátku.
14. Autotune: zapni, hned vypni a zapni. Za chvíli je Hotovo.
15. Anamorfní video (s roztažením v souboru): náhled, crop i export mají stejný tvar.
16. Kopírovat jako překrytí: ťukni na klip a táhni ho nahoru. Nad ním se objeví čárkovaná kopie, do stran se posouvá, klip zůstává na místě. Pusť: kopie zůstane a jedno Zpět ji zruší. Zkus i tah zpátky dolů, nic se nestane.
17. To samé tlačítkem Kopírovat jako překrytí v liště klipu. Kopie je ztlumená, zvuk jí zapneš v Hlasitosti. Zkus i projekt s jediným klipem a klip v otevřeném Stacku.
18. Podržení klipu a přesunutí, posouvání timeline prstem po vybraném klipu a zoom dvěma prsty musí fungovat jako dřív.

Ověřeno v emulátoru 2026-12-12, body 16 až 18: tah nahoru, do strany, puštění a Zpět, tah dolů, tlačítko, jediný klip, podržení a přesun, posun timeline po vybraném klipu. Klip v otevřeném Stacku jen testem, zoom dvěma prsty neověřen.

Ověřeno v emulátoru 2026-12-12 (build z této větve): body 1, 6, 7, 10, 11, 14, 15, smazání klipu za přehrávání, rámečky střihů a vybraný přechod na timeline, všech 7 efektů na obrázcích, textech a videích v exportu, klíčové snímky cropu na klipu, obrázku a videu v exportu, Vjezd nahoru v exportu. Přepsaný kus zvuku: 6s klip měl titulky za 2 vteřiny.
Neověřeno: skutečný telefon (zahřívání, plynulost VHS na obrázku v náhledu), zvuk po Použít na sluchem, Zrušit uprostřed generování, náhled s přechodem nebo videem v horní stopě (emulátor u nich stojí na prvním snímku, dělal to i před touto větví) a víc než asi čtyři videa najednou (emulátor má 5 dekodérů).

## Test v emulátoru 2026-12-02 (v1.4 b0b0c78, debug build)
Hlavní cesta na emulátoru bombocut-36 (Android 16) s 10s testovacím videem (česká řeč).

Funguje:
- Import videa z galerie (Photos), nový projekt, timeline s náhledy.
- Split, trim (tažením kraje, ripple), smazání klipu, undo a redo.
- Stažení modelu titulků (650 MB, s pauzou a zrušením), generování titulků v angličtině, titulky na timeline i ve videu.
- Export Full HD 30 do galerie (Movies / BOMBOCUT), titulky jsou ve videu vypálené.
- Projekt se po zavření appky znovu otevře i s titulky. Úložiště ukazuje model a projekty.
- Paywall při prvním spuštění (trial 7 dní nebo koupě) a po konci trialu (koupit nebo jen exportovat). Nic se nekupovalo.

Chyby:
- [x] České titulky nejdou vůbec (Android při balení rozbalí `.gz` asset a slovník se nenašel). Opraveno: `cs-words.dat` + test.
- [x] Výběr klipu klepnutím po splitu. Opraveno: `EditorModel.tapClip` čte výběr v okamžiku klepnutí + test.
- [x] Náhled videa po splitu ukazoval jiný snímek, než je čas přehrávací hlavy. Příčina nalezena a opravena 2026-12-23 (V-12). Na telefonu potvrdit, bod 30 (v seznamu [Potřebuje skutečný telefon](#potřebuje-skutečný-telefon-jediný-seznam-2026-12-23)).
- [x] Export měl jen asi 16 snímků za sekundu a export s přechodem padal ("Codec exception"). Příčina: náhled držel dekodéry i během exportu. Opraveno: náhled se při exportu uvolní, export s přechodem projde, ~26 fps v emulátoru.
- [x] Uříznuté popisky v liště akcí. Opraveno (celá šířka tlačítka, dva řádky jako iOS).

Chybí oproti iPhonu (stav 2026-12-02 11:00, podrobně `android/PORTING.md`): efekty, filtry a LUT, ořez a maska, pozadí (barva), keyframy v UI a pohyb klipu po keyframech, Freeze, Reverse, Stack UI, voiceover, Auto Mix, přichytávání na doby a BPM z hudby, překlad titulků, vlastní (importovaná) písma, oblíbená písma, náhled aplikace v sociálním rámečku (PlatformMock), nové přechody 1.4 (Flash, Shake, Light leak, Glitch), efekty 1.4 (Camera Shake, Mosaic, VHS), LOG footage.

Google Play (ověřeno 2026-12-02 na support.google.com/googleplay/android-developer/answer/14151465): osobní účet založený po 13. 11. 2023 musí mít uzavřený test s aspoň 12 testery, kteří jsou přihlášení 14 dní v kuse. Teprve pak jde požádat o produkci (Google se ptá, jestli testeři zkusili všechny funkce a co se z testu změnilo, kontrola trvá obvykle do 7 dní). Před spuštěním uzavřeného testu musí být v Play Console hotové nastavení appky (listing, hodnocení obsahu, zásady ochrany soukromí, bezpečnost dat).

Doporučení: (a) testery shánět hned. Sehnat 12 lidí a jejich Google e-maily trvá a 14 dní začíná běžet až s prvním buildem v uzavřeném testu. Hlavní cesta funguje, chybějící funkce test nevadí. Před nahráním buildu ale opravit české titulky (malá oprava) a výběr klipu, aby testeři nehlásili hned to samé. Stav v 11:00: obojí opravené, doporučení (a) platí. Build pro testery postavit až po sloučení větve `claude/android-02-screens-v14` do `v1.4` a ověření přechodů na skutečném telefonu.

## Hotovo
- 2026-12-02 noc 3 (větev `claude/android-06-parita`, z `origin/v1.4` 4710b62e; do `v1.4` neslučovat, rozhoduje Krystof): Chroma key (zelené / modré plátno, kapátko z náhledu, síla, měkkost, potlačení přelití, zúžit / rozšířit, prolnutí, díry, Show matte; klipy, Stacky, video i obrázkové vrstvy; ověřeno v emulátoru), Stack: maska, Stabilize (měřené po záběrech), AutoZoom a Track (subjekt se hledá znovu po každém střihu), vrstvy ve Stacku (Layers) a Open stack / Close stack, tažení v náhledu (rámečky AutoZoomu s přichytáváním, rámeček Tracku tažením u klipu, Stacku i vrstvy, sledovaný rámeček, limetkový obrys masky), export výřezu (Matte jako iOS; průhledné video jako zelené plátno, protože Android neumí video s průhledností; Save to gallery, Use as overlay), filmové efekty (vinětace, zrno, chroma, halace, bloom, clarity, texture, i zrno a vinětace filtrů; dřív se na Androidu nekreslily vůbec), záložka Effects v Adjust, Save as filter a vlastní filtry (Mine; vlastní filtry z iPhonu se dřív nekreslily), ořez na vrstvách, keyframované barvy, keyframy a plynulost pro Stacky a vrstvy, celoobrazovkový výběr písma. Oprava: efekty klipů, které nezačínají v čase 0 (maska, keyframy, stabilizace, Track, VHS), četly špatný okamžik.
- 2026-12-02 noc 2 (větev `claude/android-05-parita`, z `origin/claude/android-04-parita`; do `v1.4` neslučovat, rozhoduje Krystof): maska objektu (Mask: People přes Robust Video Matting, Main subject přes U2-Net-p, oba offline přibalené v appce, staženy při buildu se SHA-256; maska se spočítá jednou na klip do cache, 15 snímků za sekundu; okraj: měkkost, zúžit / rozšířit, obrácení; pozadí: rozmazání, ztmavení, černobíle; Použít na vše; ověřeno v emulátoru i exportem), Behind subject pro texty, obrázky a titulky (vyříznuté v místě objektu, ověřeno exportem), video vrstvy (Overlay bere i videa, dřív šly jen z iPhonu) a jejich výřez (Cut-out, i pro obrázky), překlad titulků offline (Firefox modely přes Mozilla bergamot ve WebView, stejné soubory jako iPhone; stažení jazyka s velikostí, průběhem a zrušením; nová stopa nad původní nebo nahrazení; ověřeno v emulátoru cs > en), Track u klipu (výběr klepnutím, Keep centered / Keep in place, Keep borders / Fill no borders / Retain size, plynulost; ověřeno exportem), písma a LUTy uvnitř .bbc (oba směry), opravy: ořez obdélník / elipsa zastavil náhled, video vrstva bez zvuku zastavila export.
- 2026-12-02 noc (větev `claude/android-04-parita`, z `v1.4` c9a3009e; do `v1.4` neslučovat, rozhoduje Krystof): Stabilize (analyzátor pohybu přenesený z iOS `Analyzer.swift`: šedé snímky z dekodéru, rohy, pyramidový Lucas-Kanade, robustní fit; Smooth / Locked, síla, max zoom, zoom proti okrajům; v emulátoru analýza doběhla a export je stabilizovaný), Track na vrstvách (klepnutím vybrat bod v klipu, text, obrázek i video vrstva se ho drží i s otočením a velikostí; iOS PatchFollower a PinPath), AutoZoom (začátek a konec, přiblížení, posun pohledu posuvníky místo tažení rámečku, plynulost, Použít na vše), Adjust a Filters pro obrázky a video vrstvy, adjustment layer (vlastní GL průchod, ověřeno exportem), titulky jen pro vybrané klipy (Listen to: všechny nebo vybrané, Captions u klipu, titulky ostatních klipů zůstanou), importovaná písma (.ttf / .otf, čtená z vlastních tabulek písma, stejná jména jako na iPhonu) a oblíbená písma (dvojité klepnutí, záložky Liked a Imported), kreslený ořez (Curve: tvar nakreslený prstem v náhledu, měkký okraj, obrácení; ověřeno exportem).
- 2026-12-02 večer (větev `claude/android-03-parita`, z `claude/android-02-screens-v14` + čerstvá `v1.4`; do `v1.4` neslučovat, rozhoduje Krystof): Speech (odstranění šumu se silou pro klip, Stack i zvuk, offline model GTCRN 0.5 MB přibalený v appce přes sherpa-onnx, vyčištěný zvuk se udělá jednou a hraje v náhledu i exportu; ověřeno v emulátoru: šum v pauzách z 33 na 1, hlas zůstal), Stack: Split, Fill, Reset, Duplicate, Speech, Motion blur a vlastní hlasitost Stacku, zvuk: rychlost 0.5x až 2x a Reverse / Forward (kopie pozpátku jako WAV), vrstvy: Composite (9 režimů prolnutí pro texty a obrázky jako GL průchod, krytí s keyframy; ověřeno exportem), video vrstvy: hlasitost a rychlost, Disable / Enable pro klip, Stack, vrstvu, zvuk a řádek titulků (v exportu ověřeno), Motion blur pro klip a Stack (doznívající stopa předchozích snímků; ověřeno exportem).
- 2026-12-02 (větev `claude/android-02-screens-v14`): české titulky, výběr klipu, popisky v liště, hlasitost v dB (-32 až +32, 0 dB uprostřed, zesílení nad 0 dB v náhledu i exportu, stejný formát jako iOS), 74 písem appky v textech a titulcích s váhami a kurzívou a výběr písma, osm presetů titulků 1.4 (barvy slov, záře, box za slovem, Poskakování, Vyskakující slova), Aspect (formát videa), Fill a Reset, panel Transform, vykreslení posunu / zvětšení / otočení klipu, přechody mezi klipy (výběr a délka), štítek trialu na domově a karta po konci trialu, uložení zachová hodnoty z iPhonu, které Android ještě nezná (i v .bbc), náhled se při exportu uvolní, sociální rámeček (Reels, TikTok, Shorts, Stories) a vodítka v náhledu (třetiny, středy, zlatý řez, úhlopříčky, bezpečné oblasti, rámeček pro jiný formát), obojí se pamatuje, tempo projektu (BPM) z iOS 1.4: nástroj BPM (tempo, tap, první doba, takt) a mřížka dob a taktů na timeline.
- 2026-12-02 odpoledne (stejná větev, do v1.4 se nemerguje, rozhoduje Krystof): Freeze a Reverse, ořez a maska (obdélník se zaoblením a měkkým okrajem, elipsa, obrácení, zrcadlo), pozadí za klipem (barva, rozmazání), filtry (11 vestavěných), LUT (tři Apple Log vzhledy přibalené, vlastní .cube přes Add LUT), efekty (mozaika, VHS), keyframy v UI (diamant a Easing vedle Play, plynulost Linear / Ease / Quad / Bezier, skoky mezi keyframy), Stack (vytvoření, výběr, Transform, filtry, rozdělení), voiceover, Auto Mix (vyrovnání hlasitosti a mastering exportu), přichycení k BPM, styly přechodů 1.4 (Flash, Shake, Light Leak, Glitch) s nastavením, export titulků (.srt nebo text), výběr více projektů na domově, banner stahování řečového modelu.
- 2026-12-01: Jemné barvy skupin u ikon v liště akcí (`editor/ToolGroups.kt`, kopie iOS `ToolGroups.swift`).
- 2026-11-30: Import SRT do titulků (panel Titulky a panel řádku titulků), parser 1:1 s iOS, testy proti `shared/srt/`.

## Otevřené
Co ověřit na telefonu, je jen v části [Potřebuje skutečný telefon](#potřebuje-skutečný-telefon-jediný-seznam-2026-12-23).
- [ ] Doplnit plán a pořadí dalších kroků z `android-plan.md`
- [x] Překlad titulků a maska postavy (Krystof 2026-12-02: přibalit offline modely, nic od Googlu): hotovo v Android 05. Maska: RVM + U2-Net-p přes ONNX Runtime. Překlad: stejné Firefox modely a engine jako iPhone (ne Opus-MT, viz decisions.md).
- [x] Android 07 (2026-12-03, větev `claude/android-07-parita` z `origin/v1.4` 3b139edd, čeká na sloučení): Adjust jako iOS (Basic / Advanced / Effects, křivky RGB a po kanálech, HSL, Reset tab / vše, nápověda keyframu, Apply to), živý náhled při tažení posuvníků (jeden krok zpět po puštění), Adjust pro Stack, keyframy v Adjust (změna jde do keyframu pod hlavou), menu filtru (síla, posuvníky vlastního filtru, filmové efekty filtru, Delete filter, Reset), Stack bere všechny filtry, pinStackLayers, ořez Stacku, barvy / filtr / filmové efekty Stacku i na jeho vrstvách, filmové efekty na obrázkových vrstvách (CPU), průhlednost klipu a Stacku a jejich vlastní příchod / odchod se kreslí (dřív vůbec), Transition se Start / End, Stack: Speed, Captions, Sound from video, Transition, Freeze, Slip u video vrstvy, Apply to (All + Pick clips) v Speed, Volume, Transition, Crop, Filters, All texts, All sounds, podržení Fill (Fill all / Fit all clips), Reset umístění titulků, předvolby textu, zadání délky klipu v Speed.
- [x] Android 08 (2026-12-03, větev `claude/android-08-parita` z `origin/v1.4` e0ffffa5, čeká na sloučení): oprava titulků pro vybraný klip se Zvukem z videa (slyší zvuk pod klipem, jinak srozumitelná hláška), Pick clips u Mask, Motion blur, AutoZoom a Speech, Apply to u vrstev (maska, rychlost, umístění s keyframy, písmo textu) a u zvuků (Remove noise), ořez Stacku i na jeho textech a obrázcích, keyframované barvy Stacku na jeho video vrstvách. V emulátoru ověřeno jen spuštění a Motion blur > Pick clips.
- [x] Android 10 (2026-12-03, větev `claude/android-10-parita` z `origin/v1.4` b3b0433a, čeká na sloučení): Captions for this clip (výběr stopy nebo nové stopy, čárkovaná značka v časové ose, Captions tlačítko s hotovými titulky nejdřív nabídne stopu), styl titulků v sekcích Layout / Font / Color / Outline / Shadow / Box / Animation, oprava: křivky a HSL se kreslí, stabilizace Stacku u vrstev a ořezu, export podle prvního klipu. V emulátoru prošlé: výběr stopy u klipu i u tlačítka Captions, sekce stylu, Adjust Advanced s živým náhledem, filtry, Transition Start / End, export dlaždice.
- [x] Android 11 (2026-12-03, větev `claude/android-11-parita` z `origin/v1.4` 113fcc20, čeká na sloučení): panel titulků se záložkami (Text se seznamem řádků, Style, Translate, Presets jako karty + Save / Update / Delete), presety titulků podruhé (Brainrot, Box highlight, Mixed font, Cinematic 2, Popping), Mluvené slovo barevně a Dvě písma, dlaždice animací titulků s ukázkou, tlačítko přechodu na střihu, Titulky za Rozdělit, závěrečná karta v exportu, opravy: pád náhledu při přidání přechodu, titulky s klipem bez zvukové stopy. V emulátoru prošlé: panel titulků (Text, Style, Presets s kartami, dlaždice animací), tlačítko přechodu (šedé přidá a otevře, bílé otevře), export s kartou (6,5 s, karta správně otočená), generování nové stopy (projekt "Caption tracks" nemá zvukovou stopu, takže jen hláška).
- [x] Android 13 (2026-12-04, větev `claude/android-13-parita` z `origin/v1.4` e519cb6c, čeká na sloučení): plus u řádku zvuku na časové ose (Z Files, Z videa, Knihovna zvuků; řádek zvuku je vždy), HDR export (přepínač, vždy HEVC, hláška když telefon HDR neumí), bez HDR se HDR záběry převedou do SDR jako na iOS. Na iOS od Android 12 nic nového. Smooth slow motion v náhledu ověřen v emulátoru: plynulé, pauza a posun nezamrznou.
- [x] Android 14 (2026-12-04, větev `claude/android-14-parita` z `origin/v1.4` 07ecb49d, čeká na sloučení): sloupec plusů vlevo od časové osy jako iOS (značka titulků u každé stopy: ťuk otevře, podržení Upravit / Nová stopa; + Text, + Obrázek, + klipy z Fotek nebo Souborů, + zvuk), zrcadlení Stacku i na jeho textech, obrázcích a video vrstvách (i ořez), pohyblivé zrno na obrázkových vrstvách, průzkum modelu pro malovanou masku (EfficientSAM-Ti, návrh v decisions.md).
- [x] Android 15 (2026-12-04, větev `claude/android-15-parita` z `origin/v1.4` c3f1381c, čeká na sloučení): malovaná maska (Mask > Custom) jako iOS: tahy Ponechat / Odebrat v náhledu, každý dotčený objekt celý (EfficientSAM-Ti, přibalený offline model, Apache 2.0, +41 MB), sledování po klipu do `MaskPicks.samples` jako iOS (maska z iPhonu se čte), maska do cache, průběh a Zrušit v panelu. Custom se jako na iOS nabízí jen u masky, která už Custom je. Příchod / odchod vrstvy ve zrcadleném Stacku se zrcadlí. Zrcadlený Stack s textem a video vrstvou ověřen v emulátoru v náhledu i exportu.
- [x] Android 16 (2026-12-04, větev `android-16-parita` z `origin/v1.4` 3bbc3be8, čeká na sloučení): přechod Maska osoby (TRANS-05, .bbc z iPhonu se přečte, náhled i export), menu přechodů a efektů jako knihovna (Délka nahoře, Fine-tune na dlaždici, bez Začátek / Konec a bez textu dole), Oříznout zase samostatné tlačítko, sledování Custom masky na statickém záběru dvakrát rychlejší. V emulátoru ověřeno: export Masky osoby, Custom maska na video vrstvě (výřez, sledování 3 s za 38 s) a na obrázku (tah přes psa a strom vzal oba objekty).
- [x] Android 17 (2026-12-05, větev `android-17-parita` z `origin/v1.4` 370f7bf7, čeká na sloučení): CI na v1.4 zase zelené (projekty z iOS 21 až 29 se čtou: Křivka choppy, nové efekty a přechody; neznámý efekt nebo vzhled přechodu se vynechá, projekt se vždy otevře), Křivka Sekaně / Plynule, lišta seřazená podle barev a Knihovna zvuků schovaná do 1.5, přechody Negativ a Vjezd postavy, Fine-tune pohyblivých přechodů (Ostrost, Rozmazání pohybu) a Stejně na všech střizích, efekty Stín, Stop motion, Dlouhá závěrka a Dadcam, půlky tlačítka přechodu na krajích videa a nová ikona, stabilizace a tracking video vrstvy přerámují její vlastní obraz (iOS 21), presety titulků Yellow Box, Stacked emphasis (ťuk na slovo = velké / malé), Box karaoke, VHS retro, Mixed font na pevném nejdelším slově, Autotune z iPhonu se neztratí; po sloučení v1.4 i iOS 25b (Hlavní objekt u nových přechodů s maskou, Maska osoby bez černého snímku, Použít na Všechny / Vybrat střihy). V emulátoru ověřeno exportem: všechny nové efekty a přechody, čtyři nové presety titulků, ikona a půlka tlačítka přechodu, lišta podle barev.
- [x] Android 18 (2026-12-06, větev `android-18-autotune` z `origin/v1.4` 13485004, čeká na sloučení): Autotune (iOS 29 až 29c) s tlačítkem za Řečí u klipu, Stacku a zvuku, panel s Vocoder, Robo a tóninou (Auto z hudby projektu nebo z hlasu), ladí se do stejného WAV jako Odstranění šumu; Dadcam jemnější jako iOS 22b. V emulátoru ověřeno: tlačítko za Řečí, zapnutí najde tóninu (hlas `say`: Auto · F# minor), Hotovo, Vocoder 53 % a Robo 44 % se uloží a udělá se nový zvuk; Dadcam na záběru osoby (360p, nic přepálené); VHS Overlay s titulky Yellow Box exportem (linky, PLAY, datum i titulek, obraz nezčerná).
- [ ] Zbývá z parity s iOS (stav 2026-12-06, po Android 18): iOS 20 (motion blur s víc vzorky, ve `v1.4` zatím není), prolnutí u video vrstev (odloženo), Enhance voice (odloženo, model 585 MB), Track u Stacku bez nového hledání objektu po střihu, robo písničky (v 1.4 vypnuté i na iOS), HDR u běžných (SDR) záběrů (iOS je zabalí do HLG, Android nechá SDR), karta importu s tipy (iOS ImportWait, mezi tipy i HDR Export), malé animované obrázky na dlaždicích přechodů a efektů, "živé posuvníky" všude (Android mění hodnotu až po puštění posuvníku, kromě Adjust). Odchylky (Android-obdoba): Vjezd postavy (Subject Slide In) vjíždí celým klipem, ne jen postavou (Android nemá masku příchozího klipu po snímcích), rozmazání pohybu u přechodů je jeden průchod přes celý snímek, Dlouhá závěrka průměruje snímky během otevřené závěrky, Dadcam je jeden shader na vlastním obraze klipu (na iOS na hotovém obraze), VHS titulků bez rozmazání. Malá odchylka: Custom maska nenasledovaná na pohyblivém záběru drží masku namalovaného snímku (iOS hledá tahy v každém snímku); Dokončit sledování spouští hned, takže nastane jen po Zrušit.
- [ ] Sloučení s `v1.4`: větev už obsahuje merge origin/v1.4 (BPM, 85d0985), konflikty byly jen v dokumentech. Zkouška 2026-12-02 13:15: v1.4 má navíc 5 commitů (hlasitost v dB na iOS, parity fixtures), konflikt jen v `docs/roadmap.md` (ponechat obě strany). Po sloučení ověřit, že Android čte hlasitost stejně jako nové iOS (fixtures z bd08944).
