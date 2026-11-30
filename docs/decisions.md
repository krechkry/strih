# Rozhodnutí

Nejnovější nahoře. Formát: datum, rozhodnutí, proč.

## 2026-11-30
- **Android dohání iPhone 1.3.2 po blocích** ve vnořených sessions "Android / 1.3.2 / NN / téma", rodič "Android / 1.3.2 / Android verze" slučuje a hlídá CI. Novinky 1.4 až potom.
- **Android se staví a testuje jen v CI** (cloud nemá Android SDK). Screenshoty z emulátoru a chyby kompilace jdou do větve `screenshots/<větev>`.
- **Fotky v projektu se ukládají stejně jako na iOS** (60 s video po 1 snímku + `still`), aby projekty a .bbc šly otevřít na obou. Android ale přehrává samotný obrázek, jinak by texty a přechody přes fotku běžely 1 snímkem za sekundu.
- **Zvuk z videa na Androidu odkazuje na samotné video** (iOS píše nový zvukový soubor). Obě appky otevřou projekty té druhé.
- **Blend módy vrstev se na Androidu ukládají, ale zatím kreslí jako Normal** (potřebují vlastní shader).

## 2026-11-29
- **Nahrávání do TestFlightu přes App Store Connect API klíč** (role App Manager), ne přes přihlášení v Xcode, které samo vyprší. Klíč a jeho čísla jsou jen na Mac Studiu v `~/.appstoreconnect/`, nikdy v gitu.
- **Nahrávání do TestFlightu z Mac Studia** přes `./upload.sh` (xcodebuild, bez Xcode GUI). Nový distribuční certifikát bez Š, starý cloudový s Š Apple odmítal.
- **Cena zvednutá na 9.99** (jednorázově, dřív 149 Kč). Krystof změnil v App Store Connect.
- **Kontext žije v repu**, ne v next-chat dokumentech: `CLAUDE.md` + `docs/`. Aby se nic neztrácelo v chatech.
- **Workflow:** kód v Code session na Mac Studiu ve složce `strih`, jedna session na jeden úkol. Byznys, marketing, App Store texty a rozhodování v chatech v claude.ai Projektu Bombocut.
- **Zálohy:** GitHub (kód + docs), Mac Studio (pracovní kopie), Time Machine (celá složka `CLAUDE AI`). Velké soubory (`assets/`, `backups/`) nejsou v gitu.
- **Větve:** `main` = opravy 1.3.2, `v1.4` = velké novinky. Na `main` se smí pushovat rovnou.

## 2026-11-28
- **1.4 na vlastní větvi** `v1.4`, aby opravy 1.3.x mohly jít ven bez nedodělaných novinek.

## 2026-11-23
- **3D:** jen trackball, živé keyframování z trackballu odstraněno (Krystof: glitchy, teď ne).

## 2026-11-04
- **Apple tým přejmenován na "KRYSTOF KRECHLER"** kvůli chybě Apple s písmenem Š v názvu týmu (FB24633162). Obejití přes `fix-upload.sh` by už nemělo být potřeba.

## 2026-10-23
- **Paywall v každém store buildu, i v TestFlightu.** App Review běží ve stejném sandboxu, beta zdarma by recenzentovi schovala nákupy.

## 2026-10-21 (overnight, podrobně v [archive/2026-10-21-overnight.md](archive/2026-10-21-overnight.md))
- Výběr jen v timeline, žádné klepnutí do náhledu pro výběr ("nehádat").
- Průhledné video jako HEVC s alfa kanálem (.mov), ne PNG sekvence ani GIF.
- "Keyframe" a "Motion blur" zůstávají v češtině anglicky, tak to říkají čeští střihači.
- Stabilizace a tracking nejsou v Apply to, měří se pro každý klip zvlášť.
