# Rozhodnutí

Nejnovější nahoře. Formát: datum, rozhodnutí, proč.

## 2026-11-30
- **Auto Mix je řešení na jedno klepnutí** (Krystof): ruční oprava kategorií je jen doplněk. Na Androidu se rozpoznávání (jiný model než iOS) ladí na skutečných nahrávkách, aby výsledek seděl bez zásahu.
- **LOG z kamer Sony, Canon, Fuji a dalších** se vyzkouší později, až budou ukázkové klipy.
- **Maska na Androidu přes LiteRT a modely přibalené v appce**, ne přes ML Kit (ten posílá Googlu statistiky použití, proti pravidlu bez sběru dat). Appka asi o 5 MB větší.
- **Android bere za vzor iOS 1.4 s horními stopami** (větev `v1.4-tracks`, Krystof: změnil zásadní funkce a nechce, aby se Android dělal dvakrát). Android větev má `v1.4-tracks` sloučenou, sessions se jmenují "Android / 1.4 / NN / ...".
- **Android dohání iPhone 1.3.2 po blocích** ve vnořených sessions "Android / 1.4 / NN / téma", rodič "Android / 1.4 / Android verze" slučuje a hlídá CI. 
- **Android se staví a testuje jen v CI** (cloud nemá Android SDK). Screenshoty z emulátoru a chyby kompilace jdou do větve `screenshots/<větev>`.
- **Fotky v projektu se ukládají stejně jako na iOS** (60 s video po 1 snímku + `still`), aby projekty a .bbc šly otevřít na obou. Android ale přehrává samotný obrázek, jinak by texty a přechody přes fotku běžely 1 snímkem za sekundu.
- **Zvuk z videa na Androidu odkazuje na samotné video** (iOS píše nový zvukový soubor). Obě appky otevřou projekty té druhé.
- **Blend módy vrstev se na Androidu ukládají, ale zatím kreslí jako Normal** (potřebují vlastní shader).

## 2026-11-29
- **Video v horních stopách = plnohodnotný klip, na iPhonu i Macu** (Krystof). Overlay zůstává jen pro text, obrázky a adjustment. Uděláno bez přepisu modelu: video v horní stopě zůstává `Overlay` a dostává postupně všechny schopnosti klipu a stejnou lištu, takže staré projekty i iPhone s 1.3 dál fungují. Větev `v1.4-tracks`, plán `docs/tracks.md`.
- **TRANS-00 Zoom, Posun a Pop předělané:** pohyb jde po symetrické bezier křivce (nejrychlejší uprostřed, kde se klipy přepnou), motion blur je skutečný: obraz se vykreslí v několika okamžicích během závěrky a zprůměruje (3 v editoru, 7 v exportu), zoom blur zmizel. Nové posuvníky Ostrost pohybu (výchozí 65) a Motion blur (výchozí 180°), pamatují si poslední hodnotu. Týká se i přechodů ve starých projektech (vypadaly špatně, Krystof chtěl předělat). Pop: klip naskočí z malého s malým překmitem, odcházející klip se trochu zmenší.
- **Nové přechody (TRANS-01 až 04) jako "vzhled" přechodu:** Záblesk, Třes, Light leak a Glitch jsou nová dlaždice v panelu přechodu vedle stávajících. V souboru je pod nimi dál obyčejný crossfade, takže Android a starší verze přehrají normální prolínačku (nic se nerozbije). Nastavení se mění po puštění posuvníku (přechod se hned přehraje znovu), ne živě během tažení, protože přechod se počítá při sestavení videa. Light leak má místo libovolných barev 4 palety (Teplá, Červená, Zlatá, Růžová), vlastní barvy jdou přidat později. Klipy se přepnou v nejsvětlejším nebo nejsilnějším momentu (u Záblesku podle posuvníku Vrchol).
- **EFF-03 VHS Overlay:** jde na hotový obraz klipu (po filtru a Adjust), takže řádky a text sedí na snímku. Ovládání: Síla, Řádky, Šum, Třes, Rozpité barvy, Pruh trackingu (zap/vyp + síla), Text na obrazovce (Vypnuto / PLAY / REC, tečka u REC bliká), Datum (dnešní datum v rohu). Šum a trhání se mění 30x za sekundu a pro stejný snímek vypadají vždy stejně (náhled = export). K tomu vestavěný filtr VHS ve Filtrech (vybledlé barvy, zvednutá černá, trochu zrna), dá se kombinovat s efektem.
- **Nahrávání do TestFlightu přes App Store Connect API klíč** (role App Manager), ne přes přihlášení v Xcode, které samo vyprší. Klíč a jeho čísla jsou jen na Mac Studiu v `~/.appstoreconnect/`, nikdy v gitu.
- **LOG záběry, jak je to postavené:** appka pozná Apple Log podle značky v souboru (Log transfer function v popisu videa), u klipů z Fotek i ze Souborů, při novém projektu i při přidání do projektu. Otázka je karta přes obrazovku (ne samostatné okno, aby se nepohádala s galerií, která se zrovna zavírá). Klepnutí mimo kartu = nepřevádět, a příště se zeptá znovu. Převod dá na klip filtr Log Neutral, jde změnit nebo smazat ve Filtrech. Apple Log 2 z nejnovějších iPhonů má jinou křivku, zatím se nepozná (filtry na něj nejsou). Vrstvy (video jako overlay) se zatím neptají. Nastavení je v Nastavení, Výchozí hodnoty, řádek LOG záběry.
- **LOG záznam (1.4):** při importu LOG záběru se appka zeptá: "Nepřevádět, nabarvím si sám" nebo "Konvertovat do Rec.709", s checkboxem "A už se mě neptej". V Nastavení je na to přepínač. Převod = filtr Neutral z Apple Log. Převody Apple Log a vlastní `.cube` LUTy už ve Filtrech jsou, nové je jen rozpoznání při importu, otázka a nastavení (Krystof).
- **Efekty:** nástroj "Efekty" u klipu (vedle Filtrů), jeden efekt na klip, nový nahradí starý s hláškou. Nastavení se pamatuje pro celou appku. První dva: Camera Shake a Mosaic Blur (nemají otevřené otázky). Mosaic zatím na celý obraz, Camera Shake má motion blur jako úhel závěrky (180° výchozí, 3 vzorky v editoru, 7 v exportu).
- **Inbox: opravy, které se týkají i 1.3.2, jdou na `main`** a slučují se do `v1.4`. Opravy funkcí, které existují jen v 1.4 (Stack s vrstvami, Auto mix, voiceover), jdou rovnou na `v1.4`.
- **Stack trim:** vrstvy ve Stacku drží svoje snímky. Co leží nad uříznutou částí, se uřízne s klipem, vrstva jen nad uříznutou částí zmizí (zpět přes Undo).
- **Auto mix:** efekty se řídí nejhlasitějším momentem (ne průměrem) a nesmí se zesílit o víc než 3 dB. Každý druh zvuku má strop pro nejhlasitější moment. Ztlumené a vypnuté zvuky auto mix nikdy nezapne. Panel má jen předvolby, seznam "Co auto mix slyšel" zůstal sbalený kvůli opravě špatně poznané kategorie.
- **Voiceover nahrává vždy mikrofonem iPhonu.** Bluetooth jen jako výstup v plné kvalitě (A2DP), výběr mikrofonu zmizel.
- **AUD-03 křivka zvuku klipu je uvnitř spodního okraje klipu** (ne samostatný řádek), aby timeline nebyla vyšší. Jde snadno přesunout, Krystof rozhodne po testu.
- **Testy v simulátoru jen když je to opravdu potřeba.** Když build projde a CI je zelené, build jde do TestFlightu a Krystof testuje na iPhonu (je to rychlejší).
- **Plán 1.4 je v repu** (`docs/1.4-backlog.md`), převzatý z claude.ai Projektu. Rozhodnutí z 2026-11-27 a 28 k efektům, přechodům, Autotune a Bombo Library jsou zapsaná přímo u položek v backlogu.
- **Opravy z 1.3.2 sloučené do `v1.4`.** Tam, kde obě větve měnily totéž (výběr "Apply to", řádky v timeline), zůstává obojí: Apply to pro zvuky a texty i vrstvy ve Stacku, místo pro živý voiceover i pro novou stopu titulků.
- **První TestFlight build 1.4** z větve `v1.4`, aby šly novinky 1.4 vyzkoušet na iPhonu. Do App Store jde dál 1.3.2.
- **Nahrávání do TestFlightu z Mac Studia** přes `./upload.sh` (xcodebuild, bez Xcode GUI). Nový distribuční certifikát bez Š, starý cloudový s Š Apple odmítal.
- **Cena zvednutá na 9.99** (jednorázově, dřív 149 Kč). Krystof změnil v App Store Connect.
- **Kontext žije v repu**, ne v next-chat dokumentech: `CLAUDE.md` + `docs/`. Aby se nic neztrácelo v chatech.
- **Workflow:** kód v Code session na Mac Studiu ve složce `strih`, jedna session na jeden úkol. Byznys, marketing, App Store texty a rozhodování v chatech v claude.ai Projektu Bombocut.
- **Zálohy:** GitHub (kód + docs), Mac Studio (pracovní kopie), Time Machine (celá složka `CLAUDE AI`). Velké soubory (`assets/`, `backups/`) nejsou v gitu.
- **Větve:** `main` = opravy 1.3.2, `v1.4` = velké novinky. Na `main` se smí pushovat rovnou.

## 2026-11-28
- **1.4 na vlastní větvi** `v1.4`, aby opravy 1.3.x mohly jít ven bez nedodělaných novinek.

## 2026-11-23
- **3D:** jen trackball, živé keyframování z trackballu odstraněno (Krystof: glitchy, teď ne).

## 2026-11-04
- **Apple tým přejmenován na "KRYSTOF KRECHLER"** kvůli chybě Apple s písmenem Š v názvu týmu (FB24633162). Obejití přes `fix-upload.sh` by už nemělo být potřeba.

## 2026-10-23
- **Paywall v každém store buildu, i v TestFlightu.** App Review běží ve stejném sandboxu, beta zdarma by recenzentovi schovala nákupy.

## 2026-10-21 (overnight, podrobně v [archive/2026-10-21-overnight.md](archive/2026-10-21-overnight.md))
- Výběr jen v timeline, žádné klepnutí do náhledu pro výběr ("nehádat").
- Průhledné video jako HEVC s alfa kanálem (.mov), ne PNG sekvence ani GIF.
- "Keyframe" a "Motion blur" zůstávají v češtině anglicky, tak to říkají čeští střihači.
- Stabilizace a tracking nejsou v Apply to, měří se pro každý klip zvlášť.
