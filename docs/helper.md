# Helper (1.5)

Nápověda, které se dá ptát jako člověka (textem i hlasem). Zná Bombocut, odpovídá jen pravdivě a umí provést
uživatele krok po kroku: limetková kulička přeletí ke tlačítku, přetvoří se do jeho obrysu a zbytek obrazovky
ztlumí. Jen ukazuje, nikdy neťuká za uživatele.

Zadání: inbox 2026-11-30 (Krystof). Rozhodnutí: [decisions.md](decisions.md), 2026-11-30.
Větev: `v1.5` (založená z `v1.4` 2026-11-30).

## Bloky

Každý blok je samostatná session ("iOS / 1.5 / 0X / ..."), vlastní commit, push a zelené CI.

- [x] **01 Kulička, ztlumení, kotvy, průvodce, help tlačítko** (2026-11-30)
  - tlačítko `?` vpravo nahoře na domovské obrazovce a v editoru (vedle Exportu)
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
- [ ] **03 Otázky vlastními slovy (Apple Foundation Models)**
  - jen kde je Apple Intelligence (iPhone 15 Pro a novější, zapnutá, model stažený): `SystemLanguageModel.default.availability`
  - model dostane jen úryvky ze znalostní báze (hledání z bloku 02) a smí odpovídat jen z nich; když tam odpověď není, řekne "to nevím"
  - odpověď je text + volitelně průvodce (structured output, `@Generable`): id průvodce nebo seznam kotev, které existují
  - starší iPhony: pole funguje jako hledání (blok 02), bez chatu
  - pozor: Foundation Models umí jen některé jazyky. Ověřit češtinu; když ji neumí, česky hledání + připravené odpovědi
- [ ] **04 Hlas**
  - poslouchá: offline rozpoznání řeči (`SpeechAnalyzer` / `SFSpeechRecognizer` s `requiresOnDeviceRecognition`), tlačítko mikrofonu v poli
  - mluví: `AVSpeechSynthesizer` (offline hlasy systému), dá se vypnout
  - nové texty k oprávnění (mikrofon už appka má kvůli voiceoveru, rozpoznání řeči je nové oprávnění)
- [ ] **05 Doladění a Android**
  - kotvy do panelů (Rychlost, Titulky, Export...), aby průvodce ukázal i věci uvnitř panelu (teď ukáže tlačítko panelu), menu klipu, animace karty, haptika při "nárazu"
  - do báze přidat popisy panelů a posuvníků (teď jen nástroje, tipy a přepínače s popisem)
  - Android port podle iOS

## Jak to funguje (pro další bloky)

Soubory v `Bombocut/Helper/`:
- `HelperAnchors.swift`: `.helperAnchor("id")` na libovolném view zapíše jeho místo na obrazovce. Úložiště není `@Published`, Helper si ho čte každý snímek, takže kotvy nic nestojí.
- `HelperGuides.swift`: průvodci a jejich kroky. Krok = kotva + text (anglický klíč, překlad v `Localizable.xcstrings`) + ikona + `until` (kotva, která se objeví, když uživatel krok udělal) + `missing` (co říct, když kotva na obrazovce není). Id kotev jsou v `HelperAnchor`.
- `Helper.swift`: stav (seznam, průvodce, krok), vlastní průhledné okno nad appkou (funguje i nad editorem, který je fullScreenCover), dotyky propouští do appky, kromě karet. Tlačítko `HelperButton`.
- `HelperBall.swift`: fyzika a kreslení kuličky (pružiny, squash and stretch, oči), ztlumení s výřezem.
- `HelperOverlay.swift`: Canvas s kuličkou, karta kroku (styl tipů appky) a panel se seznamem a hledáním.

Kotvy, které už jsou:
- domů: `home.projects` (seznam projektů), `home.new`, `home.photos`, `home.files`, `home.settings`, `home.help`
- editor: `editor.back`, `editor.export`, `editor.help`, `editor.preview`, `editor.play`, `editor.undo`, `editor.timeline`, `editor.add`, `editor.tools`
- každý nástroj ve spodní liště editoru: `tool.` + anglický název (`tool.Speed`, `tool.Split`, `tool.Captions`...), přidává se samo v `ToolLabel`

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
