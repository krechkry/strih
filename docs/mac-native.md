# BOMBOCUT pro Mac: nová appka od nuly

Plán ke schválení, 2026-12-23. Velká stavba nezačala a nezačne, dokud Krystof neřekne ano.

## Na jednu stránku (dvě minuty)

**Co to bude.** Skutečná Mac appka na střih, ne iPad verze v okně. Stříháš v ní rukama stejně jako v Resolve (stejné klávesy, stejné trimování) a vedle tebe pracuje Claude jako asistent střihu. Vzhled je vlastní.

**Jak vypadá práce**
1. Přetáhneš záběry do okna. Appka je sama přepíše na text, bez internetu.
2. Napíšeš Claude, co chceš: "vyber nejlepší pokusy, vyhoď ticho a ehm, drž to do 40 vteřin".
3. Claude připraví **návrh**. Uvidíš ho přímo na timeline: co má zmizet, je šrafované, co má přibýt, je limetkové. U každé změny je důvod.
4. Projdeš návrh klávesami. Skočíš na změnu, přehraje se její okolí, přijmeš, odmítneš, nebo opravíš rukou.
5. Dostříháš si rytmus sám, zkontroluješ titulky, vyexportuješ.

**Co dělá Claude:** přepis a pokusy, hrubý výběr, vyhazování ticha a přeřeků, popis a třídění záběrů, titulky, kontrola chyb.
**Co děláš ty:** výběr hereckého výkonu, rytmus, look, hudba a poslední slovo. Claude nemá tlačítko "přijmout". Co zamkneš, na to nemůže.

**První použitelná verze** umí jednu práci celou: z natočeného mluvení na kameru hotové svislé video s titulky. Hotová je, až v ní uděláš jedno svoje skutečné video rychleji nebo příjemněji než v Resolve. Když ne, není co vydávat.

**Co to nebude.** Náhrada celého Resolve. V barvách, efektech a míchání zvuku bude Resolve dlouho lepší, nejspíš vždycky. Proto půjde sestřih kdykoli poslat do Resolve a dodělat tam.

**Zkoušel jsem to, než jsem to napsal**
- Claude z nahrávky se schválně zkaženými pokusy (69 vteřin) navrhl za chvíli střih na 35 vteřin. Část jsem přijal, část odmítl, sedělo to. Do zamčeného místa ho appka nepustila.
- Tři obrazy 4K přes sebe i Sony S-Log3 tvůj Mac utáhne. Timeline s 5 000 klipy se zoomuje plynule.
- **Slabé místo:** přepis pozná česká slova skvěle, ale neví přesně, kdy začínají (typicky vedle o 3 až 4 snímky). Bez opravy by střihy podle textu občas ukously slovo. Je to první věc, kterou je potřeba vyřešit.

**Co potřebuju:** projít [seznam rozhodnutí](#co-rozhodnout). Stačí odpovědět "ano na všechno", nebo číslo a co jinak.

Obrázky okna: [návrh od Claude](mac-native/1-navrh.jpg), [ruční střih](mac-native/2-rucni-strih.jpg), [barvy](mac-native/3-barvy.jpg).

## Co rozhodnout

| # | Otázka | Doporučuju | Co z toho plyne |
|---|---|---|---|
| 1 | Sedí dvě práce, pro které se staví? **A** svislé video z mluvení na kameru, **B** klientský film ze Sony A7 V v S-Log3. | Ano, A první. | Když začneme B, první použitelná verze přijde zhruba o jednu velkou etapu později (potřebuje barvy a proxy). Hrubý střih B půjde i v první verzi, barvy se dodělají v Resolve. |
| 2 | Zkusit před schválením jedno odpoledne to, co už existuje? Resolve Studio s připojeným Claude (jen placené Studio, od verze 21.1) a Palmier Pro. | Ano, na kopii projektu. | Když ti jedno z nich bude stačit, ušetří se celá stavba. Když ne, budeš přesně vědět, co ti vadí, a to je nejlepší zadání. |
| 3 | Zastavit starou Mac verzi (iPad v okně)? | Ano. Nevydávat, větev nechat ležet. | Nic se nesmaže. Nebude se udržovat dvojí Mac. Mac verze na trhu zatím žádná nebude. |
| 4 | Má Claude vždycky jen navrhovat? | Ano. Bez ptaní smí jen pojmenovat a popsat záběry a dát značky. | Jeden krok navíc (projít návrh), za to nikdy nepřijdeš o svůj střih. Půjde to uvolnit po projektech. |
| 5 | Co smí Claude vidět? Když ho připojíš, čte přes internet, u firmy Anthropic. | Nový projekt: nic. Zapneš si "text", nebo "text a snímky". | Appka sama zůstává offline. U klientů s mlčenlivostí necháš "nic" a stříháš sám. |
| 6 | Odkud se Claude vezme? | Z Claude Desktop nebo Claude Code, co už máš. Panel přímo v appce až později, s vlastním klíčem. | Nic navíc neplatíš a my nic neprovozujeme. Nevýhoda: zadání píšeš v druhém okně. |
| 7 | Projekt z iPhonu na Mac ano, z Macu zpátky ne? | Ano. | Na Macu začneš z rozdělané věci z iPhonu. Zpátky jen hotové video. Obousměrně by Mac musel zůstat stejně omezený jako iPhone. |
| 8 | Kudy ven: App Store a TestFlight jako teď? | Ano, a stavět tak, aby šlo časem i stažení z webu. | Testuješ stejně jako dnes. Kontrola Applu může chtít vysvětlit propojení s Claude. |
| 9 | Dáš mi dvě skutečné práce na testy: jedno syrové mluvení na kameru (s přeřeky) a jeden malý klientský projekt? | Ano, zůstanou jen na tvém Macu, mimo internet. | Bez nich měřím na umělých nahrávkách a ty jsou moc hodné. |
| 10 | Pustit etapu 0 (základ bez okna, viz [Etapy](#6-etapy))? | Ano, až odpovíš na 1 a 3. | Neuvidíš okno, jen hotová videa z příkazů. Je to ale jediná část, která rozhodne, jestli celý plán stojí na pevné zemi. |

---

Odsud dál jsou podrobnosti.

## 1. Dvě práce od začátku do konce

Obě jsou můj předpoklad (rozhodnutí 1).

### A. Svislé video z mluvení na kameru

| Krok | Ty | Claude | Appka sama |
|---|---|---|---|
| Import | přetáhneš složku | | přepis, měření hlasitosti, najde ticho |
| Pokusy | | seskupí opakované věty, vybere lepší, řekne proč | pozná stejná slova |
| Hrubý střih | zadáš délku a tón | navrhne pořadí a střihy | spočítá výsledek, zkontroluje ho |
| Rozhodnutí | přijmeš, odmítneš, opravíš | odpoví na výtku novým návrhem | nedovolí sáhnout na zamčené |
| Rytmus | trimuješ rukama | nic, pokud se nezeptáš | |
| Ilustrační záběry | vybereš | navrhne místa podle textu | |
| Titulky | styl | opraví jména a překlepy | styly z iPhonu, hlídá přetečení |
| Zvuk | vybereš hudbu | navrhne ztišení pod hlasem | hlasitost na cílovou hodnotu |
| Export | klik | napíše popisek | hlídá černé snímky a délku |

### B. Klientský film, Sony A7 V, S-Log3

| Krok | Ty | Claude | Appka sama |
|---|---|---|---|
| Import | karta na disk, přetáhneš | | kontrola kopie, proxy, pozná S-Log3 |
| Třídění | označíš oblíbené | popíše záběry, najde opakované a rozmazané (jen když vidí snímky) | stopáž, pohyb, ostrost |
| Hrubý sestřih | řekneš příběh, vybereš | navrhne dvě verze pořadí | |
| Jemný střih | celý tvůj | nic, pokud se nezeptáš | trim se dvěma obrazy |
| Barva | look, pleť, nálada | navrhne sladění sousedních záběrů, vždy s čísly | převod z logu, měření |
| Zvuk | mix | najde brum, lupnutí, skok hlasitosti | |
| Připomínky klienta | rozhodneš | převede e-mail na značky a návrh | verze vedle sebe |
| Předání | klik | kontrolní seznam | export, sestřih do Resolve |

## 2. Ruční střih

Klávesy a chování jsem ověřil v oficiálním manuálu Resolve 21.1 (stránky v [rešerši](mac-native-research.md)). Přebírají se návyky, ne vzhled, ikony ani názvy.

**V první použitelné verzi**
- náhled záběru a náhled timeline, I a O, tříbodový střih, vložit a přepsat
- J K L včetně pomalého a po snímku, přehrát okolí střihu
- ripple, roll, slip, slide, myší i klávesami, u trimu poslední a první snímek vedle sebe
- víc stop, mezery, výběr víc klipů, propojený zvuk, přichytávání, značky, zámek stopy
- neomezené Zpět, zvlášť tvoje kroky a zvlášť přijaté návrhy
- hlasitost, prolnutí, velikost a poloha, titulky

**Později (etapy 3 až 5)**
- proxy, náhrada chybějících souborů, vlastní klávesy v okně, víc kamer najednou, stříhání zvuku mimo obraz za běhu
- keyframy s křivkami, barvy s vlnoměrem, masky a sledování, míchání zvuku po stopách

**Nejspíš nikdy**
- skládání efektů jako Fusion, zvukové studio jako Fairlight, společná práce víc lidí, zásuvné moduly, RAW formáty kinokamer

**Klávesy v první verzi**

| Dělá | Klávesa |
|---|---|
| přehrávání zpět, stop, vpřed | J K L (K s J nebo L pomalu, dvojí stisk rychleji) |
| po snímku, po vteřině | šipky, Shift a šipky |
| předchozí a další střih | ↑ ↓ |
| začátek, konec, zrušit výběr | I, O, Option X |
| vložit, přepsat, nahradit | F9, F10, F11 |
| náhled záběru nebo timeline | Q |
| výběr, trim, žiletka | A, T, B |
| rozříznout na playheadu | Cmd B |
| smazat s mezerou, smazat a stáhnout | Backspace, Delete vpřed |
| nejbližší střih, přepnout stranu, protáhnout sem | V, U, E |
| posun o snímek, o pět | , a . , se Shiftem |
| značka, přichytávání, propojení | M, N, Cmd Shift L |
| přehrát okolí | / |
| celá timeline, zoom | Shift Z, Cmd plus a minus |

Dvě věci, které jdou udělat líp než v Resolve:
- **Kam se vkládá a co drží pohromadě.** Resolve na to má tři různé přepínače na stopě (manuál s. 968, 1074, 1077). Tady jsou dva: "sem se vkládá" a "drží s ostatními".
- **Česká klávesnice.** Interpunkce je na ní jinde. Zkratky se řídí místem na klávesnici a okno ukazuje znak, který máš opravdu natištěný.

**Procházení návrhu** je zvláštní režim s limetkovým okrajem: ↓ další změna, Enter přijmout, Backspace odmítnout, / přehrát okolí, Esc ven. Mimo něj znamenají klávesy to, co vždycky.

## 3. Claude

### 3.1 Čtyři způsoby, jak dát LLM do ruky střižnu

| | Jak to funguje | Proti |
|---|---|---|
| A. Malé přímé nástroje (dnešní Mac verze) | "rozřízni klip 3", hned se to stane | desítky volání, půlka práce hotová při chybě, klip 3 je po prvním střihu jiný klip |
| B. Skripty (cesta Resolve) | Claude napíše program a ten běží | mocné, ale člověk nevidí, co se stane, a těžko se to bere zpátky po částech |
| C. Celá timeline jako text | Claude vrátí přepsaný text, appka hledá rozdíl | u hodinového projektu drahé, drobná chyba v textu změní, co nikdo nechtěl |
| **D. Návrh složený z příkazů** | Claude pošle seznam změn s důvody, appka je zkusí nanečisto, ukáže a čeká | je potřeba dobře vymyslet příkazy |

**Doporučuju D.** Z C si bere jednu věc: hrubý střih jde zadat jako seznam úseků podle slov. B zůstane pro Claude Code, který může ty samé příkazy skládat do skriptu, ale pořád z toho bude návrh.

### 3.2 Jedna vrstva příkazů pro všechny

Myš, klávesa, menu, Claude i testy dělají změnu stejným příkazem. Příkaz:
- pojmenuje věc stálým číslem klipu nebo číslem slova, nikdy pořadím ani časem, takže na sobě změny nezávisí
- se nejdřív ověří a při chybě vrátí větu, co udělat jinak
- jde zpátky, a skupina příkazů buď projde celá, nebo vůbec
- funguje bez okna, z příkazové řádky

Projekt má číslo verze. Když mezitím něco změníš, Claude dostane "podívej se znovu", místo aby stříhal do starého stavu.

Claude dostane málo velkých nástrojů, ne padesát malých: **podívat se** (i "co se změnilo od verze 12"), **přepis**, **obrázky**, **navrhnout**, **změřit**. Návrh vypadá takhle:

```json
{ "base": 12, "title": "Svižný sestřih", "edits": [
  { "do": "cut_words", "src": "A1", "from": 27, "to": 40, "why": "Nedokončený pokus, celá věta je hned po něm." },
  { "do": "cut_words", "src": "A1", "from": 61, "to": 61, "why": "Vycpávka ehm." } ] }
```

### 3.3 Co Claude vidí

| Věc | V jaké podobě | Kdy |
|---|---|---|
| přepis | očíslovaná slova, časy, délka ticha mezi nimi, opakované věty | pokaždé, když smí text |
| timeline | jeden řádek na klip: číslo, čas, záběr, slova | pokaždé |
| co se změnilo | jen rozdíl, a kdo ho udělal | pokaždé |
| záběry | délka, pohyb, ostrost, hlasitost, obličej ano nebo ne | změří appka na Macu |
| doby hudby | seznam časů | na vyžádání |
| obrázky | arch s víc snímky nebo jeden snímek | jen s povolením snímků |
| zvuk | **neslyší ho.** Dostane čísla: hlasitost, šum, lupnutí ve střihu | na vyžádání |

Arch snímků je asi 1 800 tokenů. Sto záběrů po devíti na arch jsou zhruba dvě desítky tisíc tokenů. V předplatném se to počítá do limitu, přes vlastní klíč to vychází na jednotky korun.

### 3.4 Bezpečnost

- **Návrh leží vedle timeline,** ne v ní. Přijetím části vznikne jeden krok zpět. Když přijetí vrátíš, návrh zase čeká.
- **Závislé změny drží pohromadě.** Když jedna nedává smysl bez druhé, přijímají se spolu.
- **Přijmout může jen člověk v appce.** Žádný nástroj pro to není, takže to neobejde Claude ani jiný program. U konkurence je to dnes buď jen dohoda, nebo to vlastní blog přiznává jako díru.
- **Zámky** na záběr, stopu i úsek. Hlídá je appka u každého příkazu.
- **Pojmenované verze** a automatická záloha před každým přijatým návrhem.
- **Deník:** kdo, kdy, co a proč, česky.
- **Originály se nikdy nemění.** Příkaz na mazání nebo přepis souboru neexistuje.
- Propojení je ve výchozím stavu vypnuté, poslouchá jen na tomhle Macu a chce heslo, které si vymění při připojení.

### 3.5 Kontrola

Ve veřejném testu 43 střihačů tvrdili AI agenti "hotovo" u 95,5 % úprav, které přitom neprošly. Proto Claude nekontroluje sám sebe. Po každém návrhu měří appka a výsledek ukáže tobě i jemu:
- střih uprostřed slova, stejná věta dvakrát, zapomenuté ticho nebo vycpávka
- lupnutí a skok hlasitosti ve střihu
- černé a prázdné snímky, klip kratší než pár snímků
- titulek mimo obraz nebo moc rychlý
- hlasitost a délka proti zadání

Claude pak smí poslat opravený návrh. Kontrola najde chyby, ne nudu. Rytmus a výkon posuzuje člověk.

### 3.6 Kdo dodá Claude

| | Cena | Soukromí | Offline | Kdy |
|---|---|---|---|---|
| **Claude Desktop nebo Code na tvém Macu** | tvoje předplatné, nic navíc | text (a snímky, když smí) jde do Anthropic pod tvým účtem | ne | první verze |
| Panel v appce s vlastním klíčem | platíš podle spotřeby, appka ukáže odhad předem | stejné, podmínky pro vývojáře | ne | později |
| Model přímo v Macu | zdarma | nic neodchází | ano | pokus, ne slib |

Přihlásit se v naší appce předplatným Claude podmínky Anthropic nedovolují, proto klíč. Místní modely, které se vejdou vedle střižny do 64 GB, jsem nezkoušel a pro češtinu a dlouhé zadání k nim nemám žádné číslo.

### 3.7 Co zůstává pravda a co ne

**Zůstává:** celá appka funguje bez internetu a bez Claude. Žádný náš server. Nic nesbíráme. Žádné AI filtry, Claude jen spouští běžné střihačské příkazy.

**Mění se:** kdo si Claude připojí, posílá přepis a případně snímky firmě Anthropic. To už není "nic neopustí tvůj Mac", a appka to musí říct před prvním zapnutím (chce to i Apple). Jestli s tím chceš jít ven pod heslem "offline", je rozhodnutí 5.

## 4. Jak to postavit

Krystof tuhle kapitolu nemusí číst.

**Obecně.** Nativní macOS appka jen pro Apple Silicon, macOS 26 a novější (stejně jako dnešní Mac verze). Panely ve SwiftUI, timeline a náhled v AppKitu a Metalu. Jeden repozitář, nová složka `Mac/`, větev z `v1.5`. Licence GPLv3 beze změny, cizí příspěvky jen s písemným souhlasem, jinak by nešly do App Store.

**Co se sdílí s iPhonem.** `Bombocut/Engine`, `Model` a `Import` (asi 37 tisíc řádků) se dají přeložit jako balíček BomboCore. Soubory se nikam nestěhují, balíček na ně jen ukáže. Dává to efekty, přechody, titulky, rozpoznání řeči, hledání dob, S-Log3, Autotune.

**Co se píše znovu.** Obrazovky (asi 56 tisíc řádků pro iPhone, Mac jich použije nula), model projektu, přehrávání, export, příkazy, propojení s Claude.

**Co se musí ve sdíleném kódu opravit.** Jádro si vzhled projektu drží v několika společných úložištích (`LookStore`, `OverlayStore`, `CaptionStore`, `StackStore`, `CutLive`). Umí tedy kreslit jen jeden projekt najednou. Dva náhledy nebo návrh vedle timeline s tím nejdou. Úložiště se musí změnit na nastavení předané každému vykreslení. Dotkne se to i iPhonu, proto nejdřív kontrolní snímky, pak změna.

**Model projektu.** Volné stopy a mezery místo magnetické řady, časy v celých snímcích zdroje a zlomcích místo desetinných vteřin, propojení obrazu a zvuku, víc timeline v projektu. Projekt z iPhonu se převede celý. Zpátky ne (rozhodnutí 7).

**Přehrávání: vlastní.** Pokusy porovnaly obě cesty:

| | Dnešní cesta (AVPlayer a AVComposition) | Vlastní čtení snímků |
|---|---|---|
| nový obraz po jedné úpravě, 50 klipů | 225 ms | 110 ms |
| totéž, 300 klipů | 616 ms | 110 ms |
| totéž, 1 000 klipů | 1 615 ms | 110 ms |
| přesnost obrazu | 8 bitů na vstupu, 10 bitů jen pro log | 16 bitů všude |
| zvuk | hotový od Applu | musíme napsat |

Vlastní cesta je u delších projektů jediná, kde trimování nečeká. Riziko nese zvuk, proto je v etapě 1 zkouška "pokračovat, nebo couvnout". Couvnutí znamená AVPlayer po kouscích timeline, pomalejší, ale známé.

**Hodiny určuje zvuk.** Zvuková karta tohohle Macu běží o 0,13 % rychleji než systémové hodiny. Obraz podle systémových hodin by po deseti minutách ujel o tři čtvrtě vteřiny. Obraz se proto řídí podle toho, který vzorek zvuku zrovna hraje, a zrychlené přehrávání počítá náš mixér (zrychlení přes systémový přehrávač v testu nedrželo čas).

**Barvy.** Počítá se v 16 bitech, S-Log3 a S-Gamut3 převádí kód, který už má iPhone verze 1.5.2 (`SLog3.swift`, `SonyLog.swift`). Vstup z dekodéru v 10 bitech.

**Propojení s Claude.** Server MCP běží v appce na 127.0.0.1. Claude Code se připojí rovnou, Claude Desktop přes malý pomocný program. Export vrátí číslo úlohy, nečeká se na něj.

**Distribuce.** Sandbox zapnutý od prvního dne, složky s médii přes povolení uživatele. Tím zůstává otevřený App Store i stažení z webu. Pro stažení z webu by se musel řešit jiný způsob platby.

## 5. Konkurence bez příkras

Stav k 2026-12-22. Zdroje a podrobnosti: [mac-native-research.md](mac-native-research.md). Žádnou z těch appek jsem neměl v ruce, píšu podle jejich dokumentace.

| | Claude uvnitř | Ruční střih | Slabina |
|---|---|---|---|
| DaVinci Resolve Studio 21.2 | oficiální propojení od 21.1, Claude píše skripty | nejlepší | návrh po částech nepřijmeš, appka je během práce agenta zamčená |
| Final Cut Pro 13 | oficiální propojení nemá | výborný | |
| Premiere | AI asistent v betě, připojení zvenku slíbené na začátek 2027 | výborný | předplatné, cloud |
| Palmier Pro | 53 nástrojů, nativní Mac, zdarma | základní | mění rovnou, schvalování v dokumentaci není |
| PilotCut | návrh a schválení | základní | vlastní blog přiznává, že si agent zvenku plán může schválit sám |

**V čem můžeme být jasně lepší**
- schvalování po jednotlivých změnách, které hlídá appka, ne slušnost agenta
- slova, pokusy a důvody přímo na timeline
- čeština: rozhraní, přepis, titulky, vycpávky
- projekt z iPhonu, který pokračuje na Macu
- jednorázová koupě, bez účtu, bez našeho serveru

**V čem budeme dlouho nebo navždy horší**
- hloubka barev, skládání efektů, zvukové studio, formáty kinokamer, zásuvné moduly, spolupráce
- jistota: Resolve má za sebou desítky let a tisíce lidí, co hlásí chyby
- rychlost: Palmier Pro má přes 14 tisíc hvězd na GitHubu a poslední verze vyšla 2026-12-22. Samotné "Claude ve střižně" za půl roku nebude nic zvláštního. Zbude to, jak dobře se s ním pracuje.

"Nejlepší střižna na Mac" jako celek není poctivý cíl. "Nejlepší střižna, kde práci předáš a nepřijdeš o kontrolu" ano.

## 6. Etapy

Jednotka je jedna pracovní session Claude, jaké děláme teď. Odhad se opírá o jediné, co máme: dnešní Mac verze vznikla v 38 blocích, zhruba jeden blok na session, a propojení s Claude v ní zabralo tři. Jenže tam se upravovala hotová appka, tady se staví nová. Ber čísla jako hrubá, po etapě 1 se přepočítají. **Nejužší místo nebude psaní kódu, ale tvoje zkoušení v ruce.**

| Etapa | Co v ní je | Co jde zkusit | Odhad |
|---|---|---|---|
| **0. Základ bez okna** | balíček jádra, nový model, příkazy, příkazová řádka, přesné časy slov, kontrolní snímky | ty: video sestříhané z příkazů. Stroj: vše ostatní | 5 až 8 |
| **1. Střih rukama** | okno, timeline, přehrávač se zvukem, klávesy, trim, zpět, ukládání, jednoduchý export | ty: deset minut stříhat svoje záběry. **Pokračovat, nebo couvnout** | 9 až 14 |
| **2. První použitelná verze** | přepis a pokusy, návrhy od Claude, kontrola, titulky, hudba a hlasitost, svislý export, sestřih do Resolve | ty: práce A celá, se stopkami proti Resolve | 8 až 12 |
| **3. Klientský film** | proxy, chybějící soubory, třídění záběrů, převod S-Log3, vlnoměr, základní barvy, LUT | ty: malá práce B celá | 10 až 15 |
| **4. Pohyb a efekty** | keyframy s křivkami, efekty a přechody z iPhonu, texty, masky, sledování | | přepočítat |
| **5. Zvuk** | stopy, sběrnice, čištění hlasu, ztlumení pod hlasem | | přepočítat |
| **6. Vydání** | první spuštění, nákup, web, kontrola Applu, víc jazyků | | přepočítat |

Do první použitelné verze je to tedy **22 až 34 sessions** a tři tvoje zkoušky.

**Co může běžet zároveň.** Etapa 0 začíná jednou session, která sepíše model a příkazy. Pak se rozdělí: časy slov, příkazová řádka, úprava sdíleného jádra. V etapě 1 běží vedle sebe timeline, přehrávač a import. Propojení s Claude jde stavět už od konce etapy 0, okno nepotřebuje.

**Co může plán zabít**

| Riziko | Jak se pozná | Co pak |
|---|---|---|
| časy slov nejsou přesné | etapa 0: 95 % slov do jednoho snímku na tvé skutečné nahrávce | jiný model na zarovnání, nebo střih jen v tichu mezi větami |
| přehrávač se zvukem nebude pevný | etapa 1: hodina přehrávání bez vynechaného zvuku | couvnout na AVPlayer po kouscích |
| trim "nesedí v ruce" | tvoje zkouška v etapě 1 | stát a ladit, dál se nejde |
| Claude vybírá špatné pokusy | etapa 2: kolik změn přijmeš z deseti | méně samostatnosti, víc třídění než střihu |
| úprava jádra rozbije iPhone | kontrolní snímky před a po | Mac dostane vlastní kopii té části |
| konkurence to udělá dřív | rozhodnutí 2, znovu po etapě 2 | skončit u první verze jako nástroje pro tebe |

## 7. Jak testovat bez tebe

- **Bez okna.** Celý projekt jde otevřít, upravit, vykreslit a vyexportovat z příkazové řádky. Každá chyba se dá zopakovat jako seznam příkazů.
- **Kontrolní snímky.** Pevná sada projektů, vykreslené snímky se porovnávají s uloženými. Běží při každém pushi.
- **Náhodné příkazy.** Tisíce náhodných úprav a kroků zpět, po každé musí timeline sedět a po návratu být stejná jako na začátku.
- **Myš.** Appka si posílá události myši a kláves sama sobě, uvnitř. Vyzkoušeno: padesát kroků tažení posunulo klip přesně, kam měl. Žádné povolení systému k tomu netřeba. Neřekne to, jestli je tažení příjemné.
- **Claude.** Pevná sada nahrávek se známými chybami. Po každé změně nástrojů se pustí znovu a počítá se, co našel, co pokazil a kolik volání potřeboval.
- **Rychlost** se měří jen na Mac Studiu, na počítačích GitHubu to nic neříká.

| Co | Hranice | Dnes v pokusu |
|---|---|---|
| nový obraz po úpravě, 1 000 klipů ve 3 stopách, 4K | 150 ms | 110 ms |
| start přehrávání do prvního zvuku | 50 ms | 18 ms, nejhůř 24 |
| tři obrazy 4K se střihy každou vteřinu | 0 vynechaných na klidném Macu | 0 z 500 |
| zvuk pod plnou zátěží Macu | 0 výpadků | 0 |
| zoom timeline s 5 000 klipy | 60 snímků za vteřinu | 1 vynechaný z 600 |
| začátek slova | 95 % do jednoho snímku | **10 %, s jednoduchou opravou 50 %** |

## 8. Co ukázaly pokusy

Všechno na Mac Studiu, na kterém zároveň pracovaly další sessions. Kód a postup: [experiments/mac-native](../experiments/mac-native/README.md) (na zahození).

1. **Jádro jako Mac balíček: jde.** Na první pokus 224 chyb, po zhruba hodině přeloženo. Změnilo se 168 řádků, pět souborů zůstalo stranou, přibylo asi 1 100 řádků náhražek. Neověřeno: jestli titulky vypadají na pixel stejně.
2. **Sony C1946: jde.** 4K, 4:2:2, 10 bitů, čip v Macu ho dekóduje 169 snímků za vteřinu. Celé snímky jsou ale jen jednou za vteřinu, skok na náhodné místo trvá 90 ms. Na plynulé hledání budou potřeba proxy.
3. **Tři vrstvy 4K dnešním jádrem: jde.** 139 snímků za vteřinu, potřeba je 25. Špatně dopadlo čekání po úpravě (tabulka v kapitole 4).
4. **Vlastní přehrávání: jde, po opravě.** První jednoduchá verze stihla pozdě 139 z 500 snímků. Se dvěma čtečkami na stopu nula.
5. **Obraz se zvukem dohromady: jde, s výhradou.** Minuta, tři stopy 4K, střih každou vteřinu. Zvuk nevynechal nikdy. Obraz při běžně vytíženém Macu přeskočil 41 až 81 snímků z 1 500, při extrémně vytíženém 109 až 360, vždycky ale zůstal u svého zvuku. {{QUIET}}
6. **Timeline v Metalu: jde.** 0,04 až 0,09 ms práce na snímek, i pro 20 000 klipů. Běžné kreslení 10 ms.
7. **Claude přes MCP: jde, nástroje potřebují opravit.** Dva modely dostaly stejnou nahrávku a došly ke stejným šesti střihům, větší za 104 vteřin, menší za 22. Přijetí čtyř ze šesti, zamčené místo, zastaralá verze i krok zpět fungovaly. Test byl lehký (umělá nahrávka, jasné chyby), skutečné bude těžší. Co nefungovalo:
   - nejde vystřihnout ticho mezi dvěma slovy, která zůstávají, a kontrola ho přitom hlásí
   - přepis neukazuje čísla jednotlivých slov, Claude je počítal ručně
   - změny neuměly říct "patříme k sobě"
   - po kroku zpět zůstal návrh označený jako přijatý
   - ani jeden model nepoznal, jak střih zní
8. **Přepis: slova ano, časy ne.** Umělý český hlas, 132 slov, 126 správně včetně "ehm" a zdvojených slov, 168krát rychleji než skutečný čas. Začátky slov ale o 134 ms vedle (medián), nejhůř 428 ms, hlavně po tichu. Jednoduché dohledání podle zvuku zvedlo přesnost do jednoho snímku z 10 na 50 %. Nestačí to.

**Co pokusy neukázaly:** skutečnou řeč v místnosti, změny rychlosti ve vlastním přehrávači, externí disk, MacBook na baterii, hodinový projekt, pocit z trimování.
