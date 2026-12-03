# Rozhodnutí

Nejnovější nahoře. Formát: datum, rozhodnutí, proč.

## 2026-12-03
- **Každý TestFlight build má vyplněné "Co testovat"** (Krystof: "jde o to tam mít všechno co se má vyzkoušet"). Úplný seznam bez limitu bodů v `docs/co-testovat.md`, `upload.sh` ho přes App Store Connect API vyplní po zpracování buildu (`tf-what-to-test.py`, podpis tokenu systémovým openssl). Session, která nahrává, soubor předtím přepíše.
- **1.3.3 build 2612030839** s opravou titulků (ztlumený klip se zvukem přes Zvuk z videa, "Operace zastavena"). Starý 2612021637 se ke kontrole neposílá. Port opravy na main potřeboval vyhodit filtr robo písniček (`isRobo`), robo písničky jsou až v 1.4.

## 2026-12-02
- **1.3.3 jde ven samostatně, odeslání ke kontrole do pátku 4. 12.** (Krystof přes iOS mastera). Obsah: opravy z inboxu po 1.3.2, pády na 4 GB iPhonech a keyframy masek (bere se jako oprava, maska s keyframy dřív nic nedělala). Nic z 1.4. Texty a checklist v `app-store.md`, sekce "Release 1.3.3".

## 2026-12-01
- **Masky (ořez: obdélník, elipsa, křivka) se keyframují s klipem a Stackem** (inbox, Krystof: "vypadá to že dají, ale nic to nedělá"). Každý keyframe si pamatuje svůj ořez, mezi keyframy se plynule přelije se stejným easingem jako vzhled. Keyframy bez vlastního ořezu (starší projekty) berou pevný ořez klipu. Druh tvaru, Invert a zrcadlení se přepnou až na dalším keyframu, křivka se hýbe jen se stejným počtem bodů. Úprava ořezu s keyframy mění keyframe pod playheadem (nebo přidá nový), jako u vzhledu. Vrstvy (overlay) mají vlastní keyframy a zatím zůstávají s pevným ořezem. Android projekty se starým formátem dál otevře (neznámé klíče ignoruje), přenést na Android později.

## 2026-11-30
- **1.3.2 je venku, `main` je teď 1.3.3** (Krystof). Drobné opravy jdou na `main` do další podverze (1.3.3), novinky dál do 1.4 na `v1.4`. Opravy z `main` se slučují do `v1.4`. Sessions pro `main` se jmenují "iOS / 1.3.3 / NN / ...".
- **Malé iPhony (SE, mini, šířka 375 bodů): písmo v appce nepřeroste standardní velikost**, i když má uživatel v Nastavení zvětšené písmo. Jinak se nevejde horní lišta, popisky nástrojů ani záložky panelů (feedback uživatele s iPhonem SE 3. gen). Menší písmo z Nastavení platí dál. Větší iPhony a iPad respektují velikost písma jako dřív.
- **Pády na 4 GB iPhonech (XS, 11, 12, 13):** appka má nárok `increased-memory-limit` (iOS jí dovolí víc paměti). Model na titulky se na iPhonech pod 6.5 GB nenačítá při spuštění a po titulkách se uvolní (pomalejší start titulků, ale editor má paměť). Titulky hlídají volnou paměť (před načtením 520 MB, během poslechu stop pod 120 MB) a končí hláškou. Menší model nenasazen: Parakeet je jediný model pro 25 jazyků, menší by zhoršil titulky všem. První `./upload.sh` po téhle změně zapne nárok u App ID sám (automatické podepisování); kdyby archivace hlásila chybu profilu, zapnout "Increased Memory Limit" v developer.apple.com u App ID `cz.krechler.bombocut`.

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
