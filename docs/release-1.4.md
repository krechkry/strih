# Vydání 1.4: připraveno k odeslání

Připraveno v noci 29./30. 11. 2026 (session "iOS / 1.4 / 03 / Video v horních stopách"). Odeslání ke kontrole a vydání kliká Krystof.

## Build

- Verze 1.4, TestFlight build **2611292005** (nahraný 2026-11-29 ve 21:09 z větve `v1.4-tracks` @ `f30755d`, obsahuje celou `v1.4` + video v horních stopách).
- CI "Build iPhone app" a "Tests" zelené na commitu `cee28f8` (kód buildu je stejný, potom přibyla jen dokumentace).

## Co má Krystof udělat

1. Vyzkoušet build z TestFlightu na iPhonu: seznamy "To check on device" v `docs/1.4-backlog.md` a "Vyzkoušet na iPhonu" v `docs/tracks.md`.
2. Když je vše v pořádku, dát Claudovi OK na sloučení: `v1.4-tracks` do `v1.4`, a `v1.4` do `main` (podle plánu až po vydání 1.3.2). Před odesláním do App Store má být kód na `main`.
3. App Store Connect, verze 1.4: vybrat build, vložit "What's New" a promo text níže (EN i CS), Add for Review.

## Promo text (max 170 znaků)

EN:
Auto Mix in one tap, live voiceover, VHS and Camera Shake effects, new transitions, Apple Log support, and layers that edit just like clips. Still no subscription.

CS:
Auto mix na jedno klepnutí, živý komentář, efekty VHS a Třesení kamery, nové přechody, Apple Log a vrstvy, které se střihají jako klipy. Pořád bez předplatného.

## What's New / Co je nového (krátký blok "NEW IN 1.4")

EN:
NEW IN 1.4
- Auto Mix: one tap balances your voice, music and effects, just right for Instagram, TikTok and YouTube
- Record a voiceover live while your video plays, with a 3-2-1 countdown
- Video is video wherever it sits: videos in upper tracks get every clip tool, from Effects, Reverse and Freeze to Stabilize and speech cleanup
- Effects: Camera Shake, Mosaic Blur and VHS Overlay, plus a VHS filter
- New transitions: Flash, Shake, Light Leak and Glitch. Zoom, Slide and Pop rebuilt with real motion blur
- Stacks hold your texts, pictures and videos too
- Shot in Apple Log? BOMBOCUT turns it into normal colors on import
- Export your captions as an .srt file

CS:
NOVINKY V 1.4
- Auto mix: jedním klepnutím vyvážíš hlas, hudbu a efekty, přesně akorát pro Instagram, TikTok a YouTube
- Namluv komentář živě, zatímco se video přehrává, s odpočtem 3-2-1
- Video je video, ať leží kdekoli: videa v horních stopách mají všechny nástroje klipu, od Efektů, Pozpátku a Freeze po Stabilizaci a úklid hlasu
- Efekty: Třesení kamery, Mozaika a VHS, k tomu filtr VHS
- Nové přechody: Záblesk, Třes, Light leak a Glitch. Zoom, Posun a Pop předělané se skutečným motion blurem
- Skupiny drží i texty, obrázky a videa
- Natáčíš v Apple Log? BOMBOCUT to při importu převede na normální barvy
- Export titulků jako soubor .srt

Celý podrobný seznam je v `docs/changelog.md` (sekce 1.4 a Video v horních stopách).

## Stav (doplňuje Claude)

- [x] TestFlight build 2611292005 nahraný (2026-11-29 21:09)
- [x] Promo text a What's New EN + CS
- [x] CI zelené na kódu buildu
- [ ] Krystof: test na iPhonu
- [ ] Krystof: OK na sloučení do `v1.4` a `main`
- [ ] Krystof: odeslání v App Store Connect
