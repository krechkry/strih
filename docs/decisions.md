# Rozhodnutí

Nejnovější nahoře. Formát: datum, rozhodnutí, proč.

## 2026-11-30
- **Mac: lišta akcí Střih, Text a titulky, Rámeček, Vzhled, Zvuk** (Krystof přehodil titulky a vzhled). Adjust je na Macu vždycky vidět jako první ve Vzhledu, i mimo režim Pro: na desktopu je na něj místo. iPhone beze změny.
- **Mac: panely vpravo ukazují víc najednou** (blok 16). Co bylo na iPhonu v záložkách, je na Macu pod sebou s nadpisy (Text, Styl titulků, Pokročilé úpravy), presety a volby jsou mřížka přes celou šířku, pilulky se zalamují. Záložky zůstaly jen tam, kde jde o jinou práci (Titulky: Text, Styl, Přeložit; Úpravy: Základní, Pokročilý, Efekty), aby panel nebyl jedna dlouhá stěna ovládání. Rychlost má dál Stálá / Křivka, to je volba režimu, ne záložky. iPhone a iPad beze změny.
- **Mac Asset browser (blok 17): kategorie jen z toho, co appka už má**, žádné nové presety. Hudba a zvuky: na téhle větvi není přibalená knihovna hudby (Bombo Library je plán 1.4), takže kategorie ukazuje zvuky projektu a tvoji knihovnu. Klik dělá to samé jako stejná věc jinde v appce (filtr na vybraný klip, styl na vybraný text, jinak nový text na playheadu), vždy jeden krok zpět.
- **Vlastní knihovna (blok 17, druhá část) je složka jen na Macu** (`Application Support/Library`), obrázky a zvuky. Projekt si při použití vezme vlastní kopii, takže smazání z knihovny nic nerozbije a knihovnu nehlídá úklid médií. Zatím bez iCloudu: Krystof rozhodne, jestli ji synchronizovat jako presety.
- **Mac: lišta akcí seřazená do skupin podle toho, s čím souvisí** (blok 15). Na Macu se kvůli tomu mění pořadí oproti iPhonu (Speed je u Střihu, Captions u Textu), uvnitř skupiny zůstává pořadí jako na iPhonu. iPhone beze změny, tam je lišta úzká a pořadí podle častosti. Barvy skupin zůstávají zapnuté (Krystof 2026-11-30: "Nechat jsou dobrý."): jemné, Střih bílý, limetková dál jen pro to, co je zapnuté. Vypnout jdou jedním přepínačem `ToolGroup.colorsOn`.
- **Mac: u spodní hrany okna jen tichý stavový pruh** (inbox). Proč: schovaný Dock vyjíždí zespodu, takže časté klikání tam překáží. Úložiště a Nastavení jsou v rohu, protože se otevírají jen občas. Vytížení ukazuje celý Mac (procesor, paměť), ne jen BOMBOCUT, aby bylo vidět, proč se něco seká.
- **Mac: velký přehrávač vlevo je volba, ne výchozí stav** (inbox). Nabízí se jen u videa na výšku a v dost širokém okně, zapíná se tlačítkem v horní liště a pamatuje se. Proč: u videa na šířku by video na celou výšku zabralo skoro celé okno.
- **Funkce stop jako v DaVinci (blok 06) se v inbox dávce nestavěly.** Zabraly by celou session a zasahují do přehrávání, exportu a zvuku, navíc čekají na větev `v1.4-tracks`. Zůstávají v plánu (mac.md, blok 06), čeká se na Krystofovo "jedem".
- Mac: tlačítka workspace (Média, Efekty, Přechody, Assety) jsou v horní liště střižny s názvem, ne jako samotné ikonky v panelu (Krystof: ikonky byly kryptické).
- Mac: panely vpravo mají využít výšku (víc najednou, méně záložek) a Assety budou prohlížeč s kategoriemi ve vlastním bočním sloupci (Krystof, bloky 16 a 17 v mac.md).
- **Mac se platí zvlášť** (Krystof: 9.99 neodpovídá desktopové verzi). iPhone a iPad dál 9.99, Mac vlastní jednorázový nákup, majitelé iPhone verze levněji. Ceny 24.99 a 14.99 (Krystof potvrdil). Pořád bez předplatného a bez zamčených funkcí. Zůstává jedna appka se stejným bundle ID (stejné projekty, iCloud), Mac jen odemyká jiný nákup. Před stavbou ověřit u Applu, záloha je samostatný Mac záznam. Plán v `docs/mac.md` (blok 07).
- **Nákup pro Mac postaven (blok 07):** koupě pro Mac (24.99 i 14.99) odemyká i iPhone a iPad (kdo zaplatil víc, má všechno), koupě na iPhonu (9.99) Mac neodemkne, jen ho zlevní. Každá platforma má vlastních 7 dní zdarma. Mac verze se pozná při buildu (Mac Catalyst), takže iPad verze spuštěná na Macu ("Designed for iPad") se chová jako iPad. Na iPhonu a iPadu se pro uživatele nic nemění.
- **Mac workspace: barva patří souboru, ne jednomu klipu** (jako v DaVinci: všechny klipy z jednoho záběru mají stejnou barvu). Složky a barvy se ukládají do projektu, ať se neztratí přes iPhone. Workspace se ukáže jen v širokém okně, v úzkém by zmáčkl video.
- **MCP pro Clauda jen na Macu.** iPhone nemá místní MCP, akce pro Zkratky na iPhonu zatím ne.
- **MCP bez pomocného programu: appka poslouchá na `127.0.0.1:51740`, Claude se připojí přes `nc`** (macOS ho má vždy). Proč: soket ve složce appky by na novém macOS mohl vyvolat dotaz "přístup k datům jiné appky", vlastní program navíc = druhý target a podepisování. Jen místní adresa, v základu vypnuté, požadavky z webových stránek (HTTP) appka zavře.
- **Export přes Clauda jen otevře obrazovku exportu**, spustí ho člověk (export ukládá do Fotek). Snímek z videa dostane Claude jen když si o něj řekne (`get_frame`).
- **MCP výchozí volby zvolil Claude sám** (Krystof otázky nechal na něm): první umí číst projekt a titulky, stříhat a opravovat titulky. Krystof může změnit.

## 2026-11-29
- **Mac verze bude mít MCP pro Clauda** (Krystof, "velmi důležité"). Zatím se nestaví, ale s MCP se počítá v každém rozhodnutí o Mac verzi. Návrh: příkazová vrstva v appce (stejná pro MCP, menu, Zkratky), přibalený pomocný program `bombocut-mcp`, v základu vypnuté. Bombocut sám dál nic neposílá, pravidlo "žádné AI filtry" platí. Plán v `docs/mac.md` (2c).
- **Mac v App Sandboxu se stejným bundle ID** (jedna koupě pro všechna zařízení, dokud Krystof nerozhodne jinak). Testovací buildy pro Krystofa mají vlastní ID `cz.krechler.bombocut.mactest`, ať nepíšou do Dokumentů ani do kontejneru budoucí skutečné appky. První nahrání na Mac (`./upload.sh mac`) jen na Krystofův pokyn, protože zaregistruje Mac Studio a vytvoří profil v jeho Apple účtu.
- **Mac: panel nástroje vpravo, ne dole** (jen Mac, ne iPad). Proč: v širokém okně by panel přes spodní polovinu zakryl timeline i náhled, vpravo je místo. Výběr objektu zůstává dole. Přetahování z Finderu a "Uložit do složky…" platí i pro iPad (nic nerozbijí a hodí se tam taky).
- **Mac: Cmd + kolečko zoomuje kolem kurzoru, ne kolem playheadu.** Playhead v BOMBOCUT stojí uprostřed, takže aby místo pod kurzorem zůstalo na místě, posune se při zoomu čas playheadu. Tak to dělají střižny na desktopu. Během přehrávání zůstává zoom kolem playheadu. Sevření prstů na trackpadu zoomuje dál kolem playheadu, stejně jako na iPhonu. J pozpátku jen tam, kde to náhled umí, jinak skok o sekundu zpět. Nový projekt z menu (Cmd+N) otevře galerii Fotek, Import (Cmd+I) ve střižně přidá klipy, na domovské obrazovce otevře soubory.
- **Mac verze stojí na 1.4:** větev `mac` je sloučená s `v1.4` a dál se do ní `v1.4` slučuje. Proč: Mac vyjde spolu s 1.4 a rozložení střižny pro Mac by se jinak těžko spojovalo s novinkami 1.4. Mac práce běží v noci 2026-11-29 po blocích, každý ve vlastní session pod "Mac / 1.4 / Mac verze" (plán v `docs/mac.md`).
- **Video v horních stopách bude plnohodnotný klip** (rychlost, efekty, maska, všechno), na iPhonu i na Macu. Overlay zůstane jen pro text a obrázky (a adjustment). Proč: na desktopu rozdíl omezuje funkce a projekty se musí mezi zařízeními shodovat. iPhone nechá kompaktní zobrazení, Mac ukáže stopy V1, V2... Zatím nestavěno, plán v `docs/mac.md` (fáze 2b).
- **Mac verze přes Mac Catalyst** (stejná appka a kód jako iPhone, větev `mac`), ne zvlášť appka pro Mac. Jen Apple Silicon a macOS 26+ (modely na Intelu nejedou, překlad titulků na Macu potřebuje macOS 26). Stejné bundle ID = jedna koupě pro iPhone, iPad i Mac, konečné rozhodnutí před vydáním. Podrobně `docs/mac.md`.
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
