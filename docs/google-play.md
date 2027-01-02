# Google Play

Účet, první test a vydání Android verze. Založeno 2026-12-24 (Android 1.5.2 02). Pravidla Googlu ověřená 2026-12-24 z oficiální nápovědy, odkazy jsou dole. Pravidla se mění často, před každým větším krokem ověřit znovu.

Repo je veřejné: žádné adresy, IČO, D-U-N-S, telefony, e-maily testerů ani klíče. Ty patří mimo git.

## Stav
- [x] Typ účtu: směr firemní (2026-12-24), záloha je osobní
- [x] D-U-N-S číslo: přišlo (Krystof 2027-01-02). Samotné číslo do repa nepatří
- [x] Firemní účet založený a zaplacený (Krystof 2027-01-02), status obchodníka odeslaný
- [x] Web https://krechkry.github.io/strih/ ověřený (2027-01-02). Soubor `docs/google44b327e1c07f24b9.html` na `main` nikdy nemazat, jinak ověření přestane platit
- [ ] Doklady: nahrané 2027-01-02, Google je kontroluje, výsledek přijde e-mailem, může to trvat několik dní
- [ ] Telefonní čísla: jdou ověřit až po schválení dokladů
- [ ] Po založení appky potvrdit status obchodníka i u ní a dát odkaz na podmínky používání
- [ ] Appka založená v Play Console
- [ ] První podepsaný build v interním testu
- [ ] Uzavřený test
- [ ] Vydání

## Osobní, nebo firemní účet

| | Osobní | Firemní (Organization) |
|---|---|---|
| Poplatek | 25 USD jednou, kartou na vlastní jméno, předplacená karta neprojde | stejně |
| Co chce Google | doklad totožnosti, doklad adresy, ověřený e-mail a telefon | totéž za zástupce, navíc číslo D-U-N-S, výpis z rejstříku nebo registraci k DPH, web ověřený v Search Console |
| Povinný uzavřený test | ano: aspoň 12 testerů přihlášených 14 dní v kuse, pak žádost o produkci (kontrola obvykle do 7 dní) | ne, pravidlo platí jen pro osobní účty založené po 13. 11. 2023 |
| Ověření na skutečném Androidu | ano, přes appku Play Console | ne, Google ho chce jen u osobních účtů |
| Co je veřejně vidět | jméno, e-mail, a protože appka vydělává, i celá adresa. U obchodníka i telefon | název (u živnosti jméno), D-U-N-S, adresa, e-mail, telefon |
| Změna typu později | osobní jde převést na firemní | firemní na osobní nejde, jen nový účet a převod appky |

**Doporučení:** kdo podniká na IČO, ať založí firemní účet. Adresa a telefon jsou u placené appky vidět v obou případech, a firemní účet nemá povinných 12 testerů ani ověření na telefonu. Kdo IČO nemá, zakládá osobní.

Co u firemního účtu není z oficiálních stránek jisté: jestli Google bez potíží vezme živnostníka. Nápověda mluví o firmách a organizacích a jako doklad jmenuje výpis z obchodního rejstříku, osvědčení o registraci nebo registraci k DPH. Český vývojář na živnost popisuje (srpen 2026), že mu to prošlo a appky vydal bez testerů. Je to jedna osobní zkušenost. Když jsou údaje neplatné, Google poplatek nevrací.

### Obchodník podle EU (trader)
Každý nový účet to musí vyplnit hned po založení. Mezi znaky obchodníka Google počítá placené appky a nákupy v appce, takže BOMBOCUT tomu odpovídá. Rozhoduje a odpovídá za to Krystof, dává smysl odpovědět stejně jako u Applu. Od 1. 3. 2027 uvidí adresu a telefon obchodníka lidé všude. Google se také ptá na odkaz na podmínky používání appky, ty zatím nemáme.

### Peníze
- Provize: 15 % do prvního milionu USD ročně (v nových pravidlech je to 10 % služba a 5 % platby). Do programu se musí v Play Console přihlásit (Associated developer accounts, Account Group), samo se to nestane.
- DPH za zákazníky v EU vybírá a odvádí Google.
- Výplata kolem 15. dne dalšího měsíce, na český účet (IBAN) v korunách, od 1 USD. Bankovní účet Google ověřuje, až 5 dní.
- Daň z příjmu a jestli příjem od Googlu mění něco u DPH: otázka na účetní, stejně jako u příjmů od Applu.

### Skutečný telefon (jen osobní účet)
Stačí půjčený: Android 10 nebo novější, bez rootu. Google výslovně píše, že na čísle telefonu nezáleží, jeden telefon může ověřit víc účtů a není nutné si ho nechat.
1. Na počítači v Play Console, Home, úkol "Verify that you have access to an Android mobile device", View details, QR kód.
2. Telefonem ho načíst, nainstalovat appku Play Console, přihlásit se účtem, který vývojářský účet založil.
3. Vybrat vývojářský účet, Verify. Trvá to pod minutu.
4. Potom účet z půjčeného telefonu odebrat (Nastavení, Účty).

Na odladění appky je skutečný telefon potřeba tak jako tak: seznam 31 bodů je v [android.md](android.md).

## Založení účtu krok za krokem

Vše dělá a potvrzuje Krystof sám. Claude nezadává údaje, nepotvrzuje podmínky a neplatí.

### Firemní účet
1. D-U-N-S číslo, zdarma. Nikdy za něj neplatit, ani za zrychlení. Vyhledávač na dunsnumberlookup.dnb.com může podle IČO ukázat 0 výsledků kvůli ochraně soukromí, neznamená to, že číslo není. Žádost: service.dnb.com, česká podpora, záložka Číslo D-U-N-S, Požádat o číslo D-U-N-S pro Českou republiku, Formulář (do pole Číslo organizace patří IČO). Přijde potvrzení s číslem transakce. Telefon +420 274 000 800, všední dny 8 až 16 (ověřeno na jejich webu 2026-12-24). Google počítá až s 30 dny.
2. Zkontrolovat, jak přesně má Dun & Bradstreet zapsané jméno a adresu. V Google profilu to musí být do písmene stejně.
3. Google účet, na kterém vývojářský účet poběží, s dvoufázovým ověřením. Vlastník účtu se nedá převést.
4. play.google.com/console/signup, typ Organization, vytvořit nový platební profil s D-U-N-S.
5. Jméno vývojáře pro obchod (třeba BOMBOCUT, dá se změnit), kontakty, telefon a e-mail pro veřejnost.
6. Podmínky, 25 USD.
7. Ověření: doklad totožnosti, výpis z rejstříku, web přes Search Console, telefon.

Připravit předem: platný doklad, výpis z živnostenského nebo obchodního rejstříku, platební karta na vlastní jméno (ne předplacená), Google účet s dvoufázovým ověřením (ne ten z podpory, jeho adresa je veřejná), telefon a e-mail, které můžou být veřejné. Adresa sídla bude vidět v obchodě, případnou změnu sídla vyřešit před zaplacením.

Otevřené u webu a e-mailu: Google chce web firmy ověřený v Search Console a doporučuje e-mail patřící k firmě, ne obecný. Web podpory je na github.io a e-mail na Gmailu. Ověřovací soubor na web umí přidat Claude. Jestli to Googlu stačí, nebo bude lepší vlastní doména, zatím nevíme.

### Osobní účet
Totéž bez kroků 1 a 2, typ Yourself. V kroku 7 doklad totožnosti a doklad adresy (doklad s adresou, účet za energie, výpis z banky, ne starší 90 dnů). Navíc ověření na telefonu.

Jak dlouho trvá ověření, Google u nových účtů neuvádí. Výsledek přijde e-mailem. Dokud není účet ověřený, nejde poslat appka ke kontrole.

## Checklist před uzavřeným testem

Interní test (do 100 lidí) jde pustit hned po prvním buildu, i bez hotového nastavení. Uzavřený test až po splnění všeho níže. U firemního účtu je uzavřený test dobrovolný, ale doporučený: appka na skutečném telefonu ještě neběžela.

| Co | Kdo | Stav |
|---|---|---|
| Založit appku: BOMBOCUT: Video Editor, angličtina, App, Free (nákup je uvnitř) | Krystof kliká, Claude radí | čeká na účet |
| Název balíčku `cz.krechler.bombocut` (po prvním nahrání nejde změnit) | Krystof | čeká na účet |
| Název, krátký a dlouhý popis EN a CS | Claude | návrh níže |
| Ikona 512 x 512 PNG | Claude | hotovo: `assets/google-play/icon-512.png`, stejná jako na iPhonu |
| Hlavní grafika 1024 x 500 bez průhlednosti | Claude | hotovo EN i CS, schválené 2026-12-24: `assets/google-play/en` a `cs`, bez ceny a předplatného kvůli pravidlům Googlu |
| Screenshoty z telefonu, 2 až 8, EN a CS | Claude z emulátoru | hotovo, 6 EN a 6 CS, 1080 x 1920, schválené 2026-12-24: `assets/google-play/`. Zdroje a skripty v `_work` |
| Kategorie Video Players & Editors, e-mail a web podpory | Krystof | web dnes mluví jen o iPhonu |
| Zásady soukromí (adresa) | Claude | hotovo, schválené a na webu: https://krechkry.github.io/strih/privacy.html |
| Podmínky používání (odkaz pro obchodníka) | Claude návrh, Krystof schválí | chybí |
| Reklamy: ne | Krystof | připraveno |
| Přístup pro recenzenta: bez přihlášení, poznámka o 7 dnech | Claude text | návrh níže |
| Hodnocení obsahu (dotazník IARC) | Krystof | střihač bez sdílení obsahu a chatu, na iPhonu 4+ |
| Cílové publikum: 13 a víc (bez dětí, jinak platí pravidla Families) | Krystof | doporučení |
| Bezpečnost dat: nic se nesbírá, nic se nesdílí | Krystof | odpovědi níže |
| Zvláštní oprávnění | nikdo | žádný formulář není potřeba |
| Produkt `cz.krechler.bombocut.full`, 9.99 USD, aktivní | Krystof | až po nahrání prvního buildu |
| Přihlášení k 15 % provizi, bankovní účet | Krystof | až bude platební profil |
| Testeři, i v License testing | Krystof | sbírá je na Instagramu, viz Testeři |

### Bezpečnost dat: podklad
- Úpravy, řeč, masky i překlad běží v telefonu, data zpracovaná jen v zařízení se neuvádějí.
- Internet appka používá jen ke stažení souborů: model řeči (GitHub, záložně Hugging Face), překlad (Mozilla), knihovna zvuků (náš web na GitHubu).
- Platby řeší Google Play, údaje o kartě se neuvádějí.
- Otázka nahlas Bombovi: jen rozpoznávání řeči v telefonu (on-device), jinak se tlačítko mikrofonu neukáže.
- Žádné statistiky, reklamy, účty.
- Oprávnění v ostrém buildu: internet, stav sítě, mikrofon (komentář), nákupy, a WAKE_LOCK z knihovny. Videa jdou přes systémový výběr, takže formulář pro fotky a videa odpadá.

## Pravidla pro rok 2027 (ověřeno 2027-01-02 z oficiálních stránek Googlu)

| Od kdy | Co | Bombocut |
|---|---|---|
| 15. 2. 2027 | Kód: appka s víc než 10 MB DEX musí mít aspoň 25 % v každém z údajů zmenšení, optimalizace a zamaskování (měří App bundle explorer v Play Console) | **nesplňuje**: 58 MB a R8 vypnuté. Zapnout R8 a znovu projít modely, ukládání projektů a nákup |
| 15. 2. 2027 | Paměť: 90. percentil za 7 dní u skutečných uživatelů. Popředí: telefon 4 GB 2 GB, 6 a 8 GB 2,25 GB, 12 GB 3,25 GB, 16 GB 4,25 GB. Pozadí 1 až 2 GB, obrázky v pozadí 200 MB | neznámé, změří se až na skutečných telefonech |
| 31. 8. 2027 | Play Billing 8 končí pro nové appky a aktualizace | dnes 8.3.0, do té doby přejít na 9 |
| 2027, pro Evropu bez data | Ověření vývojářů Androidu na všech telefonech | u appek z Google Play je registrace většinou automatická, po založení zkontrolovat v Play Console |
| 27. 1., 14. 4. a 25. 8. 2027 | Nová pravidla pro kontakty, polohu, SMS, AppFunctions a místní síť | netýká se, appka tahle oprávnění nemá |

- Co hrozí u kódu a paměti: Google píše varování, menší viditelnost, omezení aktualizací, odmítnutí nebo stažení. Neříká, čím začne, ani jestli to platí pro interní a uzavřený test.
- Cílová verze Androidu 36 platí, vyšší na rok 2027 zatím oznámená není.
- Poplatky v EHP, Británii a USA od 30. 6. 2026: z prvního milionu USD ročně 10 % plus 5 % za platbu přes Google, tedy 15 %. Zbytek světa podle staré tabulky (15 % z prvního milionu po přihlášení) do 30. 9. 2027. Jestli se k nižší sazbě v EHP musí přihlásit, stránka neříká, ověřit v Play Console.
- Firemní účet: pravidlo 12 testerů na 14 dní je dál jen u osobních účtů. Veřejně je vidět jméno, D-U-N-S, adresa, e-mail a telefon. Web firmy je povinný údaj, profil na sociální síti neprojde. Poplatek 25 USD se při špatných údajích nevrací.

Zdroje: [termíny](https://support.google.com/googleplay/android-developer/table/12921780), [kód a paměť](https://support.google.com/googleplay/android-developer/answer/18852573), [co hrozí](https://support.google.com/googleplay/android-developer/answer/18948494), [Billing](https://developer.android.com/google/play/billing/deprecation-faq), [poplatky](https://support.google.com/googleplay/android-developer/answer/16954621), [ověření vývojářů](https://developer.android.com/developer-verification), [údaje k účtu](https://support.google.com/googleplay/android-developer/answer/13628312).

## Technická kontrola (2026-12-24, `v1.5` na 021f3150)

V pořádku:
- `applicationId` `cz.krechler.bombocut`, `targetSdk` 36 (Google ho od 31. 8. 2026 vyžaduje), Play Billing 8.3.0 (vyžaduje se 8).
- Velikost: balík AAB 136 MB pro všechny telefony dohromady, do běžného telefonu (arm64) odhadem 111 MB. Limit je 500 MB. Model titulků (650 MB) se stahuje zvlášť.
- Nativní knihovny jsou zarovnané na 16 KB (povinné).

Chybí nebo vadí (body 1 a 2 jsou hotové, zbytek čeká na domluvu):
1. ~~Ostrý build neprojde~~ **Opraveno 2026-12-24** (novější knihovna Fragment). `gradle bundleRelease` projde i s kontrolou, 909 testů v pořádku, CI zelené. CI pořád staví jen debug, takže před každým nahráním pustit `gradle bundleRelease` tady.
2. ~~Podpis~~ **Hotovo 2026-12-24.** Ostrý build se na Mac Studiu podepíše sám, viz Podpis.
3. **Zmenšení kódu (R8) je vypnuté.** Appka má 58 MB kódu DEX. Od 15. 2. 2027 musí appky nad 10 MB splnit aspoň 25 % zmenšení, jinak to může omezit vydávání. Zapnutí potřebuje pořádné otestování (modely, ukládání projektů).
4. **Zkušebních 7 dní je kratší než 14denní test.** Testerům se osmý den zavře střih. Řešení bez zásahu do kódu: přidat je do License testing, koupí pak zadarmo. Napsat jim to do pozvánky.
5. **Záloha zkušební doby nejspíš nefunguje.** Kód počítá s tím, že začátek týdne obnoví Android Backup. Ten má limit 25 MB a při překročení nezálohuje nic, a projekty s videi leží ve stejné složce. Přeinstalace tak u většiny lidí dá nový týden. Menší projekty se naopak zálohují do Google účtu uživatele, což text "nikdy neopustí telefon" neříká. Zálohovat jen záznam o nákupu.
6. **Vrácené peníze.** Appka si zapamatuje koupi napořád, i když Google nákup později vrátí.
7. **Ikona v telefonu** není adaptivní. Ověřeno na emulátoru 2026-12-24: launcher ji zmenší na malý čtvereček v bílém kolečku. Dodělat před testem.
8. **Číslo buildu.** `versionCode` je 1 a musí s každým nahráním růst. Číslování z iPhonu (2612232116) je nad limitem 2100000000. Návrh: rok, měsíc, den, hodina, třeba 26122416.
9. **Limity paměti** od 15. 2. 2027 (u telefonu s 8 GB nejvýš 2,25 GB v popředí). Jde změřit až na skutečných telefonech.
10. **Stavový řádek ve světlém režimu telefonu.** Hodiny a baterie jsou tmavé na tmavém pozadí appky, skoro nejsou vidět (emulátor, Android 16). V tmavém režimu v pořádku. Malá oprava.
11. **Drobnosti v editoru** viděné při focení: dlaždice přechodů nemají obrázky jako na iPhonu, v titulcích je v angličtině uříznutý okraj tlačítka Presets a popisek Stacked emphasis.

### Podpis
- Play App Signing: hlavní klíč vytvoří a drží Google.
- My máme jen nahrávací klíč (upload key). Když se ztratí, Google ho umí vyměnit.
- Klíč je od 2026-12-24 na Mac Studiu mimo repo ve složce `~/.android-keys/bombocut/` (skrytá, čte ji jen Krystofův účet): `upload.jks`, `heslo.txt`, `CTI-ME.txt`. Build ho použije, když ho tam najde. Na CI není, tam zůstává ostrý build nepodepsaný. Heslo nikdy nevypisovat do chatu, logu ani gitu.
- [ ] Krystof: druhá kopie klíče a hesla ve správci hesel.
- Build k nahrání: ve složce `android/` spustit `gradle bundleRelease`, výsledek je `app/build/outputs/bundle/release/app-release.aab`.

### Otevřené: zkušební doba jako na iPhonu
iPhone od 1.5.2 spouští 7 dní až po prvním hotovém videu. Android to zatím nemá, týden začíná v úvodu. Zkušební dobu drží telefon, protože Google Play má trial jen u předplatného. Nestavět, dokud o to Krystof nepožádá. Popis v obchodě níže odpovídá dnešnímu Androidu.

## Zásady soukromí pro Android
Schválené Krystofem 2026-12-24 a venku na https://krechkry.github.io/strih/privacy.html (oddíl Android česky i anglicky, galerie a iCloud jsou označené jako iPhone a iPad). Adresa pro Play Console je tahle.

Text odpovídá kódu ve `v1.5` k tomuto dni, včetně zálohy (bod 5 výše). Když se záloha omezí jen na záznam o nákupu, odstavec o záloze přepsat.

```privacy-en
Android

Everything above about editing applies to Android too: editing, automatic captions, translation, noise removal, masks, tracking and export run on your phone. The Android app has no account, no analytics, no ads and no iCloud sync.

Videos and pictures: you pick them in Android's own picker, so BOMBOCUT only gets the files you choose and never sees the rest of your gallery. They are copied into the app's own storage. Exported videos are saved to your gallery (Movies/BOMBOCUT).

Microphone: used only when you record a voiceover or ask Bombo a question out loud, and Android asks you first. Voiceovers are stored in your project on your phone. Questions are turned into text by your phone's own on-device speech recognition and we never get the recording.

Internet: the speech model is downloaded once from GitHub (Hugging Face is the backup), translation models from Mozilla, and the sound library from our own website hosted by GitHub. Only the files are requested. These servers see your IP address, like any website.

Purchases: the one-time purchase is handled by Google Play. We never see your payment details. The free trial is counted by the app on your phone.

Backup: if you have Android's backup turned on, Android may save the app's settings and smaller projects to your own Google account, so you can restore them on a new phone. We can't see it. You can turn it off in your phone's settings.

Feedback emails: the Send feedback button adds the app version, Android version and phone model to your email. You can delete them before sending.
```
```privacy-cs
Android

Všechno o úpravách platí i na Androidu: střih, automatické titulky, překlad, odstranění šumu, masky, tracking i export běží v tvém telefonu. Appka na Androidu nemá účet, analytiku, reklamy ani synchronizaci přes iCloud.

Videa a fotky: vybíráš je v systémovém výběru Androidu, takže BOMBOCUT dostane jen soubory, které zvolíš, a zbytek galerie nevidí. Zkopíruje si je do vlastního úložiště. Hotová videa ukládá do galerie (Movies/BOMBOCUT).

Mikrofon: použije se jen, když nahráváš komentář nebo se nahlas ptáš Bomba, a Android se tě předem zeptá. Komentáře zůstávají v projektu v telefonu. Otázky převádí na text rozpoznávání řeči přímo v telefonu a nahrávku nikdy nedostaneme.

Internet: model řeči se stáhne jednou z GitHubu (záloha je Hugging Face), modely pro překlad od Mozilly a knihovna zvuků z našeho webu na GitHubu. Stahují se jen soubory. Servery vidí tvou IP adresu, jako u každé webové stránky.

Nákupy: jednorázovou koupi vyřizuje Google Play. Tvoje platební údaje nevidíme. Zkušební dobu počítá appka v telefonu.

Záloha: když máš v Androidu zapnuté zálohování, může Android uložit nastavení appky a menší projekty do tvého vlastního Google účtu, aby šly obnovit na novém telefonu. My do nich nevidíme. Vypnout to jde v nastavení telefonu.

E-maily: tlačítko pro zpětnou vazbu přidá do e-mailu verzi appky, verzi Androidu a model telefonu. Před odesláním je můžeš smazat.
```

## Texty do obchodu

Jen funkce, které Android má podle [android.md](android.md). Vynecháno proti iPhonu: iCloud, iPad, staré formáty kamer, vylepšení hlasu (Enhance), Textura papíru, plynulé zpomalení s dopočítanými snímky.

Název (max 30), EN i CS:
```name
BOMBOCUT: Video Editor
```

Krátký popis (max 80, Google doporučuje bez ceny a výzev):
```short-en
Video editor with offline captions in 25 languages, speed curves and effects.
```
```short-cs
Střih videa s offline titulky ve 25 jazycích, křivkami rychlosti a efekty.
```

Dlouhý popis (max 4000):
```full-en
Pro features, no subscription.

BOMBOCUT is a video editor for your phone, made by a filmmaker from Czechia. Editing runs on your device. No account, no ads, no data collection.

CAPTIONS
- Automatic captions in 25 languages, made right on your phone
- The speech model downloads once (about 650 MB), then works without internet
- Translate captions into other languages, offline after a small download
- Several caption tracks, each with its own style
- Edit the words, split and merge lines
- Looks, outlines, shadows, boxes and animations
- Captions can sit behind the subject
- Caption presets from classic TV subtitles to karaoke boxes and VHS titles
- Import and export captions as .srt files

EDITING
- Cut, trim, slip, roll and reorder clips on a timeline
- Precise trim: type a clip's exact length
- Beats: markers on the beats of your song, cuts snap to them
- Remove silence: cut the pauses out of talking clips in one step
- Stacks combine several clips into one
- Transitions: crossfade, slides, zooms, Flash Mask, Subject Slide In, Glitch and more
- Speed curves from 0.05x to 15x and motion blur
- Keyframes for position, scale, rotation, opacity and color, with easing
- Texts, pictures and video layers with blend modes, plus adjustment layers
- AutoZoom for an easy zoom without keyframes

LOOK AND SOUND
- Color: basic, curves, HSL and effects like bloom, halation and grain
- Filters, looks for Apple Log and Sony S-Log3, your own filters and .cube LUTs
- Chroma key for green and blue screens, subject masks and crop shapes
- Effects you can stack: Dadcam, VHS, Wiggle, Lens Blur, Camera Shake, Drop Shadow, Stop Motion and more
- Censor faces, eyes and people
- Stabilization and tracking
- GIFs: import your own, make one from a video, or use hand-drawn circles and arrows
- Remove noise from speech
- Autotune with Vocoder and Robo
- Auto Mix for Instagram, TikTok, YouTube and more
- Record a voiceover while the video plays
- Music and sounds with fades, speed, volume in dB and waveforms

EXPORT
- From 144p to 4K, up to 120 fps, HDR too, if your phone can encode it
- Pick the bitrate yourself, HEVC or H.264, or use the presets for socials

YOUR PROJECTS
- Share a whole project as one .bbc file, it opens in BOMBOCUT on iPhone too

BASIC OR PRO
Start with a simple editor, or switch on every tool. You can change it any time.

PAY ONCE
Try everything free for 7 days. After that, buy BOMBOCUT once, or don't. No subscription, no ads, nothing locked, all updates included.

BOMBOCUT is made by one filmmaker. Buying it keeps the updates coming, and your feedback actually matters.
```
```full-cs
Profi funkce. Žádné předplatné.

BOMBOCUT je střih videa v telefonu od českého filmaře. Stříhá se přímo v zařízení. Žádný účet, žádné reklamy, žádné sbírání dat.

TITULKY
- Automatické titulky ve 25 jazycích, vytvořené přímo v telefonu
- Model pro řeč se stáhne jen jednou (asi 650 MB), pak funguje bez internetu
- Překlad titulků do dalších jazyků, offline po malém stažení
- Víc stop titulků, každá s vlastním stylem
- Úprava textu, rozdělení a spojení řádků
- Vzhledy, obrysy, stíny, boxy a animace
- Titulky můžou být i za postavou
- Presety titulků od klasických televizních po karaoke boxy a VHS titulky
- Import a export titulků jako soubor .srt

STŘIH
- Stříhání, zkracování, slip, roll a přeskládání klipů na časové ose
- Přesné stříhání: napíšeš přesnou délku klipu
- Beaty: značky na beatech písničky, střihy se na ně přichytí
- Odstranit ticho: pauzy z mluvených klipů vystřihneš jedním krokem
- Skupiny spojí víc klipů do jednoho
- Přechody: prolínačka, posuny, zoomy, Maska osoby, Vjezd postavy, Glitch a další
- Křivky rychlosti od 0,05x do 15x a motion blur
- Keyframy pro pozici, velikost, otočení, průhlednost a barvu, s nastavitelnou plynulostí
- Texty, obrázky a video vrstvy s režimy prolnutí a vrstvy úprav
- AutoZoom: zoom efekt bez keyframů

OBRAZ A ZVUK
- Barvy: základ, křivky, HSL a efekty jako bloom, halace a zrno
- Filtry, looky pro Apple Log a Sony S-Log3, vlastní filtry a LUTy .cube
- Klíčování barvy pro zelená a modrá plátna, masky postavy a tvary ořezu
- Efekty, které jde vrstvit: Dadcam, VHS, Wiggle, Rozmazání objektivu, Třesení kamery, Stín, Stop motion a další
- Cenzura obličejů, očí a lidí
- Stabilizace a tracking
- GIFy: vlastní, vyrobené z videa nebo kreslené kruhy a šipky
- Odstranění šumu z řeči
- Autotune s Vocoderem a Robo
- Auto mix pro Instagram, TikTok, YouTube a další
- Komentář namluvíš, zatímco se video přehrává
- Hudba a zvuky s nástupem a doznětím, rychlostí, hlasitostí v dB a zvukovou vlnou

EXPORT
- Od 144p do 4K, až 120 fps, i v HDR, když to telefon umí
- Bitrate si vybereš sám, HEVC nebo H.264, nebo předvolby pro sítě

TVOJE PROJEKTY
- Celý projekt pošleš jako jeden soubor .bbc a otevřeš ho i v BOMBOCUTu na iPhonu

ZÁKLADNÍ NEBO PRO
Začni s jednoduchým editorem, nebo zapni všechny nástroje. Přepnout můžeš kdykoli.

ZAPLATÍŠ JEDNOU
Vyzkoušej si všechno na 7 dní zdarma. Pak si ho můžeš jednorázově koupit, nebo ne. Žádné předplatné, žádné reklamy, nic zamčeného, všechny updaty v ceně.

BOMBOCUT dělá jeden filmař. Když si ho koupíš, můžou dál přibývat updaty a na tvojí zpětné vazbě opravdu záleží.
```

Poznámka pro recenzenta (Sign-in details, Any other instructions):
```review
No account or sign-in. On first launch start the free 7 days, every feature is then open. There is one optional one-time purchase (cz.krechler.bombocut.full), no subscription. Captions: add a video with speech and tap Captions, the app downloads the speech model (about 650 MB) once, then captions run offline.
```

## Testeři

Potřeba 12 lidí v kuse 14 dní (osobní účet), proto pozvat 18 až 20, někdo vždy odpadne. Musí mít Android a Google účet, a appku opravdu používat: malá aktivita je podle Googlu důvod, proč žádost vrátit.

Stav 2026-12-24: Krystof je už sbírá ve skupinovém chatu na Instagramu, zatím asi 8 lidí (jestli mají všichni Android, není ověřené). Odkazy na skupinu a test jim pošle, až bude build na Google Play. Jména ani e-maily sem nepatří.

Kde je vzít: kamarádi filmaři a BMX, Instagram story s otázkou "Kdo má Android?", lidé, kteří si o Android verzi psali v komentářích a na podporu, české a slovenské skupiny tvůrců a střihačů. Skupiny typu "otestuj mi a já tobě" jen jako záloha, lidé tam appku skoro nepoužívají. Placené testery nebrat.

Jak je přidat: Google skupina (Google Groups), do které se přihlásí sami. Zadá se v uzavřeném testu i v License testing. Nikdo pak nemusí posílat e-mail a appku si "koupí" bez placení.

Pozvánka EN:
```invite-en
Got an Android phone? Help me test BOMBOCUT before it comes out.

It's a video editor I make as a filmmaker: offline captions, speed curves, effects, no subscription. I need people who will really cut a video in it.

1. Join the group: LINK
2. Open the test and tap Become a tester: LINK
3. Install BOMBOCUT from Google Play and keep it for at least 14 days. Please don't leave the test earlier, the 14 days have to be in one go.
4. Cut something, export it, and write me what broke or felt slow: bombocut.support@gmail.com

If it asks you to buy the app, go ahead: for testers it's a test purchase and costs nothing.
```

Pozvánka CS:
```invite-cs
Máš Android? Pomoz mi otestovat BOMBOCUT, než vyjde.

Je to střih videa, který dělám jako filmař: offline titulky, křivky rychlosti, efekty, žádné předplatné. Hledám lidi, kteří v něm fakt něco sestříhají.

1. Přidej se do skupiny: ODKAZ
2. Otevři test a ťukni na Stát se testerem: ODKAZ
3. Nainstaluj BOMBOCUT z Google Play a nech si ho aspoň 14 dní. Prosím, neodhlašuj se dřív, těch 14 dní musí být v kuse.
4. Něco sestříhej, vyexportuj a napiš mi, co se rozbilo nebo bylo pomalé: bombocut.support@gmail.com

Kdyby appka chtěla koupit, klidně ťukni na koupit: pro testery je to zkušební nákup a nic nestojí.
```
Větu o nákupu poslat, až bude skupina v License testing a ověříme, že se opravdu nic nestrhne.

## Zdroje (přečteno 2026-12-24)
- Typy účtu: https://support.google.com/googleplay/android-developer/answer/13634885
- Založení a poplatek: https://support.google.com/googleplay/android-developer/answer/6112435
- Požadované údaje a co je veřejné: https://support.google.com/googleplay/android-developer/answer/13628312
- Ověření totožnosti: https://support.google.com/googleplay/android-developer/answer/10841920
- Doklady (vybrat Czechia): https://support.google.com/googleplay/android-developer/answer/15633622
- Test 12 lidí na 14 dní: https://support.google.com/googleplay/android-developer/answer/14151465
- Ověření na telefonu: https://support.google.com/googleplay/android-developer/answer/14316361
- Změna typu účtu: https://support.google.com/googleplay/android-developer/answer/16260648
- Obchodník (trader): https://support.google.com/googleplay/android-developer/answer/17594752
- Provize: https://support.google.com/googleplay/android-developer/answer/112622 a přihlášení k 15 %: https://support.google.com/googleplay/android-developer/answer/10632485
- DPH: https://support.google.com/googleplay/android-developer/answer/138000, výplaty: https://support.google.com/googleplay/android-developer/answer/137997
- Velikost: https://support.google.com/googleplay/android-developer/answer/9859372
- Podpis: https://support.google.com/googleplay/android-developer/answer/9842756
- Nastavení appky: https://support.google.com/googleplay/android-developer/answer/9859152, obsah: https://support.google.com/googleplay/android-developer/answer/9859455, grafika: https://support.google.com/googleplay/android-developer/answer/9866151
- License testing: https://support.google.com/googleplay/android-developer/answer/6062777
- Paměť a zmenšení kódu od 15. 2. 2027: https://support.google.com/googleplay/android-developer/answer/18852573
- 16 KB: https://developer.android.com/guide/practices/page-sizes, záloha a limit 25 MB: https://developer.android.com/identity/data/autobackup
- Neoficiální, zkušenost českého živnostníka: https://robertdominguez.net/zapisky/indie-saas/jak-oficialne-preskocit-12-testeru-google-play
