# Rozhodnutí

Nejnovější nahoře. Formát: datum, rozhodnutí, proč.

## 2026-12-01
- **Helper 05, průvodce učí, nediktuje** (feedback Krystofa z TestFlightu 2611302157, cílovka úplní začátečníci): krok s akcí nemá "Další", potvrdí ho jen akce (ťuknutí na ukázanou věc nebo to, co se po ní objeví). Po splnění radostný poskok kuličky a po 0,56 s sám dál. Ťuknutí appka nebere: Helper ho jen vidí přes gesto na oknech appky (`cancelsTouchesInView = false`), takže tlačítka fungují jako vždy a průvodce pozná ťuknutí, i když se obrazovka hned změní.
- **Během průvodce jde ťuknout jen na ukázanou věc** (a kartu), ostatní ťuknutí Helper zachytí (kulička zavrtí hlavou). Výjimka: když kulička nemá na co ukázat (věc tu není, je pod jinou obrazovkou, nebo krok jen čeká, např. na výběr klipů), ťuká se všude, aby se uživatel mohl vrátit nebo pokračovat. Systémová okna (upozornění, systémový výběr, Soubory, sdílení) a import klipů: Helper se schová a čeká.
- **Nerozbít se, přizpůsobit se:** vrácený krok (zrušený výběr, odchod z editoru) vrátí průvodce na ten krok. Krok udělaný jinou cestou se počítá jako hotový. Otevřený panel přes nástroje: kulička ukáže jeho fajfku. Rady pod kartou se skládají z toho, co je na obrazovce (editor / domov, klávesnice, režim, báze nástrojů), ne z ručně psaných vět, které byly mimo (Export "dál v nástrojích", Text "jen v Pokročilém", "vrať se k projektům" při pojmenování).
- **Body 1 (otevřít Helpera při prvním spuštění s krátkou prohlídkou), 8 (kulička naznačí gesto) a 9 (Helper sám přepne obrazovku) z téhož feedbacku** jsou na další bloky, ne v 05.

## 2026-11-30
- **Helper 04, hlas:** poslouchá offline. Na iOS 26 nový `SpeechAnalyzer` (`SpeechTranscriber`), když je jeho model pro jazyk appky v iPhonu. Jinak `SFSpeechRecognizer` s `requiresOnDeviceRecognition` (iOS 18 a dál). Když jazyk umí jen nový model a ten v iPhonu ještě není, iOS ho stáhne od Applu při prvním ťuknutí na mikrofon (jako jazyk diktování, jednou, nic se neposílá ven). Když offline rozpoznání v jazyce appky nejde, mikrofon v poli není. Poslech skončí sám po pauze 1,8 s (nebo po 8 s ticha, nejdýl 30 s), znovu ťuknutí odešle hned. Rozpoznaný text jde stejnou cestou jako napsaná otázka. Na iPhonech bez Apple Intelligence (pole jinak jen hledá) dostane otázka nahlas připravenou odpověď, aby bylo co přečíst.
- **Helper mluví** hlasy systému (`AVSpeechSynthesizer`, offline): nejlepší nainstalovaný hlas pro jazyk appky (region telefonu, pak kvalita, bez legračních hlasů). Přepínač s reproduktorem v hlavičce panelu, výchozí zapnuto, pamatuje si to. Se zapnutým VoiceOverem odpověď čte VoiceOver (oznámení), ne druhý hlas. Čtení se zastaví při zavření Helpera, při "Ukaž mi" a když se znovu ptá.
- **Hlas a zvuk appky:** Helper z editoru video pozastaví (už od bloku 01). Při poslechu se audio session přepne na nahrávání, pak se vrátí normální přehrávání editoru (`AudioMix.apply`). Když je otevřený režim voiceoveru (ten si drží vlastní session), Helper neposlouchá (mikrofon schovaný) a na session nesahá. Nová oprávnění: `NSSpeechRecognitionUsageDescription` (EN + CS), text k mikrofonu doplněný o Helpera.
- **Helper 03, otázky vlastními slovy:** jen kde je Apple Intelligence (`SystemLanguageModel.default.availability`), kód za `#if canImport(FoundationModels)` a `#available(iOS 26)`, framework je slabě linkovaný (`-weak_framework` v `project.yml`), takže appka dál běží na iOS 18. Model dostane jen úryvky z nápovědy (volnější hledání z bloku 02: stačí jedno slovo, nejvýš 7 úryvků s id) a vrací strukturovanou odpověď (`@Generable`): jestli odpověď v úryvcích je, z kterých úryvků je, text, id průvodce nebo úryvku a kotvy. Kód pak zahodí id, která neexistují. Když odpověď neodkazuje na žádný úryvek, který dostal, je to "to nevím". Každá otázka má novou session (úryvky se mění a kontext modelu je malý), v panelu je vidět posledních 6 otázek, po zavření Helpera zmizí.
- **Čeština a Apple Intelligence:** Foundation Models češtinu neumí (Apple k listopadu 2026 uvádí 16 jazyků, čeština mezi nimi není). Appka to kontroluje za běhu (`supportedLanguages`), takže až ji Apple přidá, model se v češtině zapne sám. Do té doby česky: hledání z bloku 02 a po odeslání otázky připravená odpověď (nejlepší průvodce, jinak nejlepší položka z nápovědy s "Ukaž mi", jinak "to nevím"). Starší iPhony bez Apple Intelligence: pole jen hledá, bez chatu (podle zadání). Když model hodí chybu kvůli jazyku otázky, Helper dá připravenou odpověď.
- **Helper je verze 1.5** (větev `v1.5` z `v1.4`). Rozumí offline přímo v telefonu přes Apple Foundation Models (on-device, iPhone 15 Pro a novější, dostupnost se kontroluje). Starší iPhony dostanou hledání v nápovědě a připravené průvodce. Žádný cloud, žádný sběr dat. Hlas: poslouchá (offline rozpoznání řeči) i mluví (offline hlas systému). Jen ukazuje, za uživatele neťuká (Krystof).
- **Helper odpovídá jen ze znalostní báze**, která se generuje z kódu a lokalizovaných textů (blok 02), aby odpovídala skutečnosti. Když odpověď v bázi není, řekne "nevím". Plán bloků: [helper.md](helper.md).
- **Helper běží ve vlastním průhledném okně nad appkou**, aby fungoval i nad editorem (ten je fullScreenCover) a jeho panely. Dotyky jdou do appky všude kromě karet Helpera, takže uživatel ťuká do skutečných tlačítek.
- **Kotvy:** tlačítka se značí `.helperAnchor("id")`. Každý nástroj ve spodní liště editoru má kotvu sám (`tool.` + anglický název), ostatní místa ručně. Průvodce se posune sám, když se objeví kotva dalšího stavu (např. nástroje vybraného klipu), takže nemusí hlídat appku zevnitř.
- **Znalostní báze Helpera se generuje skriptem** `tools/helper-kb.py` z kódu (nástroje ve spodní liště, tipy, přepínače s popisem) a z `Localizable.xcstrings`, nepíše se ručně. CI ji kontroluje proti kódu, takže když se nástroj přejmenuje nebo zmizí, build testů spadne, dokud se báze nepřegeneruje. Popisy panelů a posuvníků zatím v bázi nejsou (blok 05).
- **Hledání bez AI pro všechny iPhony:** stačí polovina slov, české koncovky se odpouští, malá slova a "video" se přeskočí. Když nic nenajde, Helper řekne "o tomhle zatím nic nevím" a nabídne průvodce, nikdy nehádá.
- **"Ukaž mi" skládá průvodce sám** z báze: otevřít projekt, vybrat správnou věc (podle toho, ve které liště nástroj je), ukázat nástroj. U přepínače ukáže nástroj, ve kterém přepínač je.
- **Help tlačítko** je `?`: doma vedle Nastavení, v editoru vlevo od Exportu (v obou režimech, Základní i Pokročilý).

## 2026-11-29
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
