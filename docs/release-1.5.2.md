# Release 1.5.2

Stav (2026-12-25):
- [x] Build 2612250343 v TestFlightu (z `v1.5` na 8570f71b, 2026-12-25): proti 2612242107 navíc štítek NEW / NOVÉ u nových funkcí (48). CI na tom commitu zelené: iPhone, Tests, Android, Parity
- [x] Build 2612242107 v TestFlightu (z `v1.5` na 7f3c55a3, 2026-12-24): proti 2612232116 navíc oprava náhledu, který nejde přehrát (47), hlasitost klipů a čtyři opravy prvního spuštění (46)
- [x] CI zelené na 7f3c55a3: iPhone, Tests, Android
- [x] Verze 1.5.2 založená v App Store Connect: build 2612250343, promo text, What's New a popis pro cs, en-US, en-GB, en-AU, poznámka pro App Review. S novým buildem zpětně přečteno a sedí. Neodesláno
- [x] Vydání po schválení je automatické (Krystof to při odeslání přepnul z ručního)
- [ ] Krystof: vyzkoušet build na iPhonu
- [x] Krystof: Add for Review, Submit (2026-12-25, čeká na kontrolu Applu)
- [ ] Jakmile Apple 1.5.2 schválí a sama vyjde: Claude hned dá na `main` nový web podpory a zásady soukromí (stačí `docs/index.html` a `docs/privacy.html` z `v1.5`, v zásadách nastavit datum vydání)
- Celé sloučení `v1.5` do `main` vydání nebrzdí. Zkouška 2026-12-24: kolize v `Speech.swift`, `CaptionSoundTests.swift` (stejná oprava titulků udělaná v obou větvích), `tf-what-to-test.py` a v dokumentaci, potřebuje vlastní práci

Screenshoty a adresy zůstávají z 1.5.1. Klíčová slova jsou nová, viz níže. Názvy nákupů se nemění.

## Promo text (max 170 znaků)

EN:
```promo-en
NEW: Real tape VHS, Wiggle, Paper Texture, hand-drawn GIFs, S-Log3, Sound Library, auto face/body censor, stackable effects. One week free, pay once, no subscription.
```

Krystofovo znění, stejné pro USA, Británii i Austrálii. České znění je taky jeho (2026-12-25).

CS:
```promo-cs
NOVĚ: VHS efekt, Wiggle, Textura papíru, kreslené GIFy, S-Log3, Knihovna zvuků, autocenzura obličeje/těla, vrstvení efektů. Týden zdarma, platíš jednou, bez předplatného.
```

## Klíčová slova (max 100 znaků, změna 2026-12-25)

Bez slov z názvu a podtitulu, bez opakování, bez jmen konkurence. Vybraná podle našeptávače App Storu a síly konkurence: malá appka má šanci u konkrétních věcí (remove silence, blur face, chroma key, captions), ne u "video editor". USA čte jen en-US. Austrálie čte en-AU i en-GB, proto má en-AU jiná slova. Háčky a čárky nevadí.

- en-US: `captions,subtitles,silence,remover,blur,face,green,screen,chroma,key,beat,sync,keyframe,merge,trim`
- en-GB: `captions,subtitles,silence,remover,blur,face,green,screen,chroma,key,beat,sync,keyframe,merge,trim`
- en-AU: `slow,motion,reverse,speed,ramp,translate,offline,cut,crop,vhs,gif,lut,colour,grading,transitions`
- cs: `střih,stříhání,videa,titulky,přechody,zpomalení,úprava,upravit,spojit,efekty,filtry,stabilizace,film`

Předtím (1.5.1, kdyby se vracelo):

- en-US: `video,edit,captions,offline,cut,edit,slow motion,keyframe,transition,stabilize,mask,tracking,4k`
- en-GB: `subtitles,captions,offline,cut,trim,slow motion,keyframe,transition,stabilise,mask,tracking,4k`
- en-AU: `lut,filters,colour grading,montage,vlog,speed ramp,motion blur,noise removal,translate,crop,avchd`
- cs: `editor,editace,stříhání,zpomalení,keyframe,přechody,stabilizace,maska,tracking,4k,film,titulky,ceske`

## Podtitul (max 30 znaků)

- cs: `Profi střih bez předplatného` (schválil Krystof 2026-12-25, předtím anglicky)
- en-US, en-GB, en-AU: `Pro features, no subscription.` (beze změny)

## What's New (max 4000 znaků)

EN:
```new-en
Thanks for all the feedback! 1.5.2 is bigger than its number: new effects, Sony S-Log3, hand-drawn GIFs and a lot of fixes.

NEW IN 1.5.2
- Your first video is free: edit as long as you like and export it. Only then do your 7 free days start.
- New effects: Wiggle (the picture moves like a hand-drawn animation), Paper Texture (grain, folds and stains of real paper), Gaussian Blur and Invert Color.
- VHS Overlay is built anew and looks like a real tape: bleeding colors, jitter, dropouts, and the date and time your clip was shot.
- Save a whole stack of effects to Favorites and use it in any project.
- Sony S-Log3 is recognised on import, like Apple Log, and turned into normal colors. Its 10 bits are kept all the way to the conversion. New S-Log3 looks are in Filters, LOG.
- Adjustment layers can change just a part of the picture: a rectangle, an ellipse, people or the main subject. Track and keyframes move the area.
- 25 hand-drawn GIFs: circles, arrows, underlines, a highlighter, hearts, sparkles and more. They draw themselves on, in any color.
- The GIFs panel has categories and Favorites.
- Draw a mask with one finger: Crop > Curve > Draw.
- Remove silence can keep the pieces of a clip together as one Stack.
- Zoom into the preview with two fingers anywhere. The zoom stays while you work.
- Pick many clips at once: hold a clip, then slide along the timeline.

FIXES
- One damaged file no longer stops the preview for good. BOMBOCUT plays on without it and tells you which one to add again.
- Big projects with many layers and sounds need far less memory.
- Every clip keeps its own volume to the end, also in the exported video.
- Photos and GIFs you add keep their original colors, and a freeze frame matches the video next to it.
- HDR export looks like the preview.
- Captions survive cuts. Captions, texts and sounds stay in place when you change a Stack or reverse a clip.
- Layers snap exactly onto the edge of a clip.
- The transition button on a cut is much easier to hit.
- Sounds from the library that stayed silent download again when you tap them.
- Safer iCloud sync: edit the same project on two devices without internet and both versions stay.
- Your work is safer: nothing that finishes late can replace newer edits, and BOMBOCUT tells you when your iPhone is full.
```

CS:
```new-cs
Díky za všechny ohlasy! 1.5.2 je větší, než vypadá: nové efekty, Sony S-Log3, kreslené GIFy a hodně oprav.

NOVĚ V 1.5.2
- První video je zdarma: stříhej, jak dlouho chceš, a vyexportuj ho. Teprve potom začne 7 dní zdarma.
- Nové efekty: Wiggle (obraz se hýbe jako ručně kreslená animace), Textura papíru (zrno, záhyby a skvrny skutečného papíru), Rozmazání a Převrátit barvy.
- Efekt VHS je postavený znovu a vypadá jako opravdová kazeta: rozpité barvy, třesení, výpadky a datum a čas, kdy byl klip natočený.
- Celou sadu efektů si uložíš do Oblíbených a použiješ v každém projektu.
- Sony S-Log3 poznáme při importu stejně jako Apple Log a převedeme do normálních barev. Všech 10 bitů zůstane až do převodu. Nové looky pro S-Log3 jsou ve Filtrech, LOG.
- Vrstva úprav může měnit jen část obrazu: obdélník, elipsu, lidi nebo hlavní objekt. Oblast se hýbe s Trackem i keyframy.
- 25 kreslených GIFů: kruhy, šipky, podtržení, zvýrazňovač, srdíčko, jiskra a další. Samy se nakreslí, v jakékoli barvě.
- Panel GIFů má kategorie a Oblíbené.
- Masku nakreslíš jedním prstem: Oříznout > Křivka > Kreslit.
- Odstranit ticho umí nechat kousky klipu pohromadě jako jeden Stack.
- Náhled přiblížíš dvěma prsty kdekoli a přiblížení zůstane, i když pracuješ.
- Víc klipů vybereš najednou: podrž prst na klipu a přejeď po timeline.

OPRAVY
- Jeden poškozený soubor už náhled nezastaví napořád. BOMBOCUT hraje dál bez něj a řekne, co přidat znovu.
- Velké projekty s hodně vrstvami a zvuky potřebují mnohem míň paměti.
- Každý klip drží svou hlasitost až do konce, i v hotovém videu.
- Fotky a GIFy, které přidáš, si drží původní barvy a zmrazený snímek sedí k videu vedle.
- HDR export vypadá jako náhled.
- Titulky přežijí střih. Titulky, texty a zvuky zůstanou na místě, když změníš Stack nebo pustíš klip pozpátku.
- Vrstvy se přichytí přesně na okraj klipu.
- Do tlačítka přechodu na střihu se trefíš mnohem snáz.
- Zvuky z knihovny, které zůstaly němé, se po ťuknutí stáhnou znovu.
- Bezpečnější synchronizace přes iCloud: když stejný projekt upravíš na dvou zařízeních bez internetu, zůstanou obě verze.
- Tvoje práce je víc v bezpečí: nic, co doběhne pozdě, nepřepíše novější úpravy, a appka řekne, když je iPhone plný.
```

## Popis: co se mění proti 1.5.1

Zbytek popisu zůstává slovo od slova. Mění se odstavec o placení a tři řádky v části o obrazu a zvuku.

EN:
```desc-en
PAY ONCE
Edit as long as you like and export your first video for free. Then you get 7 days with everything, free too. After that, buy BOMBOCUT once, or don't. Nothing is ever charged by itself. No subscription, no ads, nothing locked, all updates included.
```

- `Filters, Apple Log looks, ...` je `Filters, looks for Apple Log and Sony S-Log3, ...`
- `Effects: Dadcam, VHS, ...` je `Effects you can stack: Dadcam, VHS, Wiggle, Paper Texture, Lens Blur, ...`
- nový řádek `GIFs: import your own, make one from a video, or use hand-drawn circles and arrows`

CS:
```desc-cs
ZAPLATÍŠ JEDNOU
Stříhej, jak dlouho chceš, a první video vyexportuj zdarma. Potom máš 7 dní se vším, taky zdarma. Pak si BOMBOCUT jednou koupíš, nebo ne. Samo se nikdy nic nestrhne. Žádné předplatné, žádné reklamy, nic zamčeného, všechny updaty v ceně.
```

- `Filtry, looky Apple Log, ...` je `Filtry, looky pro Apple Log a Sony S-Log3, ...`
- `Efekty: Dadcam, VHS, ...` je `Efekty, které jde vrstvit: Dadcam, VHS, Wiggle, Textura papíru, Rozmazání objektivu, ...`
- nový řádek `GIFy: vlastní, vyrobené z videa nebo kreslené kruhy a šipky`

## Poznámka pro App Review

```review
NEW IN 1.5.2: WHERE THE IN-APP PURCHASES ARE
No account needed. Nothing is purchased at launch: after a short welcome the app opens on the home screen and you can start editing.

On the home screen tap the gear (Settings), then "Your BOMBOCUT". There you find "Start 7 free days" (cz.krechler.bombocut.trial, the free non-consumable "7-day Free Trial"), "Buy for ..." (cz.krechler.bombocut.full, the one-time unlock) and "Restore purchase". Restore purchase is also in About (the i on the home screen).

The usual way: editing and the first exported video need nothing. When the first export is finished and you tap OK, the app offers the 7 free days. Before Apple's purchase sheet it says how long they are, the full price afterwards, and what stops working (editing; projects can still be exported). "Not now" keeps the editor open and the same offer comes before the next export. After the 7 days the app asks for the one-time purchase. Every feature is available before and during the 7 days.

HOW TO TRY IT QUICKLY
1. Create a project, add a video from Photos and export it. The offer comes after the export.
2. New effects: select the clip, tap Effects and pick Wiggle, Paper Texture, Gaussian Blur or Invert Color.
3. Captions: add any video with speech and tap Captions. The first time the app asks for your caption languages and downloads the speech model (about 650 MB) from Hugging Face once, then captions run offline.
4. The magnifying glass in the editor (top right) starts hands-on guides in a separate practice project.

Video, captions, masks, censoring and translation all run on the device, nothing is uploaded. Translation can optionally download a language model (about 35 MB per direction) from Mozilla's public servers. The sound library downloads royalty-free sounds from the developer's own public website, only when played or added. iCloud sync is optional, off on a new install, and uses the user's own iCloud. The app has no hidden features and no behavior that depends on the environment.
```
