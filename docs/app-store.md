# App Store a TestFlight

## Listing a promo texty

Aktuální texty (popis, klíčová slova, promo text EN + CS) zatím žijí v claude.ai Projektu Bombocut. Až se zkopírují do `BOMBOCUT/project-docs/`, patří sem.

Pravidlo: s každou odeslanou verzí dodat App Store promo text EN + CS a krátký blok "NEW IN 1.x" (viz [changelog.md](changelog.md)). Promo text vždycky vyjmenuje nové funkce (Krystof, 2026-12-25), ne jen cenu a zkušební dobu.

Pravidlo pro Update post (carousel, stories; Krystof, 2026-12-26, platí od 1.6): každá stránka s funkcí ukáže náhled přímo v rozhraní Bombocutu (přehrávač, timeline, spodní lišta, panel té funkce). Může být zjednodušené, ale musí vypadat jako appka, aby bylo jasné, kde to je a jak to funguje. Animace zůstávají.

## Nahrání z Mac Studia (`upload.sh`)

Ověřeno 2026-11-29 (1.3.2, build 2611291402): `./upload.sh` udělá archive, podepíše a nahraje bez klikání v Xcode.
- Podepisuje certifikát "Apple Distribution: KRYSTOF KRECHLER" (bez Š), vytvořený 2026-11-29 v Xcode (Settings, Accounts, Manage Certificates, +).
- Starý certifikát "KRYŠTOF" (s Š) Apple odmítne s "Invalid Signature". Kdyby se Xcode vrátil k němu, v Manage Certificates ho smazat.
- Logy každého nahrání jsou v `build/upload-*/` (mimo git).
- Chyba "Failed to Use Accounts / App Store Connect access is required" (2026-11-29): Xcode ztratil přihlášení. Krystof otevře Xcode, Settings, Apple Accounts a klikne na svůj účet (stačilo otevřít detail s týmem KRYSTOF KRECHLER). Pak znovu jen odeslat hotový archiv: `xcodebuild -exportArchive -archivePath build/upload-.../Bombocut.xcarchive -exportOptionsPlist Config/ExportOptions.plist -exportPath build/upload-.../export -allowProvisioningUpdates`.

## API klíč místo přihlášení v Xcode (aby nahrávání nepadalo)

Přihlášení Xcode k App Store Connect čas od času samo vyprší (2026-11-29: "Failed to Use Accounts"). API klíč nevyprší, `upload.sh` ho použije, když ho na Macu najde. Klíč a jeho čísla nikdy nepatří do gitu.

Krystof jednou (asi 5 minut):
1. https://appstoreconnect.apple.com, Users and Access, záložka Integrations, App Store Connect API, Team Keys, tlačítko +.
2. Jméno např. "Mac Studio upload", role **App Manager**, Generate.
3. **Download API Key** (soubor `AuthKey_XXXXXXXXXX.p8`, jde stáhnout jen jednou). Ulož ho do složky `~/.appstoreconnect/private_keys/` na Mac Studiu.
4. Ze stejné stránky opiš **Key ID** (u klíče) a **Issuer ID** (nahoře nad seznamem klíčů) a napiš je Claudovi. Claude vytvoří `~/.appstoreconnect/bombocut.env` (mimo repo):
   `ASC_KEY_ID=...` a `ASC_ISSUER_ID=...`
5. Hotovo: `./upload.sh` vypíše "Signing in with the App Store Connect API key."

Bez klíče `upload.sh` dál používá přihlášení z Xcode (Settings, Apple Accounts).

**Co testovat (What to Test):** od 2026-12-03 `upload.sh` po nahrání počká, až Apple build zpracuje, a vyplní do TestFlightu text z `docs/co-testovat.md` (skript `tf-what-to-test.py`, přes API klíč, bez Python balíčků). Soubor před každým nahráním přepiš na úplný seznam toho, co v buildu vyzkoušet. Dodatečně: `./tf-what-to-test.py ČÍSLO_BUILDU`.

Stav: klíč je na Mac Studiu nastavený a ověřený (2026-11-29, podpis exportu přes klíč prošel). Když se klíč v App Store Connect zruší nebo vymění, zopakovat kroky 1 až 4.

## Release checklist

1. Na správné větvi zvednout `MARKETING_VERSION` v `project.yml` (commit "Version 1.x").
2. CI "Build iPhone app" zelené (GitHub Actions).
3. Zápis do [changelog.md](changelog.md): update log EN + CS, bez emoji, odrážky "-".
4. `./upload.sh` na Mac Studiu: vyrobí build s novým číslem a pošle ho do App Store Connect (jde i přes Remote Control z iPhonu). Ručně přes Xcode: krok 3 níže.
5. App Store Connect: "What's New", promo text EN + CS, screenshoty z `BOMBOCUT/assets/BOMBOCUT-store-art/`.
6. Zápis do [decisions.md](decisions.md), pokud se něco rozhodlo.

---

Původní návod z `BETA.md` (beta a první nahrání do App Store Connect):

# Bombocut open beta (TestFlight)

Everything in the app is ready for an open beta: TestFlight builds go through the same trial and paywall as the App Store (App Review runs in the same sandbox, so a free beta would hide the purchases from the reviewer); purchases in TestFlight cost nothing, so testers just start the trial or tap Buy, the privacy manifest is in, encryption is declared as "none", and every archive gets a new build number automatically.

What is left needs your Apple account. About 30 minutes, then Apple's beta review (usually under a day).

## 1. Apple Developer Program (once)

TestFlight needs the paid membership (99 USD / year): https://developer.apple.com/programs/enroll/
If you enroll as an individual, the App Store shows your name as the seller.

### After enrolling: switch Xcode to the paid team (once)

Your earlier runs used the free "Personal Team", and `update.sh` remembered it in `Config/Local.xcconfig`.

1. In Terminal: `rm ~/strih/Config/Local.xcconfig`
2. Open the project in Xcode → target **Bombocut** → **Signing & Capabilities** → Team: pick your name **without** "(Personal Team)".
3. Run `~/strih/update.sh` (it saves the new team), then ▶ once on your iPhone to check it still installs.

## 2. Create the app in App Store Connect (once)

https://appstoreconnect.apple.com → Apps → **+** → New App

| Field | Value |
|---|---|
| Platform | iOS |
| Name | BOMBOCUT (all caps is the brand, same as in the app; must be unique on the App Store; if taken, e.g. "BOMBOCUT: Video Editor") |
| Primary language | English (U.S.) (Czech gets added as a localization later) |
| Bundle ID | cz.krechler.bombocut (it appears in the list after the first Xcode run with your paid team; if not, register it under Certificates, Identifiers & Profiles → Identifiers) |
| SKU | bombocut |
| User access | Full access |

Then in the app: **App Privacy** → Get Started → "No, we do not collect data from this app" → Publish.

## 3. Upload a build from Xcode

1. Run `~/strih/update.sh`.
2. In Xcode, pick **Any iOS Device (arm64)** at the top (not your iPhone).
3. **Product → Archive**. When it finishes, the Organizer opens.
4. **Distribute App → App Store Connect → Distribute** (automatic signing and defaults are fine).
5. After 5 to 20 minutes the build shows in App Store Connect → TestFlight. It should not ask about export compliance: the app already declares that it uses no non-exempt encryption.

Every run of `update.sh` sets a new build number (date and time), so run it before each archive and you can upload again any time without touching settings.

### If the upload fails with "Invalid Signature (90035)"

That was an Apple bug with team names that have letters like Š (Apple reproduced it, FB24633162). The team is renamed to "KRYSTOF KRECHLER" now (2026-11-04): delete the old Apple Distribution certificate once (Xcode → Settings → Accounts → your team → Manage Certificates → right click → Delete Certificate) and Xcode makes a new one with the new name, so the normal upload above works. Only if it still fails, upload this way:

1. Organizer: select the archive → **Distribute App → Custom → App Store Connect → Export** → save it (Desktop is fine).
2. Terminal: `~/strih/fix-upload.sh` and drag the exported `Bombocut.ipa` into the Terminal window before pressing Enter. It signs the app again, naming the team by its ID instead of by name, and writes `Bombocut-fixed.ipa` next to it.
3. **Transporter** app (free on the Mac App Store): sign in with your Apple ID, drag `Bombocut-fixed.ipa` in, press **Deliver**.

(Apple renamed the team to "KRYSTOF KRECHLER" on 2026-11-04, so this should no longer be needed.)

## 4. TestFlight: test information (once)

App Store Connect → TestFlight → **Test Information**. Paste:

**Beta App Description (English)**

> BOMBOCUT is a video editing app for iPhone, made by a filmmaker in Czechia. Auto subtitles in 25 languages are made on your iPhone, offline: no cloud, no account, no data collection. Fast speed curves with smooth slow motion and motion blur, keyframes, text and overlays with blend modes, subject masks, stabilization and subject tracking, and full export control (resolution, fps, bitrate, HEVC). Everything is free while in beta.

**Beta App Description (Czech, add Czech under localizations)**

> BOMBOCUT je aplikace na střih videa pro iPhone od filmaře z Česka. Automatické titulky ve 25 jazycích vznikají přímo v iPhonu, offline: žádný cloud, žádný účet, žádné sbírání dat. Rychlostní křivky s plynulým zpomalením a motion blurem, keyframy, texty a překrytí s režimy prolnutí, maska objektu, stabilizace a tracking a plná kontrola exportu (rozlišení, fps, bitrate, HEVC). Během bety je všechno zdarma.

**Feedback Email**: your email (required by Apple, testers can write to it).

**Marketing URL**: optional, leave empty.

**Privacy Policy URL**: the public link of the "Bombocut Privacy" page (see the end of this file).

**Beta App Review information**: your name, phone, email. Sign-in required: **No**. Notes:

Od 1.5.2 platí text ze sekce "Nový začátek v 1.5.2" níže, stejný pro betu i pro App Store.

## 5. Open beta: public link

TestFlight → **External Testing** → **+** → group name "Open beta" → add the build → fill **What to Test** → Submit for Review. After Apple approves it (usually within a day), open the group → **Public Link** → Enable. Set a tester limit if you want (max 10,000).

**What to Test (English)**

> Thanks for testing! Most useful right now:
> 1. Auto subtitles in your language: are the words and the timing right?
> 2. Transitions between clips (crossfade, zoom, slides, smooth cut): do they look smooth?
> 3. Speech (select a clip → Speech): remove noise and voice enhancer on a noisy talking clip.
> 4. Stabilize on shaky handheld footage, Smooth and Locked.
> 5. Long exports with motion blur, and anything that crashes, freezes or feels slow.
> Take a screenshot in the app and tap Share Beta Feedback. Every message gets read.

**What to Test (Czech)**

> Díky, že testuješ! Teď nejvíc pomůže:
> 1. Automatické titulky v tvém jazyce: sedí slova a časování?
> 2. Přechody mezi klipy (prolínačka, přiblížení, posuny, plynulý střih): vypadají plynule?
> 3. Řeč (vyber klip → Řeč): odstranění šumu a vylepšení hlasu na hlučném klipu s mluvením.
> 4. Stabilizace na roztřeseném záběru z ruky, Plynule i Zamčeno.
> 5. Dlouhé exporty s motion blurem a cokoli, co spadne, zamrzne nebo je pomalé.
> Udělej v aplikaci screenshot a klepni na Sdílet zpětnou vazbu k betě. Čteme každou zprávu.

Where to share the link: your Instagram (PVP), BMX and filmmaker friends, Czech and Slovak creator groups, and communities for the languages the big apps skip (Baltic, Balkan, Hungarian, Greek, Maltese editors).

## 6. Later, for the App Store release (not needed for the beta)

- In-app purchases: `cz.krechler.bombocut.trial` (non-consumable, price 0, "7-day Free Trial") and `cz.krechler.bombocut.full` (non-consumable, 9.99 od 2026-11-29, dřív 149 Kč, Family Sharing on).
- Screenshots (6.9" and 6.5"), description, keywords, age rating, EU trader status (DSA).
- Support URL and the in-app Send feedback address.

## Nový začátek v 1.5.2: poznámka pro App Review a texty (připravené 2026-12-23, zveřejnit až s verzí)

Od 2026-12-24 platí texty v [release-1.5.2.md](release-1.5.2.md), jsou i v App Store Connect.

Od 1.5.2 se okno Applu při prvním spuštění neukáže. 7 dní začíná až po prvním hotovém videu. Recenzent proto musí vědět, kde nákupy najde. Vložit do App Review Information > Notes (a do Beta App Review):

> No account needed. The app opens straight into the editor, nothing is purchased at launch.
>
> Where the in-app purchases are: on the home screen tap the gear (Settings), then "Your BOMBOCUT". There you find "Start 7 free days" (cz.krechler.bombocut.trial, the free non-consumable "7-day Free Trial"), "Buy for ..." (cz.krechler.bombocut.full, the one-time unlock) and "Restore purchase". Restore purchase is also in About (the i on the home screen).
>
> The usual way: editing and the first exported video need nothing. When the first export is finished and you tap OK, the app offers the 7 free days. Before Apple's purchase sheet it says how long they are, the full price afterwards, and what stops working (editing; projects can still be exported). "Not now" keeps the editor open and the same offer comes before the next export. After the 7 days the app asks for the one-time purchase.
>
> Subtitles: add any video with speech and tap Captions. The first time the app asks for your subtitle languages and downloads the speech model (about 650 MB) from Hugging Face once, then subtitles run offline.

Popis v App Storu, odstavec o placení (dnešní "PAY ONCE / ZAPLATÍŠ JEDNOU" vyměnit, zbytek popisu zůstává):

> PAY ONCE
> Edit as long as you like and export your first video for free. Then you get 7 days with everything, free too. After that, buy BOMBOCUT once, or don't. Nothing is ever charged by itself. No subscription, no ads, nothing locked, all updates included.

> ZAPLATÍŠ JEDNOU
> Stříhej, jak dlouho chceš, a první video vyexportuj zdarma. Potom máš 7 dní se vším, taky zdarma. Pak si BOMBOCUT jednou koupíš, nebo ne. Samo se nikdy nic nestrhne. Žádné předplatné, žádné reklamy, nic zamčeného, všechny updaty v ceně.

Promo text (limit 170 znaků):

> NEW: Wiggle, Paper Texture and real tape VHS, hand-drawn GIFs, Sony S-Log3, Sound Library, automatic censor and stackable effects. Pay once, no subscription.

> NOVĚ: Wiggle, Textura papíru a VHS jako z kazety, kreslené GIFy, Sony S-Log3, Knihovna zvuků, automatická cenzura a efekty přes sebe. Platíš jednou, bez předplatného.

Web podpory (`docs/index.html`) je přepsaný ve `v1.5`. Na web jde, až se soubor dostane na `main` (udělat ve chvíli vydání 1.5.2). Název nákupu "7-day Free Trial" v App Store Connect zůstává, tak ho Apple chce.

## Privacy policy page

A ready privacy policy (English and Czech) is published as a Claude artifact titled "Bombocut Privacy" (https://claude.ai/artifact/QACyEYJCM5LmJACkh4kxdD). Open it, Share → make the link public, and use that link as the Privacy Policy URL. It says what the app really does: nothing collected, nothing tracked, the only network use is the one-time speech model download and the App Store purchase check.

## Music (1.4): ODLOŽENO (2026-12-03)

**Odloženo 2026-12-03 (Krystof: "Robo music zatím vzdáme"):** Hudba (robo písničky) je v 1.4 vypnutá přepínačem `MusicFeature.robo = false`, kód zůstává. Proto pro 1.4 platí: `docs/privacy.html` zpátky bez hledání písniček, ShazamKitu, Poslouchej a záznamu obrazovky (datum účinnosti 2. 12. 2026 zůstává), mikrofon jen na komentář, **App Privacy štítek beze změny: "Data Not Collected", žádné Search History.** Volitelně: ShazamKit App Service u App ID v Apple Developer jde vypnout (appka ho s vypnutou Hudbou nepoužije). Níže je stav pro den, kdy se Hudba vrátí.

### Music: privacy a štítek, až se Hudba vrátí (návrh, 2026-12-02)

**Hotovo 2026-12-02 (Krystof "2 ano"):** texty jsou v `docs/privacy.html` (větev `claude/ios-robo-poslouchej`, na web jde s vydáním Music), EN i CS, upravené podle rozhodnutí "b) jen údaje" a vypnutého LRCLIB: hledání (jen hledaný text, u vybrané písničky ID kvůli údajům, žádná ukázka), poznávání písničky (ShazamKit, otisk Applu), mikrofon (komentář se ukládá, Poslouchej jen v paměti), záznam obrazovky a soubor (jen se přečte, kopie z Fotek se hned smaže). Datum účinnosti 2. 12. 2026, při vydání posunout na den vydání. Kdyby se LRCLIB zapnul, doplnit do privacy bod o LRCLIB (název, interpret, album a délka vybrané písničky). Podmínky zdrojů jsou v `docs/music-zdroje.md`.

**App Privacy štítek (App Store Connect), návrh EN:**
- Recommended (careful) answer: **Search History**, collected by third parties (Deezer, iTunes Search), *Not linked to the user*, *Not used for tracking*, purpose *App Functionality*. We never receive it, but Apple counts data that third-party services in the app receive.
- Audio Data: **not declared**. Listen keeps the sound in memory and never sends it. ShazamKit sends Apple a fingerprint; data handled by Apple's own frameworks is covered by Apple's policy (verify in Apple's App Privacy FAQ before submitting).
- Everything else stays "Not collected". Tracking: No.
- Simpler alternative if Krystof prefers: keep "Data Not Collected" (search text is not tied to the user and not kept by us). Riskier in review.

**NSMicrophoneUsageDescription (hotovo 2026-12-02):** "BOMBOCUT records your voice for a voiceover, and listens to a song you play so its robo version matches the beat. The song is only heard on your iPhone and never saved. If you turn on song recognition, only a sound fingerprint (not the sound) goes to Apple's Shazam." (CS v `cs.lproj/InfoPlist.strings`).
