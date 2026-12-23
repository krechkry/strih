# Stabilizace: průzkum a zadání

Průzkum 2026-12-23 (Krystof: "lepší stabilizaci, která funguje stejně dobře jako DaVinci", do všech platforem, na Macu navíc gyro). Krystof schválil 2026-12-23, patří až do 1.6. Motor staví session iOS / 1.6 / 01, test gyra Mac / 2.0 / 04.

## Proč je dnešní stabilizace slabá (přečteno z kódu)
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

## Zadání A: nový motor z obrazu (iPhone, Mac, Android)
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

## Jak se pozná, že je to dobré
- Gyro v záběrech je přesný záznam skutečného pohybu kamery. Motor A se na nich dá změřit číslem, bez dívání: jak přesně trefil pohyb a kolik otřesu zbylo.
- Sada záběrů: chůze, ruka na místě, jízda, orbit, panning, detail s mělkou ostrostí, lidé přes půl obrazu, tma, LOG, 24 / 30 / 60 fps, iPhone.
- Srovnání vedle sebe: originál, dnešní, nová, DaVinci. Poslední slovo má Krystof.
- Záběry a snímky z nich nikdy do gitu.

## Pořadí
1. Měřicí sada a nový motor A ve sdíleném Swift kódu, první srovnání vedle sebe.
2. Panel s režimy na iPhonu a na Macu.
3. Gyro na Macu.
4. Android podle stejných fixtures.

## Zdroje
- DaVinci: https://borisfx.com/blog/how-to-stabilize-video-in-davinci-resolve/
- Final Cut Pro: https://support.apple.com/guide/final-cut-pro/verbacf92b/mac
- Premiere: https://helpx.adobe.com/premiere/desktop/add-video-effects/commonly-used-effects/warp-stabilizer-settings.html
- Gyroflow: https://github.com/gyroflow/gyroflow, Sony https://docs.gyroflow.xyz/app/getting-started/supported-cameras/sony, měření z obrazu https://docs.gyroflow.xyz/app/advanced-usage/input-data.md
- Čtečka dat: https://github.com/AdrianEddy/telemetry-parser, objektivy https://github.com/gyroflow/lens_profiles
- DaVinci proti gyru: https://www.dpreview.com/forums/threads/how-good-is-digital-stabilization-in-post-without-gyro-info-comparing-davinci-resolve-stabilization-and-gyro-informed-gyro-stabilization.4829766/
- Dráhy kamery: https://research.google/pubs/auto-directed-video-stabilization-with-robust-l1-optimal-camera-paths/
