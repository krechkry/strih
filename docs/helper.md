# Helper (1.5)

Nápověda, které se dá ptát jako člověka (textem i hlasem). Zná Bombocut, odpovídá jen pravdivě a umí provést
uživatele krok po kroku: limetková kulička přeletí ke tlačítku, přetvoří se do jeho obrysu a zbytek obrazovky
ztlumí. Jen ukazuje, nikdy neťuká za uživatele.

Zadání: inbox 2026-11-30 (Krystof). Rozhodnutí: [decisions.md](decisions.md), 2026-11-30.
Větev: `v1.5` (založená z `v1.4` 2026-11-30).

## Bloky

Každý blok je samostatná session ("iOS / 1.5 / 0X / ..."), vlastní commit, push a zelené CI.

- [x] **01 Kulička, ztlumení, kotvy, průvodce, help tlačítko** (2026-11-30)
  - tlačítko `?` vpravo nahoře na domovské obrazovce a v editoru (vedle Exportu), od 2026-12-05 Bombo
  - seznam průvodců s hledáním (hledá v názvech a klíčových slovech, česky i anglicky, bez diakritiky)
  - 10 připravených průvodců: prohlídka editoru, nový projekt, rozdělit klip, rychlost, titulky, text, hudba, filtry, efekty, export
  - kulička: pružiny, nikdy neskáče; squash and stretch podle směru letu, při zastavení se rozplácne; u cíle se zmenší do kuličky, přeletí a rozevře do obrysu; oči koukají, kam letí, a mrkají
  - průvodce se sám posune, když uživatel krok udělá (např. vybere klip), a přeskočí kroky, které už jsou hotové
  - když prvek na obrazovce není: kulička sedí na kartě a karta řekne proč (nástroj je dál v liště, je jen v režimu Pokročilý, nebo je na jiné obrazovce)
- [x] **02 Znalostní báze a hledání** (2026-11-30)
  - `tools/helper-kb.py` vyrobí `Bombocut/Helper/Knowledge.json` přímo z kódu: 49 nástrojů ze spodní lišty editoru (co musí být vybrané, jestli jsou jen v Pokročilém), 54 tipů, 20 přepínačů s popisem (Nastavení a panely). Anglicky z kódu, česky z `Localizable.xcstrings`. Ručně psané jsou jen věty "kde to je" (vybrat klip / nic / text...).
  - hledání pro všechny iPhony (bez AI): bez diakritiky, malá slova ("jak", "chci") se přeskočí, české koncovky se odpouští ("zpomalit" najde "zpomalení"). Stačí, když sedí aspoň polovina slov. Když nic, Helper řekne, že neví.
  - v panelu: průvodci + "Z nápovědy" (karty ve stylu tipů). U nástrojů a přepínačů "Ukaž mi": průvodce se poskládá sám (otevřít projekt, vybrat správnou věc, ukázat nástroj)
  - CI (Tests): `python3 tools/helper-kb.py --check` spadne, když je báze zastaralá, chybí český text, nebo průvodce ukazuje na kotvu, která v appce není. Testy hledání v `Tests/HelperTests.swift`.
  - po změně nástrojů, tipů nebo přepínačů: `python3 tools/helper-kb.py` a commitnout `Knowledge.json`
- [x] **03 Otázky vlastními slovy (Apple Foundation Models)** (2026-11-30)
  - jen kde je Apple Intelligence (iPhone 15 Pro a novější, zapnutá, model stažený): `SystemLanguageModel.default.availability`. Kód za `#if canImport(FoundationModels)` a `#available(iOS 26)`, framework slabě linkovaný, appka dál běží na iOS 18
  - model dostane jen úryvky z nápovědy (volnější hledání z bloku 02, nejvýš 7) a smí odpovídat jen z nich; když tam odpověď není, řekne "to nevím". Odpověď, která neodkazuje na žádný úryvek, je taky "to nevím"
  - odpověď je text + volitelně průvodce (`@Generable`): id průvodce nebo úryvku, nebo kotvy. Neexistující id kód zahodí (`HelperAsk.resolve`)
  - chat v panelu: otázka (limetková bublina), "Přemýšlím...", odpověď s "Ukaž mi". Posledních 6 otázek, po zavření zmizí. Model se načítá dopředu při otevření Helpera
  - starší iPhony: pole funguje jako hledání (blok 02), bez chatu
  - čeština: Foundation Models ji neumí (2026-11, 16 jazyků bez češtiny). Kontroluje se za běhu, až ji Apple přidá, zapne se sama. Do té doby česky hledání + připravená odpověď po odeslání (nejlepší průvodce nebo položka z nápovědy)
- [x] **04 Hlas** (2026-11-30)
  - poslouchá: mikrofon v poli Helpera (když je pole prázdné). iOS 26: `SpeechAnalyzer` + `SpeechTranscriber`, když je model pro jazyk v iPhonu (jinak ho iOS stáhne při prvním ťuknutí). Jinak `SFSpeechRecognizer` s `requiresOnDeviceRecognition`. Když offline rozpoznání v jazyce appky nejde, mikrofon není vidět
  - slova se píšou do pole, jak přicházejí (hledání se mezitím hýbe). Po pauze 1,8 s se otázka odešle sama, stejnou cestou jako napsaná (blok 03). Ťuknutí na stop odešle hned
  - mluví: `AVSpeechSynthesizer`, nejlepší hlas systému pro jazyk appky. Reproduktor v hlavičce panelu zapíná / vypíná, pamatuje si to (výchozí zapnuto). S VoiceOverem čte VoiceOver
  - bez Apple Intelligence: otázka nahlas dostane připravenou odpověď (napsaná jen hledá jako dřív)
  - zvuk: video je při otevřeném Helperovi pozastavené, po poslechu se vrátí audio session editoru. V režimu voiceoveru Helper neposlouchá a na session nesahá
  - oprávnění: `NSSpeechRecognitionUsageDescription` (EN + CS), text k mikrofonu zmiňuje i Helpera
  - kód: `Bombocut/Helper/HelperVoice.swift` (`HelperVoiceRules` jsou pravidla bez mikrofonu, testy v `Tests/HelperTests.swift`)
- [x] **05 Průvodce učí a nerozbije se** (2026-12-01, feedback Krystofa z TestFlightu 2611302157)
  - karta kroku bez názvu průvodce a bez tlačítka "zpět na seznam", jen text, poznámka, Zpět a křížek
  - krok, ve kterém se něco dělá (ťuknout na nástroj, vybrat klip), nemá "Další": potvrdí ho jen ta akce. "Další" mají jen kroky, kde se jen kouká (prohlídka editoru)
  - po splněném kroku kulička udělá radostný poskok (oči ^ ^, haptika) a po půl vteřině jde sama dál. Ťuknutí se pozná, i když se pak obrazovka změní (Titulky otevřou panel, Text otevře klávesnici)
  - během průvodce jde ťuknout jen na to, co kulička ukazuje (a na kartu). Jinam ťuknutí zachytí, kulička zavrtí hlavou. Když kulička nemá na co ukázat (věc tu není, uživatel je jinde), ťuká se všude, aby se dalo vrátit
  - nový projekt: "Fotky, nebo Soubory", pak počká na výběr klipů a pojmenování, hotovo, když se otevře editor. Když výběr zavře bez klipů, vrátí se o krok
  - nerozbije se: když uživatel vrátí krok (zruší výběr klipu, odejde z editoru), průvodce se vrátí na ten krok. Když to udělá jinou cestou, počítá se to. Když je otevřený panel přes nástroje, kulička ukáže jeho fajfku ("nejdřív zavři panel"). Pod sheetem / výběrem: "nejdřív zavři tuhle obrazovku". Systémové okno (upozornění, systémový výběr fotek, Soubory, sdílení) nebo import klipů: Helper se schová a počká
  - zvýrazňuje konkrétní věc: u výběru klipu přímo klipy, u textu / zvuku / titulků jejich řádek (když je prázdný, řekne, jak ho přidat)
  - rady sedí: Export vpravo nahoře se už nehlásí jako "dál v nástrojích" (malá tlačítka se počítají jako vidět), "jen v Pokročilém" jen u nástrojů, které opravdu jsou jen v Pokročilém a jen v režimu Základní, jinak co vybrat. Domov z editoru: "šipka vlevo nahoře", editor z domova: "nejdřív otevři projekt"
  - klávesnice: karta sedí nad klávesnicí, zmenšená (jen text), a místo rad "dopiš, počkám tady"
  - kód: `HelperFlow.swift` (pravidla bez obrazovky: co je hotové, kdy zpět, co říct), testy v `Tests/HelperTests.swift`
- [x] **06 První spuštění a obrazovky** (2026-12-01, body 1 a 9 z feedbacku Krystofa z TestFlightu)
  - první spuštění: po úvodním nastavení (a jednou po updatu s Helperem i všem, kdo appku už mají) se sám spustí průvodce "Rychlá prohlídka domovské obrazovky": Helper se představí, pak Nový projekt, Projekty (jen když nějaké jsou), Úložiště, Nastavení a `?`. Jen koukání s "Další", 5 až 6 kroků, vlevo dole "Přeskočit" (a křížek). Pamatuje si, že se ukázal (`helper.welcomed`), i když ho uživatel přeskočí. Počká, až nad domovem nic není (stránka iCloudu, import klipů). Xcode buildy ho ukážou po každém buildu znovu, jako úvod
  - Helper smí sám otevřít obrazovku, kde se krok dělá: Nastavení, Úložiště, Export, panel Efekty. Kulička nejdřív 2 s ukazuje tlačítko (ať se uživatel naučí, kde je), pak ho Helper otevře sám. Jen jednou za krok: když uživatel obrazovku zavře, Helper ji znovu neotvírá, karta nabídne "Vezmi mě tam". Nikdy nic nestřihne ani nezmění, otevře jen to, co otevře stejné tlačítko. Panel jen když je jeho nástroj v liště (vybraná správná věc)
  - "Vezmi mě tam" na kartě, když věc na obrazovce není a Helper ví, kam jít: z editoru zpět domů (věci z domovské obrazovky, Nastavení, Úložiště), nástroj dál v liště s vlastní obrazovkou (Efekty). Při psaní a pod jinou obrazovkou ne
  - noví průvodci: "Změnit nastavení" (otevře Nastavení, ukáže Základní / Pokročilý, jazyk appky, Hotovo), "Uvolnit místo" (otevře Úložiště, ukáže, kolik zabírá a co jde uklidit). Export: Helper otevře Export a ukáže tlačítko Export dole. Efekty: Helper otevře panel a čeká na fajfku
  - kód: `HelperGo` (kam smí jít) a `HelperRouter` (předá to domovské obrazovce nebo editoru) v `HelperGuides.swift`, krok má `go` (otevře sám) a `optional` (přeskočí se, když tu není), průvodce `skippable`. Pravidla `HelperFlow.way` a `opensNow`, první spuštění `HelperWelcome` + `Helper.welcomeIfDue`. Kotvy uvnitř obrazovek přes appku (`settings.`, `storage.`, `export.`) se ukazují, když je ta obrazovka nahoře
- [x] **07 Kulička naznačí gesto** (2026-12-01, bod 8 z feedbacku Krystofa z TestFlightu)
  - kulička akci zahraje, ne jen ukáže místo. Ťuknutí: obrys se krátce zamáčkne (a trochu naplní). Podržení: zamáčkne se pomalu a chvíli drží
  - posun prstem (timeline, slider): kulička se zmenší do "prstu" a jezdí přes zvýrazněné místo zprava doleva, pak se zvedne (menší, průsvitnější), vrátí se vzduchem a znovu. Nástroj dál v liště: kulička takhle jezdí po liště nástrojů
  - pinch: kulička se rozdělí na dvě půlky (každá s jedním okem), rozjedou se šikmo od sebe (přiblížení) a zase k sobě (oddálení)
  - opakuje se, dokud to uživatel neudělá (posun, pinch nebo podržení na ukázaném místě), pak se kulička zase rozevře do obrysu. Ťuknutí krok rovnou dokončí jako dřív
  - začne až kulička doletí (0,9 s po začátku kroku). Všechno na pružinách, cíle se mění plynule, nic neskáče
  - Snížit pohyb: kulička nic nehraje, jen obkreslí místo a v rohu má stojící značku gesta (šipky pro posun, šipky do rohů pro pinch, ruka pro podržení)
  - krok má `gesture` (`.tap`, `.hold`, `.swipe`, `.pinch`), výchozí: ťuknutí u kroků, které se dělají na ukázané věci, nic u kroků jen na koukání. Doplněno: prohlídka editoru (klipy = posun, nový krok s pinch zoomem na timeline), prohlídka domova (projekty = podržení), Rozdělit klip a Přidat text (posun timeline)
  - kód: `HelperMime.swift` (gesto, časování, co hrát, testované), `HelperBall` cíl `.mime`, Helper vidí posun, pinch a podržení gesty na oknech appky (nic nebere)
- [x] **08 Průvodce drží obrazovku, širší prohlídky** (2026-12-02, feedback Krystofa z TestFlightu 2612012302)
  - dva druhy kroků: krok s akcí (ťuknutí, gesto, otevřít nebo zavřít obrazovku) nemá "Další", propustí jen dotyk na ukázanou věc a posune se jen akcí. Krok s informací má "Další" a chytí každý dotyk, i na ukázanou věc. Gesta (posun, pinch, podržení) jsou teď akce: udělat je = krok hotový
  - tvrdé zamčení: mimo ukázanou věc nejde nic (ťuknutí, posun, swipe zpět, stažení obrazovky dolů, podržení projektu). Volně se ťuká jen v kroku bez ukazování (výběr klipů) a v pauze, ze které Helper neumí vést zpátky. Pravidla `HelperFlow.lock` / `catches`, testovaná
  - krok patří k obrazovce (`HelperPlace`: domov, editor, Nastavení, Úložiště, Export). Karta se ukáže jen na své obrazovce. Když akce obrazovku změní (ťuknutí na projekt), plynule pokračuje krok nové obrazovky. Jinak se průvodce pozastaví: bublina "Tenhle krok je na jiné obrazovce" a "Vezmi mě zpátky" (zavře obrazovku navrch, z editoru domů, z domova do Nastavení nebo Úložiště)
  - bublina jako v komiksu: vždy hned u kuličky, s ocáskem k ní, limetkový obrys. Kulička už se nemění v obrys, sedí vedle ukázané věci, obrys kreslí zvlášť. Bublina jde pod nebo nad věc podle místa (i SE), věc nezakrývá, velké věci (seznam, video) překryje na straně s víc místem. Pravidla `HelperBubbleLayout`, testovaná na SE a Pro Max
  - Helper už nic neotevírá sám: uživatel ťukne sám (to je ten krok). `go` zůstává jen pro "Vezmi mě tam / zpátky"
  - seznamy se samy posunou k ukázané věci (lišta nástrojů, Nastavení, Úložiště: `HelperRouter.reveal`)
  - širší prohlídky místo úzkých úkolů: Prohlídka úvodní obrazovky (vedená prohlídka menu Úložiště a Nastavení, na konci projekt a editor), Prohlídka editoru, Nový projekt, Střih a trimování, Rychlost a čas, Titulky a text, Zvuk a hudba, Vzhled (úpravy, filtry, efekty), Export a sdílení, Nastavení, Úložiště a volné místo
  - nové kotvy: `storage.clean`, `storage.models`, `storage.done`, `settings.icloud`, `settings.defaults`, `settings.subtitles`, `export.presets`, `editor.trim` (pravý okraj vybraného klipu), `editor.delete` (červený koš)
- [x] **Bombo** (2026-12-05, Krystof: "Helper půjde až v 1.5", větev `ios-15-09-bombo`)
  - jméno: Helper se uživateli představuje jako Bombo, tagline "Bombo is here to help!" / "Bombo ti poradí" pod jménem v panelu. V kódu zůstává `Helper`, klíče nastavení beze změny
  - ikona: `BomboIcon` (bílá komiksová bublina, v ní limetkový obličej: oči a úsměv), vlastní kresba, vyhrazená v `TRADEMARK.md`. Varianty `.ball`, `.face` (v appce, Krystof vybral B 2026-12-05), `.filled`
  - tlačítko: na domově první vpravo nahoře (před Úložištěm), v editoru kapsle vedle Exportu
  - po správném kroku: poskok hned, další krok za 0,4 s (`HelperFlow.cheerWait`), radostné oči 0,6 s, nová obrazovka má 0,8 s na načtení (`HelperFlow.settle`)
  - místa, kde se zasekává: posílá Krystof, oprava = krok v `HelperGuides` nebo pravidlo v `HelperFlow` + test v `Tests/HelperTests.swift`
- [x] **Bombo podle 1.4.1** (2026-12-13, iOS 1.5 03, `v1.5`)
  - báze: ke každému nástroji ruční věta, co dělá a co je v jeho panelu (`TOOLS` v `tools/helper-kb.py`, EN + CS). `--check` spadne, když nástroj v liště větu nemá. `WHERE` přepíše "kde to je", když hlavní cesta není lišta (Přechod)
  - generátor vidí nástroje v pomocných views lišty (`audioFXButton`, `disableButton`): Audio FX, Vypnout / Zapnout. Od 1.6 zná i každý efekt v panelu Audio FX (`effect.…`, jména z `Model/AudioFXLibrary.swift`, věty v `EFFECTS`), takže hledání echo, reverb, komár i autotune ukáže na Audio FX. Přepínače za vypnutou funkcí (robo písnička) vynechá
  - nová prohlídka Přechody: vybrat nic, ťuknout na kulaté tlačítko na střihu (kotva `editor.cut`, první tlačítko na obrazovce), panel s knihovnou a fajfkou, pak půlka tlačítka na začátku (`editor.fadeIn`, nástup z černé). V Základním režimu nebo s jedním klipem bublina řekne proč tlačítko není
  - prohlídky: Duplikovat v menu projektu (úvod), Kopírovat jako překrytí a Vypnout (Střih a trimování), Oříznout (Vzhled), Autotune (Zvuk a hudba), knihovna efektů s Oblíbenými, Úpravami a Použít na (Vzhled). Knihovna zvuků jen obecně (předělává ji iOS 1.5 04)
  - bublina kroku jen na koukání nemá "Další", když krok zakrývá jiná obrazovka nebo panel (`HelperFlow.showsNext`)
  - `.helperAnchor(id, if:)` označí jen jeden z mnoha stejných views (první kulaté tlačítko na obrazovce)
  - chybí: Mac verze Bomba nemá (Helper na Macu není vůbec), Android taky ne (blok 09). Kotvy uvnitř panelů zatím ne
- [x] **Bombova simulace (cvičný projekt), Bombo v hlavičce, bublina nezakrývá** (2026-12-15, iOS 1.5 21, Krystof 2026-12-15)
  - průvodci, kde se něco dělá (Prohlídka editoru, Střih a trimování, Přechody, Rychlost a čas, Titulky a text, Zvuk a hudba, Vzhled, Export), běží v Bombově cvičném projektu, ne v projektu uživatele. Dřív se zasekávali, když projekt neměl, co krok potřebuje (např. střih mezi dvěma klipy s jedním klipem)
  - cvičný projekt: skutečný editor ve vlastním okně nad appkou (`HelperSandbox`), tři krátké klipy (barevné pozadí, číslo, skákající Bombo) a "Bombo beat", vyrobené v iPhonu při prvním použití (`HelperPractice`, soubory `bombo-practice-v1-*` v Media, úklid je nechává). Projekt je jen v paměti (`ProjectStore(persist: false)`): nic se neukládá, nesynchronizuje, Export nic nevyrenderuje
  - dovnitř: limetková opona vyroste z Bomba přes celou obrazovku, velký Bombo na ni dopadne a poskočí, "Jdeme cvičit!", pak se jemně rozplyne do cvičného editoru. Ven: opona znovu ("Super práce! Jdeme zpátky."), pak zase obrazovka uživatele beze změny
  - během cvičení měkká tenká limetková linka kolem obrazovky (štítek "Cvičení" po 2. kole kontroly pryč, překážel nástrojům a panelům dole)
  - otázky a "Ukaž mi" (z odpovědi nebo z nápovědy) zůstávají v projektu uživatele. Úvodní prohlídka, Nový projekt, Nastavení a Úložiště taky
  - kotvy: views ve cvičném projektu se značí zvlášť (`\.helperPractice`), Helper vidí jen je, dokud cvičení běží. Editor uživatele pod ním na Helpera nereaguje a po cvičení si vezme zpátky sdílené úložiště náhledu (`EditorModel.retakeShared`)
  - Bombo v panelu sedí v hlavičce před jménem (sama kulička s očima, pruží), už ne nad okrajem panelu
  - bublina nikdy nepřekryje to, o čem Bombo mluví: její místo se počítá každý snímek (dřív se počítalo jen při překreslení a mohlo zůstat podle předchozího kroku, bublina pak ležela přes nový cíl). Když se kulička, ocásek a bublina nevejdou nad ani pod, kulička sedne na roh bubliny (bez ocásku). Sekce vyšší než 60 % obrazovky Bombo ukáže za její horní část (titulek). U nástroje jde bublina nad klipy, ať je vidět, co ťuknutí udělá. Při psaní bublina nad panelem s textem. Nástroj pod červeným košem se bere jako schovaný (lišta k němu dojede). Kroky bez obrysu se vyhnou ploše, kde uživatel pracuje (timeline u hledání okraje klipu, nástroje). Test `testBubbleNeverCoversTheControl` projde všechna místa na SE, 16 Pro a Pro Max
  - robot na snímky: `-demo bombo:<id průvodce>` projde každý krok (připraví obrazovku, podrží krok) a workflow "Bombo shots" vyfotí každý krok na iPhonu 16 Pro (EN) a SE (CS). Zpráva `report.txt` u každého kroku říká, jestli bublina zakrývá
- [ ] **09 Doladění a Android**
  - kotvy do panelů (Rychlost, Titulky, Export...), aby průvodce ukázal i věci uvnitř panelu (teď ukáže tlačítko panelu), menu klipu, animace karty, haptika při "nárazu"
  - ~~do báze přidat popisy panelů~~ hotovo 2026-12-13 (věta ke každému nástroji); popisy jednotlivých posuvníků zatím ne
  - Android port podle iOS

## Jak to funguje (pro další bloky)

Soubory v `Bombocut/Helper/`:
- `HelperAnchors.swift`: `.helperAnchor("id")` na libovolném view zapíše jeho místo na obrazovce. Úložiště není `@Published`, Helper si ho čte každý snímek, takže kotvy nic nestojí. Po návratu z překryvu (výběr klipů) se kotva zapíše znovu.
- `HelperGuides.swift`: průvodci a jejich kroky. Krok = kotva + text (anglický klíč, překlad v `Localizable.xcstrings`) + ikona + `until` (kotva, která se objeví, když uživatel krok udělal) + `taps` (na co ťuknout, výchozí: kotva, když je to tlačítko, `[]` = jen koukat, s "Další") + `redo` (když se tohle zase ukáže, zpět o krok) + `missing` (co říct, když kotva na obrazovce není). Id kotev jsou v `HelperAnchor`.
- `HelperFlow.swift`: pravidla postupu bez obrazovky (přeskočit hotové, hotovo / zpět, poznámky, co je vidět), testované.
- `Helper.swift`: stav (seznam, průvodce, krok), vlastní průhledné okno nad appkou. Během průvodce propouští dotyky jen tam, kam kulička ukazuje, ťuknutí v appce sleduje (nebere) gestem na oknech appky, hlídá klávesnici a co je navrchu (`HelperScreen`). Tlačítko `HelperButton`.
- `HelperBall.swift`: fyzika a kreslení kuličky (pružiny, squash and stretch, oči), ztlumení s výřezem. Cíl `.mime` = zahrané gesto.
- `HelperMime.swift`: gesta kroků (`HelperGesture`, `HelperStep.hint`) a jejich časování (`HelperMime.pose`).
- `HelperOverlay.swift`: Canvas s kuličkou, bublina kroku (komiksová, z kuličky) a panel se seznamem, hledáním a chatem.
- `HelperBubble.swift`: kam jde bublina a kulička (`HelperBubbleLayout`) a tvar bubliny s ocáskem.
- `HelperKnowledge.swift`: znalostní báze (`Knowledge.json`) a hledání.
- `HelperVoice.swift`: hlas. `HelperVoice.shared.ear` řekne, jestli a jak poslouchá (mikrofon se podle toho ukáže), `listen` / `stopListening`, `say` přečte odpověď, `speaks` je přepínač. `HelperVoiceRules` jsou pravidla (jazyk, kdy přestat poslouchat, co přečíst, výběr hlasu).
- `HelperAsk.swift`: otázky vlastními slovy. `HelperAsk.brain` řekne, jak se odpovídá (`.model` Apple Intelligence, `.prepared` připravené odpovědi, `.search` jen hledání), `snippets` vybere úryvky pro model, `resolve` zkontroluje odpověď modelu, `prepared` je odpověď bez modelu. `HelperModel` je jediné místo, které sahá na Foundation Models.

Kotvy, které už jsou:
- domů: `home.projects` (seznam projektů), `home.new`, `home.photos`, `home.files`, `home.settings`, `home.help`
- domů: `home.busy` (import klipů běží, Helper počká)
- editor: `editor.back`, `editor.export`, `editor.help`, `editor.preview`, `editor.play`, `editor.undo`, `editor.timeline`, `editor.add`, `editor.tools`
- timeline: `editor.clips` (řada klipů), `editor.captions`, `editor.layers` (texty, obrázky, videa), `editor.sounds` (prázdný řádek kotvu nemá)
- panel: `editor.panel` (otevřený panel přes nástroje), `editor.panel.done` (jeho tlačítko pro zavření, fajfka i křížek), `editor.panel.cross` (navíc, jen když je to křížek: Bombo pak mluví o křížku)
- přechody: `editor.cut` (první kulaté tlačítko na střihu, nic nevybrané, Pokročilý), `editor.fadeIn` (půlka tlačítka na začátku videa)
- domů: `home.storage` (Úložiště)
- obrazovky přes appku: `settings.mode` (Základní / Pokročilý), `settings.language`, `settings.done`, `storage.total`, `export.start` (tlačítko Export dole v Exportu)
- každý nástroj ve spodní liště editoru: `tool.` + anglický název (`tool.Speed`, `tool.Split`, `tool.Captions`...), přidává se samo v `ToolLabel`

Helper obrazovku sám neotevírá (od bloku 08): krok s akcí čeká na ťuknutí uživatele, `go` (`.settings / .storage / .export / .panel(...)`) jen říká, kam vede "Vezmi mě tam". Krok s panelem: `untilGone: editor.panel` (hotovo, když se panel zavře). Krok se ukáže jen na své obrazovce (`HelperStep.place`, podle prefixu kotvy). Nová obrazovka = případ v `HelperGo` a jeho obsluha v `HomeView` (Nastavení, Úložiště) nebo `EditorView` (Export, panely, zpět domů), vždy jen to, co dělá jeho tlačítko.

Nový průvodce: přidat `HelperGuide` do `HelperGuides.all`, texty přeložit do `Localizable.xcstrings` (cs). Chybí kotva? Přidat `.helperAnchor(...)` k danému view a id do `HelperAnchor`.

## Co jde použít z 1.3

AI asistent z 1.3 (zaparkovaný, jen spouštěl vestavěné nástroje) v tomhle repu není: kód ani zápisy o něm se nenašly (zřejmě zůstal v claude.ai Projektu nebo v neodeslané větvi). Myšlenka "spouští jen vestavěné nástroje" sedí s blokem 03: model smí jen vybrat průvodce nebo kotvy, které existují.

## Na iPhonu vyzkoušet (blok 01)

- `?` vpravo nahoře doma i v editoru, kulička vyletí z tlačítka
- průvodce "Rozdělit klip na dva" od začátku na domovské obrazovce: ukáže seznam projektů, po otevření projektu se sám posune na timeline, po výběru klipu na nástroje
- let mezi kroky (natažení po směru, rozplácnutí při zastavení), obrys sedí kolem tlačítka, zbytek ztlumený
- ťukání: na kartě funguje Další / Zpět / zavřít, jinde ťukání jde normálně do appky
- nástroj mimo lištu (dál vpravo): karta řekne "posuň nástroje"
- režim Základní: průvodce s nástrojem jen pro Pokročilý řekne proč ho nevidí
- hledání: "titulky", "zpomalit", "hudba", nesmysl ("pizza") řekne, že neví

## Na iPhonu vyzkoušet (blok 02)

- hledání "stabilizace", "chroma key", "hdr", "baterie": karty "Z nápovědy" s textem z appky
- "Ukaž mi" u nástroje, který potřebuje výběr (např. "Nástup a doznění" u zvuku): Helper nejdřív řekne, co vybrat, pak ukáže nástroj
- "Ukaž mi" u přepínače (např. "Odstranit šum"): ukáže nástroj Řeč, ve kterém přepínač je
- v češtině i angličtině (Nastavení > Jazyk appky)

## Na iPhonu vyzkoušet (blok 03)

Potřeba iPhone 15 Pro nebo novější se zapnutou Apple Intelligence (Nastavení > Apple Intelligence a Siri) a appka v angličtině (Nastavení appky > Jazyk):
- v poli je "Ask me anything about BOMBOCUT", šipka vpravo odešle otázku
- "my video is shaky, what can I do?", "how do I make slow motion?", "where do I change the export quality?": odpověď vlastními slovy a "Show me"
- "Show me" spustí průvodce na správné místo
- otázka mimo appku ("what's the weather?", "pizza recipe"): řekne, že neví, nic si nevymyslí
- odpověď nikdy nemá dlouhou pomlčku a nemluví o tlačítkách, která v appce nejsou

V češtině (Apple Intelligence česky neumí):
- "jak přidám titulky" a odeslat: připravená odpověď "Přidat titulky" s "Ukaž mi"
- "stabilizace": karta nástroje Stabilizace s "Ukaž mi"
- nesmysl: "To nevím..."

Bez Apple Intelligence (vypnutá nebo starší iPhone): pole jen hledá jako v bloku 02, Enter nic nepošle, žádné bubliny.

## Na iPhonu vyzkoušet (blok 04)

- první ťuknutí na mikrofon: iOS se zeptá na mikrofon a na rozpoznávání řeči (texty v češtině i angličtině)
- appka v angličtině: ťuknout na mikrofon, říct "how do I add music", slova se píšou do pole, po chvilce ticha se otázka sama odešle a odpověď se přečte nahlas
- ťuknutí na stop během mluvení odešle hned. Když nic neřekneš, po 8 s poslech skončí a nic se neodešle
- reproduktor vpravo nahoře v panelu: vypnout, zeptat se znovu (nic nečte), zavřít a otevřít Helpera (zůstane vypnutý)
- appka v češtině: když iPhone umí česky offline rozpoznat řeč, mikrofon je vidět a odpověď je připravená z nápovědy, přečtená českým hlasem. Když neumí, mikrofon v poli není (to je správně)
- starší iPhone bez Apple Intelligence: otázka nahlas dostane připravenou odpověď s "Ukaž mi"
- v editoru při přehrávání videa otevřít Helpera: video se zastaví, po zavření Helpera jde video pustit a zvuk hraje normálně (i se zapnutým "Hudba z jiných appek" v Nastavení)
- otevřít voiceover (nahrávání komentáře), pak Helpera: mikrofon v Helperovi není. Po zavření Helpera nahrávání komentáře funguje
- "Ukaž mi" nebo zavření Helpera během čtení: hlas hned ztichne
- se zapnutým VoiceOverem: odpověď přečte VoiceOver, ne druhý hlas

## Na iPhonu vyzkoušet (blok 05)

- karta kroku: nahoře není název průvodce ani ikona seznamu, jen text a křížek
- "Přidat titulky": ťuknout na Titulky, kulička poskočí (oči ^ ^, cvaknutí) a průvodce skončí. Stejně Filtry, Efekty, Rychlost, Hudba
- "Přidat text": ťuknout na Text, kulička poskočí a průvodce skončí, klávesnice se s ničím nepere
- kroky s akcí nemají "Další". Prohlídka editoru: "Další" u videa, timeline, nástrojů, Exportu; u Přehrát ne (ťuknout na Přehrát posune dál)
- Export v prohlídce: kulička obkreslí Export vpravo nahoře, žádné "posuň nástroje"
- ťuknout jinam, než kulička ukazuje: nic se nestane, kulička zavrtí hlavou (jemné cvaknutí)
- "Nový projekt": zvýrazněná celá karta, jde Fotky i Soubory. Ve výběru klipů karta dole čeká, pojmenování projektu (klávesnice) Helper nerozbije, po otevření editoru poskok a konec. Zavřít výběr bez klipů: po chvilce zpět na "Fotky, nebo Soubory"
- "Rozdělit klip": u "vyber klip" je obkreslená řada klipů, ne celá timeline
- uprostřed "Filtry" zrušit výběr klipu (ťuknout na prázdné místo): průvodce se vrátí na "vyber klip"
- otevřít jakýkoli panel a pak spustit průvodce s nástrojem: kulička ukáže fajfku panelu a karta řekne "nejdřív zavři panel"
- režim Základní, průvodce s nástrojem jen pro Pokročilý (např. "Ukaž mi" u Masky): "jen v režimu Pokročilý". U Textu to nikdy neřekne

## Na iPhonu vyzkoušet (blok 06)

- update z TestFlightu na iPhonu, kde appka už je: po otevření se za chvilku sama spustí prohlídka domovské obrazovky (kulička vyletí z `?`). Jednou: po zavření a novém spuštění appky už ne
- prohlídka: Ahoj, Nový projekt, Projekty, Úložiště, Nastavení, `?`. Všude "Další", vlevo dole "Přeskočit". "Přeskočit" v prvním kroku prohlídku zavře a už se neukáže
- čistá instalace (nebo smazat appku): prohlídka přijde až po úvodním nastavení a stránce iCloudu, ne přes ně. Bez projektů krok "Projekty" chybí
- prohlídka jde spustit i ručně: `?` > "Rychlá prohlídka domovské obrazovky"
- "Změnit nastavení": kulička obkreslí ozubené kolečko, po 2 s se Nastavení otevřou sama (nebo dřív, když ťukneš). Pak Základní / Pokročilý, jazyk appky, Hotovo. Ťuknutí na Hotovo průvodce dokončí
- "Změnit nastavení" spuštěné z editoru: karta řekne "je to na domovské obrazovce" a má "Vezmi mě tam", to tě vrátí z editoru domů a průvodce pokračuje
- uprostřed "Změnit nastavení" Nastavení zavřít: průvodce se vrátí na kolečko a Nastavení už sám neotevře
- "Uvolnit místo": otevře Úložiště a ukáže velikost nahoře
- "Uložit video" (Export): kulička ukáže Export vpravo nahoře, po 2 s se Export otevře sám a kulička obkreslí velké tlačítko Export dole. Ťuknutí na něj průvodce dokončí (a export začne)
- "Přidat efekt": po výběru klipu kulička ukáže Efekty, po 2 s se panel otevře sám, karta "Vyber efekt" čeká, až ťukneš na fajfku. Když jsou Efekty dál v liště (nejsou vidět), karta má "Vezmi mě tam"
- Helper nikdy sám nic nestřihne, nesmaže ani nezmění: jen otevírá obrazovky

## Na iPhonu vyzkoušet (blok 07)

- "Rychlá prohlídka editoru": u klipů kulička zmenšená jako prst jezdí zprava doleva přes klipy, zvedne se a znovu. Posuň timeline prstem: přestane a obkreslí klipy. Další krok: kulička se rozdělí na dvě půlky, rozjedou se od sebe a k sobě. Udělej pinch na timeline: přestane
- "Rozdělit klip" a "Přidat text": u "posuň timeline" stejné ježdění, dokud timeline neposuneš
- kroky s ťuknutím (Přehrát, nástroje, Export...): obrys se každé 2 s krátce zamáčkne. Prohlídka domova, krok Projekty: pomalé dlouhé zamáčknutí (podržení)
- nástroj dál v liště (např. "Ukaž mi" u nástroje vzadu): kulička jezdí po liště nástrojů. Posuň lištu, nástroj se objeví a kulička ho obkreslí
- nic neskáče: kulička plynule přejde z obrysu do prstu a zpátky, i když se mezitím změní krok
- Nastavení iPhonu > Zpřístupnění > Pohyb > Snížit pohyb: kulička nic nehraje, jen obkreslí místo a v rohu má limetkovou značku gesta
- ťuknutí a posouvání v appce fungují jako dřív (timeline, lišta, seznamy), Helper gesta jen vidí

## Na iPhonu vyzkoušet (blok 08)

- první spuštění (nebo ? > Prohlídka úvodní obrazovky): ťuknutí jinam než na ukázanou věc nic neudělá (kulička zavrtí hlavou). U kroků jen na koukání "Další", u kroků s akcí žádné "Další"
- Úložiště: Helper ukáže ikonu, ťukneš ty. Uvnitř bublina ukáže celkem, Úklid, AI modely (seznam se sám posune), pak "Ťukni na Hotovo". Stažení obrazovky dolů nejde
- Nastavení stejně: Základní / Pokročilý, iCloud, jazyk, Výchozí, Jazyky titulků (sjede dolů sám), Hotovo
- na konci "Teď otevři projekt": ťukneš na projekt a bublina pokračuje v editoru, nikdy nevisí bublina z úvodu přes editor
- bublina je vždy hned u kuličky s ocáskem, limetkový obrys, nesplývá s tmavým seznamem. Na malém iPhonu (SE, mini) se vejde
- Střih a trimování: pinch, posun timeline, ťuknout na klip, Rozdělit, táhnout zelený okraj, podržet a přesunout klip, koš, Duplikovat, Zpět
- Rychlost a čas, Titulky a text, Zvuk a hudba, Vzhled, Export a sdílení: panel se otevře tvým ťuknutím, průvodce jde dál, až ho zavřeš fajfkou
- pauza: kdyby se obrazovka změnila jinak (např. pád sheetu), bublina řekne "Tenhle krok je na jiné obrazovce" a "Vezmi mě zpátky"
- křížek v bublině průvodce vždy ukončí

## Na iPhonu vyzkoušet (Bombo podle 1.4.1)

- režim Pokročilý, projekt se dvěma a víc klipy, Bombo > Přechody: Bombo nechá odznačit klip, ukáže kulaté tlačítko na prvním střihu na obrazovce. Ťuknutí na něj otevře přechody, Bombo poskočí. Bublina popisuje Oblíbené a Použít na, po fajfce chce zase nic nevybrat a ukáže půlku tlačítka na začátku videa
- režim Základní, Bombo > Přechody: bublina řekne, že přechody potřebují Pokročilý a dva klipy
- hledání "autotune", "vypnout", "kopírovat jako překrytí", "přechod": karta s větou, co nástroj dělá, a "Ukaž mi"
- prohlídka Zvuk a hudba: Knihovna zvuků jen obecně, na konci Audio FX (do 1.5.2 Autotune). Střih a trimování: Kopírovat jako překrytí a Vypnout (jen v Pokročilém). Vzhled: Oříznout a nový text u Efektů
- úvodní prohlídka, krok Projekty: "podržením ho přejmenuješ, zduplikuješ, nasdílíš nebo smažeš"
- krok jen na koukání, nad kterým je otevřený panel nebo jiná obrazovka: bublina říká, co zavřít, a "Další" v ní není
