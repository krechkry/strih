# Changelog (update logy)

Pravidla: bez emoji, odrážky "-", Deadpan postava = "the green guy". Ke každé verzi EN + CS a krátký blok "NEW IN 1.x" pro App Store.

Starší verze (1.0 až 1.3.1) jsou v claude.ai Projektu. Až budou v `project-docs/`, doplnit sem.

## Android (rozpracováno, větev `claude/wizardly-rubin-e3tl0l`, zatím nevydáno)

- Lišta nástrojů se mění podle toho, co je vybrané, jako na iPhonu
- Prsty v náhledu posouvají, zvětšují a otáčejí vybraný text, obrázek, video, titulky nebo klip
- Transformace a ořez klipů s keyframy, Fill a Reset, poměr stran a barva pozadí
- Filtry: knihovna, import LUT (.cube), kategorie, barvy v čase
- Titulky: rozdělit, spojit, vypnout řádek, styl, předvolby, titulky pro jeden klip
- Vrstvy: animace dovnitř a ven, průhlednost, rychlost a hlasitost videa
- Zvuky: hlasitost, fade, rychlost, beaty 1/1 až 1/16
- Přechody: výběr přímo na střihu
- Klipy: Freeze, Reverse, Slip, přeskládání podržením, Kopírovat jako vrstvu, Zvuk z videa, Vypnout
- Fotky jako klipy, import si pamatuje, co už přišlo
- Nastavení, O aplikaci, první spuštění, odpočet zkušební doby
- Export: rozlišení, snímky za sekundu, kodek, datový tok, odhad velikosti, sdílení
- Zvuk: odstranění šumu offline, zvuk pozpátku, waveformy
- Vrstvy: 9 režimů prolnutí, Adjust, Filtry a Transformace na vrstvách, 74 fontů a import vlastních, předvolby textů
- LOG záběry: appka se zeptá, jestli klip převést do Rec.709
- Export titulků jako SRT soubor nebo text
- Stacky jako na iPhonu 1.4: skupina klipů i s texty a videi nad nimi, otevřít a zavřít, rychlost, transformace, barvy, keyframy
- AutoZoom, stabilizace a sledování objektu pro klipy
- Maska: lidé nebo hlavní objekt, rozmazání, ztmavení nebo černobílé pozadí, offline v telefonu
- Auto Mix: zvuk vyvážený pro Instagram, TikTok, YouTube a další jedním klepnutím
- Živý komentář: nahrávání hlasu za běhu videa
- Efekty: Camera Shake s motion blurem, Mosaic Blur, VHS (i na obrázcích), filtr VHS
- Přechody: Flash, Shake, Light Leak, Glitch; Zoom, Slide a Pop s rychlou křivkou a motion blurem
- Video a obrázky v horních stopách jako plnohodnotný klip: stejná lišta jako klip, přesun do hlavní stopy a zpět
- Vzhled jako na iPhonu: písmo, posuvníky s kuličkou, přepínače, panely, ikony
- Opravy: náhled po úpravách už nezůstane na starém obrázku, poměr stran 1:1 v náhledu, filtr už neshodí přehrávač, export s otočeným klipem
## Video v horních stopách (rozpracováno, větev `v1.4-tracks`, půjde do 1.4)

NEW (návrh, EN)
- Video is video wherever it sits: a video in an upper track gets the same tools as a clip, in the same order.
- AutoZoom, Fill / Fit, Effects (Camera Shake, Mosaic, VHS), Reverse, Freeze and Stabilize for videos and pictures in upper tracks.
- Keyframe Adjust on layers, like on clips: color and effects change over time.
- Speech cleanup, sound fades, Keep pitch, Remove silence and Sound from video for videos in upper tracks.
- Move a video down into the main track, or a clip up into a layer, with one tap.

NOVĚ (návrh, CS)
- Video je video, ať leží kdekoli: video v horní stopě má stejné nástroje jako klip, ve stejném pořadí.
- AutoZoom, Vyplnit / Přizpůsobit, Efekty (Camera Shake, Mosaic, VHS), Pozpátku, Freeze a Stabilizace pro videa a obrázky v horních stopách.
- Keyframy pro Adjust u vrstev jako u klipů: barvy a efekty se mění v čase.
- Úklid hlasu, náběh a doznění zvuku, Zachovat výšku tónu, Odstranit ticho a Zvuk z videa pro videa v horních stopách.
- Video jedním klepnutím dolů do hlavní stopy, klip nahoru do vrstvy.

## 1.4 (rozpracováno, větev `v1.4`)

Obsahuje i všechno z 1.3.2 (sloučeno 2026-11-29).

NEW IN 1.4 (zatím, EN)
- Auto Mix: one tap balances your voice, music and sound effects, and makes the export just right for Instagram, TikTok, YouTube and more.
- Record a voiceover live while your video plays, with a 3-2-1 countdown.
- Export your captions: share them as an .srt file or copy the words as plain text.
- Stacks hold your texts, pictures and videos too: move, zoom and keyframe the whole thing in one piece.
- See the sound of every clip: a waveform along the bottom of the clips in the timeline.
- Stack a single clip with your texts and pictures, and a second tap on a Stack opens its quick menu.
- Trimming a Stack keeps its texts on the frames they belong to.
- Auto Mix in one tap: pick the platform and it's done. Effects sit under your voice, nothing jumps out, muted clips stay muted.
- Voiceover always records with the iPhone's own mic, headphones just play the video in full quality.
- Effects: Camera Shake (handheld, impact or earthquake, with real motion blur) and Mosaic Blur. One per clip, it remembers your last settings.
- Zoom, Slide and Pop transitions are rebuilt: a snappy move with real motion blur. Set how snappy and how much blur.
- New transitions: Flash, Shake (with real motion blur), Film Light Leak and Glitch. Each one remembers your last settings.
- VHS Overlay effect: scanlines, tape static, the rolling tracking band, a shaky picture, bleeding colors and PLAY / REC with a date stamp. Plus a new VHS filter for washed out tape colors.
- Shot in Apple Log (iPhone or Blackmagic Camera)? BOMBOCUT spots it on import and can turn it into normal colours right away. Or leave it flat and grade it yourself.

NOVINKY V 1.4 (zatím, CS)
- Auto mix: jedním klepnutím vyvážíš hlas, hudbu a zvukové efekty a export bude přesně akorát pro Instagram, TikTok, YouTube a další.
- Namluv komentář živě, zatímco se video přehrává, s odpočtem 3-2-1.
- Export titulků: sdílej je jako soubor .srt, nebo zkopíruj slova jako text.
- Skupiny teď drží i texty, obrázky a videa: posuň, přibliž a animuj celek najednou.
- Uvidíš zvuk každého klipu: křivka zvuku ve spodní části klipů v timeline.
- Skupinu uděláš i z jednoho klipu s texty a obrázky, druhé klepnutí na skupinu otevře její rychlé menu.
- Při zkracování skupiny zůstanou texty na snímcích, ke kterým patří.
- Auto mix na jedno klepnutí: vyber síť a je hotovo. Efekty sedí pod hlasem, nic nevyskočí, ztlumené klipy zůstanou ztlumené.
- Komentář se nahrává vždy mikrofonem iPhonu, sluchátka jen přehrávají video v plné kvalitě.
- Efekty: Třesení kamery (z ruky, náraz nebo zemětřesení, se skutečným rozmazáním pohybu) a Mozaika. Jeden na klip, pamatuje si tvoje poslední nastavení.
- Natáčíš v Apple Log (iPhone nebo Blackmagic Camera)? BOMBOCUT to při importu pozná a hned převede na normální barvy. Nebo to nech ploché a nabarvi si to sám.
- Efekt VHS: řádky, šum z kazety, ujíždějící pruh trackingu, třesoucí se obraz, rozpité barvy a PLAY / REC s datem. A nový filtr VHS pro vybledlé barvy z kazety.
- Nové přechody: Záblesk, Třes (se skutečným motion blurem), filmový Light leak a Glitch. Každý si pamatuje tvoje poslední nastavení.
- Přechody Zoom, Posun a Pop jsou předělané: ostrý pohyb se skutečným motion blurem. Nastavíš si ostrost pohybu i sílu bluru.

## 1.3.2 (rozpracováno, z commitů na `main`)

NEW IN 1.3.2 (návrh, EN)
- Captions: snapping, turn off a single line, pick which captions track
- Disable any clip, layer, sound or captions track
- Battery saver setting
- Files import skips clips you already brought in
- Full screen turns sideways with your iPhone for horizontal videos
- A tap on an empty spot in the timeline deselects everything, a tap on the preview plays even over a text
- Fixes: captions crash on longer videos on some iPhones, an export that could get stuck, sound of muted clips

NOVINKY V 1.3.2 (návrh, CS)
- Titulky: přichytávání, vypnutí jednoho řádku, výběr stopy titulků
- Vypnutí libovolného klipu, vrstvy, zvuku nebo stopy titulků
- Šetřič baterie
- Import ze Souborů přeskočí klipy, které už v projektu jsou
- Celá obrazovka se u vodorovných videí otočí s iPhonem
- Klepnutí do prázdné timeline zruší výběr, klepnutí do náhledu pustí video, i když je pod prstem text
- Opravy: pád titulků u delších videí na některých iPhonech, export, který se mohl zaseknout, zvuk ztlumených klipů
