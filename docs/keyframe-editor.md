# Editor keyframů (návrh pro 1.7)

Stav 2026-12-26: čtyři varianty k osahání, v appce zatím nic. Čeká se, kterou Krystof vybere.
Zdroj stránky: `docs/keyframe-editor/index.html` (jeden soubor, jde otevřít v prohlížeči). Krystof ji má jako soukromý artifact.

## Co Krystof chce
- 2026-12-26: komplexnější editor jen pro keyframy, otevře se ťuknutím na ikonu grafu vedle kosočtverce. Ještě nemá vymyšlený tvar, chce vidět víc variant. Cíl 1.7, stejné na všech platformách.
- 2026-12-11: zjednodušená timeline (jen klipy a keyframy, nic jiného upravovat nejde). Keyframy jdou přesouvat. Easing platí pro úsek, kde stojí playhead. Timeline musí být vidět (klidně menší přehrávač) a zároveň musí jít upravovat hodnoty v panelu.
- Skupiny z 1.6: Transformace, Ořez / maska, Úpravy. Každá má vlastní časy a easing. Jednotlivé hodnoty (jen X, jen rotace) mají vlastní keyframy jen na Macu, na mobilu je to "zbytečně komplexní".
- Žádné vysvětlující věty v panelech.

## Varianty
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
- Úprava hodnoty mimo keyframe založí nový na playheadu, jen u vybrané skupiny. Skupina bez keyframů mění pevnou hodnotu.
- Nový keyframe uprostřed úseku převezme jeho easing.
- Smazání posledního keyframu skupiny nechá hodnotu, která na něm byla.
- Keyframe nejde přetáhnout přes souseda (nejblíž jeden snímek). Přichytí se ke keyframům ostatních skupin a ke krajům klipu.
- Jeden tah = jeden krok Zpět.

## Co editor potřebuje od formátu projektu
Porovnáno s rozpracovaným `Model/Keyframes.swift` na větvi `claude/ios-16-11-keyframy` (2026-12-26, ještě nesloučeno, může se změnit).

| Potřeba | Stav v 1.6 |
|---|---|
| Vlastní `id`, čas, easing a směr u každého keyframu každé skupiny | Je (`groupKeys`: `of`, `t`, `ease`, `easeDir`, `value`) |
| Krytí ve stejné skupině u klipu, Stacku i vrstvy | Je, v Úpravách (`adjust`) |
| Neznámá pole keyframu přežijí uložení ve starší verzi | Je (`extra`) |
| Smazání posledního keyframu nechá jeho hodnotu | Je (`removeKeyframe`) |
| Řádky A, úseky C a obraz D | Nic dalšího nepotřebují |
| Vlastní tvar easingu (jen B, nebo A s úchyty) | Chybí, návrh níž |

**Vlastní easing, návrh pro 1.7:** nepovinné pole keyframu `curve: [x1, y1, x2, y2]`, úchyty bezieru od (0, 0) do (1, 1). `x` 0 až 1, `y` smí ven (přestřelení, v návrhu -0,4 až 1,4) a výsledná hodnota se ořízne na svůj rozsah.
- Vedle něj se vždy zapíše `ease: bezier` bez směru. 1.6 pak ukáže obyčejný Bezier a projekt otevře i uloží.
- `curve` platí jen s `ease: bezier` bez směru, jinak se ignoruje. Když tedy někdo v 1.6 vybere jiný easing, vyhraje ten.
- Nový typ do `Ease` nepřidávat, starší verze by ho nepřečetly.
- Do společného seznamu `keyframes` (1.5, Android, Mac) se zapíše nejbližší hotový easing, stejně jako to 1.6 dělá u různých skupin (`SharedKeyframe.merge`).
- Rozdělení klipu uprostřed úseku: bezier jde rozdělit přesně na dva, takže se pohyb nemusí změnit.
- Parita: iPhone, Mac i Android potřebují stejný výpočet, takže vlastní testy v `shared/`.

## Ověřeno a neověřeno
- Ověřeno v prohlížeči ve velikosti 402 x 740 a 402 x 640: hlavní tahy ve všech variantách, dva prsty (napodobené), přidat, smazat, zpět, znovu, prázdná skupina.
- Neověřeno na skutečném iPhonu. Haptika na webu není, v appce bude (přichycení, přechod přes keyframe).
- Ukázka zjednodušuje: Ořez je obdélník s kulatými rohy, Úpravy mají čtyři hodnoty. V appce budou hodnoty z panelů Oříznout a Úpravy.

## Rozhodnutí
- 2026-12-26: nic se neslučuje, dokud Krystof nevybere variantu.
