# BOMBOCUT pro Mac: nová appka od nuly

Plán ke schválení, 2026-12-23. Velká stavba nezačala a nezačne, dokud Krystof neřekne ano.

## Na jednu stránku (dvě minuty)

**Co to bude.** Skutečná Mac appka na střih, ne iPad verze v okně. Stříháš v ní rukama, jak jsi zvyklý z Resolve, a vedle pracuje Claude jako asistent střihu. Vzhled je vlastní.

**Jak vypadá práce**
1. Přetáhneš záběry do okna. Appka je přímo v Macu přepíše na text.
2. V aplikaci Claude napíšeš, co chceš: "vyber pokusy, vyhoď ticho a ehm, drž to do 40 vteřin".
3. Na timeline se objeví **návrh**. Co má zmizet, je šrafované, u každé změny je důvod.
4. Ticho a "ehm" přijmeš jednou klávesou naráz, nebo je necháš dělat samo. O pokusech rozhoduješ po jednom.
5. Rytmus, look a hudbu děláš ty. Export taky.

Na zamčená místa, originály a export Claude nemůže nikdy. Neslyší tě, čte jen přepis. Časem půjde místo něj připojit model, který běží přímo v Macu.

**Rodina Bombocut.** Cíl: projekt otevřeš na iPhonu, Macu i Androidu a vrátí se celý. Nejdřív se ale něco musí naučit iPhone (rozhodnutí 6). Žádný náš server, nikdy.

**Proč ne rovnou Resolve**

| | Resolve Studio dnes | Tahle appka |
|---|---|---|
| Claude | umí se připojit, střihy provede rovnou | navrhne, ty přijímáš po částech |
| přepis, mazání ticha, střih podle textu | má, i česky | bude mít, slova uvidíš přímo na klipech |
| proč se co stalo | nevidíš | důvod u každé změny a deník |
| barvy, efekty, míchání zvuku | špička | dlouho slabší, nejspíš navždy |

Jestli ti první sloupec stačí, stavět se nemusí. Proto rozhodnutí 1.

**První použitelná verze** umí jednu práci celou: z mluvení na kameru hotové svislé video s titulky.

**Kolik to stojí.** Hrubě 31 až 46 pracovních bloků (blok = jedna session jako dnes). Současná Mac verze jich spolkla 38 za 17 dní, ale tam se upravovala hotová appka, a tady se navíc třikrát čeká na tvoje zkoušení v ruce. **Něco do ruky dostaneš dřív:** Claude sestříhá tvoji nahrávku a otevřeš ji v Resolve.

**Co ukázaly pokusy**
- Claude navrhl z umělé nahrávky (69 vteřin, schválně zkažené pokusy) střih na 35. Část jsem přijal, část odmítl, zbytek seděl. Skutečná řeč bude těžší.
- Obraz a titulky z iPhonu se na Macu kreslí správně, Sony S-Log3 Mac přečte. Tři obrazy 4K přes sebe jdou plynule, pod plnou zátěží Mac vynechával obraz, zvuk ne.
- **Slabé místo:** přepis ví, co říkáš, ale ne přesně kdy (typicky vedle o 3 až 4 snímky). Střih by občas ukousl slovo. Tím se začíná.

Obrázky okna: [návrh od Claude](mac-native/1-navrh.jpg), [ruční střih](mac-native/2-rucni-strih.jpg), [barvy](mac-native/3-barvy.jpg).

## Co rozhodnout

Už rozhodnuté (22. 12.): nativní appka místo iPad verze v okně, práce A a B, Claude smí vidět text i snímky, musí jít připojit i místní model, projekty a nastavení napříč zařízeními, iCloud mezi iPhonem a Macem, žádný náš server. Základy bez okna (společný kód a příkazy) se smí začít.

Zbývá tohle. Stačí napsat "ano na všechno", nebo číslo a co jinak.

| # | Otázka | Doporučuju | Co z toho plyne |
|---|---|---|---|
| 1 | Zkusíš jedno odpoledne to, co už existuje? Resolve Studio s připojeným Claude (jen placené Studio, od verze 21.1, na kopii projektu) a Palmier Pro, který je zdarma. | Ano, než se začne stavět okno. Když Studio nemáš, stačí Palmier. | Když ti jedno stačí, ušetří se skoro celá stavba. Když ne, budeš přesně vědět, co ti vadí, a to je nejlepší zadání. |
| 2 | Která práce první: **A** svislé video z mluvení, nebo **B** klientský film v S-Log3? | A. | Když začneme B, první použitelná verze přijde o velkou etapu později, potřebuje barvy a proxy. |
| 3 | Kolik smí Claude udělat bez ptaní? (kapitola 3.4) | "Jasné rovnou": ticho a "ehm" sám, zbytek navrhne. Zapnout, až projde zkouška přesnosti slov. Do té doby se ptá. | Všechno jde vrátit naráz i po jednom. Přísnější volba tě víc zdrží, volnější si víc musíš zkontrolovat sám. |
| 4 | Vypínač u každého projektu, co smí Claude vidět: nic, text, text a snímky? | Ano. Nový projekt má "nic". Když o něj Claude poprvé požádá, appka se zeptá a nabídne tvoji poslední volbu. | Jedno kliknutí na projekt. Klientské záběry nikdy neodejdou omylem. |
| 5 | Kde s Claude mluvíš? | V aplikaci Claude, kterou už máš. Okénko přímo ve střižně a místní model až po první verzi. | Nic navíc neplatíš. Nevýhoda: zadání píšeš vedle, ne ve střižně. |
| 6 | Udělat v příští verzi iPhonu bezpečnější synchronizaci? (kapitola 4.1) | Ano, co nejdřív, i kdyby Mac trval dlouho. | Dnes iPhone při uložení ztratí, čemu nerozumí, a když upravíš stejný projekt bez internetu na dvou zařízeních, jedna verze může potichu zmizet. Asi 2 až 3 bloky práce na iPhonu. |
| 7 | Co s velkými videi v iCloudu? | Projekt z telefonu celý. U klientského projektu jen zmenšené kopie, originály zůstanou na disku. | Hodina ze Sony má kolem 88 GB. Na telefonu ho prostříháš, ale finální export uděláš na Macu. |
| 8 | Jak dostat projekt na Android a zpátky? (kapitola 4) | Teď souborem, potom přímo po domácí Wi-Fi. Google Disk ne. | Android nebude mít automatickou synchronizaci jako iPhone s Macem. |
| 9 | Kudy ven: App Store a TestFlight jako teď? | Ano, a jen tudy. | Testuješ stejně jako dnes. Prodej z webu by chtěl ověřovat licence a na to nemáme a nechceme server. |
| 10 | Pustit zbytek etapy 0 a dáš k ní podklady? Jedno syrové mluvení na kameru s přeřeky, jeden malý klientský projekt a tvoje klávesové zkratky vyexportované z Resolve. | Ano, materiál zůstane jen na tvém Macu. | Claude ti sestříhá skutečnou nahrávku a otevřeš ji v Resolve. Zjistíme dvě věci, na kterých všechno stojí: jestli jsou střihy přesné a jestli ti to šetří práci. |

---

Odsud dál jsou podrobnosti.

## 1. Dvě práce od začátku do konce

Obě práce Krystof potvrdil 22. 12. Kroky v tabulkách jsou můj návrh.

### A. Svislé video z mluvení na kameru

| Krok | Ty | Claude | Appka sama |
|---|---|---|---|
| Import | přetáhneš složku | | přepis, hlasitost, ticho, spojí zvuk ze zvláštního mikrofonu podle vlny, převede S-Log3 |
| Pokusy | posloucháš a vybíráš | seskupí opakované věty, tipne lepší podle textu a řekne proč | druhý pokus jednou klávesou přehraje nebo prohodí na místě |
| Hrubý střih | zadáš délku a tón | navrhne pořadí a střihy | spočítá výsledek, zkontroluje ho |
| Rozhodnutí | ticho a vycpávky naráz, pokusy po jednom | odpoví na výtku novým návrhem | nedovolí sáhnout na zamčené |
| Rytmus | trimuješ rukama | nic, pokud se nezeptáš | přiblížení přes střih, ať obraz neskáče |
| Ilustrační záběry | vybereš a položíš přes obraz | v první verzi nic | |
| Titulky | styl | opraví jména a překlepy | styly z iPhonu, hlídá přetečení |
| Zvuk | vybereš hudbu | nic | vyčistí hlas, ztlumí hudbu pod hlasem, hlasitost na cílovou hodnotu |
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

Klávesy a chování jsem ověřil v oficiálním manuálu Resolve 21.1 (stránky v [rešerši](mac-native-research.md)). Přebírají se návyky, ne vzhled, ikony ani názvy. V první verzi je většina kláves, které potřebuje střih mluvení a jednoduchého filmu, ne všechny. Jestli máš v Resolve vlastní, převezmu tvoje (rozhodnutí 10).

**V první použitelné verzi**
- náhled záběru a náhled timeline, I a O, tříbodový střih, vložit, přepsat, položit nahoru
- J K L včetně pomalého a po snímku, přehrát okolí střihu, skok na napsaný čas
- ripple, roll, slip, slide, myší i klávesami, u trimu poslední a první snímek vedle sebe
- oříznout začátek nebo konec klipu k playheadu, s mezerou i bez
- víc stop, mezery, výběr víc klipů, propojený zvuk, přichytávání, značky, prolnutí
- zámek, ztlumit a sólo u stopy
- hlasitost, velikost a poloha, titulky, čištění hlasu, převod S-Log3 na běžný obraz
- náhrada chybějících souborů: po přejmenování složky ukážeš jednu, zbytek se najde

**Později (etapy 3 až 5)**
- plné proxy, úprava kláves v okně, víc kamer najednou, trimování za přehrávání
- keyframy s křivkami, barvy s měřením, masky a sledování, míchání zvuku po stopách

**Nejspíš nikdy**
- skládání efektů jako Fusion, zvukové studio jako Fairlight, společná práce víc lidí, zásuvné moduly, RAW formáty kinokamer

**Klávesy v první verzi**

| Dělá | Klávesa |
|---|---|
| přehrávání zpět, stop, vpřed | J K L (K s J nebo L pomalu, dvojí stisk rychleji) |
| po snímku, po vteřině | šipky, Shift a šipky |
| předchozí a další střih | ↑ ↓ |
| začátek, konec, zrušit, označit klip | I, O, Option X, X |
| vložit, přepsat, nahradit, položit nahoru | F9, F10, F11, F12 |
| náhled záběru nebo timeline | Q |
| výběr, trim, slip nebo slide, žiletka | A, T, S, B |
| rozříznout na playheadu | Cmd B |
| oříznout začátek nebo konec k playheadu | Shift [ a Shift ] |
| totéž a stáhnout mezeru | Cmd Shift [ a Cmd Shift ] |
| smazat s mezerou, smazat a stáhnout | Backspace, Delete vpřed |
| nejbližší střih, přepnout levou, pravou a obě strany, protáhnout sem | V, U, E |
| posun o snímek, o pět, o napsaný počet | , a . , se Shiftem, plus nebo minus a číslo |
| vypnout klip, prolnutí | D, Cmd T |
| značka, přichytávání, propojení | M, N, Cmd Shift L |
| přehrát okolí | / |
| celá timeline, zoom | Shift Z, Cmd plus a minus |

**Česká klávesnice.** Písmena platí podle toho, co je na klávese natištěné (Cmd Z je vždycky Z). Závorky, čárka, tečka a lomítko jsou na české klávesnici jinde, tam rozhoduje místo a okno ukazuje znak, který opravdu máš.

**Hlavička stopy** ukazuje všechno naráz: kam se vkládá, jestli stopa drží s ostatními, zámek, ztlumit, sólo. Resolve má na první dvě věci tři přepínače (manuál s. 968, 1074, 1077). Hudba ve výchozím stavu nedrží, takže ji stříhání nad ní neposune ani nerozřeže.

### Procházení návrhu

Rychlost rozhoduje o všem. Patnáct minut surového mluvení může znamenat osmdesát změn a procházet je po jedné by trvalo déle než stříhat. Proto:

1. Návrh je seřazený po skupinách: ticho 52, vycpávky 14, pokusy 9, nejisté 3.
2. **Shift Enter** přijme celou skupinu. Ticho a vycpávky se prohlížet nemusí, stačí si výsledek pustit.
3. Výsledek se dá přehrát v kuse. Když něco drhne, **N** vrátí změnu, kterou jsi právě slyšel.
4. Po jedné se zastavuje jen u pokusů a nejistých. **Enter** přijme a skočí dál, **N** odmítne, **Tab** pustí druhý pokus, **/** přehraje okolí.
5. Kdykoli můžeš chytit střih a potáhnout ho. Tím je změna přijatá v tvojí podobě a pokračuješ.

Režim má limetkový okraj a Esc z něj vede ven. Backspace v něm nedělá nic, aby se po návratu do střihu omylem nesmazal klip.

### Co se přenese do Resolve

Sestřih půjde poslat do Resolve, ale **jen jedním směrem**. Co v Resolve změníš, sem se nevrátí. Když klient po barvách chce přestřih, dělá se v Resolve.

| Přenese se | Nepřenese se |
|---|---|
| pořadí, začátky a konce klipů, stopy, mezery | styl a animace titulků (dostaneš je jako SRT a jako průhledné video) |
| propojený zvuk, základní hlasitost | čištění hlasu a ztlumení hudby (zvuk jako hotový soubor navíc) |
| prolnutí, značky, velikost a poloha | efekty, přechody a barvy z naší appky |
| konstantní rychlost | plynulé změny rychlosti |

Levý sloupec je cíl, v Resolve jsem ho nezkoušel, to ověří etapa 0 s tebou.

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
- pojmenuje věc stálým číslem klipu nebo číslem slova, nikdy pořadím ani časem. Klip, který vznikne až v návrhu, dostane číslo hned při navržení, ne až při přijetí
- říká cíl, ne rozdíl ("konec na snímku 240", ne "o 40 kratší"), aby se nic neprovedlo dvakrát
- nese s sebou, co na místě čeká. Když to tam není, je to konflikt a ptá se člověka, nic se nehádá
- se nejdřív ověří a při chybě vrátí větu, co udělat jinak
- má číslo verze, aby šel otevřít starý projekt i starý návrh
- jde zpátky, a změny, které patří k sobě, buď projdou všechny, nebo žádná
- funguje bez okna, z příkazové řádky

Projekt má číslo verze a každá změna ví, kterých slov a klipů se týká. **Když stříháš dál, zatímco Claude přemýšlí,** jeho návrh se přepočítá na nový stav. Zneplatní se jen změny na místech, na která jsi mezitím sáhl, a ty se ukážou zvlášť. Pro mazání podle slov to pokus potvrdil: 20 tisíc náhodných běhů, kde člověk mezitím stříhal, 97 % změn šlo pořád přijmout, zbytek appka označila, timeline se ani jednou nerozbila. Pro trimy v návrhu to pokus **nesplnil**: přijatý trim se mohl trefit do jiného klipu nebo provést podruhé. Odtud první tři pravidla výš.

Claude dostane málo velkých nástrojů, ne padesát malých: **podívat se** (i "co se změnilo od verze 12"), **přepis**, **obrázky**, **navrhnout**, **změřit**. Návrh vypadá takhle:

```json
{ "base": 12, "title": "Svižný sestřih", "edits": [
  { "do": "cut_words", "src": "A1", "from": 27, "to": 40, "why": "Nedokončený pokus, celá věta je hned po něm." },
  { "do": "cut_words", "src": "A1", "from": 61, "to": 61, "why": "Vycpávka ehm." } ] }
```

### 3.3 Co Claude vidí

| Věc | V jaké podobě | Nic | Text | Text a snímky |
|---|---|---|---|---|
| názvy projektů, délka | seznam | ano | ano | ano |
| přepis | očíslovaná slova, časy, délka ticha mezi nimi, opakované věty | ne | ano | ano |
| timeline | jeden řádek na klip: číslo, čas, záběr, slova | ne | ano | ano |
| co se změnilo | jen rozdíl, a kdo ho udělal | ne | ano | ano |
| doby hudby, hlasitost, ticho | čísla | ne | ano | ano |
| zvuk | **neslyší ho.** Dostane čísla: hlasitost, šum, lupnutí ve střihu | ne | ano | ano |
| popis záběru slovy | počet lidí, velikost záběru, pohyb, ostrost, text v obraze. Změří appka na Macu | ne | ne | ano |
| obrázky | arch s víc snímky nebo jeden snímek | ne | ne | ano |

Arch snímků je asi 1 800 tokenů. Sto záběrů po devíti na arch jsou zhruba dvě desítky tisíc tokenů. V předplatném se to počítá do limitu, přes vlastní klíč to vychází na jednotky korun.

### 3.4 Kolik pustit bez ptaní

První verze plánu říkala "přijmout může jen člověk, vždycky". To by z předávání práce udělalo odklikávání. Tři stupně, volíš je u projektu:

| Stupeň | Co se udělá samo | Co čeká na tebe | Kdy |
|---|---|---|---|
| Vždycky se ptej | nic | všechno, ale po skupinách, takže ticho a vycpávky jsou jedna klávesa | nový nástroj, citlivý projekt |
| **Jasné rovnou** (doporučuju) | ticho a "ehm", "eee", "hmm" | pokusy, pořadí, zkracování obsahu, titulky, obraz, zvuk | běžná práce A |
| Celé ve vlastní verzi | všechno, ale v kopii projektu | jestli kopii necháš, nebo zahodíš | "udělej mi to celé, podívám se večer" |

- **Co je jasné, neurčuje Claude, ale appka měřením.** Ticho podle hlasitosti, ne podle časů slov (ty jsou po tichu nejmíň přesné), s malou rezervou na obou stranách. Vycpávky jen zvuky, které nejsou slova. "No", "jako" a "prostě" jsou často správně, takže vždycky čekají. Seznam i hranici měníš jen ty v okně.
- **Titulky vždycky čekají,** jako jedna skupina. Appka nepozná rozdíl mezi překlepem a změnou smyslu ("nemám" a "mám"), ani že "dobrej" má zůstat "dobrej".
- **Samo se provede jen, když jsi mezitím nic neupravil.** Jinak to počká jako návrh. Tím platí jednoduché pravidlo: Cmd Z vrátí to poslední, a to je celá skupina naráz.
- **Co jednou vrátíš, už se samo neprovede,** ani když to Claude pošle znovu.
- **V žádném stupni nejde** sáhnout na zamčené, měnit originály, exportovat a odeslat, ani si stupeň zvednout. Stupeň mění jen člověk v okně appky.
- Stupeň i to, co smí Claude vidět, leží na Macu, ne v souboru projektu, a platí pro projekt a připojený program. Když nastavení chybí (projekt od někoho, nový program), platí "nic" a "vždycky se ptej".
- Rozdíl mezi prvním a druhým stupněm je menší, než vypadá, protože skupina se přijímá naráz. Hlavní úspora je, že si můžeš rovnou pustit výsledek.

### 3.5 Bezpečnost

- **Návrh leží vedle timeline,** ne v ní.
- **Jedno Cmd Z pro všechno,** vždycky vrátí to poslední, ať to byl tvůj trim, nebo přijatá skupina. Vrácená změna v návrhu zase čeká. Starší přijatou změnu jde vrátit i samostatně z deníku, pokud na ní mezitím nestojí tvoje pozdější úprava. Když stojí, appka to řekne a nic neudělá.
- **Závislé změny drží pohromadě.** Když jedna nedává smysl bez druhé, přijímají se spolu. Co se nepovedlo provést, se nikdy nezapíše jako přijaté.
- **Přijmout to, co čeká, může jen člověk v appce.** Žádný nástroj pro to není, takže to neobejde Claude ani jiný program. U konkurence je to dnes buď jen dohoda, nebo to vlastní blog přiznává jako díru.
- **Zámky** na záběr, stopu i úsek. Hlídá je appka u každého příkazu.
- **Pojmenované verze.** Automatická záloha každých pár minut a před každým přijatým návrhem. Po pádu appky se projekt otevře v posledním stavu.
- **Deník:** kdo, kdy, co a proč, česky.
- **Originály se nikdy nemění.** Příkaz na mazání nebo přepis souboru neexistuje.
- Propojení je ve výchozím stavu vypnuté, poslouchá jen na tomhle Macu a chce heslo, které si vymění při připojení.

### 3.6 Kontrola

Ve veřejném testu Timeline-Bench tvrdili AI agenti "hotovo" u 95,5 % úprav, které přitom neprošly. Proto Claude nekontroluje sám sebe. Po každém návrhu měří appka a výsledek ukáže tobě i jemu:
- střih uprostřed slova, stejná věta dvakrát, zapomenuté ticho nebo vycpávka
- lupnutí a skok hlasitosti ve střihu
- černé a prázdné snímky, klip kratší než pár snímků
- titulek mimo obraz nebo moc rychlý
- hlasitost a délka proti zadání

Claude pak smí poslat opravený návrh. Kontrola najde chyby, ne nudu. Rytmus a výkon posuzuje člověk.

### 3.7 Kdo dodá model

Appka nesmí stát na jedné firmě. Mluví protokolem MCP, kterému rozumí Claude i programy s místními modely, a sama nic modelu neposílá, jen odpovídá na dotazy.

| | Cena | Soukromí | Offline | Kdy |
|---|---|---|---|---|
| **Claude Desktop nebo Code na tvém Macu** | tvoje předplatné, nic navíc | text (a snímky, když smí) jde do Anthropic pod tvým účtem | ne | první verze |
| Model přímo v Macu (třeba přes LM Studio) | zdarma | zůstává v Macu, když je program opravdu místní. Appka to nepozná a neslibuje | ano | připojit půjde od začátku, ladit a slibovat až po první verzi |
| Panel v appce s vlastním klíčem | platíš podle spotřeby, appka ukáže odhad předem | stejné, podmínky pro vývojáře | ne | později |

Přihlásit se v naší appce předplatným Claude podmínky Anthropic nedovolují, proto klíč.

**Co z toho plyne pro návrh nástrojů.** Slabší model potřebuje, aby mu pomohla appka:
- málo nástrojů s přesně danými poli, žádné volné skripty
- přepis po částech, ne celá hodina naráz, a u opakovaných vět rovnou nabídnuté skupiny
- chyba vždycky řekne, co poslat místo toho
- kdo nevidí obrázky, dostane popis záběru slovy (jen když smí i snímky)
- úkol jde rozdělit na malé kroky ("projdi jen tuhle minutu")

Poctivě: žádný místní model jsem nezkoušel. V pokusu stříhal menší model Claude stejně jako větší, ale to neříká nic o modelu, který se vejde vedle střižny do 64 GB, natož o češtině. Než se něco slíbí, projde stejnou zkouškou jako Claude.

### 3.8 Co zůstává pravda a co ne

**Zůstává:** celá appka funguje bez internetu a bez Claude. Žádný náš server, ani na synchronizaci, účty, licence nebo přeposílání modelu. Nic nesbíráme. Žádné AI filtry, Claude jen spouští běžné střihačské příkazy.

**Mění se:** kdo si Claude připojí, posílá přepis a případně snímky firmě Anthropic. To už není "nic neopustí tvůj Mac", a appka to musí říct před prvním zapnutím (chce to i Apple). S místním modelem to zase pravda být může.

## 4. Rodina: iPhone, Mac, Android

### 4.1 Jeden projekt pro všechny

Původně měl mít Mac vlastní formát a z iPhonu jen brát. To neplatí. **Formát projektu je jeden.** iPhone ho ukládá jako text (JSON) a stejný čte Android.

Dnes by cesta z Macu na telefon a zpátky data ztrácela. Prošel to nezávislý kritik v kódu:
- iPhone při uložení **zahodí všechno, co nezná**. Android to zachová při otevření a uložení, ale ztratí po rozříznutí, zkopírování a po kroku zpět.
- iPhone maže z disku i z iCloudu videa, o kterých projekt "neví". Klip ve stopě, kterou telefon nezná, by přišel o soubor.
- Když stejný projekt upravíš na dvou zařízeních bez internetu, jedna verze může potichu zmizet. S internetem vznikne kopie, jak má. (Z čtení kódu, na zařízeních jsem to nezkoušel.)

Pravidla:
1. **Neznámé věci jsou součást klipu** (i vrstvy, slova, stylu a záznamu v iCloudu), na všech třech stejně. Pak přežijí i rozříznutí, kopii a krok zpět.
2. **Nové věci se ukládají tak, aby jim rozuměly i dnešní verze.** Mezera v hlavní stopě je vypnutý klip, ten už dnes drží místo. Video v horní stopě zůstává vrstvou s dalšími údaji, jak se rozhodlo 29. 11. (`docs/tracks.md`).
3. **Projekt nese seznam souborů a seznam toho, co musí zařízení umět.** Když telefon něco z toho neumí (třeba zvuk z mikrofonu propojený s obrazem, který se stříhá s ním), otevře projekt jen k prohlížení, nebo udělá kopii. Nikdy ho potichu neupraví špatně.
4. **Číslo formátu roste podle obsahu** a je i v záznamu v iCloudu. Kdo ho nezná, nesmí záznam přepsat.
5. **Staré verze appky** nic z toho neumí. Projekty z Macu proto půjdou do nových složek v iCloudu. Projekt z telefonu, který na Macu dostane nové věci, pokračuje jako "název (Mac)" a původní zůstane, jak byl. Až budou všichni na nové verzi, tohle zmizí.
6. **Zkušební projekty** ve složce `shared/` projdou na všech třech celou cestu: otevřít, rozříznout, zkopírovat, smazat, zpět, uložit, porovnat.

Proto rozhodnutí 6: iPhone (a Android) se tohle naučí **dřív**, než Mac první projekt pošle.

### 4.2 iPhone a Mac: tvůj iCloud

Synchronizace na iPhonu už běží (`CloudBackup`, `CloudPrefs`, `CloudFiles`) a nativní Mac ji převezme:
- **Projekty:** zavřený projekt jde nahoru asi za 20 vteřin, otevřený každých 5 minut. Videa jen jednou. Na Macu bývá projekt otevřený celý den, takže tam musí změny chodit častěji.
- **Nastavení:** styly titulků a textů, vlastní filtry, barvy, oblíbená písma a filtry, výchozí hodnoty. Volitelně písma a LUTy. Dnes se posílá celý seznam stylů naráz a vyhraje poslední, má se slučovat po jednom.
- **Chybí a doplní se:** oblíbené efekty a přechody, uložené skupiny efektů, vlastní GIFy. Klávesové zkratky a rozložení okna jen mezi Macy.

**Velká videa.** Hodina ze Sony má kolem 88 GB, hodina z tvého iPhonu kolem 11 GB (spočítáno z tvých zkušebních souborů). Základní iCloud má 5 GB. Proto si u projektu vybereš:
- **celý projekt**, dobré pro video z telefonu
- **zmenšené kopie**, originály zůstanou na disku Macu. Telefon stříhá z kopií, finální export se dělá na Macu a telefon na to při exportu upozorní
- **jen střih**, bez videí. Videa, která už máš v iCloud Fotkách, si druhé zařízení vezme odtamtud (tohle umí už dnes soubor projektu)

Druhá volba potřebuje ve formátu novou věc: klip ví, který soubor je originál (název, velikost, časový kód) a který zmenšená kopie. Dnes zná jen jedno jméno souboru.

### 4.3 Android

Android iCloud nemá. Formát projektu i nastavení je stejný, liší se jen cesta.

| | Jak | Plus | Minus |
|---|---|---|---|
| **A. Soubor** (teď) | projekt i nastavení jako jeden soubor, pošleš ho čímkoli | projekt takhle chodí už dnes. Chybí nastavení, klipy pozpátku a samolepky | ruční, velké soubory se posílají dlouho, vrácený projekt přijde jako druhý |
| **B. Přímo po Wi-Fi** (potom) | obě zařízení ve stejné síti, potvrdíš kód, projekt i videa přejdou přímo | bez cloudu a bez limitu místa, funguje i mezi iPhonem a Macem | obě appky musí být otevřené, není to automatické |
| C. Google Disk uživatele | přihlášení ke Googlu v appce, dál samo | nejpohodlnější | přihlášení ke Googlu i na iPhonu a Macu, schvalování u Googlu, další firma mezi tebou a daty |

**Doporučuju A hned a B potom, C ne.** Co tím Android nedostane: automatickou synchronizaci s iPhonem a Macem na pozadí. Nastavení při přechodu na nový telefon s Androidem může řešit záloha od Googlu, kterou má systém v sobě. Je do 25 MB na appku, takže se z ní musí vyjmout videa.

## 5. Jak to postavit

Krystof tuhle kapitolu nemusí číst.

**Obecně.** Nativní macOS appka jen pro Apple Silicon, macOS 26 a novější (stejně jako dnešní Mac verze). Panely ve SwiftUI, timeline a náhled v AppKitu a Metalu. Jeden repozitář, nová složka `Mac/`, větev z `v1.5`. Licence GPLv3 beze změny, cizí příspěvky jen s písemným souhlasem, jinak by nešly do App Store.

**Co se sdílí s iPhonem.** Složky `Bombocut/Engine`, `Model` a `Import` (asi 37 tisíc řádků): efekty, přechody, titulky, rozpoznání řeči, hledání dob, čištění hlasu, S-Log3, Autotune. Zůstanou, kde jsou, a přidají se do nového Mac cíle v `project.yml`. Samostatný balíček se nedělá, jádro nemá jedinou veřejnou funkci a na pár místech sahá do appky (`loc`, `EditorModel.clipHalves`). Tahle místa se přesunou. Změny společných souborů jdou nejdřív do `v1.5` přes testy iPhonu, teprve pak na Mac.

**Co se píše znovu.** Obrazovky (asi 56 tisíc řádků pro iPhone, Mac jich použije nula), příkazy, propojení s modelem, sestavení přehrávání a exportu.

**Tři opravy ve společném jádru**, všechny v etapě 0 a s kontrolními snímky před a po:
1. Vzhled projektu leží ve společných úložištích (`LookStore`, `OverlayStore`, `CaptionStore`, `StackStore`, `CutLive`), takže jádro umí kreslit jen jeden projekt najednou. Návrh vedle timeline s tím nejde. Změní se na nastavení předané každému vykreslení.
2. Kreslení je zavřené uvnitř `FrameCompositor`, který umí volat jen systémový přehrávač. Vytáhne se ven, aby stejný kód kreslil náhled, trim i export. Odhad 2 až 3 bloky, je to nejcitlivější zásah do iPhonu.
3. `CompositionBuilder` při každé úpravě znovu otevírá všechny soubory. Nechá je otevřené. Pomůže to i iPhonu.

**Přehrávání: systémový přehrávač a vedle něj vlastní čtečka snímků.** Původně jsem chtěl celé vlastní přehrávání. Kritik ukázal, že srovnání nebylo fér, a přeměření mu dalo za pravdu (stejné záběry, tři stopy 4K, čas od úpravy k novému obrazu):

| Klipů ve stopě | Dnešní jádro (jedna stopa) | Systémový přehrávač s otevřenými soubory | Vlastní čtečka |
|---|---|---|---|
| 50 | 225 ms | 209 ms | neměřeno |
| 300 | 616 ms | 237 ms | neměřeno |
| 1 000 | 1 615 ms | 293 ms | 110 až 117 ms |

Pomalá byla stavba dnešního jádra, ne systémový přehrávač. Proto:
- **Hraje AVPlayer.** Zvuk, synchronizaci, sluchátka a hodiny řeší Apple.
- **Trimování, krokování a hledání kreslí vlastní čtečka,** protože tam rozhoduje rychlost jednoho snímku. Přehrávač se mezitím přestaví na pozadí.
- **Celé vlastní přehrávání** se staví, jen když tohle nesplní hranice v kapitole 8. Pokusy k němu jsou hotové, včetně jedné pasti: zvuková karta tohohle Macu běží o 0,13 % rychleji než systémové hodiny, takže hodiny musí určovat zvuk.

**Model projektu** zůstává společný (kapitola 4) a rozšíří se volitelnými poli, bez přepisu.
- Časy jsou dnes ve vteřinách jako desetinné číslo a zůstanou tak, aby je četl i telefon. Přesnost je víc než dostatečná, chyby dělá zaokrouhlování na různých místech. Proto jedno místo, které převádí na snímky: timeline podle své pevné frekvence, zdroj podle skutečných časů snímků v souboru (iPhone točí proměnlivou frekvencí), zvuk na vzorky.
- Počáteční časový kód ze souboru se ukládá při importu, bez něj nesedí předání do Resolve.
- Smíchání 25 a 30 snímků na jedné timeline musí fungovat od začátku.

**Soubor projektu** je samostatný výstup etapy 0: číslo formátu i v iCloudu, zachování neznámých dat, automatické ukládání, obnova po pádu, zapamatovaná povolení ke složkám, dohledání přesunutých médií, návrhy uložené s projektem. Náhledy, vlny a proxy leží mimo projekt a dají se kdykoli smazat.

**Barvy.** Tohle rozhodne etapa 0, protože se to týká i práce A (iPhone točí HDR, Sony S-Log3):
- vstup se jednou převede do pracovního prostoru: Rec. 709 v 16 bitech s rezervou nad bílou, aby efekty z iPhonu vypadaly stejně
- S-Log3 a S-Gamut3 převádí kód, který už má iPhone 1.5.2 (`SLog3.swift`, `SonyLog.swift`)
- první verze ukazuje a exportuje běžný obraz (SDR). HDR export později
- mezi kontrolní snímky patří jeden HDR záběr z iPhonu a jeden S-Log3

**Propojení s Claude.** Server MCP běží v appce na 127.0.0.1, vypnutý, dokud ho nezapneš, a s heslem. Claude Code se připojí rovnou, Claude Desktop přes malý pomocný program. Export vrátí číslo úlohy, nečeká se na něj.

**Distribuce.** Sandbox zapnutý od prvního dne, složky s médii přes povolení uživatele. Prodej jen přes App Store, ten řeší platby i obnovu nákupu bez našeho serveru.

## 6. Konkurence bez příkras

Stav k 2026-12-22. Zdroje a podrobnosti: [mac-native-research.md](mac-native-research.md). Žádnou z těch appek jsem neměl v ruce, píšu podle jejich dokumentace.

| | Claude uvnitř | Ruční střih | Slabina |
|---|---|---|---|
| DaVinci Resolve Studio 21.2 | oficiální propojení od 21.1, Claude píše skripty | nejlepší. Má i přepis česky, mazání ticha a střih podle textu | návrh po částech nepřijmeš, appka je během práce agenta zamčená |
| Final Cut Pro 13 | oficiální propojení nemá | výborný | |
| Premiere | AI asistent v betě, připojení zvenku slíbené na začátek 2027 | výborný | předplatné, cloud |
| Palmier Pro | 53 nástrojů, nativní Mac, zdarma | základní | mění rovnou, schvalování v dokumentaci není |
| PilotCut | návrh a schválení | základní | vlastní blog přiznává, že si agent zvenku plán může schválit sám |

**V čem můžeme být jasně lepší**
- schvalování po jednotlivých změnách, které hlídá appka, ne slušnost agenta
- slova, pokusy a důvody přímo na timeline
- čeština v celém rozhraní, české vycpávky a zakoktání (samotný český přepis má i Resolve Studio)
- projekt, který jde z iPhonu na Mac a zpátky, bez serveru
- volba modelu, i takového, který běží přímo v Macu
- jednorázová koupě, bez účtu, bez serveru

**V čem budeme dlouho nebo navždy horší**
- hloubka barev, skládání efektů, zvukové studio, formáty kinokamer, zásuvné moduly, spolupráce
- jistota: Resolve má za sebou desítky let a tisíce lidí, co hlásí chyby
- rychlost: Palmier Pro má přes 14 tisíc hvězd na GitHubu a poslední verze vyšla 2026-12-22. Samotné "Claude ve střižně" za půl roku nebude nic zvláštního. Zbude to, jak dobře se s ním pracuje.

"Nejlepší střižna na Mac" jako celek není poctivý cíl. "Nejlepší střižna, kde práci předáš a nepřijdeš o kontrolu" ano.

## 7. Etapy

Jednotka je jedna pracovní session Claude, jaké děláme teď (blok). Odhad se opírá o jediné, co máme: dnešní Mac verze vznikla v 38 blocích a propojení s Claude v ní zabralo tři. Jenže tam se upravovala hotová appka. Ber to jako hrubé rozpětí, po etapě 0 a po 1a se přepočítá. **Nejužší místo nebude psaní kódu, ale tvoje zkoušení v ruce.**

| Etapa | Co v ní je | Co zkusíš ty | Bloků |
|---|---|---|---|
| **0. Claude stříhá, okno ještě není** | společný kód na nativním Macu a vrstva příkazů (tohle už smí začít), rozšíření společného modelu, návrhy a stupně důvěry, tři opravy jádra, přesné časy slov, předání do Resolve, kontrolní snímky | Claude sestříhá tvoji nahrávku, otevřeš ji v Resolve. Šetří ti to práci? | 10 až 14 |
| **1a. Přehrávač** | okno s obrazem a zvukem, čtečka na trim, jednoduché proxy | nic, měří stroj. **Zkouška 1: pokračovat, nebo couvnout** | 4 až 7 |
| **1b. Timeline** | stopy, myš, klávesy, všechny trimy, zpět | deset minut stříhat svoje záběry. **Zkouška 2: sedí to v ruce?** | 6 až 9 |
| **1c. Projekt a export** | otevření, ukládání, náhledy a vlny, hledání souborů, export | jedno video od začátku do konce rukama | 3 až 5 |
| **2. První použitelná verze** | přepis a pokusy v okně, procházení návrhu, kontrola, titulky, čištění hlasu, hudba, převod S-Log3. Projekt z iPhonu zatím souborem | práce A celá, se stopkami proti Resolve | 8 až 11 |
| **Rodina** (až po nové verzi iPhonu) | projekty a nastavení přes iCloud, zmenšené kopie, cesta tam a zpátky | začít na telefonu, dodělat na Macu, vrátit se | 4 až 6 |
| **3. Klientský film** | třídění záběrů, plné proxy, barvy s měřením, LUT, sladění záběrů | malá práce B celá | přepočítat |
| **4. Pohyb a efekty** | keyframy s křivkami, efekty a přechody z iPhonu, texty, masky, sledování | | přepočítat |
| **5. Zvuk** | míchání po stopách, sběrnice | | přepočítat |
| **6. Vydání** | první spuštění, nákup, web, víc jazyků | | přepočítat |

Do první použitelné verze to dělá 31 až 46 bloků. Rodina potřebuje k tomu práci mimo Mac: bezpečnější synchronizaci na iPhonu (2 až 3 bloky, co nejdřív) a totéž na Androidu. Bez vlastního odhadu zatím jsou: zkouška místního modelu (po první verzi), posílání po Wi-Fi, nastavení v souboru pro Android.

**Kontrola Applu nečeká na konec.** Hned po etapě 1 se pošle malý build s propojením na Claude do externího TestFlightu, kde ho Apple kontroluje. Kdyby jim místní server vadil, zjistíme to včas. Odesílá Krystof.

**Co může běžet zároveň.** Méně, než by se zdálo. Přehrávač, timeline a import sdílejí model, hodiny i trim, takže jdou za sebou. Vedle nich může běžet: přesnost slov, propojení s Claude, předání do Resolve, opravy jádra na `v1.5`. A dvě sessions naráz na jednom Macu kazí měření rychlosti, ta se dělá, když nic jiného neběží.

**Co může plán zabít**

| Riziko | Jak se pozná | Co pak |
|---|---|---|
| střihy podle textu ukusují slova | etapa 0: sto střihů z tvé skutečné nahrávky, pustíš si je (stačí na telefonu) a označíš špatné. Smí být nejvýš dva | jiný model na zarovnání, nebo stříhat jen v tichu mezi větami |
| Claude nešetří práci | etapa 0: kolik změn přijmeš z deseti, a jestli bys to sám neměl dřív | skončit, utratila se asi třetina práce, ne celá |
| přehrávač není pevný | zkouška 1: hodina přehrávání z disku, obraz i zvuk naráz, 44,1 i 48 kHz, dvojnásobná rychlost, pozpátku, odpojení sluchátek, Bluetooth, i na slabším MacBooku | vlastní přehrávač, nebo nižší cíl |
| trim nesedí v ruce | zkouška 2 | stát a ladit, dál se nejde |
| projekt se mezi zařízeními poškodí | společné zkušební projekty tam a zpátky, i se starší verzí appky | Mac pracuje s kopií "(Mac)", původní projekt zůstane |
| oprava jádra rozbije iPhone | kontrolní snímky a testy iPhonu | Mac dostane vlastní kopii té části |
| konkurence to udělá dřív | rozhodnutí 1, znovu po etapě 2 | zůstane to nástroj pro tebe |

## 8. Jak testovat bez tebe

- **Bez okna.** Celý projekt jde otevřít, upravit, vykreslit a vyexportovat z příkazové řádky. Každá chyba se dá zopakovat jako seznam příkazů.
- **Kontrolní snímky.** Pevná sada projektů, vykreslené snímky se porovnávají s uloženými. Běží při každém pushi, pro Mac i iPhone.
- **Náhodné příkazy.** Desítky tisíc náhodných úprav, návrhů a kroků zpět. Po každé musí timeline sedět, zámek držet a návrat vést přesně tam, kde se začalo. Pokusná verze běží za pár vteřin.
- **Zabíjení appky.** Appka se natvrdo ukončí uprostřed práce a projekt se musí otevřít. Totéž s odpojeným diskem a přejmenovanou složkou.
- **Myš.** Appka si posílá události myši a kláves sama sobě, uvnitř. Vyzkoušeno: padesát kroků tažení posunulo klip přesně, kam měl. Neřekne to, jestli je tažení příjemné.
- **Claude.** Pevná sada nahrávek se známými chybami. Po každé změně nástrojů se pustí znovu a počítá se, co našel, co pokazil a kolik volání potřeboval.
- **Rychlost** se měří jen na klidném Mac Studiu a na MacBooku. Na počítačích GitHubu to nic neříká.

| Co | Hranice | Dnes v pokusu |
|---|---|---|
| obraz při trimování a krokování, 4K | 120 ms, s proxy 50 | 110 až 117 ms, krok 2 až 11 ms |
| přehrávání připravené po úpravě, 1 000 klipů ve 3 stopách | 300 ms | 293 ms |
| tři obrazy 4K se zvukem a střihem každou vteřinu | nejvýš 1 vynechaný z 1 000 na klidném Macu | na klidném Macu neměřeno, pod zátěží viz kapitola 9 |
| zvuk pod plnou zátěží Macu | 0 výpadků | 0 |
| zoom timeline s 5 000 klipy | 60 snímků za vteřinu | 1 vynechaný z 600, s umělými náhledy a vlnami |
| střihy podle slov | 2 špatné ze 100, posouzeno uchem | začátky slov do jednoho snímku: 10 %, s jednoduchou opravou 50 % |

## 9. Co ukázaly pokusy

Všechno na Mac Studiu, na kterém zároveň pracovaly další sessions, často hodně. Kód a postup: [experiments/mac-native](../experiments/mac-native/README.md) (na zahození).

1. **Jádro na nativním Macu: jde.** Na první pokus 224 chyb, po zhruba hodině přeloženo. Změnilo se 168 řádků, pět souborů zůstalo stranou, přibylo asi 1 100 řádků náhražek. Titulky i text se kreslí správně, na šířku, s háčky, s barevným slovem. Porovnání s iPhonem na pixel neproběhlo.
2. **Sony C1946: jde.** 4K, 4:2:2, 10 bitů, čip v Macu ho dekóduje 169 snímků za vteřinu. Celé snímky jsou ale jen jednou za vteřinu, skok na náhodné místo trvá 90 ms. Na plynulé hledání budou potřeba proxy.
3. **Tři vrstvy 4K dnešním jádrem: jde.** 139 snímků za vteřinu, potřeba je 25. Přehrálo 245 snímků z 245.
4. **Úprava v dlouhém projektu: dnešní jádro ne, opravené ano.** 1 615 ms, s otevřenými soubory 293, vlastní čtečka kolem 110 (tabulka v kapitole 5).
5. **Celé vlastní přehrávání: jde, ale neobhájilo se.** Bez zvuku stihlo 500 z 500 snímků (první verze jich 139 nestihla). Se zvukem, minuta, tři stopy 4K, střih každou vteřinu: zvuk nevynechal nikdy, obraz při silně vytíženém Macu přeskočil 41 až 81 snímků z 1 500, při extrémním 109 až 360. Zůstal ale u svého zvuku. Zvuk byl předem v paměti, disk se nezkoušel. Klidný Mac se během noci nenašel.
6. **Timeline v Metalu: jde.** 0,04 až 0,09 ms práce na snímek, i pro 20 000 klipů. Běžné kreslení 10 ms.
7. **Claude přes MCP: jde, nástroje potřebují opravit.** Dva modely dostaly stejnou nahrávku a došly ke stejným šesti střihům, větší za 104 vteřin, menší za 22. Přijetí čtyř ze šesti, zamčené místo, zastaralá verze i krok zpět fungovaly. Test byl lehký (umělá nahrávka, jasné chyby). Co nefungovalo:
   - nejde vystřihnout ticho mezi dvěma slovy, která zůstávají, a kontrola ho přitom hlásí
   - přepis neukazuje čísla jednotlivých slov, Claude je počítal ručně
   - změny neuměly říct "patříme k sobě"
   - trim v návrhu se po cizí úpravě mohl trefit do jiného klipu (našel kritik)
   - po kroku zpět zůstal návrh označený jako přijatý
   - ani jeden model nepoznal, jak střih zní
8. **Přepis: slova ano, časy ne.** Umělý český hlas, 132 slov, 126 správně včetně "ehm" a zdvojených slov, 168krát rychleji než skutečný čas. Začátky slov o 134 ms vedle (medián), nejhůř 428 ms, hlavně po tichu. Jednoduché dohledání podle zvuku zvedlo přesnost do jednoho snímku z 10 na 50 %, a to si ještě část opravy spočítalo ze správných odpovědí. Konce slov se neměřily.

**Co pokusy neukázaly:** skutečnou řeč v místnosti (nahrávka i hlas byly umělé), místní model, cestu projektu tam a zpátky, změny rychlosti, externí disk, MacBook, hodinový projekt, míchání 25 a 30 snímků, HDR, otevření sestřihu v Resolve, pocit z trimování.

## 10. Kritika plánu

Než šel plán ven, dostali ho dva kritici, kteří ho předtím neviděli: střihač zvyklý na Resolve a inženýr, který by ho stavěl. Co změnili:

- **Střihač:** srovnání s Resolve a cena práce na první stránce, zkouška konkurence jako první krok, přijímání po skupinách, chybějící klávesy, jedno Cmd Z, česká klávesnice, S-Log3 a čištění hlasu už v první verzi, tabulka co se do Resolve nepřenese, etapa 0 s užitkem.
- **Inženýr:** přehrávání (systémové místo celého vlastního), vytažení kreslení z jádra, tvrdší zkoušky, pravidla pro návrhy, přesné časy a barvy v modelu, soubor projektu jako vlastní výstup, rozdělení etapy 1, časná kontrola Applu, vyšší odhad.
- **INBOX:** přijímat každou změnu ručně by z předání práce udělalo odklikávání. Odtud stupně důvěry (kapitola 3.4).

- **Druhý inženýr** (jen kapitola 4 a stupně důvěry, četl kód iPhonu i Androidu): první verze kapitoly 4 by ztrácela data. Přepsala se podle něj celá, stupeň "jasné rovnou" je opatrnější, rodina má vlastní etapu.

Kapitolu 4 v téhle podobě nikdo na zařízeních nezkoušel, je z čtení kódu.
