# Android: noční test 15. až 16. 12. 2026

Session "Android / 1.5 / 02 / Noční test a titulky", větev `claude/android-15-test`, slučováno do `v1.5`.
Emulátor `bombocut-36` (Android 16, vlastní instance `-read-only`), debug build.
Testovací média (mimo git): `assets/test-media/` (Krystofovy fotky) a `assets/test-media/gen/` (videa z fotek
s řečí přes macOS `say`: Zuzana česky, Samantha anglicky, klip přepínající češtinu a angličtinu, šum, ticho).
Snímky obrazovky: `assets/test-media/android-shots/` (mimo git).

Srovnání s iOS: titulky jsem pustil i přes iOS knihovnu (FluidAudio, model Parakeet Ultra, stejný jako v appce)
na Macu na stejných videích, a přes stejný int8 model jako Android (sherpa-onnx na Macu), takže jde přímo
porovnat, co napíše iPhone a co Android.

Značky: OK = funguje stejně jako iOS. CHYBA = rozbité. JINAK = funguje, ale jinak než iOS.
OPRAVENO = opraveno v této session (commit).

## Titulky

### Text, který model napíše

| Klip | iOS (Core ML) | Android před | Android po |
|---|---|---|---|
| cs-diakritika (13 s, hodně ř, ů, ě) | Ahoj, tady Krištof, dneska zkouším nový střihač videa řeřicha, kuň, čtvrť, příští týden, úžasné, žluťoučký kuň upěl džábelské ódy. | Ahoj tady Krištof dneska zkouším nový střihač videa,řešitcha / Kuň čtvrť příští týden / úžasné žlutoučký kuň upěl gábelské ógyy | Ahoj, tady Krištof, dneska zkouším nový střihač videa. Řeřicha, Kuň, čtvrť, příští týden, úžasné, žloťoučký kuň úpěl dábelské ódy. |
| cs-sum (taxi, šum) | Přijel jsem taxíkem Škodou Favorit, ... 40 minut, ještě že jsem si vzal čepici. | Přijel jsem tak síkem, ... vzal čici. | Přijel jsem tak síkem, škodou favorit, ... vzal čepici. |
| en-mluveni | Hello everyone, ... The weather in Prague is cold but beautiful today. | ... the weather in Pra is cold ... | ... the weather in Prague is cold but beautiful today. |
| cs-en-prepinani (čeština, angličtina, čeština) | anglická věta CHYBÍ úplně (i s jazykem English) | anglická věta CHYBÍ | Takže tohle je první část videa v češtině, a teď přepnu do angličtiny. Now I am speaking English for a little while, to check the automatic language switching. A zase zpátky česky. ... |
| ticho a čistý šum | nic | nic | nic (žádná vymyšlená slova) |

Pozn.: hlas Zuzana z macOS mluví nepřirozeně (ř a ď), takže "kuň" a "džábelské" píše i iPhone. Skutečná řeč bude lepší.

- OPRAVENO: Mezera za čárkou chyběla ("videa,řešitcha"). Model posílá mezeru jako samostatný kousek, iOS to od 28. 11.
  řeší, Android ne. Teď stejně, i "necelých 10" místo "necelých10".
- OPRAVENO: Android měl horší přepis než iPhone (int8 model, menší přesnost). Přepnuto na beam search se 4 cestami:
  vrací většinu slov, která iPhone má (řeřicha, čepici, Prague). Zbylé rozdíly dělá zmenšený model, viz Otevřené.
- OPRAVENO: Automatické přepínání jazyků. Model (na iPhonu stejně) občas celou větu v jiném jazyce vynechá, když je
  vedle delší řeči v jiném jazyce. Android teď najde místa, kde je slyšet řeč, ale není napsané nic, a poslechne je
  znovu samostatně: anglická věta uprostřed češtiny se přepíše anglicky. Ticho a šum se tím nespouští.
  **iOS má tu samou chybu** (ověřeno přes FluidAudio na Macu), oprava pro iPhone je v Otevřených.
- OPRAVENO: Kontrola písma podle jazyka (žádná azbuka v češtině, žádná latinka v ukrajinštině), iOS ji má v knihovně.
- OK: vymyšlená slova. iOS žádný zvláštní filtr nemá (model Parakeet nehalucinuje jako Whisper). Na tichu a šumu
  Android i iOS nenapíšou nic.
- OK: diakritika, česká pravidla pravopisu (polské a slovenské tvary na české) a jména z pole "Jména a slang".

### Panel titulků

- OPRAVENO: Word rise (Slova nahoru, iOS 1.5) na Androidu chyběla, projekt z iPhonu s ní se otevřel jako Fade.
  Teď dlaždice, vykreslení ve videu (stejná křivka, maska a rozmazání) a výběr snímku pro náhled.
- OPRAVENO: Nová stopa titulků na videu na výšku má jeden krátký řádek (18 znaků) jako iOS, dřív 2 řádky po 32.
  Pamatuje si "Čárky a tečky" a "Přirozené zalomení". Celá stopa přes celé video se posune o řádek nad druhou.
- OPRAVENO: Výběr jazyka jako iOS: tvoje jazyky jen jménem a "Další" se všemi 25 (s vlajkou), vybraný se přidá.
  Dřív natvrdo čeština, slovenština, angličtina s vlajkami a rozbalení všech 25 do řádku.
- OPRAVENO: Pořadí na stránce generování (jazyky, jména, Poslouchat), texty průběhu jako iOS ("Načítám zvuk…",
  "Připravuju model…"), pryč navíc tlačítko Nová stopa, řádek "Titulky hotové" a patička (iOS je nemá).
- OPRAVENO: Ruční změna stylu zruší zvýraznění presetu (iOS), řádky a délka se uloží do tvého presetu.
- JINAK (nechávám): Android nemá nahoře "pilulku" s průběhem, když panel zavřeš. Proto ani větu "Klidně to zavři".
- JINAK (nechávám): Počet znaků na řádek je +/- místo kolečka, a Android má navíc posuvník Pozice.
- JINAK (nechávám): Přehrávání se při generování nezastaví (iOS ho zastaví kvůli paměti).

## Posuvníky

- OPRAVENO: Všechny posuvníky na Androidu kreslil Material 3 se svislou čárkou místo kuličky. Teď jeden vlastní
  posuvník jako iOS BSlider: bílá kulička 28 se stínem, tenká dráha, tah jen do strany (panel jde dál posouvat
  nahoru a dolů), hodnota neskočí na místo dotyku. Ověřeno v Rychlosti, stylu titulků a Upravit.
- JINAK: dvojité ťuknutí pro vrácení na výchozí hodnotu (iOS) Android zatím nemá.

## Ostatní funkce

(doplňuji během noci)
