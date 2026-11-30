# Video v horních stopách = plnohodnotný klip

Větev `v1.4-tracks` (z `v1.4`). Začato 2026-11-29. Rozhodnutí: `docs/decisions.md` 2026-11-29.

## Cíl

Video je video, ať je v hlavní stopě, nebo v horní (dřív "overlay"). Umí totéž a má stejnou lištu nástrojů. Overlay zůstává jen pojem pro text, obrázek a adjustment vrstvu. Na Macu se horní stopy ukážou jako V1, V2..., na iPhonu zůstává kompaktní zobrazení.

## Jak (rozhodnuto 2026-11-29)

**Bez přepisu modelu.** Video v horní stopě zůstává uložené jako `Overlay` s `kind: .video`, ale dostane postupně všechno, co umí `Clip`. Proč:
- `Overlay` už umí většinu: rychlost a křivky, Adjust, filtry, masku, chroma key, crop, stabilizaci, tracking, AutoZoom, Spin, 3D, keyframy pozice, in/out animaci, hlasitost. Chybí hlavně tlačítka v liště a pár věcí v kreslení a ve zvuku.
- Přepis na jeden typ by znamenal přepsat přehrávač, export a timeline (desítky souborů) a riskovat staré projekty.
- Projekty zůstanou kompatibilní: nové věci jsou volitelná pole, iPhone s 1.3 projekt pořád otevře.

Hlavní stopa (magnetická, klipy za sebou, přechody mezi nimi) a horní stopy (volně na čase) zůstávají v kódu oddělené. Pro uživatele je rozdíl jen v tom, kde video leží.

## Co videu v horní stopě chybí oproti klipu (stav 2026-11-29)

Lišta (panel už umí s overlayem pracovat, nebo jen chybí tlačítko):
- [x] AutoZoom (2026-11-29: tlačítko a panel; na náhledu zatím bez zeleného rámečku, jen posuvníky)
- [x] Fill / Fit a Reset placement (2026-11-29; podržením Fill: Fit a pro všechny vrstvy)
- [x] Lišta videa a obrázku nahoře ve stejném pořadí jako u klipu (2026-11-29)
- [x] Stabilize pro video nahoře (2026-11-29): analýza jeho části souboru, stejný panel jako u klipu
- [ ] Sledování objektu ve videu nahoře (panel Track u vrstvy je přichycení k bodu klipu pod ní, ne sledování)

Kreslení:
- [x] Effects (Camera Shake i s rozmazáním závěrky, Mosaic, VHS) pro video i obrázek nahoře (2026-11-29). VHS jde na obraz vrstvy, ne na celý snímek.
- [x] Reverse (pozpátku) i s křivkou rychlosti, Forward vrátí původní (2026-11-29)
- [x] Freeze: snímek jako 2s obrázek se vzhledem vrstvy mezi dvěma půlkami, zbytek té řady se posune (2026-11-29). Ostatní řady a hlavní stopa se nehýbou.
- [x] Keyframy i pro Adjust u vrstev (2026-11-29): když má vrstva keyframy, změna v Adjust jde do keyframu pod playheadem (nebo vytvoří nový), jako u klipu. Bez keyframů platí pevné hodnoty jako dřív.
- [ ] Motion blur a smooth slow motion (odloženo: potřebují pro každé video nahoře další dvě dekódované stopy se sousedními snímky, na iPhonu by to zpomalilo přehrávání; zatím jde video na chvíli dát Do hlavní stopy)

Zvuk:
- [x] Speech (úklid hlasu, Audio Mix, Enhance voice) a Keep pitch při změně rychlosti (2026-11-29)
- [x] Fades zvuku (náběh / doznění) v panelu Volume (2026-11-29)
- [x] Remove silence (2026-11-29): kousky zůstanou vrstvami v její řadě za sebou, zbytek řady se posune dřív
- [x] Sound from video (2026-11-29): zvuk videa nahoře do zvukové stopy na místo, kde vrstva začíná, vrstva se ztlumí
- [ ] Captions z videa nahoře (generování titulků zatím poslouchá jen hlavní stopu)

Přesun mezi stopami:
- [x] "Do hlavní stopy" pro video nahoře, "Do vrstvy" pro klip (2026-11-29, test `TrackMoveTests`). Obrázek dolů zatím ne (v hlavní stopě je obrázek video ze snímku).
- [ ] Později: přetažení klipu z hlavní stopy nahoru a zpět

Mac (řeší samostatná Mac session, tady jen iPhone):
- [ ] Horní stopy jako V1, V2... v širokém okně

## Pořadí práce
Každá položka = vlastní commit. Nejdřív tlačítka a přesun mezi stopami (rychlé a hned užitečné), pak kreslení, pak zvuk, nakonec Mac zobrazení.

## Vyzkoušet na iPhonu (TestFlight z větve `v1.4-tracks`)
Přidej video jako vrstvu (Overlay) nebo zvedni klip nahoru (Do vrstvy, nebo swipe nahoru) a vyber ho:
- [ ] lišta je ve stejném pořadí jako u klipu
- [ ] AutoZoom: zapnout, Start / End, přehrát (bez zeleného rámečku na náhledu, jen posuvníky)
- [ ] Fill, podržet Fill: Fit, Fill / Fit all layers; Reset
- [ ] Effects: Camera Shake, Mosaic, VHS na vrstvě
- [ ] Reverse a pak Forward; Freeze uprostřed vrstvy (2 s obrázek, zbytek řady se posune)
- [ ] Stabilize: Analyze & stabilize, Smooth / Locked, Max zoom
- [ ] keyframy: přidat 2 keyframy, v Adjust změnit barvu u jednoho, přehrát (barva se mění v čase)
- [ ] Speech: Remove noise (chvíli se počítá, pak hraje vyčištěný zvuk), Volume: Fade in / out, Speed: Keep pitch vyp.
- [ ] Remove silence na vrstvě s mluvením
- [ ] Sound from video
- [ ] Do hlavní stopy a zpět Do vrstvy: vypadá a zní stejně
- [ ] export: všechno z výše uvedeného je i ve výsledném videu

## Noční plán (29./30. 11. 2026, Krystof spí, ráno v 8:30 hotovo)
Session může přerušit limit (23:10), připomínka ji každou hodinu vrátí sem.
- [x] CI zelené na `cee28f8`, sloučená poslední `v1.4` (jen docs)
- [x] `./upload.sh` doběhl: 1.4 (2611292005), zapsáno do `docs/release-1.4.md` a `docs/roadmap.md`
- [x] Texty k vydání (promo EN + CS, NEW IN 1.4) v `docs/release-1.4.md`
- [x] Pushnout docs, CI zelené (`ce1a735`, 2026-11-29 22:51)
- [x] Ranní souhrn pro Krystofa (2026-11-30 8:12)
V noci žádné nové funkce: build je kandidát na vydání.
