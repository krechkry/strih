# Audit iPhone verze 1.5.2 před App Store

iOS / 1.5.2 / 44, 2026-12-23. Větev `claude/ios-152-44-audit-6fd3ed`, zatím nesloučená do `v1.5`.

**Zatím ne, protože 1.5.2 má pět chyb, které kazí barvy nebo export, případně ztratí práci. Opravené jsou, ale čekají na tvoje ano, nový build a zkoušku na skutečném iPhonu.**

Čtyři z těch pěti už jsou i v 1.5.1, která je v App Store. Nová v 1.5.2 je jen ta první.

## Blokuje vydání (všech pět opraveno ve větvi)

| Co se dělo | Od kdy | Oprava |
|---|---|---|
| Stop motion nebo Dlouhá závěrka na Vrstvě úprav ztmavila a změnila barvy všeho pod sebou, v náhledu i v exportu | nové v 1.5.2 | 56ffd8db |
| Zavřel jsi projekt, zatímco se dělaly titulky, překlad nebo jiná práce. Když doběhla, uložila starou verzi přes tvoje novější úpravy, vrátila smazaný projekt nebo kreslila titulky do jiného projektu | i v 1.5.1 | 391b23ae |
| Práce, která doběhla během exportu, se propsala do zbytku videa: půlka bez titulků, půlka s nimi | i v 1.5.1 | ae980eed |
| Plný telefon: změna se neuložila a appka nic neřekla. Teď to řekne a zkusí to znovu | i v 1.5.1 | 375bc037 |
| iCloud: "Odebrat z tohoto zařízení" a "Smazat všude" u projektu, který do iCloudu ještě neodešel, smazaly jedinou kopii | i v 1.5.1 | cae314b5 |

U druhé chyby má oprava cenu: když projekt mezitím znovu otevřeš nebo změníš, výsledek práce, která doběhne pozdě, se zahodí (třeba titulky spustíš znovu). Úpravy mají přednost.

## Opravit teď (opraveno ve větvi)

**Ukládání, iCloud, import**

| Co se dělo | Od kdy | Oprava |
|---|---|---|
| Rozepsaný text se uložil až po zavření klávesnice, když iOS appku mezitím zavřel, byl pryč | i v 1.5.1 | 75dd1352 |
| Plný telefon, synchronizace jen vybraných projektů a dvě verze jednoho: druhá verze se počítala jako uložená, i když se na disk nevešla, a zmizela | nové | f50fc3c5 |
| "Smazat natrvalo" smazalo i projekt, který jiné zařízení mezitím vrátilo | i v 1.5.1 | 281a1bf4 |
| Synchronizace vypnutá a zase zapnutá: projekty, které nestihly přijít, už nepřišly | i v 1.5.1, tam hůř | 1b7b09cf |
| Úklid mohl smazat videa projektu, který se zrovna přidával | i v 1.5.1 | bad898fc |
| Dva soubory projektů otevřené po sobě: druhý se zahodil | i v 1.5.1 | 6d8eb5d7 |
| Video, které jednou nešlo přečíst, se smazalo i ostatním projektům | i v 1.5.1 | 4f78a1aa |
| Soubory, které se při importu nenačetly, zmizely beze slova. Teď je appka vyjmenuje | i v 1.5.1 | e5afeb21 |

**Obraz a export**

| Co se dělo | Od kdy | Oprava |
|---|---|---|
| Cenzura na obrázku, který má i filtr, Úpravy nebo masku, nezakryla obličej | i v 1.5.1 | 7010aa5c |
| Efekt na Stacku z vrstev: průhledné části byly dvakrát průhledné, rozmazání uříznuté | i v 1.5.1, víc vidět teď | dd3633dd |
| Datum ve VHS u fotky, Pozpátku a zmrazeného snímku byl den importu, ne den natočení | nové | 65f46946 |
| Export části: první snímek mohl být ještě z předchozího klipu | i v 1.5.1 | b1fc53e9 |
| Export neřekl, že se hlas nepodařilo vyčistit, a použil původní zvuk | i v 1.5.1 | 2dd0e7e8 |
| Telefon mohl usnout uprostřed exportu nebo dlouhého importu | i v 1.5.1 | 48cf5455 |
| Pozpátku a export vyříznuté postavy: když video nešlo dočíst, vznikl stojící obraz | i v 1.5.1 | 43af1775, a42cb84b |

**Střih, titulky, náhled**

| Co se dělo | Od kdy | Oprava |
|---|---|---|
| Klip přesunutý ze zrychleného Stacku do jiného: titulky, texty a zvuky za ním zůstaly na starém místě | i v 1.5.1, přes Vrstvy nové | 4e8acab7 |
| Rozdělit, když není nic vybrané: vše za střihem se mohlo posunout až o 0,4 s a vrstva vypadla ze Stacku | i v 1.5.1 | d93f3d51 |
| Titulky, které doběhly po přepnutí stopy, přepsaly jinou stopu | i v 1.5.1 | 70a56fc1 |
| Zrušit u Překladu nic nezrušilo (do 12 vět) | i v 1.5.1 | 0537c1e3 |
| Klip zkrácený během výroby Pozpátku hrál jiný kus záběru | i v 1.5.1 | 500d6e61 |
| Odstranit ticho na všech klipech stříhalo jen ty, které už byly přečtené | i v 1.5.1 | 2fb1fc6f |
| Track druhým směrem běžel bez průběhu a bez Zrušit | i v 1.5.1 | c5eb23d2 |
| Track ve zvětšeném náhledu sledoval jiné místo, než na které jsi ťukl | víc vidět teď | 99735640 |
| Zoom dvěma prsty s otevřeným panelem nešel kolem prstů | nové | 4cde2e50 |
| Uložená sada s Cenzurou 2 dala pruh, který nic nezakryl | nové | 891e045d |
| Po výběru klipů tažením se čára na timeline rozešla s časem | nové | c997f5d3 |
| Čištění hlasu a Autotune: u dlouhých videí zbytečně pomalé čtení zvuku (test 8 s, teď 0,2 s) | i v 1.5.1 | 5df5cfad |

**Staré kamery, nákup, vydání**

| Co se dělo | Od kdy | Oprava |
|---|---|---|
| Některé soubory ze starých kamer shodily appku | i v 1.5.1 | 31835e57 |
| Poškozený soubor ze staré kamery přišel kratší a appka nic neřekla | i v 1.5.1 | 0061aaec |
| První ťuknutí na Koupit po výpadku internetu nic neudělalo, Obnovit nákup neřeklo, jak dopadl | i v 1.5.1 | ccaa2943 |
| Soupis pro Apple (privacy manifest) neuváděl všechna systémová volání. 1.5.1 s tím prošla | i v 1.5.1 | ad0857e0 |
| Jeden anglický text v českém exportu | i v 1.5.1 | 80af6bb8 |

## Čeká na tvoje rozhodnutí

Zásady ochrany soukromí na webu tvrdí "žádný cloud" a "nic se nikam nenahrává". Synchronizace přes iCloud tam chybí (text v appce ji zmiňuje, ale nezmiňuje stahování z Knihovny zvuků). Data dál nesbíráme, jen je potřeba to napsat přesně. Návrh:

- CS: "Styly a nastavení se synchronizují přes tvůj vlastní iCloud, jde to vypnout. Když zapneš i synchronizaci projektů, ukládají se do tvého iCloudu i projekty s videi. My nic z toho nevidíme."
- EN: "Presets and settings sync through your own iCloud, and you can turn that off. If you also turn on project sync, your projects and their videos are stored in your own iCloud. We can't see any of it."

## Počká do 1.6 (ověřené v kódu, neopravené)

- B-roll vložený doprostřed řádku titulků: zbytek řádku zůstane bez titulků, i v exportu (stejně v 1.5.1, musí se změnit zároveň na Androidu).
- Stejný klip dvakrát: smazání jednoho přehodí jeho titulky a texty na druhý.
- Zavřený Stack puštěný mezi klipy otevřeného Stacku ztratí vzhled a rychlost.
- Zmrazit snímek, přidat vrstvu nebo zapsat voiceover: když to selže, nic se neukáže. Totéž v exportu, když chybí soubor zvuku nebo vrstvy.
- Zvuk z videa a Zmrazit snímek ztratí nebo posunou plynulé ztišení klipu.
- Soubor vyříznuté postavy je trochu světlejší než v editoru (nejvýš 11 z 255).
- Vlastní počet snímků za sekundu s desetinami se zaokrouhlí.
- Dva prsty nad Oblastí nebo Oříznutím je mohou i posunout, ťuknutí na Oblast přidá keyframe.
- Hlášky a obrázky při trimu vyjedou z obrazovky, když je náhled zvětšený.
- Tvorba GIFu běží dál i po Zpět. Smazaný vlastní GIF zůstane v Oblíbených.
- Písma, LUTy a kopie Pozpátku, které do iCloudu dorazí později než projekt, se samy nedotáhnou.
- Střih po Odstranit ticho je u dlouhých videí s titulky pomalý (stovky kousků, 1 až 3 s na úpravu, měřeno na Macu).
- Nepřečtený zvuk se u Beatů a Ticha hlásí jako "nic nenalezeno".
- První snímek VHS může chvíli čekat na datum. Zmrazený obraz Stop motion na Vrstvě úprav může být v náhledu při pauze o změnu pozadu.
- Stejné Úpravy vypadají na fotce jako vrstvě jinak než na klipu (souvisí s barvami vrstev, které jsi odložil na 1.6).

## Podezření (z kódu to vypadá špatně, neověřeno)

- Hodně dlouhé video s čištěním hlasu může starému iPhonu dojít paměť.
- Export 4K S-Log3 při nedostatku paměti nenabídne lehčí verzi.
- Stažení hlasového modelu na plný telefon může appku shodit.
- Úklid v iCloudu věří i prázdnému výpisu složky, kdyby ho iCloud vrátil omylem.
- Vzácně jde špatně poznat, která ze dvou verzí projektu je novější, když byl do iCloudu poslaný jen jednou.
- Dvě opravy kolem zavřeného editoru počítají s pořadím, ve kterém iOS zavírá obrazovky. Na Macu to tak je, na iPhonu se to musí zkusit.

## Testy

| | Spuštěno | Prošlo | Přeskočeno | Neprošlo |
|---|---|---|---|---|
| Před opravami (`v1.5`, e09d3e6c, simulátor) | 959 | 932 | 27 | 0 |
| Po opravách, i s novým Wiggle (tenhle Mac) | 1004 | 977 | 27 | 0 |
| Po opravách, i s novým Wiggle (GitHub, b08f3ab1) | 1004 | 1004 | 0 | 0 |

- **Přeskočených 27 na Macu:** 16 import starých kamer, 8 zvuk zpomalených záběrů, 2 čištění hlasu, 1 zvuk z videa. Chybí jim tady zkušební videa. Na GitHubu se vyrobí, takže tam běžely a prošly všechny. Schválně vypnutý test jsem nenašel.
- **37 nových testů.** 36 z nich bez opravy padá (vyzkoušeno na kopii s vypnutými opravami), jeden hlídá, že se práce zavřeného editoru dál uloží.
- **Bez testu** jsou opravy: Track (oba řádky), čára po výběru klipů, nákup, anglický text a nedočtené video u Pozpátku a vyříznuté postavy (systém tu chybu hlásí jen někdy, test by byl náhodný).
- Od 16:46 na Macu nejde v žádném iPhone simulátoru spustit appka, platí to i pro ostatní sessions. Druhá řada testů proto běžela přímo v procesu appky, bez domovské obrazovky. Test, který hlídá usínání telefonu, měl místo systému náhradu.
- GitHub: stav je dole v části Build.
- Varování překladače: 78 různých, žádné vážné.
- Vzhled 1.5.1 proti 1.5.2: 222 snímků ze starých projektů vyšlo stejně, liší se jen to, co se měnilo schválně (hlavně VHS).

## Co prošlo

- Ukládání, zpět a znovu, úklid videí, projekty ze starších a novějších verzí, projekty z Androidu, aktualizace z 1.5.1.
- iCloud: dvě zařízení bez internetu, smazání, vracení, plný iCloud, odhlášení.
- Střih: asi 33 000 náhodných úprav bez pádu, každá jde vrátit jedním krokem.
- Export: chyby čtení a zápisu, plný disk, zrušení, délka, zvuk a obraz spolu, části, HDR, LOG.
- Efekty, masky, Vrstva úprav, Stacky, GIFy, nový Wiggle s Držet snímky (přidaný do `v1.5` během auditu).
- Stahování zvuků a modelů: nechá se jen celý soubor.
- Nákup: 7 dní zdarma se přeinstalací neobnoví, vrácení peněz a schválení rodičem jsou ošetřené. Ladicí přepínače v App Store verzi nejsou, `ITSAppUsesNonExemptEncryption` je nastavené.
- Jazyky: 2012 textů, všechny nové mají češtinu, proměnné sedí. Appka mluví jen anglicky a česky, takže němčina a psaní zprava doleva se jí netýkají.
- Licence písem, modelů a knihoven jsou uvedené.

## Co audit neověřil a musí se zkusit na iPhonu

Skutečný iPhone nikdo z auditu neměl v ruce. Nejdřív tohle:

1. Spusť titulky na delším videu, zavři projekt, otevři ho znovu a něco uprav. Úpravy mají zůstat, i když titulky doběhnou.
2. Exportuj, zatímco běží titulky nebo překlad. Video má být celé stejné.
3. Vrstva úprav se Stop motion a s Dlouhou závěrkou nad videem s filtrem, náhled i export.
4. Napiš text, bez zavření klávesnice odejdi z appky a zavři ji. Text má zůstat.
5. Aktualizace z 1.5.1 z App Store se skutečnými projekty.
6. Skoro plný telefon: přijde hláška, že se nepodařilo uložit?
7. iCloud na dvou zařízeních: úprava na obou bez internetu, smazání, vypnutí a zapnutí synchronizace.
8. Track a zoom dvěma prsty se zvětšeným náhledem a otevřeným panelem.
9. Export 4K S-Log3 a dlouhého projektu na starším iPhonu (4 GB paměti), telefon odložený, zamykání obrazovky.
10. Zazvonění, přepnutí do jiné appky nebo ztráta internetu uprostřed exportu, importu a stahování.
11. Nákup a Obnovit nákup přes TestFlight, i po zapnutí internetu při otevřené obrazovce nákupu.
12. HDR export na displeji telefonu, starý soubor z kamery ze Souborů.
13. Textura papíru: tři různé papíry najednou na starším iPhonu (plynulost náhledu) a HDR export na displeji telefonu.

## Wiggle s Držet snímky a Textura papíru

Oba efekty přibyly až během auditu. Wiggle už je ve `v1.5`. Textura papíru je zatím jen ve větvi `ios-152-45-papir` (stav 6fb6e584), prošel jsem ji předem i zkušebně sloučenou s opravami z auditu. Co se v ní změní potom, audit neviděl.

**V pořádku**

- Wiggle: starší projekty a uložené sady zůstanou plynulé. Skoky jsou na stejných místech v náhledu i v exportu na 24, 30 a 60 snímků, i po střihu, při dvojnásobné rychlosti, Pozpátku a spolu se Stop motion.
- Papír: stejné listy v náhledu i v exportu, v HDR stejně silný jako v náhledu, na průhledných místech nic nepřidá, není vidět roh ani šev.
- Paměť: 4K snímek se třemi papíry si vzal asi o 13 MB víc než bez nich (měřeno na Macu, grafická paměť v tom být nemusí). S pěti různými papíry najednou to bylo asi o 37 MB víc. Fotky papíru si appka nechává nejvýš v 50 MB.
- Fotky: licence CC0 ověřená znovu u obou fotek z Wikimedia i u ambientCG, v appce jsou uvedené. Appka naroste o 3,9 MB.
- Sloučení s opravami z auditu: kolize jen v `docs/decisions.md`. Všechny testy dohromady (papír ještě ve stavu 2437ba4f): 1018 spuštěno, 990 prošlo, 27 přeskočeno, 1 neprošel jen kvůli chybějící domovské obrazovce simulátoru (usínání telefonu, viz Testy).

**Nálezy v Textuře papíru (žádný neblokuje vydání)**

| Co se děje | Stav |
|---|---|
| Držet snímky úplně vlevo slibuje pořád stejný papír, ale za každým střihem (Rozdělit, Odstranit ticho) leží jinak a na střihu viditelně skočí | Neopravené, rozhodne Krystof, nejlíp před sloučením |
| Čtyři a víc různých papírů najednou (jiný typ nebo hodně jiná velikost vrstvy): fotky se načítaly pořád znovu a náhled by se zasekával, v testu s pěti 70 ms na snímek | Opravila session 45 v téže větvi (6fb6e584), po opravě změřeno 8 ms |
| Projekt s papírem otevřený v 1.5.1 na druhém zařízení: papír tam není vidět a po úpravě se z projektu ztratí. Platí to pro všechny nové efekty 1.5.2 a zpětně to opravit nejde, pomůže aktualizace všech zařízení | Jen vědět |

## Build

- `v1.5` se během auditu pohnula (Wiggle s Držet snímky a oprava jeho testů, do 0e4a2edc). Rozdíl jsem prošel, nic špatného v něm není a ve větvi už je.
- iPhone build na GitHubu se všemi opravami appky (c997f5d3): zelený. Po sloučení s novým Wiggle prošel build na Macu, na GitHubu čeká ve frontě (tam se appka zatím přeložila jen pro testy).
- Testy na GitHubu na opravách i s novým Wiggle (b08f3ab1): zelené, prošlo všech 1004, i 16 testů starých kamer.
- Do TestFlightu ani Applu nic neodešlo.
