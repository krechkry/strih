# Editor keyframů (návrh pro 1.7)

Stav 2026-12-26: Krystof vybral variantu **A Řádky** s jednou změnou: editor pracuje jen s tím, co už je animované. V appce zatím nic.

Prototyp: `docs/keyframe-editor/index.html` (jen A, Krystof ho má jako soukromý artifact). Původní čtyři varianty z prvního kola: `docs/keyframe-editor/varianty.html`.

## Co Krystof chce
- 2026-12-26: komplexnější editor jen pro keyframy, otevře se ťuknutím na ikonu grafu vedle kosočtverce. Ještě nemá vymyšlený tvar, chce vidět víc variant. Cíl 1.7, stejné na všech platformách.
- 2026-12-11: zjednodušená timeline (jen klipy a keyframy, nic jiného upravovat nejde). Keyframy jdou přesouvat. Easing platí pro úsek, kde stojí playhead. Timeline musí být vidět (klidně menší přehrávač) a zároveň musí jít upravovat hodnoty v panelu.
- Skupiny z 1.6: Transformace, Ořez / maska, Úpravy. Každá má vlastní časy a easing. Jednotlivé hodnoty (jen X, jen rotace) mají vlastní keyframy jen na Macu, na mobilu je to "zbytečně komplexní".
- Žádné vysvětlující věty v panelech.
- 2026-12-26, po vyzkoušení: "Varianta a je super. Ale chci abys mohl nastavovat a přidávat jen properties které už jsou animované. Teď je tam možnost přidat i keyframes na vlastnosti které je nemají."

## Jen to, co už je animované
První keyframe skupiny se zakládá jen kosočtvercem v panelu běžného editoru. Editor keyframů novou animaci založit neumí.

- **Řádky:** skupina má řádek, když má keyframe aspoň v jednom klipu na timeline. Řádek drží svoje místo přes celou timeline, aby se při posouvání nepřeskupoval. U klipu, který skupinu nemá, je jeho místo prázdné: bez ikony, nejde vybrat ani do něj přidat.
- **Hodnoty:** nabídnou se jen ty, které se mezi keyframy skupiny v tom klipu opravdu liší. Dvojice se bere vždy celá, viz níž. Dokud se neliší nic (jediný keyframe, nebo všechny stejné), nabídnou se všechny. Tohle rozdělení hodnot je výklad INBOXu, Krystof ho ještě nepotvrdil.
- Seznam hodnot se během jednoho tahu nemění, jinak by hodnota zmizela pod prstem ve chvíli, kdy se vyrovná s ostatními keyframy.
- **Tažení v obraze** se řídí stejným seznamem. Jeden prst mění polohu, dva i velikost a natočení, vždy jen to, co je v nabídce. Když z toho nezbude nic, tah neudělá nic a nevznikne ani keyframe.
- **Smazání posledního keyframu skupiny:** řádek u klipu zmizí, hodnota zůstane, vybere se další skupina klipu. Zpět všechno vrátí.
- **Klip bez animace pod playheadem:** panel zůstane prázdný a stejně vysoký, kosočtverec je zašedlý. Šipky skočí na nejbližší keyframe v jiném klipu.
- **Na timeline nezbude žádný keyframe:** editor se zavře. Zpět keyframe vrátí a ikona grafu se zase rozsvítí, editor se sám neotevře.
- **Ikona grafu** (návrh): aktivní, když má klip pod playheadem aspoň jeden keyframe. V otevřeném editoru je žlutá a zavírá ho.

## Dvojice hodnot
Dvě hodnoty, které jsou jedna věc, se berou jako jedna: když se mezi keyframy mění aspoň jedna, jsou animované obě.

- **Poloha X a Y** (Transformace i Ořez). Klip, který se hýbe jen do strany, jde v obraze táhnout kamkoliv. Když se poloha nemění vůbec, nenabídne se X ani Y a tah jedním prstem neudělá nic.
- **Šířka a výška Ořezu.** Měly stejný problém: když byla animovaná jen šířka, dva prsty výřez jen zploštily. Teď mění velikost a drží tvar, i na krajích rozsahu. Každou zvlášť mění posuvník.
- **Podoba:** jedna pilulka rozdělená na dvě půlky, ukazuje se vždy celá. Ťuknutím se vybere půlka a tu mění posuvník. Dvě čísla v jedné buňce by potřebovala další krok, jak říct posuvníku, které z nich mění.
- **Mezi dvojice nepatří** Velikost a Natočení (Transformace), Rohy (Ořez) a hodnoty Úprav. Každá je sama za sebe.

V ukázce nejsou, v appce by se měly brát stejně (návrh):
- **Kotevní bod X a Y:** v obraze se táhne jako jeden křížek. Pozor, `setAnchor` mění i polohu, aby obraz zůstal na místě.
- **Roztáhnout X a Y:** ukázat společně. Jestli se mění spolu, řídí dál přepínač "Propojit X a Y" v panelu.
- **Elipsa ořezu:** střed (`cx`, `cy`) a poloměry (`rx`, `ry`).
- **Obdélník ořezu** je uložený jako čtyři hrany. Poloha a velikost se z nich počítají, takže animace jediné hrany znamená, že se mění obojí.

## Posouvat jde jen na aktivním řádku
Aktivní řádek je vybraná skupina v klipu pod playheadem.
- **Tah** za keyframe na aktivním řádku ho posune. Tah, který začne na keyframu jiného řádku nebo jiného klipu, s keyframem nehne a nepřepne výběr. Jen posune timeline, jako tah po prázdném místě.
- **Ťuknutí** na jiný řádek nebo jeho keyframe ho jen vybere. Posunout jde až dalším tahem.
- Totéž platí pro podržení a každé další gesto, které by keyframem hnulo.
- **Vzhled:** na aktivním řádku jsou keyframy větší a plně žluté, úsek pod playheadem žlutý. Ostatní řádky i ostatní klipy mají keyframy menší a tlumené (poloviční žlutá, jako timeline v 1.6).

## Záložky řádků vlevo
- Ťuknutí na záložku jen vybere skupinu. Čas se nikdy nezmění.
- Klip pod playheadem skupinu nemá: záložka tam není a ťuknutí na její místo neudělá nic.
- Tah, který začne na záložce, posune timeline a nic nevybere.
- **Ťuknutí je i to, když prst ujede do 10 bodů.** Platí pro celou timeline, posuvník i obraz. Počítá se místo, kam prst dopadl, a tah po překročení 10 bodů začne plynule, bez skoku.
- Ťuknutí na keyframe skočí přesně na něj. Na křivku úseku, prázdné místo řádku nebo klip přesune playhead na místo pod prstem.

Chyba z 2026-12-26 (Krystof, iPhone): záložky ležely uvnitř timeline a ta si dotyk zabrala pro sebe. Záložka ťuknutí nedostala a timeline ho vzala jako ťuknutí na čas, který leží pod záložkou, tedy skoro na začátek. Pro appku: záložky nesmí ležet pod gestem timeline.

## Řádek hodnot
Název a číslo jsou vedle sebe v pilulce vysoké 32 bodů, dotyková plocha je 44 bodů. Šířka se řídí nejdelším číslem, takže se při změně hodnoty nehýbe. Ušetřených 16 bodů dostal obraz. Dvojice je jedna pilulka se dvěma půlkami, každá má vlastní dotykovou plochu.

## Varianty z prvního kola
Všechny pracují se stejnou ukázkovou animací a umí totéž: vybrat skupinu, posunout keyframe, přidat, smazat, změnit easing úseku u playheadu, upravit hodnotu, zpět a znovu. V obraze jde ve všech táhnout jedním prstem (posun) a dvěma (velikost a natočení).

| | Jak funguje | Dobré | Horší |
|---|---|---|---|
| **A Řádky** | Timeline jako v editoru, pod klipy tři řádky skupin. Úsek nese malou křivku, pod ním hodnoty a easing. | Jediná ukazuje všechny skupiny a klipy najednou, ovládání už každý zná. | Nejmenší obraz, easing jen z hotových typů. |
| **B Křivka** | Jedna hodnota jako čára přes celou šířku. Bod nahoru a dolů mění hodnotu, do stran čas. Úsek má dva tahací úchyty. | Nejpřesnější, vlastní tvar easingu, i s přestřelením. | Vidí jen jednu hodnotu, prst zakrývá bod. Ořez kreslený křivkou nemá číslo, které by šlo nakreslit. |
| **C Úsek** | Začátek a konec úseku jako dva obrázky, mezi nimi velká křivka. Přejetí prstem jde na další úsek. | Nejsrozumitelnější, velké cíle na prst. | Chybí přehled, u hodně keyframů je to dlouhé listování. |
| **D Obraz** | Keyframy leží přímo v obraze, dráha má tečky (hustší = pomalejší). Easing se otevře ťuknutím na úsek. | Největší obraz, na pohyb nejrychlejší. | Když se klip nehýbe z místa, leží keyframy přes sebe. Pro Úpravy se nehodí. |

**Doporučení: A.** Nejvíc odpovídá zadání z 2026-12-11 a stejné řádky dávají smysl i na Macu a Androidu. Z B se do ní dají později přidat úchyty: ťuknutí na malou křivku v úseku by ji otevřelo velkou.

## Chování společné všem variantám
- Na keyframu platí easing pro úsek za ním, na posledním pro úsek před ním. Mimo úseky je easing zašedlý.
- Úprava hodnoty mimo keyframe založí nový na playheadu, jen u vybrané skupiny. Skupina bez keyframů se v editoru vůbec neukáže.
- Nový keyframe uprostřed úseku převezme jeho easing.
- Smazání posledního keyframu skupiny nechá hodnotu, která na něm byla.
- Keyframe nejde přetáhnout přes souseda (nejblíž jeden snímek). Přichytí se ke keyframům ostatních skupin a ke krajům klipu, nejdál na poslední snímek klipu.
- Šipky chodí po keyframech vybrané skupiny přes celou timeline.
- Jeden tah = jeden krok Zpět.

## Co editor potřebuje od formátu projektu
Keyframy podle funkcí jsou sloučené ve `v1.6` (`Model/Keyframes.swift`, 2026-12-26). V paměti i v souboru je jeden plochý seznam seřazený podle času, skupinu dá `keyframes.of(.crop)`. `groupKeys` se do souboru zapíše, jen když totéž neumí říct společný seznam `keyframes`.

| Potřeba | Stav v 1.6 |
|---|---|
| Vlastní `id`, čas, easing a směr u každého keyframu každé skupiny | Je (`groupKeys`: `of`, `t`, `ease`, `easeDir`, `value`) |
| Krytí ve stejné skupině u klipu, Stacku i vrstvy | Je, v Úpravách (`adjust`). U vrstvy je v té skupině jen krytí, její efekty platí pro celou vrstvu |
| Neznámá pole keyframu přežijí uložení ve starší verzi | Je (`extra`), přežije i kopii, posun a rozdělení. Nový keyframe na řezu ho nemá |
| Smazání posledního keyframu nechá jeho hodnotu | Je (`removeKeyframe`) |
| Řádky A, úseky C a obraz D | Nic dalšího nepotřebují |
| Posun keyframu v čase | Chybí, napsat v 1.7: zastavit o souseda, nejblíž jeden snímek (dnes to nic nehlídá) |
| Práce s keyframem podle `id` | Chybí, dnešní funkce berou index nebo čas |
| Vlastní tvar easingu (jen B, nebo A s úchyty) | Chybí, návrh níž |

**Vlastní easing, návrh pro 1.7:** nepovinné pole keyframu `curve: [x1, y1, x2, y2]`, úchyty bezieru od (0, 0) do (1, 1). `x` 0 až 1, `y` smí ven (přestřelení, v návrhu -0,4 až 1,4) a výsledná hodnota se ořízne na svůj rozsah.
- Vedle něj se vždy zapíše `ease: bezier` bez směru. 1.6 pak ukáže obyčejný Bezier a projekt otevře i uloží.
- `curve` platí jen s `ease: bezier` bez směru, jinak se ignoruje. Když tedy někdo v 1.6 vybere jiný easing, vyhraje ten.
- Nový typ do `Ease` nepřidávat, starší verze by ho nepřečetly.
- Do společného seznamu `keyframes` (1.5, Android, Mac) se zapíše nejbližší hotový easing, stejně jako to 1.6 dělá u různých skupin (`SharedKeyframe.merge`).
- `SharedKeyframe.merge` se musí `curve` naučit, jinak starší verze dostanou jen `ease`.
- 1.6 `curve` zahodí při změně easingu a při Pozpátku (test `testAFieldFromLaterStaysWithItsKeyframe`). 1.5.2 a Android ho při změně easingu nezahodí, a když tam někdo změní keyframy, po návratu ho dostane jen první skupina (pořadí move, adjust, crop).
- Rozdělení klipu uprostřed úseku: bezier jde rozdělit přesně na dva, takže se pohyb nemusí změnit. Dnes dostane keyframe na řezu vždy `smooth`.
- Parita: iPhone, Mac i Android potřebují stejný výpočet, takže vlastní testy v `shared/`.

**Na co si dát v editoru pozor:**
- Ve starých projektech a po Kopírovat jako vrstvu můžou mít dva keyframy jedné skupiny stejný čas. Editor je musí umět ukázat, vybrat a odtáhnout od sebe.
- Pozpátku neprohazuje In a Out. Čeká na 1.7, stejně jako easing na řezu.

## Ověřeno a neověřeno
- Druhé kolo (jen A), v prohlížeči ve velikosti 402 x 740 a 375 x 640: skupina i hodnota bez animace nejde vybrat, přidat ani založit tažením jedním a dvěma prsty, smazání posledního keyframu, zavření editoru a Zpět, klip bez animace, jediný keyframe, posun ke kraji klipu a k sousedovi.
- Třetí kolo, v prohlížeči ve velikosti 402 x 740: tah, podržení a ťuknutí na keyframu aktivního řádku, jiného řádku a stejného řádku jiného klipu.
- Čtvrté kolo, v prohlížeči ve velikosti 402 x 740 a 375 x 700: skutečný klik na záložky, napodobený prst s ujetím do 8 bodů na záložce, keyframu, křivce úseku, klipu a v obraze, 1 až 5 hodnot v řádku. Dotyk v iOS simulátoru se vyzkoušet nepodařilo.
- Páté kolo (dvojice), v prohlížeči ve velikosti 375 x 700: animované jen X, jen Y, poloha beze změny, posuvník na každé půlce, dva prsty na Ořezu včetně krajů rozsahu, pět hodnot v řádku, znovu ťuknutí ze čtvrtého kola. Prsty byly napodobené, na iPhonu neověřeno.
- První kolo, v prohlížeči ve velikosti 402 x 740 a 402 x 640: hlavní tahy ve všech variantách, dva prsty (napodobené), přidat, smazat, zpět, znovu, prázdná skupina.
- Krystof zkoušel třetí kolo na iPhonu (našel záložky a vysoký řádek hodnot). Oprava na iPhonu zatím neověřená. Haptika na webu není, v appce bude (přichycení, přechod přes keyframe).
- V ukázce schválně chybí Ořez (není animovaný nikde) a Natočení, třetí klip má jediný keyframe a poslední žádný.
- Ukázka zjednodušuje: Ořez je obdélník s kulatými rohy, Úpravy mají čtyři hodnoty. V appce budou hodnoty z panelů Oříznout a Úpravy.

## Rozhodnutí
- 2026-12-26: nic se neslučuje, dokud Krystof nevybere variantu.
- 2026-12-26: Krystof vybral A (Řádky). B, C a D se dál nerozvíjejí, zůstávají v `varianty.html`.
- 2026-12-26: v editoru jdou upravovat a přidávat jen vlastnosti, které už jsou animované (Krystof). Do appky se zatím nic neslučuje.
- 2026-12-26: na neaktivním řádku nejde začít posouvat keyframe (Krystof), ťuknutí řádek jen vybere.
- 2026-12-26: řádek hodnot je nižší, název a číslo vedle sebe (Krystof chtěl tenčí).
- 2026-12-26: ťuknutí na záložku řádku nikdy nemění čas, ani když klip skupinu nemá.
- 2026-12-26: X a Y jsou jedna poloha (Krystof: "Spoj to."). Stejně spojená je šířka a výška Ořezu.
