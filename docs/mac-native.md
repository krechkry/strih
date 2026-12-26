# Bombocut pro Mac

Nativní appka pro macOS. Žádná zvětšená verze pro iPad. Plán podle směru od Krystofa z 2026-12-23, nahrazuje starší návrh pro náročnější appku. Jak se to překládá a testuje, je v `Mac/README.md`.

## Co to je
- Střižna na jednoduché věci: titulky k videu, reelsko ze záběrů, vlog, podcast z víc kamer, klipy z rozhovoru. Nesoupeří s DaVinci.
- Silné stránky: titulky a hodně vlastních stylů, přepis, export titulků a textu, klipy z podcastu, a Claude, který obyčejné video sestříhá sám podle zadání.
- Klasická timeline, ale klidná. Kdo nikdy nestříhal, má mít za pár minut hotové video. Kdo stříhá v Resolve, najde svoje klávesy a věci tam, kde je čeká.
- Jednorázová koupě v App Storu, sandbox od začátku, žádný účet, žádný server. Originály se nikdy nepřepíšou.

## Cesta člověka
1. **Start.** Žádná registrace ani prohlídka. "Co dneska stříháme?" a šest začátků podle práce, nejčastější první: Titulky k videu, Reelsko ze záběrů, Vlog, Podcast, Klipy z rozhovoru, Prázdný projekt. Video jde pustit kamkoliv do okna, appka se zeptá "Co s nimi uděláme?" a nabídne jen to, co k puštěným souborům dává smysl (podcast s víc kamerami jen u víc souborů, titulky jen u jednoho videa).
2. **Další spuštění.** Stejné začátky malé nahoře, pod nimi projekty s velkými náhledy. Na kartě je vidět, že na projektu dělá Claude, nebo že chybí disk se záběry. Druhá záložka jsou styly titulků.
3. **Titulky k videu.** Tvar projektu podle videa, přepis se spustí sám. První přepis se zeptá na jedno stažení (650 MB), potom jde všechno bez internetu.
4. **Reelsko.** Záběry podle času natočení, na výšku. Appka se zeptá na délku (15 s, 30 s, 60 s, nechat celé) a záběry rovnoměrně zkrátí.
5. **Klipy z rozhovoru.** Přepis přes celé okno, věty se označují myší, u každého klipu jde doladit začátek a konec ve zvukové vlně. Z každého označení je vlastní projekt na výšku s titulky, rozhovor zůstane celý. Když je připojený Claude, umí místa navrhnout sám, i s důvodem.
6. **Podcast a Vlog.** Vlevo je návod po krocích, viz kapitola Podcast a Vlog.
7. **Střih.** Vlevo záběry, titulky, vzhled, zvuk. Uprostřed video. Vpravo nastavení toho, co je označené. Mezi obrazem a timeline lišta s ikonami z iPhonu.
8. **Export.** Skutečný náhled, tři volby podle účelu (Na sítě, Nejvyšší kvalita, Malý náhled) s odhadem velikosti, zvlášť "Titulky v obraze" a "Titulky jako soubor". Na konci AirDrop do iPhonu nebo Finder. Podrobně v části Export podle iPhonu.

## Jak se chová střih
- Nahoře jsou obrazové stopy, pod nimi zvukové, mezi nimi předěl. Uvnitř a pro Clauda jsou to V1, V2, V3 odspoda nahoru a A1, A2 odshora dolů, člověk vidí jen jména podle obsahu (část Jména a výšky stop). Titulky mají vlastní pás. Žádný klip není hlavní: na každé obrazové stopě vypadá stejně, chytá se stejně a má vpravo stejné nastavení. Zvuk záběru je součást záběru, hudba a další zvuky leží na A.
- Klip, fotka, text, GIF i samolepka smí na kteroukoliv obrazovou stopu a na libovolné místo. S Option vznikne kopie. Přetažení nad horní stopu založí novou, prázdná horní stopa zmizí. Klávesou (Option a šipka nahoru nebo dolů) jde klip na nejbližší volnou stopu. Esc při tažení vrátí věc tam, kde byla.
- Mezery jsou normální. Puštění na jiný klip přepíše, co je pod ním. Smazání nechá mezeru, Shift a Backspace ji zavře. Mezera se dá i označit a smazat.
- **Zavírat mezery** (vypnuté): přepínač pro toho, kdo chce, aby se zbytek posouval sám. Chová se stejně na všech stopách: tažení vkládá mezi klipy a mění jen stopy, kterých se týká, zkrácení, zrychlení a smazání posune zbytek.
- Když se čas zavře nebo otevře, jede stopa, na které se pracuje, a všechno nad ní. Titulky zůstanou na svých slovech. Zvuky jedou taky, hudba přes střih zůstane vcelku, a co by překáželo, přejde na volnou stopu a okno to řekne. Stopy pod ní jedou, jen když se na nich nic neroztrhne. Zamčená stopa se nehne nikdy.
- Video trvá, dokud je něco vidět nebo slyšet. Hudba položená rukou má celou délku, appka ji sama nezkrátí.
- Střih se dá označit kliknutím: čárka a tečka ho posunou o snímek, vpravo je jeho přechod, Delete přechod smaže.
- Cmd Z během výpočtu (třeba Pozpátku) výpočet zastaví.
- Zpomalení a zdvojení nejdřív zaplní mezeru za klipem. Zrychlení po sobě mezeru nechá.
- Označený úsek se maže ze všech stop i s hudbou, B bez výběru stříhá všechny stopy.
- Hlava stopy: skrýt, ztlumit, sólo, zamknout. Přepínače se ukážou po najetí myší, zapnutý zůstává vidět pořád. Zamčená věc se nedá chytit na timeline ani v obraze. Všechno jde vzít zpět.
- Na střihu jsou tři místa k chycení: konec levého, začátek pravého a uprostřed posun střihu beze změny délky. Při tažení ukazuje náhled dva snímky vedle sebe, nic jiného v okně se nehne.
- Přichytávání je zapnuté, klávesa N ho vypíná.
- Klávesy podle Resolve: mezerník, J K L, šipky (nahoru a dolů po střizích), I O, Cmd B rozdělit, Shift [ a Shift ] zkrátit k hlavě, čárka a tečka posun o snímek, F9 vložit, F10 přepsat, F12 nad, Shift Z celé video. K tomu Q a W zkrátit k hlavě. Každou klávesu jde změnit, viz Okno.
- Titulky: přepínač Opravit text (mění jen slova) a Stříhat podle textu (smazaná slova zmizí z videa). Styl platí pro celou stopu, i po rozdělení věty nebo po načtení SRT. Tažení v obraze hne označenou větou a nabídne použít na všechny.

## Jména a výšky stop (2026-12-24)
- **Jméno** je podle toho, čeho je na stopě nejvíc: Video, Ilustrační, Texty, GIFy, Fotky, Vrstvy úprav, Titulky, Komentář, Hudba, Zvuky. Dvě stejné mají číslo (Ilustrační, Ilustrační 2), počítá se od předělu a čísla se vyhýbají jménům zadaným ručně. V1 je vždycky Video, stopa bez ničeho je Prázdná. Jméno se přepočítá až po úpravě, během tažení stojí. Pravidlo: `Mac/Edit/Kinds.swift` (`sorts`, `trackName`), stejné pro barvy i Uklidit.
- **Vlastní jméno**: dvojklik na jméno nebo pravé tlačítko. Uložené v projektu (`TrackSwitches.names`, klíče "V2", "A1", "T1"), je to krok zpět, úklid ho odnese se stopou. Prázdné vrátí jméno podle obsahu.
- **Předěl** se chytá kdekoliv po celé šířce, dvojklik ho vrátí. Když se stopy na svou stranu nevejdou, posouvá se jen ta strana (kolečko nad ní, proužek vpravo ukazuje kde).
- **Výšky**: Shift a kolečko nad obrazem mění všechny obrazové stopy, nad zvukem všechny zvukové. Jedna stopa se táhne za okraj hlavičky dál od předělu, dvojklik na okraj ji vrátí. Nejmenší je 18 bodů, pořád jde vybrat, posunout i zkrátit. Počítá to `Mac/App/Lanes.swift` bez okna (testy `LanesTests`).
- **Samy od sebe** se stopy vejdou všechny: když je málo místa, nejdřív se ztenčí prázdné stopy a texty, pak ostatní, Video zůstává nejdéle čitelné (`Lanes.Side.high`). Stejný tvar platí i pro společnou výšku ze Shiftu a kolečka, takže nic neposkočí. Tažený předěl mění výšky plynule, po bodech.
- **Výška jedné stopy** jde s tím, co na ní je: když úklid nebo přesun klipů stopu přečísluje, výška jde s ní, když stopa zmizí, zmizí i výška. Krok zpět ji vrátí (`Lanes.follow`).
- **Co přibylo nebo přešlo na jinou stopu**, k tomu se strana posune, ať je to vidět. Než se klip pustí na novou obrazovou stopu, titulky jí uhnou.
- **Co se kam vejde** (`hasKeys` od 40 bodů, `hasJoins` od 44, `hasCurve` podle výšky obrázků): klíčové snímky, přechody a křivka jsou vidět jen tam, kde se nepřekryjí se jménem a mezi sebou.
- **Kolečko**: samotné posouvá stopy nahoru a dolů (a když je vidět všechno, tak v čase), Option přibližuje, Cmd posouvá v čase. Je to i v Nastavení, Klávesy, na konci seznamu.
- **Náhledy** jdou vypnout: klip je pak čistá barva podle druhu se jménem, vlna zůstává a obrázky se vůbec nečtou.
- **Klip bez zvuku** nemá zvukový pruh. Oddělený zvuk nenechá nic, klip ztlumený na nulu má malý přeškrtnutý reproduktor. Ztlumená stopa pruh má, jen bledý. Skryté, ztlumené a zamčené klipy zblednou, jejich jméno jde pořád přečíst.
- **Přepínače** jdou zapnout i na prázdné stopě a platí pro to, co na ni přijde. Sólo prázdné stopy ostatní neztlumí, dokud na ní nic není.
- **Nastavení timeline** je ikona úplně vlevo v liště (`Mac/App/TrackLook.swift`): náhledy, výška obrazu a zvuku, vrátit výšky, Uklidit. Nová volba je jeden řádek navíc. Totéž je v menu Zobrazení.

## Skupiny a vlastnosti (2026-12-24)
Skupina (v kódu a v souboru `ClipStack`, stejná jako na iPhonu) drží víc klipů a vrstev pohromadě jako jeden klip. Pravidla jsou v `Mac/Edit/Stacks.swift`, okno v `Mac/App/Stacking.swift`, kreslení v `Mac/App/StackBoxes.swift`.
- **Seskupit** (Cmd G): cokoliv vybraného, klipy, klip a text, nebo jen vrstvy. Klipy mezi vybranými jdou do skupiny taky. Když je mezi vybranými jedna skupina, ostatní do ní přibudou a její vzhled zůstane. Skupina ve skupině není, stejně jako na iPhonu.
- **Zavřená** je na timeline jeden blok, její vrstvy leží na svých stopách a patří k ní (klik na ně vybere celou). Táhne se, zkracuje, dělí, kopíruje a maže jako jeden klip. Zkrácení projde i přes celé klipy uvnitř, vrstvy se zkrátí se záběrem pod nimi.
- **Otevřít** dvojklikem, značkou v rohu nebo z pravého panelu, pak jdou klipy upravovat po jednom. Esc nebo značka ji zavře. Která je otevřená, si pamatuje okno (`ShotList.stacks`), krok zpět to není.
- **Pravý panel** nastavuje celou skupinu: transformace, ořez, AutoZoom, rychlost, barvy, filtr, efekty, maska, Chroma Key, Motion blur, hlasitost, náběh a doběh, klíčové snímky. Nahoře je seznam, co v ní je, křížek věc vyndá (z klipů jen krajní). Vybraná skupina je v `Session.picked` svým vlastním číslem, `inside` z něj udělá věci uvnitř, `folded` naopak. `looks` a `eachLook` s ní umí pracovat jako s klipem.
- **Co se do skupiny pustí** (`keepStacks` v `Stacks.swift`, volá se po každé úpravě, `HeldThings.open` říká, které skupiny jsou otevřené): do otevřené se přidá, zavřená se tam rozdělí a nová věc zůstane sama. Klip odtažený z otevřené skupiny od ostatních odejde.
- **Rychlost skupiny** se násobí s rychlostí klipů. Titulky, texty a hudba za ní zůstanou u svých záběrů, platí stejné pravidlo mezer jako u klipu. Texty a obrázky ve skupině se zkrátí nebo prodlouží s ní.
- Skupina s klipy drží na první stopě, soubor ji jinam uložit neumí. Skupina jen z vrstev může na kteroukoliv.
- **Vystřihnout pauzy** má volbu Sloučit do skupiny, kousky každého klipu pak zůstanou pohromadě (na iPhonu Sloučit do Stacku, taky zapnuté od začátku).
- **Kopírovat vlastnosti:** Cmd C vezme s klipem i jeho vlastnosti (Option Cmd C jen je). Option Cmd V otevře vpravo výběr, co vložit, a obraz to hned ukazuje. Enter vloží, Esc vrátí. Jde to z čehokoliv na cokoliv (klip, fotka, text, vrstva úprav, skupina, zvuk, i Audio FX) a na víc věcí najednou, každá vezme, co umí. Předem je zaškrtnuté to, co má zdroj jinak než nový klip. Pohyb jde i s keyframy, svým tempem od začátku, nebo přes celou délku. Pravidla: `Mac/App/Attributes.swift`, panel `PastePanel.swift`.
- **Cmd V** vloží i to, co je zkopírované v jiné appce: soubory z Finderu, obrázek, text. Platí, co se kopírovalo naposled.
- **Přesná délka:** dvojklik na okraj klipu, vrstvy, zvuku nebo titulku otevře políčko. `8,5` je nová délka, `+10` deset snímků navíc. V záložce Rychlost je Délka, podle které se dopočítá rychlost (do 100x).
- **Přichytávání** (`Mac/Edit/Catching.swift`) je podle `TimelineSnap` z iPhonu: okraje klipů táhnou z větší dálky a věc na nich leží přesně, i když střih padne mezi snímky. Playhead na prvním snímku za střihem znamená ten střih.
- **Přechody** mají stejná nastavení jako na iPhonu (`CutRows.swift`), nový začíná s tím, co bylo použité naposled.
- Claude: `stack`, `unstack`, `stack_look`, skupiny vidí v `look` jako g1, g2.

## Označený úsek In a Out (2026-12-24)
Jedno pravidlo pro celou appku i pro Clauda, napsané v `Mac/Edit/Scope.swift`: **co je vybrané, má přednost, potom označený úsek, jinak celé video.** Okno se ptá přes `Mac/App/Reach.swift` (`Session.part`, `aimed`, `coat`, `talkScope`).

- Že se pracuje jen s úsekem, říká vždycky tlačítko nebo hláška ("Vystřihnout pauzy v označeném úseku"), pravý panel (Označený úsek, délka, "Zrušit označení") a značka "Označeno 18,0 s" u přehrávače. Projekt si úsek pamatuje i po zavření.
- Když se v úseku něco vystřihne, zrychlí nebo přidá, úsek jde se záběry, které v něm byly. Stejně jdou i vrstvy úprav nad nimi, takže filtr nepřeteče za úsek (`Project.keepLooks`).
- I za starým Out (nebo O před starým In) začne nový úsek, starší značka zmizí.
- Co je vybrané, má přednost i před úsekem. Panel Efekty to v tu chvíli napíše. Hudba se do titulků nepočítá, i když je vybraná.
- **Titulky:** u vytvoření i nového vytvoření je volba Celé video, Označený úsek, Vybrané klipy. Předvybraná je podle pravidla, nedostupná je šedá a řekne proč. Nahradí se jen řádky v rozsahu, ostatní zůstanou do písmene. Řádek na okraji úseku jde celý tam, kde ho je víc, takže se věta nepůlí. Vybraný smí být i klip na vyšší stopě a zvuk na zvukové stopě. Poslouchá se jen potřebný kus.

| Věc | S označeným úsekem |
|---|---|
| Filtr, efekt, úpravy barev | vrstva úprav přesně přes úsek, žádný klip se nestříhá |
| Přechod | na všechny střihy uvnitř |
| Pauzy a ehm, Odstranit ticho, Vyčisti řeč, přidání záběrů přes řeč | jen uvnitř, pauza přes okraj jen po okraj |
| Stříhání podle textu, Nahradit | slova mimo úsek jsou bledá, Cmd A vybere jen úsek, Nahradit mění jen úsek. Slova označená rukou jdou smazat kdekoliv, vybrané má přednost |
| Uložit SRT nebo text, kopírovat text, smazat titulky | jen řádky úseku, čas v SRT od nuly |
| Auto mix | hlasitost jen klipů a zvuků, které v něm leží, zbytek zůstane. Vypnout ho vypne taky jen v úseku |
| Rychlost, ztlumení, vypnout a zapnout klip, zrcadlení, vrátit úpravy, úpravy na všechny | celé klipy, které v něm leží, appka to řekne |
| Vložit úpravy | vrstva úprav přes úsek |
| Text, GIF, vrstva úprav, hudba | začne na In a trvá do Out |
| Export | jen úsek, délka je na tlačítku i v závěru, jde to odškrtnout |
| Delete | vystřihne úsek, tlačítko se jmenuje Smazat úsek |
| Claude | úpravy beze jména klipu jen v úseku, řekne to; `"part":"all"` je pro celé video |

Pro celé video zůstává: tvar videa, pozadí, styl titulků, zapnout a vypnout titulky, nahrát SRT, rozdělit, vybrat všechno, Uklidit stopy, v průvodci Nechat jen řeč a Hudba a hlasitost. U pozadí, stylu, uklízení a průvodce to appka píše.

## Okno (2026-12-24)
Pravidlo pro celé okno: **vlevo vybíráš, vpravo nastavuješ, lišta je cesta ke všemu.** Každý nástroj má jedno místo. Lišta, menu i hledání otevřou vždycky to samé místo a to se na chvilku rozsvítí.

- **Pravý panel** (`Inspector.swift`, `LooksPanel`, `TextPanel`, `SoundPanel`, `CutPanel`, `WholePanel`, `EffectDials`, `Pages.swift`) je prázdný, dokud není nic vybrané. Šířku drží, ať obraz neskáče. Klip má záložky v barvách skupin z lišty: Transformace, Rychlost, Úpravy, Zvuk. Text má Text, Transformace, Úpravy. Záložka, ve které by nic nebylo, se neukáže, vybraná se pamatuje při přechodu na jiný klip a nástroj z lišty, menu nebo hledání otevře tu svoji. Tečka na záložce znamená, že je v ní něco změněné.
- **Vždycky vidět** je Transformace, Oříznout, Prolnutí, Rychlost, posuvníky barev a hlasitost. Všechno ostatní (Chroma Key, maska, Motion blur, filtr, efekty, AutoZoom, přechod, řeč, nástup a doznění, ticho, beaty) se ukáže, až když to člověk přidá. Klik v liště věc rovnou zapne s rozumnou hodnotou a otevře ji. Křížek ji odebere. Přidané zůstane vidět i na nule. Je-li vybráno víc klipů, ukazuje se, co má aspoň jeden, a posuvník mění jen ty, které to mají.
- **Prolnutí** (Composite) je jeden oddíl: režim a krytí. Má ho každý klip, text, obrázek i vrstva úprav (ta jen krytí). Klip na hlavní stopě se míchá s pozadím videa. Režim je nepovinné pole `Clip.blend`: bez něj se do souboru nic nepíše a starší projekt vypadá stejně, starší appka ho nechá být a neukáže ho. Na vyšší stopě drží režim vrstva (`Overlay.blend`), při přetažení se předá tam i zpátky (`LayerClip.swift`). Claude ho nastaví úpravou `composite` a přečte v `look`.
- **Pozadí a Auto mix** se nastavují v liště (Úpravy, Zvuk), v menu nebo přes hledání, vpravo se ukážou, teprve když si je člověk otevře, a křížek nebo Esc je zavře.
- **Přehrávač** (`PlayBar` v `EditorView.swift`): Play má pevné místo, výběr ani šířka okna s ním nehnou. Vlevo od něj orámovaný pár zpět a znovu, In a Out jsou závorky kolem kroků po snímku a svítí, když jsou nastavené. Značka "Označeno 6,0 s" má křížek na zrušení. V úzkém okně jsou objektivy a vodítka pod třemi tečkami.
- **Formát videa** je jen nahoře vedle jména projektu, modře a s popiskem Poměr stran. V liště není, v menu Rámeček a v hledání ano.
- **Přichytávání a Zavírat mezery** mají v liště jméno a vypínač, zapnuté svítí. Úplně vlevo před nimi je ikona nastavení timeline.
- **Víc vybraných věcí:** nahoře je, kolik a čeho (5 věcí: 4 klipy, 1 text), změna platí pro všechny. Kde se liší, je místo čísla "různé". Hlasitost v tu chvíli hýbe všemi o stejný kus, takže vyrovnaný zvuk zůstane vyrovnaný, a co je ztlumené na nulu, zůstane tiché. Napsané číslo platí pro všechny. U oddílu, který nemají všechny, je napsané na kolika klipech je.
- **Psaní do políček:** v rozepsaném čísle nebo textu patří Cmd A, Cmd Z a Shift Cmd Z políčku. Číslo platí po Enteru, Tabu i po kliknutí jinam, Esc ho vrátí. Políčko s textem ukazuje vždycky to, co je v obraze, i po kroku zpět (`Keys` v `Act.swift`).
- **Rychlost:** přepnutí z křivky na stálou nechá průměrnou rychlost. Když se zpomalený klip vrátí k původní rychlosti, vezme si zpátky místo, o které odsunul zbytek, i když se mezery nezavírají (`Speed.swift`). Zrychlený klip v tom případě nechá mezeru jako dřív.
- **Maska** řekne, když v obraze pod hlavou nikoho nenajde, a poradí Hlavní věc.
- **Malé okno:** Rozdělit a Rychlost zůstávají v liště vidět vždycky, Duplikovat, Vypnout a Slip jsou pak v Ostatní.

- **Lišta** (`Mac/App/Tools.swift`) má ikony, jména, barvy a pořadí z iPhonu (`ToolGroups.swift`). Střih je rozbalený, Text, GIFy a Titulky jsou tlačítka, Rámeček, Úpravy a Zvuk skupiny. Rozbalí se chvilku po najetí myší, nebo hned po kliknutí, dolů přes timeline, takže nezakryjí Play ani nastavení. Na konci zmrazit, pozpátku, Kopie nad klip (na iPhonu Kopírovat jako překrytí), vypnout a červené Smazat. Ukazuje jen to, co s označenou věcí opravdu něco udělá. V úzkém okně se skládá do skupin, nic nezmizí.
- Když je na klipu něco zapnuté, jeho ikona i skupina svítí limetkově. Co je vpravo vždycky a je to změněné, má tečku a šipku zpět na výchozí, co se přidává, má křížek.
- Nástroj, který mění obraz, přesune hlavu na věc, kterou mění. Jinak by člověk hýbal posuvníkem a nic neviděl.
- **Záložky vlevo** mají jména podle toho, co v nich je: Titulky, Efekty (filtry, efekty, přechody), Zvuk (hudba, zvuky, oblíbené, Auto mix).
- **Záběry** jdou seřadit podle času natočení, jména, délky a přidání, i obráceně, a filtrovat na videa, fotky, zvuk a to, co ve videu ještě není. Volba se pamatuje.
- **Menu nahoře** kopíruje skupiny lišty: Klip, Text a titulky, Rámeček, Úpravy, Zvuk. Aby se nepletlo, druhé menu zleva se česky jmenuje Upravit (jako ve Finderu). Pod nástroji jsou menší věci, na které v liště není místo (`Mac/App/Extras.swift`): hotové rychlosti, zrcadlit, formát videa, úpravy nebo přechod na všechny, vrátit na původní, uložit a nahrát SRT, ztlumit klip. Co zrovna nejde, je šedé. Přehrávání a krokování v menu není, má klávesy a je v hledání. Hledání v nabídce Nápověda najde nástroje česky i anglicky.
- **Najít funkci** (Shift a mezerník, `Finder.swift`, `Search.swift`): každý nástroj, posuvník, filtr, efekt, přechod a příkaz, česky, anglicky, bez háčků, i podle toho, jak se tomu říká jinde. Rozumí oběma jazykům bez ohledu na jazyk appky. Když přesně nic nesedí, odpustí překlep. Když něco použít nejde, řekne proč.
- **Klávesy** (`Keymap.swift`, `KeysPage.swift`): hotové sady Bombocut, DaVinci Resolve a Premiere Pro, každý příkaz jde přenastavit kliknutím a zmáčknutím. Načíst z DaVinci vezme vlastní sadu z Resolve na tomhle Macu nebo ze souboru, jen čte. Nejdřív ukáže, které příkazy dostanou jinou klávesu a kolik jich Bombocut nemá, a změní je až po potvrzení. Klávesa patří vždycky jen jednomu příkazu.
- **Klíčové snímky:** kosočtverec vedle Play a šipky na předchozí a další. Na označeném klipu jsou vidět i na timeline u spodního okraje, ten pod playheadem limetkově. Velikost, místo, natočení, barvy, krytí a ořez se mění v čase. Pohyb mezi nimi se nastaví vpravo. Snímky z iPhonu fungují stejně.
- **Slip** je režim myši na timeline: klávesa T, menu Klip nebo Slip v liště. Tažením uvnitř klipu se posouvá, co v něm hraje, klip zůstane na místě a stejně dlouhý. V přehrávači je vedle sebe první a poslední snímek, kolem klipu rámeček celého záběru, takže je vidět, kolik ho ještě zbývá. Platí i pro zvuk a pro víc klipů najednou. Že je zapnutý, říká limetkový proužek a značka nahoře na timeline. Končí ho Esc, znovu T, šipka (A) nebo klik na značku. Čárka a tečka posouvají po snímku.
- **Vrstva úprav** (Adjustment layer) je ve skupině Úpravy, když není nic označené. Barvy, filtry, efekty a krytí platí pro všechno, co leží pod ní.
- **GIFy a šipky** a **Moje věci** jsou stálé složky v záložce Média, viz část Média ve všech projektech. Tlačítko GIFy v liště vedle Textu otevře tu první. Barva GIFu se mění vpravo.
- Na timeline je text fialový, GIF modrý jako obrázky a vrstva úprav šedá s proužky, stejně jako na iPhonu.
- Když označená věc není zrovna v obraze, vpravo nahoře je "Teď není v obraze. Ukázat".
- **Zvětšit okno** (dvojklik nahoře, zelené tlačítko s Option, menu Okno) ho roztáhne přes celou volnou plochu a podruhé vrátí. Bere v potaz, co má člověk pro dvojklik nastavené v systému. V okně jiné velikosti se timeline zase vejde celá.
- Číslo verze a buildu je dole v Nastavení.

## Média ve všech projektech (2026-12-24)
Záložka se jmenuje Média. Nahoře jsou záběry projektu a jejich složky, pod čarou "Ve všech projektech" dvě stálé složky (`Mac/App/AtHand.swift`, pravidla `Mac/Edit/Always.swift`).
- **GIFy a šipky:** kreslené šipky, kroužky a podtržení, zelenej týpek a jeho tance. Dlaždice se hýbou po najetí myší. Dvojklik je dá do obrazu na playhead, přetažení na stopu, kam ukazuje ruka, nikdy ne na spodní video. Stejně se chovají vlastní GIFy a loga. Barva se mění vpravo.
- **Moje věci:** vlastní loga, GIFy, obrázky, zvuky i videa. Přidat jde přetažením z Finderu, přetažením záběru nebo složky z projektu a pravým tlačítkem na záběru. Appka si udělá vlastní kopii v Media, na stejném disku nezabere místo navíc. Z cizího disku se kopíruje doopravdy a nad 1 GB se appka zeptá. Stejná věc tam podruhé nejde.
- Smazání z Mých věcí se zeptá a krok zpět věc vrátí, stejně jako jméno nebo vybranou část. Soubor se smaže až při dalším spuštění appky, a jen když ho nezná žádný projekt ani jeho kroky zpět. Co se nedá přečíst, bere se, jako by ho znalo. Seznam je v `Support/things.json`, záznam z novější verze v něm zůstane.
- **Průhlednost:** obrázek, který má průhledná místa, se převede na video s průhledností (HEVC s alfou, soubor začíná `clear-`), v projektu i v Mých věcech. Leží vždycky nad videem, celý a v poloviční velikosti. Obrázek ve tvaru videa (rámeček) ho zakryje celé. Na konec videa a do prázdného projektu jde jako záběr, tvar videa ale neurčí. Náhled má šedé pozadí, aby bylo vidět bílé i černé logo. Stopa se podle obsahu jmenuje Loga, GIFy, nebo GIFy a loga.
- Stálé složky nejde smazat, přejmenovat ani přesunout, Roztřídit na ně nesahá a do počtu záběrů se nepočítají. Zavřené jsou, dokud je člověk neotevře, a appka si to pamatuje. Když jsou pod okrajem seznamu, drží se dole jako dvě tlačítka, na která jde i přetahovat. Pod záběry je tam tlačítko zpátky nahoru. V nízkém okně jsou z nich ikony vedle hledání.
- Hledání prochází i je, podle jména věci česky i anglicky, a snese jiný konec slova (šipky, kroužek). Filtr na fotky, video a zvuk platí i tady, "Nepoužité" je o projektu a stálou část schová.
- Označit jde najednou jen věci z jedné části: záběry projektu, Moje věci, nebo jeden GIF.
- Claude obě složky vidí v `library` a `organize`. GIF nebo vlastní věc (T1) dá přes obraz úpravou `gif`, video z Mých věcí `insert`, zvuk `music`.
- Seznam v panelu si řádky kolem toho, co je vidět, dělá sám (`ShelfView.Near`). Systémový líný seznam jen hádal, jak jsou dlouhé řádky, které ještě neudělal, a po skoku dolů ukazoval nahoře špatnou složku.

## Složky a roztřídění (2026-12-24)
- **Složky** (`Mac/App/Folders.swift`, pravidla `Mac/Edit/Shelf.swift`) jsou pod sebou, rozbalovací a i v sobě, v seznamu i v náhledech. Při posouvání zůstává nahoře jméno složky, ve které člověk zrovna je. S Option se otevře nebo zavře i všechno uvnitř.
- Přetáhnout jde jeden i víc označených záběrů, celá složka i soubory z Finderu rovnou do složky. Zavřená složka se nad ní za chvilku otevře, seznam se u kraje sám posouvá. Složka z Finderu si nechá svoje členění.
- Řazení platí uvnitř složek. Složky zvuků, které založilo Roztřídit, jdou podle jména, dokud si člověk nevybere jiné řazení. Filtr, "Nepoužité" a hledání otevřou složky, ve kterých něco našly, a počítají jen to nalezené.
- Klik na jméno složku označí a otevře, klik na šipku ji jen otevře a označené záběry nechá označené. S Cmd jde označit víc složek a přetáhnout je najednou. Enter přejmenuje, Backspace smaže složku a záběry z ní jdou o úroveň výš. Cmd+A platí tam, kde je něco označené: v panelu, nebo na timeline.
- Vyřazení záběru z projektu (Backspace na záběru) je krok zpět jako všechno ostatní. Záběr zůstane zapsaný ve stavu projektu (`Shelf.gone`), jen není vidět, soubor na disku zůstává.
- **Roztřídit** (`Mac/App/SortCard.swift`) otevře přehled: co kam půjde, proč, a jak se to přejmenuje. Zvuk jde rovnou pustit, u každé věci jde vybrat jinou složku, nechat staré jméno nebo ji vynechat. Projekt se změní až po potvrzení a je to jeden krok zpět. Jde třídit celý projekt, jen označené, nebo jen vnitřek jedné složky. Do složek, které si člověk naplnil sám nebo přinesl z Finderu, sahá jen po zaškrtnutí nahoře v přehledu.
- Krátké zvuky, u kterých appka nepozná, co to je, jdou do "Zvukové efekty / Bez jména". Mezi pojmenovanými by jen překážely.
- Podruhé to doplní jen nové věci. Čeho se dotkl člověk, to zůstane.
- **Claude** má nástroj `organize`: bez úprav vypíše složky a ke každé věci délku, co je slyšet, co se říká a co by udělalo tlačítko. S úpravami jich udělá hodně najednou, všechny, nebo žádnou. V panelu Claude je to jedna věc s tlačítkem Vrátit.

**Změřeno na nahrávkách, podle kterých se pravidla nepsala** (340 kusů: sbírka ESC-50, archiv zvuků BBC, volné balíčky filmových efektů, hudba z netlabelů, namluvené básničky a povídky v 5 jazycích, jména skrytá):

| Co | Kusů | Složka správně | Špatně | Nechá venku | Dostane jméno | Z toho sedí |
|---|---|---|---|---|---|---|
| Běžné zvuky (ESC-50) | 150 | 149 | 0 | 1 | 111 | 101 |
| Archiv BBC | 100 | 81 | 0 | 19 | 57 | 49 |
| Filmové efekty a ruchy | 44 | 33 | 0 | 11 | 17 | 8 |
| Hudba | 22 | 21 | 0 | 1 | | |
| Mluvené slovo | 24 | 24 | 0 | 0 | | |
| Celkem | 340 | 308 (91 %) | 0 | 32 | 185 | 158 (85 %) |

Zvukové efekty a jejich podsložka Atmosféry se počítají jako jedna složka, hranice mezi nimi není ostrá. Nejslabší jsou ruchy z ateliéru: šíp, meč a vrzání dřeva slyší systém jako dveře. Výstřel si plete s ohňostrojem a odpal rakety s bouřkou. Proto se před potvrzením dá každý zvuk pustit.

Rychlost na Mac Studiu: 216 zvuků poslechne za 11 vteřin, i když vedle běží příprava záběrů. Posouvání panelu s 273 záběry: snímek je hotový za 4 ms, z 800 snímků žádný nepřekročil 16,7 ms (`glide` ve zkušebním skriptu, zrychlený překlad). Když na pozadí běží příprava záběrů, trvá déle 13 snímků z 1800.

## Zvuk (2026-12-24)
Možnosti, rozsahy a výchozí hodnoty jsou z iPhonu (`v1.5` a `v1.6`), místo v okně je podle pravidla "vlevo vybíráš, vpravo nastavuješ".

- **Nahrát hlas** (skupina Zvuk, klávesa R, `Mac/App/Voice.swift`, `Mac/Core/VoiceInput.swift`): vpravo výběr mikrofonu, ukazatel hlasitosti, červené tlačítko, odpočet 3, 2, 1 a ztlumení videa. Nahrává se od playheadu, nebo přes označený úsek od In do Out. Na timeline roste červený pruh tam, kde nahrávka bude, přes obraz je odpočet a REC. Skončí to mezerníkem, Esc, R nebo na konci videa a nahrávka zůstane (Hlas 1). Pak jde pustit, nahrát znovu na stejném místě (nová tu starou nahradí), nebo zahodit, krok zpět ji vrátí. Ostatní klávesy při nahrávání čekají.
- Mikrofon poslouchá, jen když je Nahrát hlas otevřené a vidět, vypne ho i Export a zavření okna. Bluetooth sluchátka se sama nevyberou, když je tu jiný mikrofon. Bez povolení, bez mikrofonu nebo když mikrofon neodpovídá, okno řekne proč a co s tím. Z karty s víc vstupy se bere ten, do kterého se mluví. Video se při nahrávání samo ztlumí, když nejsou sluchátka.
- Jméno souboru začíná `voiceover-` jako na iPhonu, podle toho Auto mix ví, že je to hlas.
- **BPM** (skupina Zvuk, `Mac/App/Beats.swift`, `Mac/Edit/SongTempo.swift`): mřížka dob a taktů přes celou timeline, takty mají značku na pravítku, zdálky zůstanou jen ty silnější. Tempo se vezme z hudby, napíše, nebo vyťuká. **Beaty** na vybrané hudbě dělají značky 1/1 až 1/16 jen na ní. Střihy, texty a zvuky se chytají na mřížku projektu, a když je vypnutá, na značky hudby. První doba taktu je podle jemnějšího poslechu záběrů (`Footage.song`), když už proběhl.
- **Audio FX** (`Mac/App/AudioFXPanel.swift`): šestnáct efektů a Autotune jako dlaždice, kategorie, Oblíbené a pořadí. Klik efekt zapne a hned ho přehraje, další klik ho vypne. Když na dlaždici myš chvilku počká, zahraje čtyři vteřiny s tím efektem, aniž by se projekt změnil. Autotune už není v Řeči.
- **Knihovna zvuků** (`Mac/App/Library.swift`): dlaždice kategorií, v nich zvuky podle druhu v pořadí kurátora, srdíčko jako filtr, hledání, autor a licence. Co z knihovny zmizelo, je v Oblíbených šedě.
- **Řeč:** Odstranit šum, Vylepšit hlas (jedno stažení, asi 585 MB) a hlas z prostorové nahrávky. **Hlasitost** do +32 dB. **Zvuk na stopě** jde zrychlit, zpomalit a pustit pozpátku. **Odstranit ticho** má Auto a měkké střihy.
- **Auto mix:** dlaždice, kam video půjde, s hlasitostí v LUFS. "Co Auto mix slyšel" ukáže druh každého zvuku, špatný jde opravit. Vypnutí vrátí hlasitosti, jaké byly před prvním vyrovnáním.
- **Claude:** úpravy `tempo`, `beats` a `audio_fx`. Nahrávat hlas neumí a mikrofon mu okno nepustí.
- Procházka appky (`SelfDrive`) nikdy neotevře skutečný mikrofon a nic nehraje nahlas. Místo mikrofonu píská na každé celé vteřině timeline (`VoiceMadeUp`, `BOMBOCUT_VOICE`), takže je vidět, jestli nahrávka sedí.

## Claude v okně
- Dokud není připojený, tlačítko v okně není, jen klidný řádek na startu a v nastavení. Panel říká pravdu o tom, co z Macu odchází.
- Panel ukazuje, co dělá a co udělal. Poslední věc jde vrátit, u starších "Vrátit až sem", a "Zpět na moji verzi" zahodí všechno, co udělal od poslední úpravy člověka. Schvalovat nic netřeba, návrhy jsou jen možnost.
- "Zastavit" mu projekt zavře: nevidí do něj a nic v něm nezmění.
- Nástroje dostanou, co je označené a kde stojí hlava, aby fungovalo "do tohohle stylu".
- Program, který Claude spouští, je appka sama (`Bombocut mcp`): stejný sandbox, stejné projekty, žádný port ani server. Připojení je v Nastavení, popis v `Mac/README.md`.
- Claude zná všechny záběry projektu, na timeline i jen v seznamu, bez povolování složky: slova, ticho, zvuky, klidné a dobré úseky, čas natočení, LOG, tempo hudby. Platí to i pro projekty ze starší appky.
- Povolit složku je potřeba, jen když má Claude vzít záběry, které v projektu nejsou. Když o ni požádá, okno ukáže otázku s tlačítky Ne a Pustit. Rozhodnout může jen člověk, po "Ne" se Claude na tu složku hodinu znovu neptá.

## Příprava záběrů na pozadí
- Rozbor začne hned, jak je záběr v okně. Nad záběry je řádek "Poslouchám záběry, 4 z 44" a potom "Prohlížím záběry". Když člověk stříhá nebo přehrává, rozbor zpomalí.
- Nejdřív přijde zvuk a slova u všech záběrů, teprve potom obraz. Hodina mluvení je přepsaná asi za minutu, obraz stejné hodiny trvá na pozadí skoro půl hodiny (Mac Studio, i s druhým dlouhým záběrem vedle). Claude může stříhat hned, jak má slova.
- Než je obraz změřený, podívá se appka na obličeje jen v kousku, který se zrovna použil. Mluvící tak zůstane v obraze a jmenovka mu neleží přes tvář. Co obraz opravdu potřebuje (noční záběry, klidné úseky), počká a řekne to.
- Co je hotové, zůstává uložené, u dlouhého obrazu po pěti minutách. Po zavření projektu i appky se pokračuje příště tam, kde se přestalo.
- Okno a Claude jsou dva programy. Záběr si vždycky vezme jen jeden z nich, druhý na výsledek počká.
- Nástroj odpoví nejpozději do 45 vteřin, protože appka Claude déle nečeká. Když rozbor hotový není, řekne, jak je daleko, a příště pokračuje.
- Když není stažený model na přepis, nástroj řekne, že slova chybí a kde se v okně stáhne. Obraz a zvuky zná i bez něj. Jakmile se model stáhne, slova se doplní sama.

## Záběry mimo appku
- Projekt může na záběry jen odkazovat: když je tam propojil Claude ze složky, nebo když jsou z jiného disku. Právo je číst má appka od člověka, uložené po složkách nebo po souborech, a po každém startu ho musí znovu otevřít. Dělá to `Grants` v okně (`Mac/App/Grants.swift`), dřív než se otevře první projekt.
- Jestli jde soubor číst, se pozná jen tak, že se opravdu otevře (`Mac/Edit/Reading.swift`). Důvody jsou čtyři: chybí povolení, disk není připojený, soubor tam není, soubor nejde přehrát.
- Nečitelný záběr nic neshodí. Zbytek hraje, místo něj je černá se jménem a důvodem, na timeline má klip oranžový okraj a nahoře v okně je proužek s jedním tlačítkem. Export se zastaví a řekne, co chybí. Claude to samé dostane slovy.
- Jakmile záběr zase jde číst (disk je zpátky, složka je povolená, soubor se vrátil), obraz, náhledy i zvuk se doplní samy.

## Přehled záběrů (storyboard)
- Claude se podívá na jeden záběr, na celý projekt nebo na složku najednou. Appka vybere snímky tam, kde se obraz mění, a ke každému dá čas, co se právě říká, a výrazný zvuk. Potom jde přiblížit úsek po půl vteřině.
- K tomu dá měřitelné znaky: smích, zvýšený hlas, zrychlení, dlouhá pauza. Náladu nehádá.
- Snímky zůstávají uložené, podruhé je přehled hned. Dlouhý materiál přijde po částech, aby se odpověď vešla do appky Claude.
- Soubor > Uložit přehled záběrů pro AI udělá PDF pro model, který s appkou propojený není.
- Stejná věta řečená víckrát: nástroj `takes` dá všechny pokusy k sobě, i nedokončené, a řekne, čím se liší. Vybírá člověk nebo Claude.

## Kdo mluví
- Appka rozliší hlasy v záběru: hlas 1, hlas 2. Lidi nezná, porovnává jen zvuk hlasu. Stejný hlas má v celém projektu stejné číslo, i na jiném záběru, z jiného dne nebo z jiného mikrofonu.
- Potřebuje jedno stažení, 22 MB. Appka se zeptá nad přepisem rozhovoru ("Mluví tu víc lidí?"), Teď ne si pamatuje a později je to v Nastavení, Obecné, Kdo mluví. Bez stažení a bez internetu funguje všechno ostatní jako dřív. Po stažení se hlasy doplní i ke starším záběrům, slova se znovu nepřepisují.
- V přepisu (Stříhat podle textu a výběr klipů z rozhovoru) stojí u každé změny hlasu, kdo mluví. Kliknutím na hlas ho člověk pojmenuje, třeba Host. Titulky se nemění a barvy podle mluvčích nejsou.
- Claude dostane hlasy v přehledu záběrů, v přepisu i v PDF pro jinou AI. Nástroj `voices` řekne, kdo jak dlouho mluví, a umí hlasy pojmenovat. Jméno od člověka Claude nepřepíše. "Nech jen odpovědi, otázky vystřihni" udělá tak, že vystřihne slova hlasu, který se ptá.
- Když si appka není jistá, napíše otazník (Hlas 1?). Když slyší dva naráz, napíše oba (Hlas 1 + Hlas 2).
- Otisk hlasu (256 čísel) zůstává jen v téhle appce na tomhle Macu, v `Footage/voices`. Nikam se neposílá, ani Claudovi.

Změřeno 2026-12-24 přes celou cestu appky, tedy i s jejím přepisem. Slovo je špatně, když ho appka s jistotou dala jinému hlasu, než kdo ho řekl:

| Nahrávky | Slov | Špatně | Nejistých | Správný počet hlasů |
|---|---|---|---|---|
| čeština, 1 hlas (10) | 4 406 | 0 % | 0 % | 10 z 10 |
| čeština, 2 hlasy, otázky a odpovědi (18) | 11 503 | 0,1 % | 0,2 % | 17 z 18 |
| čeština, 2 hlasy, záběr do minuty (14) | 1 304 | 0,3 % | 0,4 % | 13 z 14 |
| čeština, 2 hlasy, skáčou si do řeči (4) | 2 552 | 1,3 % | 0,4 % | 4 ze 4 |
| čeština, 3 až 5 hlasů (9) | 9 538 | 0,3 % | 0,7 % | 6 z 9 |
| angličtina, 1 hlas (5) | 1 968 | 0 % | 0,1 % | 5 z 5 |
| angličtina, 2 hlasy (5) | 1 994 | 0,4 % | 0,7 % | 5 z 5 |
| angličtina, porada 4 lidí (6) | 19 727 | 1,1 % | 4,2 % | 4 z 6 |
| angličtina, porada 4 lidí, mikrofon daleko na stole (2) | 10 044 | 1,7 % | 3,1 % | 1 ze 2 |

- Když je počet hlasů špatně, je to skoro vždycky jeden malý hlas navíc na pár vteřin.
- **Dva naráz pozná slabě:** řekne to jen u 20 až 27 % slov, přes která mluví někdo další. Ostatní taková slova dá jednomu z těch dvou.
- Hodina zvuku trvá asi 19 vteřin (M2 Ultra) a do 500 MB paměti i s přepisem, dlouhý zvuk jde po deseti minutách. Každých deset minut se čte zvlášť, aby se časy hlasů ani po hodinách nerozešly se slovy.
- Stejný hlas jinde: podobnost otisků stejného člověka v jiný den nebo na jiném mikrofonu je 0,74 a víc, u různých lidí nejvýš 0,60 (asi 5 000 dvojic). Hranice je 0,65, nespletla se ani jednou. Neplatí to pro hlasy, které v záběru mluví jen pár vteřin.
- Nahrávky: čeština z VoxPopuli (Evropský parlament, CC0, 14 lidí, rozhovory z nich složené), angličtina z AMI Meeting Corpus (CC BY 4.0, skutečné porady). V gitu nejsou. Skutečný český rozhovor s kamerou změřený není.

Modely: pyannote speaker-diarization-community-1 (kdo kdy mluví), WeSpeaker voxceleb-resnet34-LM (jak hlas zní) a parametry PLDA z VUT v Brně (BUT Speech@FIT), všechno CC BY 4.0, převedené pro Core ML ve Fluid Inference (`FluidInference/speaker-diarization-coreml`, pevná verze, kontrola otiskem). Stahují se bez přihlášení a smí být v placené appce. Uvedení autorů je v appce v O aplikaci Bombocut (i přes Nastavení, Autoři a licence) a v `TRADEMARK.md`.

## Podcast a Vlog (2026-12-24)
Krystof: "přidej podcast, nejenom klipy z podcastu, ale aby si v tom člověk mohl sestříhat celý podcast. A potom vlog."

**Návod po krocích** (`Mac/App/Guide.swift`). Oba druhy projektu mají vlevo jako první záložku kroky jdoucí po sobě. Nic se nestane samo: každý krok řekne, co by udělal a kolik se tím zkrátí, počká na kliknutí a jde vrátit. Hotový krok má fajfku. Kdo kroky nechce, stříhá na timeline jako jinde.

**Podcast**
1. *Kamery a zvuk.* Appka srovná kamery a mikrofony podle zvuku a u každého souboru napíše, co to je a jak je srovnaný. Co srovnat nejde, řekne a nabídne: srovnat ručně (tahem proti zvuku ostatních, s poslechem obou), nebo nepoužít. Kameru i zvuk jde přidat později.
2. *Stříhej čtením.* Smazaná věta zmizí ze všech kamer a mikrofonů naráz. Kdo mluví, píše se do textu podle mikrofonů. Stejně se maže i označený úsek, čas se po něm vždycky zavře.
3. *Vyčisti řeč.* Pauzy, váhání, opakované pokusy, každé zvlášť zaškrtnout.
4. *Střídej kamery.* Podle toho, kdo mluví, ve třech rychlostech, se začátkem v celku. Kamery jde přepnout i rukou, klikem na malý obraz nebo klávesou s číslem.
5. *Srovnej hlasitost*, cíl Podcast. 6. *Kapitoly.* 7. *Krátké klipy z dílu* vedou do Klipů z rozhovoru bez dalšího vkládání.

Jak to leží na timeline: kamera 1 je na V1 celá a pořád zapnutá, vyšší kamery nad ní v kusech, zapnutá je vždycky nejvýš jedna. Zvuk jde vždycky z A stop, kamery jsou ztlumené. Když není mikrofon, hraje zvuk té kamery, která slyší nejlíp. Který soubor kam v čase patří, si projekt pamatuje v nepovinném poli `rig` (posun a rychlost hodin), a každá úprava podle něj soubory drží u sebe. iPhone pole neukazuje, ale neztratí.

*Srovnání* (`Aligning.swift`, `RigAlign.swift`). Zvuk se čte v původní rychlosti a zmenšuje vlastním filtrem. Čtečka od Applu se při převodu rychlosti na dlouhých `.mov` a WAV rozchází až o 0,4 s za tři hodiny. Nejdřív se najde hrubý posun podle obálky hlasitosti, potom přesný na mnoha místech přímo ze zvukové vlny, a z nich přímka: posun a rozdíl hodin. Soubor, který se neshodne na dost místech, se nesrovná.

*Přepínání* (`Switching.swift`). Mluví ten, jehož mikrofon je proti jeho vlastnímu normálu nejhlasitější (přeslech z druhého mikrofonu se odečte). S jedním zvukem rozhodují hlasy z kapitoly Kdo mluví. Kde si hlasem není jistá, kamera zůstane, jak byla. Která kamera je čí, pozná appka podle jména souboru a podle pohybu úst na tvářích, a dá to na výběr. Krátké "jo" nepřepne, střih padne do nádechu, a když je do 0,4 s vedle už střih, padne přímo do něj, dlouhý monolog občas ukáže celek nebo posluchače, a kde kamera neběžela, nikdy není černo.

**Vlog**
1. *Co říkáš.* Záběry se seřadí podle času natočení a na timeline půjde jen řeč do kamery. 2. *Vyčisti řeč.* 3. *Záběry přes řeč.* Appka nabídne záběry bez řeči k větám, u kterých byly natočené, po jednom nebo všechny. Na který u té řeči není místo, ten čeká a krok to řekne. Zvuk řeči hraje dál, záběr položený přes ni rukou se ztlumí. 4. *Hudba a hlasitost*, hudba se pod řečí ztiší. 5. *Titulky.*
Pravidla výběru jsou ve `Vlog.swift`: záběr trvá 2 až 5 s, začíná s větou, první věta zůstává na tváři a mezi dvěma ilustracemi je tvář zase vidět.

*Čištění* (`Cleaning.swift`) bere jako pauzu jen ticho v řeči. Záběr, ve kterém nikdo nemluví, nechá být, a mluvený klip přidaný později nabídne nejdřív dopsat do textu. Po střihu nikdy nezůstane kousek kratší než 0,6 s. Délka pauzy je jedna pro kroky, titulky i Clauda v okně.

**Claude** má na totéž příkazy `line_up`, `cameras`, `clean`, `vlog`, `over`, `mix` a `parts` a v popisu nástrojů krátká pravidla řemesla. Projekt založí `start` jako jindy, podcast nebo vlog z něj udělá první z těch příkazů.

**Změřeno** (umělé hlasy, šum, různé začátky a hodiny rozjeté o 21 až 80 miliontin): podcast 3 h, tři kamery a dva mikrofony, srovnání 30 s, chyba na začátku i na konci do 1 ms. Skutečné nahrávky schůzek (39 a 34 min, mikrofon na hlavě proti mikrofonu na stole): 2,5 ms na začátku i na konci, což je cesta zvuku ke stolu. Dvě různé schůzky srovnat odmítne. Přepnutí kamer na třech hodinách (501 záběrů) 0,07 s, jeden střih přes všechny kamery 0,03 s, paměť do 620 MB, na disku žádná kopie navíc. Export celých tří hodin v 720p trval 9 minut a 202 MB paměti, v hotovém videu sedí oba mikrofony na 0,2 ms na začátku, uprostřed i na konci a obraz do jednoho snímku.

**Nevyzkoušené:** skutečný podcast z několika kamer, poznání čí je která kamera podle skutečných tváří, dva mikrofony ve skutečné místnosti se silným přeslechem, hlasy podle modelu v podcastu s jedním zvukem, plynulé přehrávání tříhodinového dílu.

## Titulky ve dvou jazycích, texty a vlastní GIFy (2026-12-25)
Vzor je iPhone 1.5.2 a 1.6, stejné volby, rozsahy i výsledek v exportu.

- **Překlad** (`Mac/App/Translate.swift`, `Mac/Edit/Translating.swift`): tlačítko Přeložit nad řádky. Překládá se na Macu stejným motorem jako na iPhonu, po celých větách, a překlad leží na stejných řádcích. Jazyk se jednou stáhne (asi 37 MB, po kliknutí na tlačítko s velikostí), potom to jde bez internetu. Oba jazyky naráz (vlastní stopa o řádek výš) nebo místo původních. Když jazyk v nabídce není nebo ho člověk nechce stahovat, umí to překladač v systému. Jména z políčka "Jména, která má znát" zůstanou, jak jsou.
- **Víc stop titulků** (`CaptionTracks.swift`): jméno stopy nad řádky je nabídka se všemi stopami, novou stopou ze zvuku nebo ze souboru SRT a smazáním. Nová stopa dostane jiný styl než ta první a stojí o řádek výš. SRT jde nahrát místo titulků, k nim, nebo na vlastní stopu. Uložené SRT má při víc stopách v názvu jazyk.
- **Nic nevynechat** (`TwoListens.swift`): titulky pro označený úsek se poslouchají dvakrát z různých míst se 4 a 9 vteřinami kolem a co jedno vynechá, doplní druhé. U celého videa se místa, kde nebylo slyšet nic, poslechnou znovu. Změřeno na umělé řeči, kde se střídá čeština a angličtina (30 náhodných úseků): dřív chybělo 38 slov z 562, teď žádné, a celé video získalo zpátky obě vynechané anglické věty. Na skutečné nahrávce lidí to změřené není.
- **Jeden titulek znovu:** pravé tlačítko, Poslechnout znovu.
- **Styl titulků** má všechno co iPhone: dvě písma, barevná slova, řečená slova různými barvami, posuvný rámeček, linky, VHS, velká a malá slova (kliknutím na slovo pod vybraným řádkem), přirozené konce řádků, obrys jen ven, směr stínu, za postavou. Pohyb je nakreslený v dlaždicích a po kliknutí ho video jednou přehraje.
- **Text:** Moje vzhledy jsou stejný seznam jako na iPhonu (`TextPresetStore`), jeden vzhled jde dát na všechny texty.
- **Příchod a odchod** (`Moves.swift`): text, klip, fotka, GIF, vrstva i vrstva úprav (ta jen prolnutím), s délkou. V menu Úpravy je Začátek z černé a Konec do černé.
- **GIFy:** nad nimi jsou Oblíbené, Vše, Na ukázání a Bombo, srdíčko je na dlaždici. Srdíčka u písem a Moje barvy (srdíčko u každé barvy) jsou stejné seznamy jako na iPhonu.
- **Vlastní GIF** (`GifCard.swift`, `Mac/Edit/OwnGif.swift`): z videa v počítači, ze záběru (pravé tlačítko), z klipu (menu Text a titulky) nebo z obrázků, které se střídají. Zůstane člověk, hlavní věc, nebo celý obraz, nejvýš 5 vteřin. Uloží se do Mých věcí a na přání rovnou do videa.
- **Claude:** úpravy `translate`, `delete_captions`, `in_out` a `gif` s `src`. Jazyk na překlad stahuje jen člověk.

## Jmenovky
- **V okně** (`NamePart.swift`): tlačítko Jmenovka vedle Textu dá na playhead jméno a pod něj, kdo to je. Píše se vpravo, Enter jde na druhé políčko, prázdné druhé políčko řádek odebere. Vzhled, barva, výška i písmo platí pro všechny jmenovky naráz, strana jen pro tuhle.
- Jméno a pod ním titul, společný nástup i odchod. Tři vzhledy: čistý, s podkladem, barevný. Vzhled platí pro celý projekt najednou.
- Místo si appka vybere sama a pro všechny jmenovky stejné: ne přes titulky, ne přes obličej, na výšku ne pod tlačítka Reels, TikToku a Shorts. Kam je dá člověk nebo Claude ručně, tam zůstanou.
- Jméno se nikdy nehádá podle tváře. Bere se z řeči ("jmenuju se..."), ze zadání nebo z cedulky v obraze. Jinak se Claude zeptá.
- Appka řekne, kde je kdo poprvé dobře vidět a mluví, kde nejspíš zazní jméno a co je v obraze napsané. Že je to na dvou záběrech stejný člověk, neříká: nástroje od Applu se v tom pletly moc často (čísla jsou v `docs/decisions.md`).

## Jak je to postavené
- `Mac/App` je okno (SwiftUI panely, AppKit timeline a náhled). Všechno ostatní je společné jádro `BomboCore`: modely, vykreslování, import, přepis, export z iPhonu a vrstva příkazů `Mac/Edit`. Okno nemění projekt bokem, každá změna jde přes ni a má krok zpět.
- Hraje systémový přehrávač. Zkracování a krokování kreslí vlastní čtečka snímků stejným kreslením jako přehrávač a export (`FrameRequest` ve `FrameCompositor`). Soubory zůstávají mezi úpravami otevřené (`OpenFiles` v `CompositionBuilder`).
- **Náhled, který se hýbe, je lehčí** (Mac 2.0 17). Motion blur, Dlouhou závěrku, plynulé zpomalení a přechod Smooth dělá v exportu a v pauze engine od Applu (`SmoothFrames`). Ten potřebuje asi 30 ms na snímek bez ohledu na velikost obrazu a na každou novou velikost až 1,4 s rozjezdu, takže přehrávat s ním nejde. Při přehrávání, scrubování, zkracování a tažení posuvníku proto pohyb najde a rozmaže `Bombocut/Engine/QuickMotion.swift` na grafice za 2 až 3 ms. Jakmile obraz 0,15 s stojí, překreslí se přesně. Export k němu nemá přístup. Na macOS 15 engine Applu není, export tam snímky jen prolíná a náhled ukazuje totéž, bez `QuickMotion`. `Stage` hlásí, že se hraje (`told`) nebo hýbe (`stir`), stejně jako iPhone, takže lehčí režim mají i Lens Blur a Helios. Masky lidí a předmětu se na Macu při přehrávání drží jeden nebo dva snímky, když je hledání nestíhá (`HeavyFX.playingMask`).
- Měření přehrávání: `TEST_RUNNER_BOMBOCUT_PLAY=plain,blur,shutter` a test `PlaybackBench` (skutečný přehrávač, počítá viděné snímky), v okně `plays 5` a `scrubs 60` ve skriptu. Export dvou verzí snímek po snímku: `ExportFramesBench`.
- Import ze stejného disku je klon (nezabere místo). Z jiného disku se nekopíruje, projekt si soubor pamatuje a řekne, když disk chybí.

## Rukou na timeline (2026-12-24)
- **Přechod** je fialový pruh přes střih, široký přesně podle délky, se jménem, když se vejde. Za kraj se natahuje, u myši běží délka a v přehrávači je živý obraz. Za prostředek se posouvá střih. Klik ho označí, Delete smaže. Když záběru za střihem dojde materiál, tažení se zastaví a řekne, kterému záběru.
- **Střih bez přechodu** po kliknutí ukáže čáru a u ní tlačítko "+ Přechod". Dá ten naposledy použitý, šipka vedle otevře všechny. Mezi krátkými klipy je tlačítko jen plus, aby šlo na klipy kliknout, a tažením přes něj se dál posouvá střih. Pravé tlačítko na střihu nebo blízko něj nabízí totéž, u hotového přechodu druh, délku, na všechny střihy a smazat.
- **Klíčové snímky** jsou kosočtverce u spodního okraje. Pod myší se zvětší, klik je označí a přesune na ně hlavu, Shift přidá další, tažení je posune společně s přichytáváním a s časem u myši. Delete smaže. Na všech klipech je ukáže menu Zobrazení, Keyframy na všech klipech.
- **Rychlostní křivka** je nakreslená přes obraz klipu ve skutečném čase, s čarou normální rychlosti a slovy, kde je zrychleno a kde zpomaleno. Na označeném klipu jdou její body tahat: nahoru a dolů rychlost, do stran místo, se Shiftem jemně. Dvojklik na čáru bod přidá, dvojklik na bod ho smaže, obojí je i pod pravým tlačítkem. Na krátkém klipu se body ukážou až po přiblížení, aby nepřekážely, když ho člověk bere. Když se táhne vpravo, mění se na timeline naživo.
- Kód: výpočty bez okna jsou v `Mac/App/Trims.swift` (testy `TrimsTests`, náhodné úpravy v `TracksTests`), kreslení v `Joins.swift`, `KeyMoves.swift`, `Bend.swift` a `Slip.swift`, myš v `TimelineView.swift`.

## Uklidit a Části videa (2026-12-24)
- **Uklidit stopy** (menu Úpravy, Najít funkci, Claude `tidy`) roztřídí všechno na stopy podle druhu: Titulky, Texty a GIFy, Ilustrační, Video, pod tím Komentář, Hudba, Zvuky. V čase se nehne nic. Co se překrývá, zůstane nad sebou tak, jak bylo, i za cenu stopy navíc. Je to jeden krok zpět a podruhé už neudělá nic.
- Ruční jméno stopy jde s většinou jejích věcí (`tidied()`), ztracené jméno je v `Tidied.unnamed` a v hlášce. Hláška volá stopy tak, jak se jmenují v hlavičkách (`Tidied.seen`). Výška jedné stopy jde při úklidu s věcmi, které na ní jsou (`Lanes.follow`).
- Druh věci určuje `Mac/Edit/Kinds.swift`. U zvuku platí to, co o něm appka ví (hudba z knihovny, mikrofon z podcastu), jinak co v něm slyší a kolik je v něm slov.
- **Části videa** jsou proužek hned pod časem, jen když video nějaké má. Kliknutí na část skočí, dvojklik ji přejmenuje, hranice mezi dvěma se táhne myší a přichytává se na střihy, zbytek je pod pravým tlačítkem. Novou část udělá menu Úpravy, Části videa od playheadu.
- Hranice části se hne jen tehdy, když se hnul záběr za ní. Pravidlo je v `PartsHold.swift`: nejdřív klip, kterým část začíná, potom nejbližší klip za ním, který zůstal na místě, a bez klipů na V1 to, co leží výš nebo hraje. Který ze dvou prohozených klipů držela ruka, říká `Project.hand`.
- Návrh částí stojí na přepisu: kde se mluví a kde se dlouho nemluví. Než appka záběry poslechne, řekne to. Když to není jasné, nenavrhne nic.
- **Kapitoly pro YouTube** jdou z menu do schránky, nebo je Claude uloží vedle videa.
- Části jsou v projektu nepovinné pole `parts`. iPhone je neukazuje, ale neztratí.
- Kód: `Tidy.swift` a `PartsHold.swift` jsou výpočty bez okna (testy `TidyTests`, `VideoPartsTests`), `TidyPictureTests` kreslí náhodné projekty před úklidem a po něm a porovná každý snímek a to, co hraje. Proužek je `Mac/App/PartsStrip.swift`.

## Stopy pod kapotou (2026-12-24)
Krystof: žádný hlavní klip a věci nad ním. Všechny klipy jsou stejné, liší se jen typem média.

1. **Soubor zůstává.** V1 jsou dál `clips`, vyšší stopy `overlays`, aby se projekt otevřel na iPhonu i ze staré appky. Vrstva má dvě nepovinná pole: `clip` (celý klip, kterým je, se vším, co vrstva sama neumí) a `lane` (číslo stopy). Starší appka ukáže vrstvu jako dřív. Když vrstvu někdo na iPhonu změní, platí jeho změna a ze zapsaného klipu se vezme jen zbytek. Přepínače stop jsou v nepovinném `tracks`.
2. **Kreslení.** Klip na vyšší stopě kreslí a ozvučuje stejný kód jako klip na V1, jen na průhledném pozadí, i s přechody. Vrstvy z iPhonu bez pole `clip` se kreslí přesně jako dosud.
3. **Jedna sada pravidel pro všechny stopy** (`Mac/App/Tracks.swift`): položit, přepsat, vložit, vzít pryč, zkrátit, posunout střih, rozdělit. Kam se posune zbytek, rozhoduje jediná funkce `along`. Co dělá ruka a klávesy, je v `Mac/App/Hands.swift`.
4. **Lupa v přehrávači** přiblíží jen pohled, video a export ne.
5. **Co nejde:** efekty celé skupiny (Stack) s klipem na vyšší stopu neodejdou, appka to řekne jednou větou. Chtělo by to skupiny, které drží klipy z libovolné stopy (nápad pro 1.6 na všech platformách).

## Víc timelin v jednom projektu (2026-12-24)
Krystof: "určitě chci mít možnost mít víc timelines v jednom projektu, primárně tedy na to, abych mohl mít víc variant Aspect ratios, např když chci exportovat shorts z delšího střihu."

**V okně** (`Mac/App/TimelineTabs.swift`, `Mac/App/Timelines.swift`)
- Každá timeline je nahoře vlastní slot, i když je jen jedna, a za posledním je plus. Samostatné tlačítko Poměr stran od buildu 6 není. Otevřený slot je modrý, má jméno a pod ním, v čem se exportuje: "1080p 16:9 25 fps". Ostatní mají stejný tvar, jsou klidnější a mají jen jméno.
- **Šipka ve slotu** timeline otevře a ukáže její menu: poměr stran, rozlišení, snímky za sekundu, Přejmenovat, Duplikovat, Kopie v jiném poměru stran, Smazat. Stejné menu otevře i nástroj Poměr stran v horním menu a v Najít funkci.
- **Rozlišení a snímky má každá timeline svoje** (`Project.videoSize`, nepovinné pole, mobil ho ponechá). Dokud je nikdo nevybere, rozhodují záběry a slot ukazuje, co z exportu opravdu vyjde: `ExportJob.size` je jeden výpočet pro slot, menu i export. Bez volby je to Full HD, a kdo naposled exportoval v Nejvyšší kvalitě, má velikost podle záběrů. Vybraná velikost platí pro Na sítě i Nejvyšší kvalitu, Malý náhled zůstává 720p. Malý náhled a Vlastní nastavení platí jen pro jeden export, okno exportu na nich příště nezačíná.
- Záběry v 50 a 60 fps dávají bez volby video v 25 a 30 fps, jako dřív (jsou na zpomalení). Kdo chce 50 nebo 60, vybere je v menu.
- **Plus** nabídne kopii téhle timeline v poměru stran, na který člověk klikne, a prázdnou timeline. Když je označený úsek In a Out, nabízí se napřed ten, takže short jsou dvě kliknutí. Nová je na konci řady a hned se otevře.
- Klik přepne, dvojklik přejmenuje, tažení změní pořadí, pravé tlačítko má Přejmenovat, Duplikovat, Kopie v jiném poměru stran, Smazat. Totéž je v menu Rámeček a v Najít funkci.
- Jméno je podle tvaru (Na šířku, Na výšku, Čtverec) a mění se s ním, úsek na výšku je Short. Jméno napsané rukou zůstane.
- Když se sloty nevejdou, zúží se: nejdřív zmizí obrázek tvaru, pak snímky za sekundu (celé je to v bublině a v menu), zkrátí se jména a zbytek je pod číslem (+3). Otevřený je vidět vždycky. Všechny mají stálou šířku, takže při přepnutí nic neujede pod myší.
- **Každá timeline má svoje:** tvar, střih, titulky, stopy, části, tempo, In a Out, výšky stop, přiblížení, kde stojí hlava, co je vybrané, a vlastní Zpět. **Společné:** Média, složky, Moje věci a jméno projektu.
- Co začalo na jedné timeline (titulky, pozpátku, srovnání hlasitosti), doběhne na ní, i když je člověk mezitím na jiné. Okno řekne, kde je hotovo.

**Kopie v jiném poměru stran** (`Mac/Edit/Refit.swift`). Všechno má nová čísla (id), takže změna v jedné se do druhé nedostane.
- Hlavní obraz vyplní nový tvar a drží na obličeji: podle toho, co už appka o záběru ví, jinak se podívá na pár snímků. Kdo sedí v klidu, zůstane na všech střizích na stejném místě. Kde nikdo není, zůstane střed. Zvětšený nebo posunutý klip nechá uprostřed to, co tam bylo, pohyb mezi klíčovými snímky zůstane pohybem.
- Malý obraz v rohu zůstane malý a v rohu. Texty zůstanou v obraze, v nouzi se zmenší. Jmenovky mají vlastní pravidlo (viz Jmenovky).
- Dlouhé řádky titulků se na výšku rozstříhají na krátké a stojí nad tlačítky Reels.
- Úsek vezme jen to, co v něm je, ze všech stop, i ze zamčených. Z podcastu udělá jednu řadu klipů (kamera, která byla vidět).

**Zpět** (`ProjectDoc`). Krok zpět bere poslední věc udělanou na otevřené timeline. Co patří všem (složky, jméno projektu, smazaná timeline, jejich pořadí a jména), jde vzít zpět odkudkoliv. Že timeline vznikla, jde vzít zpět jen na ní samotné, aby z jiné nezmizela i s prací. Smazaná timeline se vrátí i se svými kroky zpět. Návrat k verzi vrátí všechny timeliny najednou jedním krokem.

**Export.** Tahle timeline, nebo všechny: jedna po druhé, každá do svého souboru "Projekt Jméno timeline.mp4" ve svém tvaru, s titulky a SRT podle volby. Když jedna udělat nejde, ostatní doběhnou a okno řekne proč. Prázdná se přeskočí. Označený úsek platí jen pro jednu.

**Claude.** Nástroj `timelines` je vypíše, založí (`part` z úseku, `copy`, `empty`), přejmenuje a smaže. Ostatní nástroje mají `timeline`, a když ho Claude nenapíše, zůstává na té, na které dělal naposled, poprvé na té, kterou má člověk otevřenou. Každá odpověď říká, na které timeline to je, a klip z jiné timeline odmítne s jejím jménem. Okno člověku nepřepne, jen přibude záložka. Zámky a návrhy patří té timeline, na které vznikly. V příkazech `--timeline Short` a `timelines PROJEKT`. Rozlišení a snímky nastaví úprava `size` (`{"do":"size","to":"1080p","fps":25}`), jeho export `full` a snímky za sekundu se jimi řídí.

**Soubor a mobil** (`Bombocut/Model/Timelines.swift`, společné s iPhonem)
- **Hlavní pro mobil je první v řadě.** Ta leží v souboru přesně tam, kde projekt ležel vždycky, ostatní jsou v nepovinném poli `timelines`. Když si člověk dá na první místo jinou, okno mu to řekne.
- iPhone a Android ukážou a upraví jen ji. Ostatní neznají, ale neztratí, a záběry použité jen v nich nesmažou, zálohují je a posílají do iCloudu (`Project.mediaFiles` je bere ze všech). Vyzkoušené ukládáním iPhonu z doby, kdy to pole ještě neznal (`ProjectStore`, `ProjectCoder`, spuštěné na Macu), a testem v kódu Androidu z `v1.6`: projekt otevřený, upravený a uložený má ostatní timeliny do písmene stejné, na iPhonu i zkopírovaný projekt, a Mac ho zase otevře i s nimi. Celá appka iPhonu v simulátoru vyzkoušená není.
- Kdyby nějaká appka to pole ztratila, Mac si timeliny nechá.
- V okně je otevřená timeline vždycky nahoře v `ProjectDoc.project` (`look(at:)`), všechno ostatní tedy pracuje s jedinou, jako dřív. `Project.alone` je jen ona sama: to se hraje, kreslí a exportuje.

**Rychlost.** Každá úprava ukládá celý projekt. `DocStore` si proto pamatuje, co naposled četl nebo zapsal, a znovu to nečte. 400 klipů a 5 000 slov: dřív 272 ms, teď 103 ms, s pěti takovými timelinami 285 ms.

**Nevyzkoušené:** skutečná myš na záložkách, skutečný dlouhý rozhovor s obličejem na šířku, podcast z víc kamer jako short, iCloud mezi Macem a iPhonem. První hledání obličejů po instalaci trvá systému i několik vteřin, pak je hned.

## Export podle iPhonu (2026-12-25)

- **HDR** je zaškrtávátko pod třemi volbami, pamatuje si ho, jako iPhone. Dělá 10bitové HEVC v HLG. Když je ve videu filtr nebo LUT, řekne, že může srazit nejjasnější světla. Claudovi stačí `"hdr":true`.
- **Vlastní nastavení** má stejné rozsahy jako iPhone: velikost od 144p, vlastní šířka a výška do 8192, snímky 1 až 240, datový tok 0,1 až 200 Mb. Nad 4096 bodů je to vždycky HEVC.
- **Poškozené soubory** se hledají před exportem (`DamagedMedia`). Okno vypíše, co bude chybět, a tlačítko se změní na Přesto exportovat. Soubor useknutý v půlce hraje dál posledním celým obrázkem, střih se neposune. Když export spadne nebo se zasekne na souboru rozbitém uprostřed, appka ho najde a jmenuje. Claude musí říct `"anyway":true`.
- **Náhled** se na poškozeném souboru už nezastaví (`Mac/App/Damage.swift`): nové soubory si appka prohlédne na pozadí, vadný vynechá a jednou to řekne.
- Po exportu okno napíše i to, že se některý zvuk nepodařilo vyčistit.

**První snímek HDR záběru** (`Bombocut/Engine/FirstFrame.swift`). Mac (macOS 27) nechá při převodu barev první snímek každé stopy tak, jak je v souboru, a taky první snímek po záběru jiné velikosti nebo barev. Klip z iPhonu tak začínal jedním jasným zábleskem a pozastavený obraz, plakáty projektů i snímky pro Clauda byly světlejší. Opačně by v HDR exportu blikl obyčejný klip. `FirstFrames` ty snímky převede stejně jako systém ostatní, na bit přesně. Jestli to systém dělá, si appka jednou za spuštění sama vyzkouší, iPhone (iOS 27.2) převádí všechny. Obrázky z `AVAssetImageGenerator` se berou přes `BuiltComposition.stills`, tam je první každý snímek. ProRes v Apple Logu bere Mac v plné přesnosti, dřív jen v 8 bitech.

## Soubor s projektem, domů a nastavení (2026-12-25)

- **Soubor .bbc** (`Mac/App/ProjectFiles.swift`) je stejný jako na iPhonu a Androidu: střih se všemi záběry, písmy a LUT. Uložit jde z menu Soubor i z karty projektu, otevřít z menu, tlačítkem nad projekty, puštěním do okna nebo dvojklikem ve Finderu. Propojený záběr se do souboru zabalí celý. Projekt, který už v appce je, se otevře jako kopie. Během exportu se nic neotevře (kreslení čte vždy jeden projekt). Co zrovna nejde přečíst, by v souboru chybělo, proto se appka před uložením zeptá. Záběr ze souboru nahradí i odkaz na odpojený disk, a když se soubor otevřít nepodaří, odkaz zůstane.
- **Z Fotek** (`Mac/App/FromPhotos.swift`): výběr je systémový, appka dostane jen to, co člověk vybere, a nepotřebuje svolení ke knihovně. Kopíruje se originál, z iCloudu se nejdřív stáhne. Rovnou z Fotek jde táhnout jen na celé okno, do panelu a na timeline zatím ne.
- **Kam s hotovým videem:** složka se zkouší před exportem. Když do ní na konci uložit nejde (disk zmizel nebo je plný), video skončí ve Filmech a karta to řekne.
- Z lehkého souboru (jen pro stejné Apple ID) Mac videa z Fotek nevezme a řekne, ať se projekt pošle celý.
- **Projekty** jde seřadit podle změny, stáří, jména nebo velikosti záběrů. Cmd a Shift s klikem vybírá víc projektů: uložit, duplikovat, smazat.
- **Nastavení:** délka nového přechodu, fotky a textu, výška hlasu a křivka u nových klipů, Napsat nám a Soukromí. **Úložiště** ukáže, kolik co zabírá, a smaže to, co si appka umí udělat znovu (lehké kopie, vyrobené zvuky, náhledy, stažené modely). Záběry projektů tam smazat nejdou, mizí se svým projektem.

## Společné jádro s iPhonem (2026-12-25)

- V `mac-native` je celá `v1.5` (1.5.2) i `v1.6`. Projekty z buildu 5 se otevřou beze ztráty a obraz z exportu je stejný. Zvuk se liší jen tam, kde to na iPhonu byla chyba: hlasitost klipu se ke konci nesvezla k hlasitosti dalšího.
- `LayerClip` (klip na vyšší stopě) nese i `log`, efekty zvuku a Autotune. Nové pole klipu, které zná i vrstva na iPhonu, se musí dopsat do `Overlay.shown`, `asClip` a `made`, jinak se cestou ztratí.
- Který zvuk hraje, říká `SpeechCleanup.sound(p.soundSource(...))`, u klipů na vyšších stopách `upperSounds`. `RigSound` nechává mikrofony s efekty běžné cestě.
- Testy iPhonu běží na Macu, dokud nepotřebují jeho editor: ty jsou uvnitř souboru v `#if os(iOS)`.

## Zaseknutý export (2026-12-24)

Hardwarový kodér od Applu (`VTEncoderXPCService`) občas přestane odpovídat. Poznali jsme to třikrát za den u různých procesů, příčina v projektu nebyla. Hlídač to viděl za 45 s, ale rušení exportu pak na kodér čekalo 11 minut a drželo zámek pro všechny ostatní exporty.

- `Exporter` nečeká na kodér napřímo. Spuštění, snímky i dokončení souboru jdou stranou a čekání na ně umí kdykoliv skončit (`step`). `cancel()` jen řekne konec a vrátí se, čtečky a zapisovač pustí vlastní fronta (`close`). Po zrušení se na ně počká nejvýš 2 s, aby běžné zrušení uklidilo hned.
- Hlídač běží od startu do hotového souboru. Při dokončování sleduje, jestli soubor roste.
- `Delivery.film` je jeden export pro okno i pro Clauda: po prvním zaseknutí to zkusí znovu, po druhém vrátí větu pro člověka. Zrušení úlohy ho zastaví hned.
- `Drawing.alone` píše do zámku, kdo exportuje a jaké video. Ostatní to přečtou a ukážou, na co čekají. Claudovi to přijde s odpovědí, jak je daleko.
- Dočasný soubor se jmenuje `Bombocut_čas_proces_pořadí.mp4`. Úklid nechá soubory, které někdo píše.
- Testy: `Tests/ExportStuckTests.swift` (společné s iPhonem) a `Mac/Tests/StuckExportTests.swift`. Kodér, který se zasekne na zvoleném místě, napodobuje `HangingEncoder` přes háček `Exporter.encoding`. V okně totéž umí `encoder hangs 2` a `busy JMÉNO` ve skriptu.

**Nevyzkoušené:** skutečně zaseknutý kodér. Není jisté, že mu druhý pokus ve stejné appce pomůže. Když ne, člověk to ví do dvou minut a okno dál funguje.

## Pořadí
1. [x] Návrh celé cesty, dva kritici
2. [x] Kostra appky: start, projekty, import, ukládání, menu, světlý a tmavý vzhled, čeština a angličtina
3. [x] Přehrávač a timeline
4. [x] Titulky, přepis, styly
5. [x] Hudba, čištění hlasu, barvy, efekty, přechody, export
6. [x] Claude v okně
7. [x] Zkušební appka (podepsaná jen pro tenhle Mac, v prodeji ani v TestFlightu nic není)

## Co vypadlo proti prvnímu plánu
Soupeření s Resolve a Premiere, předávání do Resolve jako hlavní cesta, desítky stop, scopes, mixážní pult, schvalování každé úpravy od Clauda, třídění stovek záběrů. Nic z toho se teď nestaví.

## Co chybí a ví se o tom
Zkušební doba a koupě v Mac verzi, iCloud mezi iPhonem a Macem v okně, dva výřezy pro dva mluvčí, posun zvuku proti obrazu na střihu (J a L střih). Záběry ze složky, které Claude ve videu nepoužil, se v okně neukážou, přidají se tlačítkem Přidat. Dva lidi naráz pozná appka jen někdy, viz Kdo mluví. Z iPhonu v okně zatím není: závěrečná karta a průvodce Bombo. (Robo hudba a Magic Mask jsou vypnuté i na iPhonu.) Klíčové snímky se na timeline ještě netahají myší. Zkratky z Premiere se nenačtou ze souboru, je jen hotová sada. Prázdné místo na timeline je v projektu vypnutý klip bez souboru: dokud nejde projekt do iPhonu, nevadí to, před iCloudem se to musí naučit i iPhone.

## Obraz podle iPhonu (2026-12-25)
Vzor je 1.5.2 a 1.6, nastavení mají stejné rozsahy a výchozí hodnoty. Co se dělá myší v obraze, je v `Mac/App/PictureHand.swift`: každý nástroj má svou "ruku" (co se chytá, co se kreslí, jaký kurzor) a přehrávač jí jen předá myš. Kde záběr v obraze leží, i s klíčovými snímky, zoomem, stabilizací a trackingem, počítá `Mac/Edit/Sight.swift`, pro okno i pro Clauda.

- **Tracking** (Rámeček, `Following.swift`): klik na věc nebo rámeček kolem ní, appka ji najde, rámeček jde doladit, Enter spustí. Klip drží věc uprostřed nebo na místě. Text, GIF, obrázek, menší klip a oblast vrstvy úprav se drží místa ve videu pod sebou, i když to video leží na vyšší stopě (iPhone zná jen hlavní stopu, proto malá úprava v `Pin.swift`). U klipu, který leží nad jiným, se dá přepnout, jestli sledovat jeho obraz, nebo video pod ním. Kde se věc ztratí, tam playhead počká a po opravě se pokračuje. Esc nechá směr, který už doběhl. Když se přilepená věc prodlouží, zbytek se dosleduje sám na pozadí.
- **Oblast** (u vrstvy úprav, `AreaPart.swift`): obdélník, elipsa, lidé, hlavní objekt. Nakreslená se posouvá, zvětšuje a otáčí v obraze a umí klíčové snímky i Tracking.
- **Oříznout křivkou**: tah nakreslí tvar najednou, klikáním vzniká bod po bodu, klik na první ho uzavře. Pak se bod táhne, klik na čáru přidá, dvojklik smaže, uvnitř se posouvá celý.
- **AutoZoom**: začátek i konec se nastaví rámečkem v obraze. **Natočení ve 3D** a **Roztažení a bod otáčení** jsou pod Transformací zavřené, dokud je někdo nepotřebuje.
- **Barvy** (`ColorsPanel.swift`): k posuvníkům přibyly Textura, Aberace, u záře, halace a zrna jejich velikost a práh, Křivky, Barva po barvě a Uložit jako filtr.
- **Efekty**: každý má všechna nastavení z iPhonu, ve stejném pořadí, se stejnými názvy, rozsahy a výchozími hodnotami. Seznam je na jednom místě v `EffectDials.swift` a hlídá ho `EffectSettingsTests` (nové nastavení ve sdíleném modelu bez řádku na Macu test shodí). Po přidání efektu se jeho nastavení vpravo hned otevře. Dvojklik na posuvník vrátí jeho výchozí hodnotu, šipka celý efekt. Víc efektů na jedné věci má Pořadí, tam se dá uložit celá sada. Fungují i na textech a GIFech, nabízí se jen ty, které na vybrané věci něco dělají. Cenzura umí nakreslenou oblast, která sleduje, co je pod ní.
- **Porovnání s iPhonem** (25. 12. 2026): 16 efektů, 18 filtrů a 19 posuvníků barev vykreslených kódem 1.5.2 v simulátoru a kódem Macu vyšlo stejně. Zopakovat jde testem `EffectShotsTests` (`EFFECT_SHOTS` složka, `EFFECT_MEDIA` video).
- **Oblíbené a kategorie** (`Shelf.swift`): řádek nad filtry, efekty i přechody. Srdíčko je na dlaždici po najetí myší. Vlastní kategorie filtrů se zakládají pravým tlačítkem na filtru.
- **LOG** (`LogQuestion.swift`): u Apple Log a S-Log3 se appka při přidání jednou zeptá na všechny záběry najednou. Odpověď si drží záběr, takže platí pro každý klip z něj. Změní se v Nastavení. Barvy pak počítají přímo s LOG daty.
- **Stabilizace** (Úpravy, `Steady.swift`): první klik rovnou začne měřit na pozadí a jde dál pracovat. Šest režimů, Síla, Hladkost, Největší zoom, stálý nebo plynulý zoom, oprava vlnění. Posuvníky už nic znovu neměří. U záběrů ze Sony se dá vybrat, jestli jet podle obrazu, nebo podle gyra kamery: část Stabilizace podle gyra.
- **Vodítka** (vedle přiblížení obrazu, `Guides.swift`): třetiny, zlatý řez, středy, bezpečné okraje a rámeček jiného tvaru videa. Do exportu nejdou.
- **Uložit výřez** (Maska): člověk jako video s průhledností nebo černobílá maska pro jinou appku.
- **Claude**: `track`, `stick`, `area`, `crop`, `steady` (`Mac/Edit/FollowCommands.swift`), místa v obraze říká v částech obrazu videa, takže se nejdřív podívá na snímek.

## Stabilizace podle gyra (2026-12-25)
Kamery Sony si do souboru píšou, jak se hýbaly. Appka to přečte a v panelu Stabilizace přibude řádek **Podle čeho: Automaticky, Gyro, Obraz**. Klip bez gyra (iPhone, jiné kamery, hotové video) ho nemá. Čtečka a výpočet: [Mac/Gyro/README.md](../Mac/Gyro/README.md).

**Co která volba dělá**
- **Automaticky** (výchozí): jede podle obrazu. Na snímcích, kde se obraz ztratil (švih, silné rozmazání, zakrytý objektiv), vezme pohyb z gyra. Když se obraz neztratil, vyjde přesně totéž co Obraz.
- **Gyro**: jen natočení kamery. O chůzi neví, takže blízké věci se dál hýbou.
- **Obraz**: jako dřív.

**Štítek Gyro a jedna věta proč**
| Štítek | Kdy |
|---|---|
| Doporučeno | před měřením: kamera zapsala všechno, co se hýbalo. Po měření: obraz se někde ztratil a gyro tam pomohlo |
| Není potřeba | obraz se změřil dobře celý, nebo kamera stála |
| Nejde | objektiv nebo čip stabilizoval a pohyb v souboru chybí, gyro na obraz nesedí, nebo se nepoznalo ohnisko |

**Jak to počítá** (`Bombocut/Engine/Gyro/`, stejný kód pro iPhone i Mac)
- Obraz se měří vždycky, na pozadí. Podle něj appka najde nulu gyra a u ručního objektivu ohnisko. Přepnutí na druhou volbu obraz znovu neměří, u Gyra se jen za chvilku přečtou zápisky kamery.
- **Pojistka:** když rychlé chvění z gyra nesedí s obrazem (zbude ho přes 60 %, nebo se rozejdou na víc než třetině snímků), Automaticky gyro nepoužije a štítek řekne Nejde. Na 75 dobrých klipech zbude nejvíc 45 %, na 13 s mlčícím objektivem většinou přes 80 %. Chytí to i záběry, které v zápisech vypadají v pořádku.
- Gyro se převede na stejný záznam, jaký dělá měření obrazu (`StabMotion`). Režimy, Síla, Hladkost, Největší zoom, stálý i plynulý zoom a kreslení jsou proto jeden kód, náhled i export jsou stejné.
- Jak se obraz pohnul během čtení řádků, ví gyro přesně. Je to v nepovinném poli `StabMotion.within`.
- **Ohnisko:** objektiv, který ho nezapíše, má políčko v milimetrech. Prázdné = pozná se z obrazu (59 klipů s 9 mm: vyšlo 7,9 až 10,1, u 43 do 5 %). Napsané číslo si appka pamatuje a použije u dalšího klipu, když se od obrazu neliší o víc než 15 %.
- **Na objekt** jde vždycky podle obrazu, celá Skupina taky. Panel to řekne. Jednotlivý klip ve skupině gyro mít může.
- **Pozpátku** hraje kopii bez gyra, čte se proto originál a pohyb se obrátí. Lehká kopie pro přehrávání se na měření nepoužívá nikdy.
- **Dlouhé záběry:** čtou se jen zápisky těch vteřin, které klip hraje, a zvuku se čtečka nedotkne. Část s gyrem u 15 s klipu ze 30minutového záběru trvá 0,1 s a vezme 7 MB, celých 30 minut 11 s a 335 MB (Mac Studio, 60 snímků za sekundu). Čtečka v buildu 7 brala 9,6 GB.
- **Chybí originál** (odpojený disk): co je změřené, hraje a exportuje se dál. Změřit znovu nebo přepnout na Gyro nejde a appka řekne proč.

**Co je v projektu a co udělá iPhone** (bez panelu a výpočtu z `Engine/Gyro`, tedy starší verze)
- `Stabilization.motion` je vždycky ta analýza, podle které se kreslí. V nepovinném `Stabilization.gyro` je, co si člověk vybral a proč to tak vyšlo, u Automaticky ještě pár vyměněných snímků, u Gyra naměřený obraz. Pohyb z gyra se jinak neukládá, z originálu je hned zpátky.
- iPhone 1.6 kreslí podle `motion`. `within` nezná, takže vlnění řádků dopočítá po svém, rozdíl je do 3 bodů z 1080 (test `testOlderVersionsDrawItToo`). 1.5.2 a Android jedou podle staré dráhy `path`, jako u každé nové stabilizace. Neznámá pole nechají všechny být.
- Když iPhone klip změří znovu, platí jeho měření a Mac pozná, že starý záznam o gyru už k němu nepatří.
- Starší projekty se nemění. Klip stabilizovaný dřív ukazuje Obraz, dokud si člověk nevybere jinak.

**Změřeno: gyro proti obrazu** (body z 1080, výchozí nastavení, prostřední klip, body v obraze sledované nezávisle na obou)
| Záběry z FX30 | Klipů | Otřes: originál | Obraz | Gyro | Automaticky | Trhnutí: obraz | Gyro | Automaticky |
|---|---|---|---|---|---|---|---|---|
| Ruční 9 mm, Standard | 43 | 10,4 | 4,8 | 5,2 | 4,8 | 0,41 | 0,56 | 0,41 |
| Ruční 9 mm, Active | 16 | 13,1 | 5,8 | 6,1 | 5,8 | 0,23 | 0,36 | 0,23 |
| 16,5 mm, Standard | 1 | 20,3 | 6,2 | 7,1 | 6,2 | 0,15 | 0,55 | 0,15 |
| 18-105 G, Active | 14 | 43,7 | 35,0 | 36,9 | 35,9 | 0,69 | 0,74 | 0,69 |
| 18-105 G, vypnuto | 1 | 31,6 | 13,8 | 14,9 | 13,8 | 0,92 | 1,14 | 0,92 |
| **Dohromady** | **75** | **13,6** | **6,2** | **6,9** | **6,2** | **0,39** | **0,54** | **0,39** |

- **Obraz vychází o kousek líp než samotné gyro** (menší otřes na 58 ze 75 klipů). Gyro neví, že kamera jde, a nechá v obraze jemné chvění. Proto Automaticky bere obraz.
- Gyro pomůže tam, kde se obraz ztratí: 11 klipů ze 75, dohromady 216 snímků. Jsou to švihy (hlavně na konci záběru) a chvíle, kdy kamera míří na holou stěnu nebo podlahu a obraz se nemá čeho chytit. Ze stejného důvodu se tam nedá spolehlivě změřit ani výsledek, zisk je jen dopočítaný z gyra.
- Sony 18-105 G ve Standard (235 z 310 klipů v materiálu) gyro použít nejde, objektiv svůj pohyb nezapisuje.
