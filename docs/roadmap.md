# Roadmap a aktuální stav

Poslední aktualizace: 2026-12-24 (1.5.2 připravená v App Store Connect, neodeslaná, viz [release-1.5.2.md](release-1.5.2.md). TestFlight 1.5.2 build 2612242107: oprava mrtvého náhledu a prvního spuštění, k tomu nový úvod, opravy z auditu, Wiggle, Textura papíru, barvy fotek. Nové první spuštění, iOS 1.5.2 46, 7 dní až po prvním videu, schválené a ve `v1.5`, v TestFlightu 2612232116. 1.5.2: Wiggle jako stop motion a nový efekt Textura papíru, iOS 1.5.2 45, v TestFlightu 2612232116. 1.5.2: fotky, GIFy a zmrazený snímek mají barvy originálu, iOS 1.5.2 43, v TestFlightu 2612232116. 1.5.2: knihovna zvuků si nechá jen celý soubor, iOS 1.5.2 42. 1.5.2: bezpečný iCloud, iOS 1.5.2 41, čeká na zkoušku na dvou zařízeních. 1.5.2: opravy iPhonu, iOS 1.5.2 40: titulky a střih, Stacky s rychlostí, HDR export, Pozpátku, timeline, LOG u vrstev, projekty z Androidu. Android 1.5.2 01: parita s iOS 1.5.2, tabulka v [android.md](android.md). 1.5.2: Sony S-Log3 při importu a filtry v záložce LOG. 1.5.2: dalších 16 Základních GIFů (paprsky, podtržení, značky). 1.5.2: nový efekt Wiggle a uložené sady efektů v Oblíbených. 1.5.2: vrstvy se přichytí přesně na okraj klipu. 1.5.2: GIFy v kategoriích a Základní GIFy (kruhy, šipky). 1.5.2: vrstva úprav s oblastí, sledováním, keyframy a dalšími efekty, sloučeno do `v1.5`. 1.5.2 rozpracovaná na `v1.5`: Vržený stín z celého tvaru, efekty na vrstvě s alfou bez lemu, nové efekty Rozmazání a Převrátit barvy. 1.5.1 připravená na `v1.5`: Bombo opravy, Play je odměna a bublina v menu nezakrývá video. 1.5 vydaná v App Store, `v1.5`: vlastní GIFy a Vytvořit vlastní, Samolepky = GIFy, Bombova simulace a bublina, která nezakrývá, Android titulky a posuvníky podle iOS, animace titulků Slova nahoru, Rozmazání objektivu a Helios, efekt Nízká kvalita, Dadcam posuvník rozlišení, sloučená 1.4.1, Bombo podle 1.4.1, GIFy a vrstvy, export části timeline a jeho úpravy podle feedbacku, Cenzura, Cenzura 1 a 2 se sledováním, Cenzura 2 se otevře hned po ťuknutí, tlačítko přechodu jen čistým ťuknutím, čistý layout a lupa). Tady je vždy aktuální stav a otevřené úkoly. Hotové věci jdou do [changelog.md](changelog.md).

## Mac 2.0 (větev `mac-native`)

**Appka** (Mac 2.0 03, 2026-12-23): start, projekty, střih, titulky, hudba, barvy, efekty, export, Claude v okně. Popis a co chybí: [docs/mac-native.md](mac-native.md).

**Build 8** (Mac 2.0 18, 2026-12-26), `backups/mac-test/Bombocut-2.0-build8.zip` a iCloud Drive / Bombocut Mac test: build 7 s opravenou čtečkou gyra. Build 7 u dlouhého záběru ze Sony bral v panelu Stabilizace paměť podle délky záběru (30 minut 9,6 GB), zkoušet rovnou build 8.

**Build 7** (Mac 2.0 18, 2026-12-25) z `mac-native`, `backups/mac-test/Bombocut-2.0-build7.zip` a iCloud Drive / Bombocut Mac test. Proti buildu 6: stabilizace podle gyra z kamer Sony (Podle čeho: Automaticky, Gyro, Obraz) a opravy stabilizace z druhého buildu 1.6 (chůze, vlnění, Hladkost 15, Na objekt, okraje zmenšeného klipu). Projekty z buildu 6 vypadají stejně.
- [ ] Build 8 vyzkoušet (totéž co build 7): zkušební klip z iCloud Drive / Bombocut gyro test, přepnout Automaticky / Gyro / Obraz, ruční 9 mm s políčkem Ohnisko, klip z iPhonu (řádek Podle čeho nesmí mít), Na objekt

**Build 6 je postavený** (Mac 2.0 12, 2026-12-25) z `mac-native`, leží v `backups/mac-test/Bombocut-2.0-build6.zip`. Proti buildu 5: jádro 1.5.2 a 1.6, slot s menu pro každou timeline, skupiny, plynulé přehrávání s Motion blur, všechna nastavení efektů, Tracking a stabilizace, zvuk a titulky jako na iPhonu, HDR export, projekt jako soubor .bbc. Projekty z buildu 5 se otevřou beze ztráty a export mají stejný.
- [ ] Build 6 vyzkoušet skutečnou myší: menu slotu, tažení na timeline a skupiny, Motion blur na záběrech z FX30, Nahrát hlas se skutečným mikrofonem, Přidat z Fotek, HDR export ze záběrů z iPhonu

**Build 5 je postavený** (Mac 2.0 02, 2026-12-24) z `mac-native` `cbe2c698` a čísla buildu (`9271bcbf`), leží v `backups/mac-test/Bombocut-2.0-build5.zip`. Proti buildu 4: víc timelin v projektu, timeline se sama vejde do okna, výšky stop jdou při Uklidit s obsahem, zaseknutý export nezdrží další. Build 4 zůstává vedle jako `Bombocut-2.0.zip` (z `07c0f164`).
- [ ] Build 5 vyzkoušet na MacBooku: otevřít projekt z buildu 4, short z úseku a Export všech timelin, záložky a výšky stop skutečnou myší
- [x] Nové titulky jen pro úsek: rozpoznávání řeči občas vynechá pár slov, podle toho, kde úsek začíná (našel Mac 2.0 02, na stejném místě při jiném označení slova napsalo). Zkusit přepisovat s větším okrajem kolem úseku. Hotovo (Mac 2.0 16, 2026-12-25): poslouchá se dvakrát z různých míst, u celého videa se tichá místa poslechnou znovu. Pro iPhone je to `Mac/Edit/TwoListens.swift`, zatím jen na Macu
- [ ] Build 4 vyzkoušet na MacBooku: otevřít projekt z buildu 2 nebo 3, pravý panel, tažení myší na timeline, Média a Moje věci, podcast se skutečnými kamerami
- [x] Testy exportu z více sessions najednou si už neberou stejné jméno dočasného souboru, má v sobě číslo programu a pořadí (Mac 2.0 07, 2026-12-24), pro build 5
- [x] Přechod na střihu na obrázcích z okna (`SelfDrive`) chyběl, na obrazovce byl: vrstvy timeline mají teď správné pořadí samy, takže je vidět i na obrázku (2026-12-24, po buildu 4)
- [x] Víc timelin v jednom projektu (Mac 2.0 11, 2026-12-24), pro build 5: záložky a plus nahoře, kopie v jiném poměru stran, short z označeného úseku, vlastní Zpět, export všech naráz, totéž umí Claude. Popis: [docs/mac-native.md](mac-native.md), Víc timelin
- [x] Společné jádro 1.5.2 a 1.6 v Macu, HDR export, vlastní velikost a snímky, poškozené soubory, první snímek HDR záběrů, soubor .bbc v okně, řazení a výběr projektů, Úložiště a výchozí délky (Mac 2.0 12, 2026-12-25), pro build 6. Popis: [docs/mac-native.md](mac-native.md), části Export podle iPhonu a Soubor s projektem
- [ ] HDR export vyzkoušet na skutečných HDR záběrech z iPhonu a podívat se na něj na HDR displeji (zkoušené jen na kreslených). Projekt přes soubor .bbc z iPhonu na Mac a zpátky
- [ ] Sloučit `v1.5` do `v1.6` na iPhonu: konflikty v `CompositionBuilder`, `EditorModel`, `Exporter`, `SpeechCleanup` a `StillVideo` jsou vyřešené v `mac-native` (sloučení `c8eeef34`), dá se podle nich jet
- [x] Přehrávání s Motion blur a Dlouhou závěrkou (Mac 2.0 17, 2026-12-25), pro build 6: hraje každý snímek, na klipu, na vyšší stopě i na vrstvě úprav, i s rychlostní křivkou. Stejná příčina brzdila plynulé zpomalení a přechod Smooth, opravené taky. Export beze změny. Rychlý odhad pohybu je ve společném kódu (`QuickMotion`), iPhone ho zatím nepoužívá, stojí za vyzkoušení na telefonu.
- [x] Obraz podle iPhonu (Mac 2.0 14, 2026-12-25), pro build 6: Tracking a přilepení k místu ve videu, Oblast vrstvy úprav, ořez křivkou, AutoZoom v obraze, 3D, křivky a barva po barvě, všechna nastavení a pořadí efektů, Oblíbené a kategorie, dotaz na LOG, stabilizace z 1.6, vodítka, uložení výřezu. Popis: [docs/mac-native.md](mac-native.md), Obraz podle iPhonu
- [x] Každá timeline má vlastní slot s menu, vlastní rozlišení a snímky za sekundu (Mac 2.0 11, 2026-12-24), pro build 6
- [ ] Víc timelin přenést na iPhone: společný kód je v samostatných commitech (seznam v předání `mac-2.0-11-timeliny.md`), aby `v1.6` znala pole `timelines` a ukázala v seznamu projektů, že na Macu jsou další. Bez toho nic nechybí, starší iPhone je jen neukáže
- [ ] Víc timelin vyzkoušet na MacBooku: short ze skutečného rozhovoru na šířku, záložky myší (tažení, dvojklik), export všech
- [x] Skupiny (Stack), kopírování vlastností, přichytávání podle iPhonu, přesné délky, rychlost do 100x, nastavení přechodů, vkládání z jiných appek (Mac 2.0 13, 2026-12-24), pro build 6. Popis: [docs/mac-native.md](mac-native.md), část Skupiny a vlastnosti
- [ ] Skupiny vyzkoušet na MacBooku skutečnou myší: dvojklik a Esc, tažení klipu ven z otevřené skupiny, projekt se skupinou z iPhonu, export
- [x] Timeline jako ve střižně (Mac 2.0 06, 2026-12-24): obrazové a zvukové stopy, každý klip na kteroukoliv stopu a zpátky, stejné ovládání všude, mezery normální, stopy jde skrýt, ztlumit, pustit samotné a zamknout. Lupa v přehrávači.
- [x] Přechody, klíčové snímky, rychlostní křivka a Slip rukou přímo na timeline (Mac 2.0 06, 2026-12-24), pro build 4
- [x] Podcast z víc kamer a mikrofonů a Vlog, šest začátků na úvodu, totéž umí Claude (Mac 2.0 08, 2026-12-24), pro build 4. Popis a čísla: [docs/mac-native.md](mac-native.md), část Podcast a Vlog
- [ ] Podcast vyzkoušet se skutečnými kamerami a mikrofony: srovnání, čí je která kamera podle tváří, přeslech mezi mikrofony v jedné místnosti
- [x] Zaseknutý hardwarový kodér (`VTEncoderXPCService`): export skončí po hlídači (45 s), rušení doběhne stranou, zámek je hned volný, appka to jednou sama zopakuje, Zastavit zabere hned a čekající export napíše na co (Mac 2.0 07, 2026-12-24), pro build 5. Popis: [docs/mac-native.md](mac-native.md), Zaseknutý export
- [ ] Zaseknutý export přenést na iPhone: `Bombocut/Engine/Exporter.swift` a `Tests/ExportStuckTests.swift` jsou samostatný commit `c31f7bb4`, na `v1.6` i `v1.5` se přiloží bez konfliktu, přeložený tam ještě není. Přenos domlouvá INBOX
- [ ] U skutečně zaseknutého kodéru ověřit, že druhý pokus ve stejné appce opravdu projde. Naschvál to vyvolat nejde, zatím je vyzkoušený jen napodobený
- [x] `Exporter.removeOldExports` už nemaže video, které právě píše někdo jiný (Mac 2.0 07, 2026-12-24), pro build 5
- [ ] Podcast a vlog, nápady od kritiků (Mac 2.0 08): export jen zvuku, čtení dílu přes celé okno, čas u dílu nad hodinu ať se neplete s minutami, srovnat hlasitost dvou lidí v jedné společné nahrávce, vyměnit ilustrační záběr jedním klikem
- [ ] Další čtení zvuku v 16 kHz (rozbor hlasů, vlna, ticho) používá převod od Applu, který se na mnohahodinových souborech rozchází až o desetiny sekundy. Srovnání a přepis už čtou po svém (`Aligning.read`), ostatní zatím ne (našel Mac 2.0 08)
- [x] Jména stop podle obsahu místo V1 a A1, předěl mezi obrazem a zvukem, výšky stop, náhledy nebo jen barvy, nastavení timeline (Mac 2.0 06, 2026-12-24), pro build 4
- [ ] Výšky stop, předěl a kolečko se Shiftem vyzkoušet na MacBooku skutečnou myší i trackpadem
- [x] Složky v panelu Záběry a tlačítko Roztřídit, které zvukům dá lidská jména, totéž umí Claude (Mac 2.0 07, 2026-12-24), pro build 4. Čísla: [docs/mac-native.md](mac-native.md), část Složky a roztřídění
- [x] Záložka Média, stálé složky GIFy a šipky a Moje věci ve všech projektech, průhledná loga (Mac 2.0 07, 2026-12-24), pro build 4
- [ ] Moje věci vyzkoušet na MacBooku: přetažení loga z Finderu, přidání záběru z připojeného disku
- [ ] Složky vyzkoušet na MacBooku se skutečným projektem: tažení myší, jak sedí jména u Krystofových stažených zvuků
- [x] Uklidit stopy a Části videa (Mac 2.0 09, 2026-12-24), pro build 4: úklid podle druhu beze změny obrazu a zvuku, proužek s částmi, kapitoly pro YouTube, oboje umí i Claude
- [x] Označený úsek In a Out platí pro všechny nástroje i pro Clauda, titulky s volbou rozsahu (Mac 2.0 10, 2026-12-24), pro build 4. Tabulka: [docs/mac-native.md](mac-native.md), Označený úsek
- [x] iPhone: po Odstranit ticho nezmizí z titulků slova, která začínají ještě v tichu (Mac 2.0 15, 2026-12-24): samostatný commit na `mac-native` (`Model/CaptionPauses.swift`), do `v1.5` a `v1.6` ještě nepřenesený
- [x] Závěrečná karta hraje vlastní hlasitostí (Mac 2.0 15, 2026-12-24): samostatný commit na `mac-native` (`CompositionBuilder`), do `v1.5` a `v1.6` ještě nepřenesený
- [x] Zvuk jako na iPhonu (Mac 2.0 15, 2026-12-24), pro build 6: Nahrát hlas, BPM a Beaty, Audio FX, Knihovna zvuků s kategoriemi, Vylepšit hlas, rychlost a pozpátku u zvuku, Auto mix s opravou, co slyšel. Popis: [docs/mac-native.md](mac-native.md), část Zvuk
- [ ] Nahrát hlas vyzkoušet se skutečným mikrofonem: otázka systému na povolení, jestli nahrávka sedí na obraz, sluchátka a Bluetooth, odpojení mikrofonu uprostřed
- [x] Odstranit ticho: přepínač Sloučit do skupiny na Macu (Mac 2.0 13, 2026-12-25), pro build 6
- [ ] Auto mix (společné s iPhonem): klip, ve kterém je skoro ticho (asi minus 60 LUFS), se bere jako atmosféra a zesílí se tak, že všechno ostatní jde o desítky dB dolů. V exportu to srovná cílová hlasitost, v náhledu je video tiché (našel Mac 2.0 15)
- [ ] Editor klíčových snímků s grafem (jako v Blenderu) a předělání vyhlazení pohybu: Krystof řekl "zatím to nech být", nestavět, dokud o to nepožádá
- [x] Ucelenější okno (Mac 2.0 03, 2026-12-24): lišta ikon jako na iPhonu, menu podle skupin, Najít funkci, vlastní klávesy a načtení z DaVinci, řazení a filtr záběrů, okno přes celou plochu, nástroje z iPhonu (zmrazit, duplikovat, pozpátku, ořez, Chroma Key, maska, klíčové snímky, křivka rychlosti, motion blur, odstranit ticho, Slip, vrstva úprav, GIFy). Pravidla jsou v [docs/mac-native.md](mac-native.md), část Okno.
- [x] Záběry, které nejdou přečíst (Mac 2.0 03, 2026-12-24, build 3): po novém spuštění appka zase čte záběry, které Claude jen propojil. Nečitelný záběr neshodí video, appka řekne proč a jedním výběrem složky se to spraví. Pravidla v [docs/mac-native.md](mac-native.md), část Záběry mimo appku.
- [x] Pád na nápovědě u ikon v hlavičce stopy (Mac 2.0 03, 2026-12-24, build 3)
- [x] Okno po buildu 2 (Mac 2.0 03, 2026-12-24), pro build 4: pravý panel se záložkami a jen s tím, co na klipu je, Prolnutí pro každý klip, zpět a znovu u Play, In a Out jako závorky, přepínače v liště se jménem. Popis: [docs/mac-native.md](mac-native.md), Okno
- [ ] Build 3 nebo 4 vyzkoušet na MacBooku: otevřít projekt, který byl v buildu 2 černý. Kdyby povolení chybělo, stačí tlačítko Povolit složku v proužku nahoře.
- [ ] Vyzkoušet se skutečným externím diskem: vytáhnout za přehrávání, připojit zpátky (zatím jen s obrazem disku)
- [ ] Další nástroje z iPhonu do okna, podle užitku: sledování (nahrání hlasu, BPM a skupiny už jsou)
- [x] Titulky na jeden krátký řádek drží konec věty a začátek další zvlášť ("Krištof" / "Dneska jdeme"), i na Androidu (Mac 2.0 16, 2026-12-25). Do `v1.5` a `v1.6` přenést commity se jménem "Captions: one-row lines keep" a "Parity fixture of the captions"
- [ ] Popisky "Vignette" a "Grain" zůstávají v češtině anglicky, i na iPhonu
- [ ] iPhone: režim prolnutí "Add" se česky jmenuje "Přidat", má být "Sečíst" (katalog textů, našel Mac 2.0 03)
- [ ] Vyzkoušet na Macu rukou: najetí myší na skupiny v liště, myš na timeline, přetažení z Finderu, připojení Claude v Nastavení, přiblížení obrazu dvěma prsty na trackpadu
- [ ] Timeline, co ještě chybí proti DaVinci: F9 a F10 vkládají vždycky na nejnižší obrazovou stopu (chybí výběr cílové stopy), pás titulků nemá zámek
- [ ] Skupiny (Stack), které drží klipy z libovolné stopy: dnes efekty skupiny s klipem na vyšší stopu neodejdou (nápad pro 1.6, všechny platformy)
- [ ] Zkušební doba a koupě, iCloud mezi iPhonem a Macem
- [ ] Před iCloudem: iPhone musí poznat prázdné místo z timeline Macu (`Clip.isGap`), jinak ho ukáže jako chybějící soubor
- [ ] Neúplné soubory z hudební knihovny: Mac je odmítne, iPhone a Android je zatím vezmou (návrh opravy má INBOX)

**Zadání z mobilu, hotová videa zpátky** (Mac 2.0 02, 2026-12-23). Bez okna, jen program a postup. Do `v1.5` ani `main` se neslučuje. Postup pro Claude: [Mac/zadani.md](../Mac/zadani.md), co všechno umí: [Mac/README.md](../Mac/README.md).
- [x] Claude stříhá sám, celý úkol jeden krok zpět, před ním verze
- [x] Rozbor složky se záběry (obraz, zvuk, slova, hudba)
- [x] Hudba na doby, ztlumení pod řečí, vyčištění hlasu, LUT, S-Log3, efekty, přechody, titulky z předvolby, víc videí z jedné složky
- [x] Export 720p / 1080p / plná kvalita, kontrola před odevzdáním i hotového souboru
- [x] Klipy z dlouhého rozhovoru, SRT, VTT, text, přepis, popis
- [x] Zkouška: 4 videa z testovacích záběrů podle vzorového zadání, s náhradní předvolbou a barvami
- [x] Skutečný projekt z výroby: 1. den podle ručního střihu jako vzoru, 2. den sestříhaný (84 z 192 záběrů, čtyři části). Byla to zkouška, uzavřeno, poučení je v `Mac/zadani.md`
- [x] Rozbor pohybu kamery (klidné úseky), záběry na cizím disku jen přes odkazy
- [ ] Run club, 4 reels podle skutečného zadání: čeká na záběry, hudbu, LUT FX30 Sunny Look a předvolbu Sketchers (Krystof, do složky `Bombocut zadání/Run club` na iCloud Drive)
- [x] Náhled do mobilu pod 30 MB (`export --size mobile`)
- [x] Titulkové karty (`card`): úvod, konec, předěly mezi částmi
- [x] Třetí zkouška postupu naslepo: nová session podle `Mac/zadani.md` sama udělala roughcut i druhé kolo změn
- [x] Když člověk model zastaví, rozjetá úprava se už nezapíše. Složky pro model platí hned
- Víc projektů kreslených naráz (společná úložiště vzhledu): zatím nepotřeba, model běží ve vlastním procesu (domluveno s Mac 2.0 03)
- [ ] Přepis dlouhé řeči změřit na skutečném podcastu

**Jak Claude vidí záběry** (Mac 2.0 02, 2026-12-24, po první zkoušce Krystofa):
- [x] Claude zná všechny záběry projektu bez povolené složky, i ve starších projektech
- [x] Rozbor na pozadí hned po přidání, přežije zavření appky
- [x] Přehled záběrů (`storyboard`), i jako PDF pro model bez propojení
- [x] Složka se povolí jedním klikem, když o ni Claude požádá
- [x] Jmenovky (`lower_third`), místo mimo titulky a obličeje
- [x] Víc pokusů o stejnou větu pohromadě (`takes`)
- [x] Titulky, texty a GIFy jako na iPhonu (Mac 2.0 16, 2026-12-25): překlad na Macu, víc stop titulků, celý styl, vlastní vzhledy textů, příchod a odchod všeho, začátek z černé a konec do černé, kategorie a Oblíbené u GIFů, vlastní GIF z videa a z obrázků. Popis: [docs/mac-native.md](mac-native.md)
- [x] Tlačítko na jmenovku v okně (Mac 2.0 16, 2026-12-25)
- [x] Kdo mluví (hlas 1, hlas 2): v přepisu, v přehledu i pro Clauda, hlasy jdou pojmenovat, stejný hlas se pozná napříč projektem. Krystof schválil stažení 22 MB (2026-12-24). Je v buildu 4
- [ ] Vyzkoušet hlasy na skutečném rozhovoru s kamerou (měřené jsou jen volné nahrávky)
- [ ] iPhone a Android: FluidAudio má v sobě fastcluster (BSD), jeho licenční text v appce chybí, na Macu už je
- [ ] Poznat stejného člověka na víc záběrech: nástroje od Applu nestačí (změřeno), cizí model by schválil Krystof

**Gyro pro stabilizaci** (Mac 2.0 04 a 18, od buildu 7 v appce): čtečka [Mac/Gyro/README.md](../Mac/Gyro/README.md), chování v appce [docs/mac-native.md](mac-native.md), Stabilizace podle gyra.
- [x] Čtečka pohybu ze Sony a měření proti obrazu, 28 klipů z FX30
- [x] Stabilizace čipu vypnutá být nemusí, vadí objektiv, který stabilizuje sám a nezapíše to (18-105 G ve Standard)
- [x] Čtyři ukázky vedle originálu a přesná data pro nový motor z obrazu (iOS / 1.6 / 01), obojí mimo git v `assets/`
- [x] Rozhodnuto: vlastní výpočet v Swiftu, Gyroflow se nepřibaluje ([decisions.md](decisions.md))
- [x] Ruční širokáč 9 mm, 59 klipů: funguje ve Standard i v Active, oprava překreslených rohů v Active
- [x] Doporučení pro appku (`GyroAdvice`): doporučeno / není potřeba / nejde a proč, zkouška na 310 klipech, návrh panelu
- [x] Srovnání s Gyroflow 1.7.1 na 21 klipech: výsledek je stejný (zbude 10,3 % proti 10,7 % otřesu), vlastní výpočet zůstává
- [x] Nápad ze srovnání, po gyru dočistit zbytek podle obrazu: není potřeba. Nový motor z obrazu je sám o kousek lepší než gyro, takže to je obráceně, základ je obraz a gyro zaskočí tam, kde se ztratí
- [ ] Zkušební záběr od Krystofa: stejná chůze vypnuto, Standard, Active (18-105 G, 60 fps, závěrka 1/125)
- [x] Zapojené do Mac appky i s doporučením v panelu Stabilizace (Mac 2.0 18, 2026-12-25)
- [ ] Objektiv, který svůj pohyb zapisuje, zpomalené záběry přímo z kamery (S&Q) a 120 fps: v materiálu nejsou, pojistka proti nesedícímu gyru je vyzkoušená jen na 18-105 G ve Standard
- [x] Společný základ pro iPhone (Mac 2.0 18, 2026-12-26): `Bombocut/Engine/Gyro`, pro `v1.6` větev `claude/gyro-spolecny-zaklad`
- [ ] iPhone: panel Stabilizace zapojí iOS / 1.6 / 01, změřit na telefonu rychlost a paměť

## 1.5 (větev `v1.5`)

**1.5 je venku v App Store** (vydaná 2026-12-19, build 2612180920). Další opravy 1.5 jdou na `v1.5`, novinky do 1.6. Magic Mask je schovaná, vrátit v 1.6.

**1.5.1** (iOS 1.5.1 21, 2026-12-19): verze 1.5.1 na `v1.5`, Bombo opravy z inboxu 2026-12-18 (Play je odměna a Bombo uhne, bublina v menu nezakrývá video, průvodce Keyframy bez kroku s druhým kosočtvercem, záložka Efekty v průvodci Úpravami, šedá opona). Po testu TF 2612190940 ještě: po Play je timeline volná, tah nebo roztažení posune krok až po puštění prstů, timeline se nezamyká, když se objeví tlačítko přechodu. Co zkusit je v [co-testovat.md](co-testovat.md).
- [x] TestFlight 1.5.1 build 2612191443 (2026-12-19, Co testovat vyplněno), test na iPhonu (Krystof)
- [x] Verze 1.5.1 v App Store Connect připravená (2026-12-20): build 2612191443, automatické vydání po schválení, texty a poznámky pro review stejné jako u 1.5
- [x] Odeslání 1.5.1 ke kontrole (Krystof), 1.5.1 vydaná 2026-12-20

**Android 1.5.2** (Android 1.5.2 01, 2026-12-22 a 23, Krystof: na stejnou úroveň jako iOS): stav řádek po řádku je v tabulce v [android.md](android.md).
- [x] Projekt z iPhonu bez ztrát, nový vykreslovač obrazu, náhled bez zamrzání, timeline, panely, zvuk, GIFy, domů, nastavení, Bombo (sloučeno do `v1.5`)
- [x] Uložené sady efektů, panel Oblast na vrstvě úprav, Cenzura a Stop motion na vrstvě úprav, Sony S-Log3, HDR export s přechody a vrstvami
- [x] APK k testu (`backups/Bombocut-Android-1.5.2-01-opravy-2026-12-23.apk`)
- [x] Volby od Krystofa (2026-12-23): úvod po aktualizaci uvidí i ti, kdo už mají projekty, verze 1.5.2, průhlednost vrstvy zůstává na obou místech
- [x] Offline model na obličeje pro Cenzuru: BlazeFace (213 KB, Apache 2.0, schválil Krystof 2026-12-23, viz [decisions.md](decisions.md)). Na 36 obličejích z volných fotek najde všech 36, dřívější nástroj telefonu 14
- [x] Chyby, které měl Android stejně jako iPhone, opravené podle iOS 1.5.2 40 (2026-12-23): Oblast v liště a nápověda, LOG a formát u videa ve vrstvě, "4 klipy" (jen Android), keyframy rychlého Stacku, prohození dlouhého klipu vedle kratšího
- [x] Projekt z novější verze jen k prohlížení nebo jako kopie, neznámá data přežijí všude i přes Zpět, videa a předvolby se neztratí (podle iOS 1.5.2 41, 2026-12-23, `KeepUnknownTest`, `StorageTest`, `PresetListTest`, zkoušené i na emulátoru)
- [x] Obraz po Rozdělit a po smazání kousku (chyba jen na Androidu, `PlayerClockTest`, na emulátoru 9 střihů z 9)
- [x] Titulky, vrstvy a zvuky drží po střihu stejně jako na iPhonu (2026-12-23, `model/Remap.kt`, `FollowFootageTest`): řádek přežije střih na začátku i uprostřed, slovo zvětšené ťuknutím si to pamatuje, klip vložený do rychlého Stacku neposune nic za ním, Pozpátku nic neposune
- [ ] Zkouška na skutečném Android telefonu (Krystof zatím žádný nemá): jediný seznam, 31 bodů, je v [android.md](android.md), část Potřebuje skutečný telefon. Nic z něj není ověřené: rychlost exportu, přehrávání pod zátěží, dva prsty, haptika, HDR a LOG ze skutečné kamery

**Google Play** (Android 1.5.2 02, 2026-12-24, [google-play.md](google-play.md)):
- [x] Pravidla Googlu ověřená z oficiálních stránek, checklist k prvnímu testu, texty EN + CS, pozvánka testerům, technická kontrola
- [ ] Firemní účet: nejdřív číslo D-U-N-S, pak založení a ověření (Krystof)
- [x] Ostrý Android build projde kontrolou a je podepsaný nahrávacím klíčem (2026-12-24)
- [ ] Kopie podpisového klíče a hesla do správce hesel (Krystof)
- [x] Ikona, úvodní grafika a 6 screenshotů EN a CS (`assets/google-play/`), schválené 2026-12-24
- [x] Zásady soukromí pro Android schválené a na webu (2026-12-24)
- [ ] Ostrý build Androidu neprojde kontrolou lint, chybí podpis, zmenšení kódu (R8) povinné od 2027-02-15. Seznam je v google-play.md, opravy čekají na domluvu
- [ ] 7 dní až po prvním videu jako na iPhonu (nestavět, dokud o to Krystof nepožádá)

**1.5.2, vydání** (2026-12-24, [release-1.5.2.md](release-1.5.2.md)):
- [x] Verze 1.5.2 v App Store Connect: build 2612242107, texty EN + CS, poznámka pro App Review, ruční vydání po schválení
- [x] Náhled, který nejde přehrát (iOS 1.5.2 47, hlášení z 1.5.1): sdílené stopy, hledání poškozeného souboru, otázka před exportem, lehčí náhled, srozumitelná hláška s číslem chyby pro podporu (`SharedTracksTests`, `SharedTracksScenesTests`, `DamagedMediaTests`). Od buildu 2612242107
- [x] Nový build 2612242107 (7f3c55a3) v TestFlightu i v App Store Connect místo 2612232116 (INBOX, 2026-12-24)
- [x] Štítek NEW / NOVÉ u nových funkcí v editoru (iOS 1.5.2 48, `WhatsNew.swift`, `NewLabel.swift`, `WhatsNewTests`), ve `v1.5`. V buildu 2612242107 ještě není, potřebuje nový build
- [ ] Android a Mac 2.0: stejný štítek NEW (nestavět, dokud o to Krystof nepožádá). Pravidla jsou v [decisions.md](decisions.md) 2026-12-24, seznam novinek ale musí být vlastní podle toho, co je na dané platformě opravdu nové
- [ ] Při sloučení do `v1.6`: přidat nahoru do `WhatsNew.releases` řádek pro 1.6, jinak 1.6 neukáže žádný štítek
- [ ] Zkouška buildu na iPhonu (Krystof), hlavně projekt s 20 a víc vrstvami s videem
- [ ] Add for Review a Submit (Krystof), po schválení Release (Krystof) a ve stejnou chvíli nový web podpory a zásady soukromí na `main`, stačí `docs/index.html` a `docs/privacy.html` s datem vydání (Claude)
- [ ] Po vydání: `v1.5` do `v1.6` a první TestFlight 1.6
- [x] Hlasitost klipů neujíždí k hlasitosti dalšího klipu (iOS 1.5.2 47, stará chyba, náhled i export, `ClipVolumeTests`)
- [ ] Závěrečná karta hraje hlasitostí klipu, který byl na její stopě před ní (našla iOS 1.5.2 47, stará chyba): když je předposlední klip ztlumený na 10 %, je karta taky na 10 %, a když končí do ticha, je karta němá. V `CompositionBuilder` jí chybí vlastní hlasitost
- [ ] Android a Mac (parita s iOS 1.5.2 47): Android po třech pokusech ukáže technickou chybu a vadný soubor nehledá. Mac větve mají stejný `CompositionBuilder`, tedy i ujíždějící hlasitost, a stejnou hlášku jako iPhone před opravou

**1.6** (větev `v1.6`, stav 2026-12-24): Audio FX se staví (iOS 1.6 02), křížky a fajfky a ikony u Stacku (iOS 1.6 03), Úpravy z původních LOG dat (iOS 1.6 04, sloučí se až po schválení obrázků Krystofem).

**1.5.2** (rozpracovaná na `v1.5`, 2026-12-21, opravy z inboxu):
- [x] Vržený stín z celého tvaru vrstvy i klipu, i z části mimo obraz (iOS 1.5.2 27, `ContactShadowTests.testShapeOutsideTheFrameStillCasts`). Na iPhonu otestovat: GIF s Vrženým stínem posouvat nahoru z obrazu
- [x] Android (parita, hotovo 2026-12-23, Android 1.5.2 01): `ContactShadowEffect.kt` čte řádky alfy z hotového snímku (plátna), takže má stejnou chybu. Potřebuje tvar vrstvy před ořezem na plátno
- [ ] Mac (parita): větev `claude/mac-15-parita` má stejný `ContactFloor` a `FXRenderer` jako iOS, při dalším sloučení s `v1.5` opravu převzít
- [x] Efekty na vrstvě s alfou (GIF, vyříznutá postava, text) pracují s celým tvarem: Rozmazání objektivu, Helios, VHS, Dadcam, Nízká kvalita a Zrno bez lemu, rozmazání a posuny mění i hranu (`LayerAlpha`, `LayerAlphaEdgeTests`). Na iPhonu otestovat na žluté postavičce: Rozmazání objektivu se Silou 74 a Nízká kvalita
- [x] Nový efekt Rozmazání (Gaussian Blur) s posuvníkem Síla, klip, vrstva, text, Stack, vrstva úprav (`GaussianBlurFXTests`)
- [x] Nový efekt Převrátit barvy (Invert Color) bez posuvníku, jen přepínače kanálů R / G / B (výchozí všechny), jen barvy, alfa zůstává, klip, vrstva, text, Stack, vrstva úprav (`InvertColorFXTests`, `LayerAlphaEdgeTests`)
- [x] Nový efekt Wiggle (iOS 1.5.2 37, 2026-12-22, Krystof): obraz posouvaný hladkým šumem v čase, posuvníky Síla, Velikost, Rychlost (0 = stojí), hrana GIFu, postavy nebo textu se vlní ven do průhledna, klip, vrstva, text, Stack, vrstva úprav, náhled = export (`WiggleFXTests`, `LayerAlphaEdgeTests`). Ve `v1.5`, v TestFlightu zatím není. Na iPhonu otestovat: Wiggle na klipu s výchozími hodnotami (jemné chvění), Síla a Velikost naplno, Rychlost 0 (stojí), na GIFu a vyříznuté postavě (okraj se vlní), na textu, na vrstvě úprav a Stacku, export
- [x] Uložená sada efektů v Oblíbených (iOS 1.5.2 37, 2026-12-22, Krystof): Uložit do oblíbených v Pořadí, v Oblíbených balíček karet efektů, ťuknutí sadu dá místo efektů (jeden krok Zpět), podržení Přejmenovat / Smazat, v telefonu pro všechny projekty (`FXFavoriteStacks`, `FXFavoriteStacksTests`). Ve `v1.5`, v TestFlightu zatím není. Na iPhonu otestovat: dva a víc efektů, Pořadí, Uložit do oblíbených, v Oblíbených karta, ťuknout na jiném klipu, textu (bez VHS), vrstvě úprav a Stacku, Zpět, přejmenovat, smazat, zavřít a otevřít appku (sada zůstane)
- [ ] Mac (parita, nestavět, dokud o to Krystof nepožádá; Android hotovo 2026-12-23, Android 1.5.2 01): efekty Rozmazání, Převrátit barvy Wiggle a uložené sady efektů v Oblíbených chybí (Android projekt s `gaussianBlur`, `invertColor` nebo `wiggle` jako prvním efektem nezná). Efekty na vrstvě s alfou podle `LayerAlpha` (Android `LayerFX.kt` prověřit)
- [x] LOG dotaz při importu do otevřeného projektu už neleží pod kartou "Nahrávám média" (iOS 1.5.2 31, 2026-12-22, inbox `1.5.2-log-popup-pod-nahravanim.png`, `LogAskTests`). Ve `v1.5`, v TestFlightu zatím není. Na iPhonu otestovat: do hotové timeline přidat LOG záběr z Fotek i ze Souborů, karta zmizí, dotaz jde odkliknout, Převést dá klipu filtr Log Neutral
- [ ] Mac (parita): větev `claude/mac-15-parita` má stejný `EditorView` s `.logAsk` pod kartou nahrávání, takže nejspíš stejnou chybu. Při dalším sloučení s `v1.5` opravu převzít (`LogAsk.treat(beforeAsking:)` a `importCardGone`)
- [x] Android: poznávání LOG záběrů (Apple Log, Sony S-Log3) a dotaz při importu, hotovo 2026-12-23, Android 1.5.2 01
- [x] LOG video přidané jako vrstva (horní stopa) se ptá na převod a dostane filtr, nepřehratelný formát appka řekne (iOS 1.5.2 40, 2026-12-23, `LogAskTests.testLayerIsTreatedLikeAClip`)
- [x] Opravy iPhonu (iOS 1.5.2 40, 2026-12-23, Krystof: "oprav všechno a mergni to do 1.5.2"). V TestFlightu 1.5.2 build 2612231047 (2026-12-23). Na iPhonu otestovat:
  - titulky: uříznout začátek řádku i kousek uprostřed řádku, zbylá slova zůstanou (`StackMoveTests`, `FollowFootageTests`)
  - Stack s rychlostí 2x: přidat a odebrat klip přes Vrstvy, titulky a texty za ním zůstanou na místě
  - Pozpátku na klipu se zkráceným začátkem, titulky a vrstvy se nehnou
  - HDR export: Chroma Key, VHS, měkký ořez, vyříznutá postava, Převrátit barvy vypadají jako náhled (`HDRLookTests`)
  - podržet klip vedle stejně dlouhého, chytit okraj u kraje obrazovky (`TimelineMovesTests`)
  - Oříznout > Křivka po bodech na klipu s keyframy ořezu, fotka v Moje po novém spuštění, Export a přepnutí HDR
  - LOG video jako vrstva z Fotek, průvodci Bombo Přechody a Tracking do konce
  - projekt z Androidu s tancem a GIFem: hýbou se (`AndroidGifsTests`)
- [x] Android (parita, hotovo 2026-12-23, Android 1.5.2 01): Oblast v liště a nápověda při výběru bodu, LOG video jako vrstva, dlouhý klip vedle kratšího, titulky, vrstvy a zvuky po střihu
- [ ] iPhone: seznam hudební knihovny se po prázdné odpovědi serveru nezkouší znovu, při první návštěvě je pak vidět jen pár skladeb (našel Mac 2.0 03, na Macu opravené v okně)
- [ ] Mac (parita): opravy iOS 1.5.2 40 převzít při dalším sloučení s `v1.5` (`mac-native` má vlastní `FollowFootage.swift`, bude konflikt)
- [x] Tlačítko přechodu na střihu jde trefit (iOS 1.5.2 32, 2026-12-22, inbox `1.5.2-prechod-kolecko-hitbox.png`, `CutButtonTests`): plocha celá výška klipu a až 60 bodů do šířky, sousedé si ji dělí, půlky na krajích sahají ven, čisté ťuknutí s tolerancí 12 bodů a 0,5 s a prst ležící na timeline už se nepočítá jako scroll. Ve `v1.5`, v TestFlightu zatím není. Na iPhonu otestovat: přizoomovaná i oddálená timeline, ťuknout na kolečko i kousek nad a pod ním, půlky na začátku a konci, výběr klipu kousek od střihu, a že scroll, zastavení dojíždění a pinch přechod neotevřou
- [x] Android (parita, hotovo 2026-12-23, Android 1.5.2 01): kruhový terč 38 dp (`CutButtons.hitSize`, `TimelineView.kt` `CutTransitionButton`), stejně zvětšit podle `CutButtons.reach`
- [ ] Mac (parita): větev `claude/mac-15-parita` má stejný `CutTransitionButton` a `CleanTap` jako iOS před opravou, při dalším sloučení s `v1.5` opravu převzít
- [x] Scrubbing ve výběru klipů (iOS 1.5.2 33, 2026-12-22, inbox `1.5.2-vyber-scrubbing-stacks.png`): při Použít na, Kopírovat na, titulcích, Stacku a Vrstvách Stacku jde timeline posouvat tažením přímo po klipech, ťuknutí dál vybírá, tah nahoru / dolů dál vybírá víc najednou (`PaintPan`). Ve `v1.5`, v TestFlightu zatím není. Na iPhonu otestovat: ve výběru táhnout do strany přes klipy, ťuknout na klip, tah nahoru přes několik klipů, i u Stacku a Vrstev Stacku
- [x] Podržet a táhnout ve výběru klipů (iOS 1.5.2 33, 2026-12-22, Krystof přes INBOX): podržet prst na klipu, zavibruje, tah do strany vybere každý klip pod prstem, u kraje se timeline posouvá sama. Ve `v1.5`, v TestFlightu zatím není. Na iPhonu otestovat: projekt rozstříhaný na hodně malých kousků, Použít na nebo nový Stack, podržet, přejet přes kousky i k okraji obrazovky, pustit (poslední klip se nesmí odznačit), rychlý tah dál posouvá, ťuknutí dál přepne jeden
- [x] Stack jen přes Vrstvy (iOS 1.5.2 33, 2026-12-22, Krystof): Do skupiny u klipu pryč, ve Vrstvách Stacku se ťukáním přidávají i odebírají klipy a vrstvy (klip i s klipy mezi, odebrat jen krajní), Použít, jeden krok zpět (`StackMoveTests.testStackMembersThroughLayers`, `testStackLayersFollowTheClips`). Ve `v1.5`, v TestFlightu zatím není. Na iPhonu otestovat: vybrat Stack, Vrstvy, přidat klip za ním i před ním, odebrat krajní klip, zkusit prostřední, přidat a odebrat text, Použít, Zpět; že keyframy Stacku zůstanou na místě
- [x] Panel Odstranit ticho uklizený (iOS 1.5.2 35, 2026-12-22, inbox `1.5.2-ticho-layout-odstranit.png`): tlačítko Odstranit ticho dole v panelu přes celou šířku pod počtem pauz, nahoře normální fajfka, nic nepřečuhuje přes náhled. Ve `v1.5`, v TestFlightu zatím není. Na iPhonu otestovat: otevřít Odstranit ticho s vybraným klipem i bez, rolovat posuvníky, tlačítko je pořád vidět, zpět / znovu u náhledu jsou volné, fajfka zavře bez střihu, na malém iPhonu (SE) taky
- [x] Vrstvy se přichytí přesně na okraj klipu (iOS 1.5.2 36, 2026-12-22, inbox `1.5.2-snap-overlay-*.png`, `TimelineSnapTests`): okraj na střihu už se nezaokrouhlí na snímek 30 fps, kompozice zapíná vrstvu ve stejných ticích jako klipy, okraje klipů přitahují víc (18 bodů) a cvaknou, playhead na střihu přichytí na střih, Kopírovat jako overlay sedí přesně na klipu. Ve `v1.5`, v TestFlightu zatím není. Na iPhonu otestovat: projekt s 25 fps nebo zrychleným klipem, posunout overlay (i ve skupině) na začátek a konec klipu, roztáhnout levý i pravý okraj k okraji klipu při velkém přiblížení, a že na střihu není snímek bez vrstvy (krokovat po snímku i v exportu)
- [ ] Mac (parita, nestavět, dokud o to Krystof nepožádá; Android hotovo 2026-12-23, Android 1.5.2 01): prověřit přichycení vrstev na okraj klipu (Mac větev `claude/mac-15-parita` má stejný `onFrame` jako iOS před opravou, Android `onFrame` nemá, ale porovnává sekundy). Převzít `TimelineSnap` (place, covers, silnější okraje klipů)
- [x] Odstranit ticho: přepínač Sloučit do Stacku (iOS 1.5.2 35, 2026-12-22, Krystof: výchozí zapnutý, pamatuje se) a nastavení v jednom řádku s kolečkem, bez řádku s počtem pauz (inbox `1.5.2-ticho-napis-a-radky.png`). Ve `v1.5`, v TestFlightu zatím není. Na iPhonu otestovat: Odstranit ticho se zapnutým přepínačem (kousky jsou jeden Stack, jde ho posunout a zrychlit), jedno Zpět vrátí všechno, vypnutý přepínač jako dřív, přepínač si pamatuje stav, klip už ve Stacku, Všechny klipy; kolečka točit, obrázek se mění, Auto u Ticho pod
- [ ] Mac: Sloučit do Stacku a kolečka v Odstranit ticho (parita, nestavět, dokud o to Krystof nepožádá; Android hotovo 2026-12-23, Android 1.5.2 01)
- [ ] Mac (parita, nestavět, dokud o to Krystof nepožádá; Android hotovo 2026-12-23, Android 1.5.2 01): Do skupiny (Join stack) pořád mají, podržet a táhnout ve výběru klipů nemají, Vrstvy Stacku vybírají jen vrstvy. Převzít podle iOS 1.5.2 33 (`setStackMembers`, `toggleStackMember`)
- [x] GIFy v kategoriích jako Efekty: Moje, Oblíbené (srdíčko nebo podržení), Bombo, Základní (iOS 1.5.2 34, 2026-12-22, Krystof, `GifLibrary.swift`, `GifLibraryTests`). Ve `v1.5`, v TestFlightu zatím není
- [x] Základní GIFy: kreslené kruhy a šipky, nakreslí se a pak se vlní, jakákoli barva (iOS 1.5.2 34, `BasicGifs.swift`, `BasicGifTests`). Na iPhonu otestovat: panel GIFů (kategorie, srdíčko, podržení, Smazat u vlastního, že se otevře na poslední kategorii), každý Základní GIF v náhledu i v exportu, změna barvy, otočení šipky, náhled vrstvy v timeline
- [x] Další Základní GIFy (iOS 1.5.2 38, 2026-12-22, Krystof, skica `1.5.2-basics-paprsky-podtrzeni.jpg`): rámeček, paprsky kulaté a hranaté, podtržení, dvojité podtržení, vlnovka, přeškrtnutí, zvýrazňovač, fajfka, křížek, vykřičník, otazník, jiskra, srdíčko, bublina, pohybové čárky (celkem 25, `BasicGifTests.testMoreBasicsKeepTheOldWiggle`). Ve `v1.5`, v TestFlightu zatím není. Na iPhonu otestovat: v Základních projet všechny dlaždice, každý nový dát do videa, Barva vrstvy, zvýrazňovač přes text (průhledný), otočit pohybové čárky a šipku, export, starý projekt s kruhem a šipkou vypadá stejně
- [x] Sony S-Log3 (iOS 1.5.2 39, 2026-12-22, Krystof): poznání při importu z údajů kamery (`SonyLog`), stejný dotaz jako u Apple Logu, filtry S-Log3 Neutral / Cinematic / Film a S-Gamut3 Neutral v záložce LOG (`SLog3`), 10 bitů až do převodu (`DeepFrameCompositor`, `Proxies.deepCopy`), hláška, když iPhone formát neumí (`CameraVideo`). Testy `SonyLogTests`, `DeepFramesTests`, `LogAskTests`. Ve `v1.5`, v TestFlightu zatím není. Na iPhonu otestovat: importovat S-Log3 klip ze Souborů i z Fotek (přijde dotaz "Sony S-Log3", nebo hláška, že iPhone formát neumí: napsat, který iPhone a která hláška), Převést a podívat se na pleť, oblohu a světla, přehrávání hned po importu a po chvíli (až se dodělá kopie), export; Sony a Apple Log najednou (jeden dotaz, každý má svůj filtr); klip upravený ve Fotkách (dotaz nepřijde, filtr jde dát ručně ve Filtry > LOG); S-Log3 v XAVC HS (HEVC 4:2:0 i 4:2:2)
- [x] Android (parita, hotovo 2026-12-23, Android 1.5.2 01): S-Log3 nezná vůbec. Potřebuje převod podle `SLog3.swift`, čtení XML podle `SonyLog.swift` a filtry `sLog3Neutral`, `sLog3Cinematic`, `sLog3Film`, `sGamut3Neutral` v `CubeLUT.kt` (projekt z iPhonu s nimi teď na Androidu zůstane plochý). Dotaz při importu nemá ani pro Apple Log
- [ ] Mac (parita): kód je společný, při dalším sloučení s `v1.5` převzít (`LogAsk.asking` je teď seznam logů, dřív `count`; `DeepFrameCompositor`, `CameraVideo.problem`)
- [ ] Později, jen když o to Krystof požádá: Apple Log v plné přesnosti (teď 8 bitů před převodem), pozpátku přehraný S-Log3 v 10 bitech, S-Log2
- [ ] Mac (parita, nestavět, dokud o to Krystof nepožádá; Android hotovo 2026-12-23, Android 1.5.2 01): kategorie v panelu GIFů a oblíbené, Základní GIFy (`basic.*`, kreslení podle `BasicGifs.swift`). Android vrstvu se `basic.*` zatím nenakreslí
- [x] TestFlight 1.5.2 build 2612212119 (INBOX session, 2026-12-21, z `v1.5` 9293ecde, `co-testovat.md` přepsané pro 1.5.2). Čeká na test na iPhonu.
- [x] TestFlight 1.5.2 build 2612221237 (INBOX session, 2026-12-22, z `v1.5` f3130ec9): navíc nové VHS (iOS 1.5.2 29) a Vrstva úprav s oblastí, Trackem, keyframy a dalšími efekty (iOS 1.5.2 28). Čeká na test na iPhonu.
- [x] TestFlight 1.5.2 build 2612221528 (INBOX session, 2026-12-22, z `v1.5` 6cafcc2a): navíc maska kreslená prstem, navazující body, zoom náhledu s posunem dvěma prsty, který zůstane po výběru (iOS 1.5.2 30), a LOG dotaz nad kartou nahrávání (iOS 1.5.2 31). Čeká na test na iPhonu.
- [x] TestFlight 1.5.2 build 2612221940 (INBOX session, 2026-12-22, z `v1.5` bcb3b472): navíc větší hitbox kolečka přechodu (iOS 1.5.2 32), scrubbing a výběr tažením při vybírání klipů, Stacks jen přes Vrstvy (33), GIFy v kategoriích a Základní GIFy (34), panel Odstranit ticho s přepínačem Sloučit do Stacku (35), přesný snapping vrstev na hranu klipu (36). Čeká na test na iPhonu.
- [x] TestFlight 1.5.2 build 2612222231 (INBOX session, 2026-12-22, z `v1.5` 932da30d): navíc efekt Wiggle a uložené sady efektů v Oblíbených (iOS 1.5.2 37), 16 dalších Základních GIFů bez Spirály (38). Čeká na test na iPhonu.
- [x] TestFlight 1.5.2 build 2612230040 (INBOX session, 2026-12-23, z `v1.5` 16bd2b2a): navíc Sony S-Log3 (iOS 1.5.2 39). Čeká na test na iPhonu, hlavně jestli iPhone přehraje H.264 4:2:2 10 bitů ze Sony A7 V.
- [x] TestFlight 1.5.2 build 2612231047 (INBOX session, 2026-12-23, z `v1.5` f167c27e, kód jako 3c32d281): navíc opravy iPhonu (iOS 1.5.2 40) a bezpečný iCloud (iOS 1.5.2 41). Před nahráním prošlo lokálně 942 testů a build na GitHubu, Tests na GitHubu ještě čekaly ve frontě. Na iPhonu ani na dvou zařízeních s iCloudem zatím nezkoušeno
- [x] TestFlight 1.5.2 build 2612231350 (iOS 1.5.2 42, 2026-12-23, z `v1.5` bbfae5b8): proti buildu 2612231047 jen oprava Knihovny zvuků. Před nahráním prošlo lokálně 950 testů. Zpracovaný, Co testovat vyplněno. Čeká na test na iPhonu.
- [x] TestFlight 1.5.2 build 2612232116 (INBOX, 2026-12-23, z `v1.5` 91c2c4eb): nové první spuštění (46), opravy z auditu (44), Wiggle jako stop motion a Textura papíru (45), barvy fotek a GIFů (43). Build i Tests na GitHubu zelené na 89b8572b, potom jen dokumentace. Zpracovaný, Co testovat vyplněno. Čeká na test na iPhonu (Krystof), hlavně nový úvod s Apple účtem, který BOMBOCUT nezkoušel, a 13 bodů z [audit-1.5.2.md](audit-1.5.2.md)
- [ ] Audit 1.5.2 před vydáním v App Store (iOS 1.5.2 44, 2026-12-23, Krystof: "auditem Opus 5.6 a kontrolou tichých vad a skrytých chyb"): hotový, hlášení v [audit-1.5.2.md](audit-1.5.2.md). Verdikt: zatím ne. 5 chyb blokuje vydání a 32 menších, všechny opravené a od 2026-12-23 ve `v1.5` (Krystof: "Ano, sloučit"). Zbývá: nový build v TestFlightu a zkouška na iPhonu
- [x] Textura papíru: audit ji prošel celou až do sloučení (19e34ae8), dva drobné nálezy jsou opravené, nic dalšího nenašel
- [ ] Android: podívat se, jestli nemá stejné chyby jako iPhone v auditu (práce po zavření editoru, export během práce, titulky do jiné stopy, klip ze zrychleného Stacku, Rozdělit všechno, první snímek exportu části)
- [x] Wiggle jako stop motion (iOS 1.5.2 45, 2026-12-23, Krystof: "spíš jako stopmotion než tohle plynulé"): posuvník Držet snímky (Hold frames) 1 až 12, výchozí 3 = 10 kreseb za sekundu, úplně vlevo Plynule s Rychlostí jako dřív, skoky stejné v náhledu i exportu a společné se Stop motion, starší projekty a uložené sady zůstanou plynulé (`HoldFramesTests`, `WiggleFXTests`), stejně i na Androidu. Ve `v1.5`, v TestFlightu zatím není. Na iPhonu otestovat: nový Wiggle skáče, Držet snímky 1, 3 a 12, úplně vlevo se objeví Rychlost a pohyb je plynulý, Wiggle spolu se Stop motion, export na 24 a 60 fps
- [x] Nový efekt Paper Texture, česky Textura papíru (iOS 1.5.2 45, 2026-12-23, Krystof: do 1.5.2): nedokonalosti papíru přes Multiply z devíti skutečných fotek (jen CC0, 3,9 MB, `PaperTextures/sources.json`), Čistý / Použitý / Špinavý, Síla, Náhodné otočení, Držet snímky, klip, vrstva, postava, text, Stack, vrstva úprav, náhled = export, HDR jako náhled (`PaperFXTests`, `HDRLookTests`). V TestFlightu zatím není. Na iPhonu otestovat: všechny tři typy na světlém záběru, Náhodné otočení 0 a 100, Držet snímky úplně vlevo (stojí) a 12, spolu s Wiggle a Stop motion, na textu a vyříznuté postavě, HDR export
- [ ] Android a Mac: efekt Textura papíru chybí (nestavět, dokud o to Krystof nepožádá). Projekt s ním tam jde otevřít jen k prohlížení nebo jako kopie (`fx.paper`). Android: fotky z `PaperTextures/` přibalit, výpočet listu je v `Model/PaperFX.swift` (`PaperSheet`), skoky už umí (`HoldFrames.kt`). Mac: totéž i pro Wiggle s Držet snímky (přijde se sloučením `v1.5`). Na Macu fotky hledat přes `Bundle.bombocut` (`PaperRenderer.folder`) a složku `PaperTextures` přidat do jádra
- [x] Fotky, GIFy a zmrazený snímek mají barvy originálu (iOS 1.5.2 43, 2026-12-23, Krystof: "ano do 1.5.2", `PictureColorTests`, čísla v [decisions.md](decisions.md)). Ve `v1.5` (e7372410), build i testy na GitHubu zelené, v TestFlightu zatím není. Platí pro nově přidané. Na iPhonu otestovat: exportovat video s fotkou a ve Fotkách ho porovnat s originálem (tmavá místa a pleť), totéž s GIFem, Zmrazit na obyčejném videu, na HDR z iPhonu a na LOG klipu s filtrem: na střihu se obraz nesmí změnit
- [x] Rozhodnuto (Krystof 2026-12-23): až v 1.6 a jen u nových projektů, viz sekce 1.6. Texty, jejich podklad, samolepky, Základní GIFy, obrázek jako vrstva a barva pozadí vycházejí pořád světlejší (34 jako 52, 128 jako 146, černá a bílá sedí). Oprava by změnila barvy titulků i ve starých projektech
- [x] Nové první spuštění (iOS 1.5.2 46, 2026-12-23, Krystof schválil, je ve `v1.5`): úvod je jen přivítání a cesta, první video bez okna Applu, 7 dní až po něm (`TrialGate`), otázka na režim u prvního projektu a návrh na Pokročilý po 10 projektech (`ModeAsk`, `ModeNudge`), jazyky titulků a model až v titulcích, iCloud u nových instalací vypnutý a běžící synchronizace zůstává (`CloudPrefs.keepRunning`), koupě v Nastavení. Soubory `Home/Intro.swift`, `Home/TrialOffer.swift`, `Home/ModeAsk.swift`, testy `FirstRunTests`, důvody v [decisions.md](decisions.md). Krystof vybral cestu B (rovná čára) a poslal poznámky k obrazovce "Teď se ozve Apple" a k animaci časové osy v přivítání (`Home/WelcomeFilm.swift`). Všechno je podle nich hotové a schválené, build i testy na GitHubu zelené (89b8572b, spolu s Texturou papíru). Na iPhonu nevyzkoušené (viz [co-testovat.md](co-testovat.md)).
  - [x] Projité celé živě v simulátoru (2026-12-24, česky i anglicky, iPhone 17, SE a iPad): nový člověk, první video, nabídka, zavřené a potvrzené okno, konec 7 dní, koupě, obnovení, bez internetu, App Store bez odpovědi, zavření appky uprostřed každého kroku, aktualizace z 1.5.1 ve všech stavech. Čtyři chyby opravené: hláška o App Storu na Exportu, uříznutá cena na Domů, rozpadlé pole Závěrečná karta, číslo chyby místo slov (`FirstRunTests`). **V buildu 2612232116 tyhle opravy nejsou.** Ověřit jde jen na iPhonu s novým Apple účtem: skutečné okno Applu
  - [ ] Drobnosti v textech, neměněné, rozhodne Krystof: "3 klipů" a "4 klipů" na Domů má být "klipy"; když rodič musí nákup schválit, nadpis je "Nepovedlo se to."; prohlídka Domů bez projektu skončí na 16 z 18; anglicky se projekt jmenuje "Project 24. 12. 16:48" (české datum)
  - [ ] Android převezme později: stejný začátek (přivítání, cesta, první export bez nákupu, 7 dní po něm, otázka na režim u prvního projektu, jazyky titulků až v titulcích). Zatím jen zápis, nestaví se.
  - [ ] Mac převezme později: stejná pravidla (první export bez nákupu, 7 dní po něm, nic se nenastavuje předem). Zatím jen zápis, nestaví se.
  - [ ] S vydáním 1.5.2: vložit do App Store Connect poznámku pro App Review, odstavec o placení a promo text z [app-store.md](app-store.md).
  - [x] Rozhodl Krystof: 7 dní začne až po prvním exportu, nastavení šlo z úvodu pryč, jde to do 1.5.2, cesta je B (rovná čára)
  - [ ] Na iPhonu otestovat (jen s Apple účtem, který BOMBOCUT ještě nezkoušel, ostatní jdou rovnou na Domů): pohyb obrázku, přepnutí EN/CS, cesta, okno Applu zavřít a zkusit znovu, potvrdit, v režimu letadlo, velké písmo, VoiceOver
  - [ ] Android (parita, nestavět, dokud o to Krystof nepožádá): stejné přivítání a cesta v `android/`, texty jsou ve společném `Localizable.xcstrings`. Android nemá okno za 0, upozornění před ním odpadá
  - [ ] Mac (parita, nestavět, dokud o to Krystof nepožádá): stejná cesta a slova, až bude mít Mac 2.0 nákup
- [ ] Nápad, nestavět bez Krystofa: "Opravit barvy fotky" u klipu ze starého projektu (udělá nový soubor, starý nechá)
- [ ] Zmrazený snímek nepřebírá efekty, Chroma Key a ořez klipu (bylo to tak vždycky, jen zjištěno)
- [ ] Mac 2.0 (`mac-native`) po sloučení s `v1.5`: titulkové karty v `Mac/Footage/Footage.swift` (`card`) kreslit v sRGB místo `FrameCompositor.videoSpace` a změnit název souboru, jinak budou tmavší než zadaná barva. Schválně ztmavené PNG (20) vrátit na původní hodnotu
- [ ] Android: zmrazený snímek nepřebírá filtr klipu (`insertFreeze`), kreslené vrstvy a texty jsou světlejší stejně jako na iPhonu. Jen přečteno v kódu, neměřeno
- [x] Knihovna zvuků: prázdný nebo neúplný zvuk se neuloží, zkusí se znovu a staré prázdné soubory z 1.5.1 se stáhnou znovu (iOS 1.5.2 42, 2026-12-23, Krystof: "Ano.", `SoundLibraryTests`). Na iPhonu otestovat: v Knihovně zvuků ťuknout asi na 20 zvuků s mráčkem, každý má hrát, nebo přijde hláška, ať to zkusíš za chvíli. Zvuk, který dřív nehrál, po ťuknutí hraje
- [x] Web knihovny zvuků (repo `bombo-library`): část serverů GitHubu měla prázdné kopie zvuků. Krystof 2026-12-23: ano, nasazeno znovu v 16:39. V 16:51 a 17:08 zkontrolované všechny soubory (314 v `v2`, 770 ve `v1`), pokaždé třikrát, všechny celé. Automatická kontrola velikosti po každém nasazení zatím není
- [ ] Android a Mac (parita): stejná oprava stahování podle `SoundLibrary.swift` (`isWhole`, `file`, `fetch`). Android prázdný soubor neuloží, ale nezkusí to znovu a hlásí, že chybí internet. Mac má stejnou chybu jako iPhone 1.5.1

**Bezpečný iCloud** (iOS 1.5.2 41, 2026-12-23, Krystof: "oprav všechno a meržni to do 1.5.2", v TestFlightu 1.5.2 build 2612231047). Rozhodnutí a rizika v [decisions.md](decisions.md):
- [x] Konflikt v iCloudu: obě verze zůstanou, druhá jako projekt se zařízením a časem v názvu (`SyncRules`, `CloudBackup`, `CloudSyncTests`)
- [x] Neznámá data přežijí otevření, uložení, rozdělení, kopii, Zpět, .bbc i iCloud (`KeepUnknown`, `KeepUnknownTests`, `shared/projects/unknown-fields.json`)
- [x] Video, na které může odkazovat něco neznámého, se nemaže z disku ani z iCloudu
- [x] Číslo formátu a seznam, co přístroj musí umět. Projekt z novější verze jen k prohlížení nebo jako kopie (`ProjectFormat`, `NewerProjectView`, `shared/projects/newer-app.json`)
- [x] Styly, předvolby, moje barvy a oblíbené se slučují po jednom, smazané se nevrací (`SyncedLists`, `SyncedListsTests`)
- [ ] **Vyzkoušet na dvou zařízeních (Krystof), nikdo to zatím na skutečném iCloudu nezkoušel.** Obě se stejným Apple ID, na obou tenhle build, zapnuté Nastavení > iCloud > Synchronizovat projekty:
  1. Udělej zkušební projekt se dvěma klipy, zavři ho na Domů a počkej, až je i na druhém zařízení a mráček na obou v klidu.
  2. Na obou zapni režim letadlo a zkontroluj, že je vypnutá i Wi-Fi.
  3. Na prvním přidej text PRVNÍ, na druhém text DRUHÝ. Oba projekty zavři na Domů.
  4. Vypni režim letadlo na prvním a minutu počkej s otevřenou appkou. Pak na druhém.
  5. Do pár minut mají být na obou zařízeních dva projekty: jeden s PRVNÍ, druhý s DRUHÝ. Jeden z nich má v názvu zařízení a čas, třeba "Test (iPad, 23. 12. 11:05)". Který to je, je jedno. Oba musí přehrát všechny klipy.
  6. Totéž se styly: v letadle ulož na každém jiný styl titulků a na prvním jeden starší styl smaž. Po připojení (může to trvat pár minut, appku zavři a otevři) mají být na obou oba nové styly a smazaný nikde.
  7. Smazání proti úpravě: na prvním dej v letadle projekt Smazat všude, na druhém ho v letadle uprav. Po připojení má upravený projekt zůstat na obou (může tam být i jeho kopie s názvem zařízení).
  - Špatně je: chybí jedna z verzí, projekt zmizel, klip hlásí, že chybí, nebo se kopie množí. Stačí screenshot Domů z obou zařízení.
- [x] Android (hotovo 2026-12-23, Android 1.5.2 01): číst `format` a `needs` a projekt, který neumí, otevřít jen k prohlížení nebo jako kopii, nést neznámá pole i v titulcích, slovech, stylech a keyframech při rozdělení, kopii a Zpět, nemazat média zmíněná v neznámých polích, nevyprázdnit seznam předvoleb kvůli jedné nečitelné. Testy ze `shared/projects/unknown-fields.json` a `newer-app.json`
- [ ] Mac: nová appka má číst stejné lístky (`format`, `needs`, `history`, neznámá pole) a značky `marks.*` u předvoleb. Vlastní složku v iCloudu, pokud ji Mac bude mít, 1.5.2 nečte
- [ ] Návrh: projekt odebraný jen z tohohle zařízení nejde z iCloudu vrátit zpátky tlačítkem (zůstává na ostatních zařízeních a v iCloudu)

**Vrstva úprav: oblast, sledování, keyframy, další efekty** (iOS 1.5.2 28, 2026-12-22, Krystof: "do 1.5.2", sloučeno do `v1.5`, v TestFlightu zatím není):
- [x] Oblast: Celý obraz / Obdélník / Elipsa / Lidé / Hlavní objekt, Měkký okraj, Obrátit oblast, nastavení v náhledu (`AdjustArea`, `AdjustAreaSheet`)
- [x] Track oblasti (pin vrstvy), keyframy polohy a velikosti oblasti a krytí (kosočtverec)
- [x] Efekty: Cenzura 1 a 2 (živě v hotovém obraze, `LiveCensor`), Stop motion a Dlouhá závěrka (`FrameHold`) na celý obraz pod vrstvou
- [x] Testy `AdjustmentAreaTests`
- [ ] Na iPhonu otestovat (viz report v INBOXu): oblast v náhledu, Track oblasti, keyframy, Cenzura obličejů pod vrstvou při přehrávání, Stop motion na vrstvě úprav v exportu
- [ ] Později, jen když o to Krystof požádá: keyframy hodnot Úprav a efektů na vrstvách (vrstvy keyframují jen polohu, krytí a ořez)
- [ ] Mac (parita, nestavět, dokud o to Krystof nepožádá; Android hotovo 2026-12-23, Android 1.5.2 01): oblast vrstvy úprav (`area`), Track a keyframy oblasti, Cenzura a časové efekty na vrstvě úprav. Android ani Mac pole `area` neznají: ověřit, že projekt s oblastí otevřou (nejspíš vrstvu nakreslí přes celý obraz)

**VHS jako opravdová kazeta** (iOS 1.5.2 29, 2026-12-22, Krystof: "VHS overlay vypadá jak hovno", reference v `inbox/vhs-ref-*`):
- [x] Nový řetězec `VHSRenderer`: obraz ve velikosti kazety (640 x 480 pixelů), měkký jas, rozpitá a posunutá barva, jitter řádků a celého snímku, šum, výpadky, tracking pruh, roztržený spodek, tmavé okraje, slabé řádky (`ClipFXTests.testVHSTapeRenders`)
- [x] OSD vlastním pixelovým písmem (`VHSFont`): kazeta a zelené TBC / REC, SP a čas, datum, timecode v černém boxu. Datum a čas = kdy byl klip natočený (`RecordedDate`, Krystof: "datum pořízení"). Nové posuvníky Měkkost a Výpadky, přepínače Roztržený spodek, Tmavé okraje, Čas, Timecode
- [ ] Na iPhonu otestovat: VHS na klipu (výchozí nastavení), přehrávání plynulé, export vypadá stejně jako náhled, datum a čas odpovídají natočení klipu (i u fotky a u klipu z Fotek), VHS na GIFu a na vrstvě úprav
- [ ] Mac (parita, nestavět, dokud o to Krystof nepožádá; Android hotovo 2026-12-23, Android 1.5.2 01): nový VHS look (`VHSRenderer` a `VHSFont`) a nová pole `softness`, `dropouts`, `bottomNoise`, `edges`, `time`, `timecode`, datum z natočení klipu. Staré verze projekt s novými poli otevřou (pole navíc ignorují), jen VHS bude vypadat po staru

**Maska tahem prstu a zoom náhledu všude** (iOS 1.5.2 30, 2026-12-22, Krystof: do 1.5.2, větev `claude/ios-152-30-maska-zoom-926f23`):
- [x] Křivka: klikání navazuje na poslední bod, ťuknutí na první bod masku uzavře, na uzavřené masce ťuknutí na čáru přidá bod (`CropRect.closed`, `CurveMask.tap`)
- [x] Křivka: přepínač Kreslit / Body, maska jedním tahem prstu, sama se uzavře, 12 až 40 bodů (`CurveMask.outline`)
- [x] Zoom náhledu kolem prstů a posun dvěma prsty s otevřeným panelem (maska, ořez, všechny panely), posun omezený na okraje obrazu (`ViewZoom`, `TwoFingerView`)
- [x] Zoom zůstane po výběru a po zavření panelu, vybrané jde hýbat i při zoomu
- [x] Testy `CurveMaskTests`
- [ ] Na iPhonu otestovat: kreslení masky prstem, klikání a uzavření, přidání bodu na čáru, zoom a posun dvěma prsty v Oříznout a v jiném panelu, zoom po výběru klipu a vrstvy, posun vybraného klipu při zoomu
- [x] Android model zná pole `closed` (jen data, aby projekty zůstaly stejný JSON a parity test prošel)
- [ ] Mac (parita, nestavět, dokud o to Krystof nepožádá; Android hotovo 2026-12-23, Android 1.5.2 01): navazující body a uzavření ťuknutím na první bod, kreslení tahem, zoom kolem prstů a posun dvěma prsty, zoom po výběru. Mac pole `closed` nezná (ignoruje ho, maska vypadá stejně)

## 1.3.3 (větev `main`)

1.3.3 je venku v App Store (vydaná 2026-12-05, build 2612030839). 1.3.2 vyšla 2026-11-30 (build 2611290909). Na `main` jdou dál jen drobné opravy, novinky do 1.4. Stav je v roadmapě na `main`. Opravy 1.3.3 (malé iPhony SE a mini, pády na 4 GB iPhonech, ťuknutí do timeline a náhledu, keyframy masek) jsou sloučené do `v1.4` (2026-12-01).

## 1.4 (větev `v1.4`)

**1.4.1 čeká na kontrolu Applu** (odesláno 2026-12-12, build 2612121154, po schválení se vydá sama). Viz [release-1.4.1.md](release-1.4.1.md).

### 1.4.1 část 12, export zaseknutý na závěrečné kartě (2026-12-12)
- [x] Zvuk má při exportu vlastní čtečku, karta nečeká na vrstvy, které už skončily (`EndCardOverlayTests`)
- [ ] Ověřit na iPhonu s projektem, který se zasekával. Odeslaný build 2612121154 opravu NEMÁ
- [ ] Přenést na `mac-tracks` a `main` (`v1.5` už ji má, sloučeno 2026-12-13)

### 1.4.1 část 11, Negativ s červeným snímkem (větev `claude/ios-141-11-maska-prechod-26c1a7`, 2026-12-12)
Sloučeno do `v1.4`.
- [x] Poslední snímek prvního klipu je červený (Multiply), pak negativ, při každém fps právě jeden
- [x] Android: červený snímek před negativem (parita, `InvertCut.shown` z iOS), hotovo 2026-12-23, Android 1.5.2 01
- [ ] Mac: červený snímek před negativem (parita), nestavět, dokud o to Krystof nepožádá

### 1.4.1 část 11, maska v přechodech (větev `claude/ios-141-11-maska-prechod-26c1a7`, 2026-12-12)
Sloučeno do `v1.4`.
- [x] Maska osoby a Vjezd postavy najdou masku znovu po trimu, Slipu, změně rychlosti, umístění a cropu
- [x] Silueta stojí do střihu (z prvního snímku druhého klipu), po střihu sleduje postavu snímek po snímku, stejně v náhledu i exportu
- [x] Android (`FlashMask.kt`) prověřen: stejnou chybu nemá, maska se hledá podle souboru a času začátku klipu a siluety se počítají při každé stavbě náhledu. Nic se tam neměnilo.
- [x] Android (parita, hotovo 2026-12-23, Android 1.5.2 01): silueta je ze začátku klipu a stojí celý přechod. Má být z prvního snímku po střihu a pak sledovat video
- [ ] Mac (parita, nestavět, dokud o to Krystof nepožádá): živá maska po střihu z iOS

### 1.4.1 část 10, Kopírovat jako overlay (větev `claude/ios-141-10-overlay-f83e18`, 2026-12-12)
Sloučeno do `v1.4`.
- [x] Tah vybraného klipu nahoru udělá ztlumenou kopii jako overlay, klip zůstane na místě (i s jediným klipem)
- [x] Tlačítko Kopírovat jako překrytí zpátky v liště klipu a v rychlých akcích
- [x] Android: tah klipu nahoru kopíruje, tlačítko v liště klipu, kopie ztlumená (parita). Hotovo 2026-12-12 (větev `claude/android-141-01-parita-af5add`)
- [ ] Mac: kopie jako overlay ztlumená, texty a tip podle iPhonu (parita)

### Android 1.4.1 část 1, parita (větev `claude/android-141-01-parita-af5add`, 2026-12-12)
Hotovo na větvi, čeká na sloučení do `v1.4` (INBOX) a test na telefonu (jediný seznam v [android.md](android.md), Potřebuje skutečný telefon).
- [x] Použít na, titulky klipu, Duplikovat projekt, crop, přechody, efekty na vrstvách a hotfixy z iOS 1.4.1

### 1.4.1 část 9, Použít na všechny / vybrané (větev `claude/ios-141-09-pouzit-na-4c672a`, 2026-12-12)
Sloučeno do `v1.4`.
- [x] Hlasitost (i ztlumení) na všechny / vybrané hraje hned, zvuky a rychlost video vrstvy taky
- [x] Jedna společná cesta pro Použít na, hláška s počtem, bez falešného "hotovo", jen skutečná změna je krok zpět
- [x] Filtr vypnutý jde použít na ostatní, vybrat jde jen to, co nastavení vezme
- [x] Android: projít Použít na všechny / vybrané stejně (hlasitost musí přestavět zvuk, hláška s počtem, filtr vypnutý) (parita). Hotovo 2026-12-12 (větev `claude/android-141-01-parita-af5add`)

### 1.4.1 část 8, Duplikovat projekt (větev `claude/ios-141-08-duplikace`, 2026-12-11)
Sloučeno do `v1.4`.
- [x] Duplikovat v menu projektu na domovské obrazovce (samostatná kopie, média sdílená, smazání jednoho nerozbije druhý)
- [x] Android: Duplikovat v menu projektu (parita). Hotovo 2026-12-12 (větev `claude/android-141-01-parita-af5add`)

### 1.4.1 část 7, titulky pro jeden klip (větev `claude/ios-141-07-titulky-1e559b`, 2026-12-11)
Sloučeno do `v1.4`.
- [x] Menu "Titulky pro tento klip": stopy pod sebou v pořadí timeline, Nová stopa vždy vidět, limetková fajfka, Export ztlumený; kratší list Nová stopa titulků
- [x] Krátký klip už nevisí na "Načítám zvuk" (čte se jen úsek klipu, s tichem kolem, čtení jde zastavit)
- [x] Titulky jednoho klipu nevynechají první slovo a končí s klipem (`CaptionFit`, testy)
- [x] Limit stop titulků: v kódu žádný, "max 6" byla useknutá Nová stopa ve vodorovné řadě menu
- [x] Řádky stop v menu ukazují první slova stopy v jejím stylu, jazyk jako malý popisek (2026-12-12)
- [x] Android: totéž (menu stop svisle s náhledem stylu, čtení jen úseku klipu, slova a řádky uvnitř klipu). Hotovo 2026-12-12 (větev `claude/android-141-01-parita-af5add`)

### 1.4.1 část 6, crop snapping a keyframy s timeline (větev `claude/ios-141-06-crop-snap-d6ca2b`, 2026-12-11)
Sloučeno do `v1.4`.
- [x] Crop se přichytí ke středu a okrajům obrazu (Obdélník, Elipsa, Křivka), vodicí čára a jemná haptika
- [x] Přidání keyframu cropu složí panel do jednoho řádku a ukáže timeline jen pro scrubování (tah nahoru vrátí celý panel)
- [x] Android: snapping cropu a složený panel Crop s timeline při keyframech (parita). Hotovo 2026-12-12 (větev `claude/android-141-01-parita-af5add`)
- [ ] Nápad na 1.5: Keyframe editor s easingem (inbox 2026-12-11). Otevře se ťuknutím na "graf". Zjednodušená timeline (jen klipy a keyframy, nic jiného upravovat nejde), keyframy jdou přesouvat. Při pohybu mezi keyframy jde ťuknout na typ easingu a použije se na úsek mezi keyframy, kde stojí playhead. Musí ukázat timeline (klidně menší přehrávač) a zároveň jít upravovat hodnoty ve slide up menu. Nestavět, dokud o to Krystof nepožádá.

### 1.4.1 část 5, crop (větev `claude/ios-141-05-crop-4c2620`, 2026-12-11)
Sloučeno do `v1.4`.
- [x] Crop > Použít na (Všechny klipy / Vybrat klipy) kopíruje celý crop i s keyframy, nově i u obrázků a videí v horních stopách
- [x] Keyframy cropu u obrázků a videí v horních stopách (dřív crop vrstvy keyframy neměl vůbec)
- [x] Android: crop v keyframech vrstvy a Použít na pro crop (parita; Android klíč `crop` u keyframu vrstvy zatím jen uchová, nepoužije). Hotovo 2026-12-12 (větev `claude/android-141-01-parita-af5add`)

### 1.4.1 část 4, přechody (větev `claude/ios-141-04-prechody-57c071`, 2026-12-10)
Sloučeno do `v1.4`.
- [x] Přechod přes Použít na (vybrané střihy) se ukázal na timeline, ale v přehrávání chyběl
- [x] Vjezd postavy rozdělený na 4 přechody: nahoru, dolů, doleva, doprava (staré projekty a Oblíbené se převedou)
- [x] Android: Vjezd postavy jako 4 dlaždice (parita, soubory už jsou kompatibilní). Hotovo 2026-12-12 (větev `claude/android-141-01-parita-af5add`)

### 1.4.1 hotfix (větev `claude/ios-141-hotfix`, 2026-12-10)
Tři opravy z Krystofova testu 1.4: lag přiblížené timeline při přehrávání, Play po úpravě skákal na začátek, zahřívání telefonu. Hotovo na větvi, čeká na sloučení do `v1.4` (INBOX) a test na iPhonu. Jak 1.4.1 vyjde, rozhodne Krystof.
- [x] Lag timeline při zoomu
- [x] Play po úpravě skočí na začátek
- [x] Zahřívání: waveforma se při chybě četla dokola (opraveno), menší práce timeline při přehrávání
- [x] Přechod, Použít na > Vybrat: vybírají se střihy mezi klipy, ne klipy

### 1.4.1 část 3 (větev `claude/ios-141-03-zaseky-e4d17e`, 2026-12-10)
Sloučeno do `v1.4`.
- [x] Titulky: "Načítám zvuk" se zasekne při prvním generování, nejde zrušit
- [x] Anamorphic: export bez desqueeze (hlášení uživatele)
- [x] Autotune: "Pracuju na hlasu" visí, i když je hlas hotový (i po vyprázdnění Caches)
- [x] Oddělit čas playheadu od `EditorModel` (iOS 1.5 25, 2026-12-15, `PlayheadClock`): při přehrávání se celá střižna překreslí 10x méně. Ověřit plynulost na iPhonu v TestFlightu.

### 1.4.1 efekty na overlayích a textech (větev `claude/ios-141-efekty-overlay-9f0629`, 2026-12-10)
- [x] Efekty (panel s kategoriemi, Oblíbené, Použít na) na textech, obrázcích a videích v horních stopách, náhled i export. Text bez VHS a Dadcam. Čeká na sloučení do `v1.4` (INBOX) a test na iPhonu.
- [x] Na později (1.5): efekty na adjustment vrstvách a Stacku (iOS 1.5 24, 2026-12-15, sloučeno do `v1.5`)


Velké novinky: Presets bundle (SUBS titulky, TEXT, TRANS přechody, EFF efekty), audio (Autotune, Bombo Library), texty a Stacky.
Podrobné zadání každé položky a technické poznámky: [1.4-backlog.md](1.4-backlog.md). Kódy (CAP-01 a další) odpovídají backlogu.
Plán: Krystof nejdřív otestuje novinky na iPhonu, pak se 1.4 vydá z `main` (1.3.3 už je venku, takže `v1.4` jde sloučit do `main`, až bude 1.4 otestovaná; opravy 1.3.3 z `main` se slučují do `v1.4`).
Helper (průvodce) v 1.4 není, jde až v 1.5 (Krystof 2026-12-05). Všechny dosavadní TestFlight buildy 1.4 s Helperem byly z `v1.5`, takže před vydáním 1.4 je potřeba TestFlight build čistě z `v1.4` a otestovat ho.
- [ ] TestFlight build čistě z `v1.4` (bez Helpera) a test před vydáním 1.4

Plán verzí (Krystof 2026-12-05):
- 1.4: Dadcam (22), SUBS-01 Yellow Box (23), SUBS-02 až 04 (27, i Mixed font slovo po slově), efekty Drop shadow, Stop motion, Slow shutter (24), přechody Inverted frame a Subject slide in (25), Ořez > Křivka Smooth / Choppy (26), lišta seřazená podle barev skupin a Knihovna zvuků v 1.4 schovaná (28), Autotune jako samostatná ikona v liště (29). Pak TestFlight build čistě z `v1.4`.
- 1.5: Bombo (Helper), Knihovna zvuků (Bombo Library, kurátorská verze `v2/`, schválená 2026-12-13), Magic Mask a zbytek backlogu 1.4 (Tracker HUD, Paper Cutout, Depth Pass, Snap Bar, TXT-01, TXT-02, AUD-00, efekty na adjustment vrstvách a Stacku, pojistky, Apple Log 2).
- Pozor při slučování `v1.4` do `v1.5`: Knihovna zvuků musí ve `v1.5` zůstat zapnutá (přepínač popíše iOS 1.4 28).

Hotovo na větvi (CI zelené):
- [x] CAP-01 Export titulků (SRT soubor nebo text)
- [x] Import SRT do titulků: iOS, Android, Mac přetažení z Finderu (2026-11-30, inbox)
- [x] Jemné barvy skupin u ikon v liště akcí na iPhonu a iPadu, stejné jako na Macu (2026-11-30, inbox). Android hotovo 2026-12-01
- [x] Lišta akcí na iPhonu a iPadu seřazená podle barev skupin, stejné pořadí ve všech stavech (2026-12-05, iOS 1.4 28, větev `ios-14-28-lista-barvy`, čeká na sloučení). Android a Mac: Mac už řadí; Android hotovo 2026-12-05 (Android 17)
- [x] AUD-02 Živý voiceover, nahrávání hlasu za běhu videa
- [x] AUD-05 Auto Mix, zvukový mix jedním klepnutím
- [x] STK-01 Stacky se všemi stopami (texty, obrázky, videa)
- [x] STK-02 Keyframe a Easing pro Stack v řádku přehrávání
- [x] AUD-03 Křivka zvuku hlavních klipů ve spodním okraji klipu (2026-11-29, TestFlight build 2611291559)
- [x] Inbox 2026-11-29: Stack (trim drží vrstvy na snímcích, Stack z jednoho klipu, rychlé menu), Auto mix (opravy hlasitosti, ztlumené zůstanou ztlumené, panel jen s předvolbami, nová ikona), voiceover vždy z mikrofonu iPhonu
- [x] Opravy z 1.3.2 (`main`) sloučené do `v1.4` (2026-11-29)
- [x] První TestFlight build 1.4 (2026-11-29, build 2611291421)

Čeká na Krystofa:
- [ ] Barvy ikon v liště akcí (2026-11-30, v dalším TestFlight buildu): vybrat klip, text, zvuk a nic; ikony mají barvu skupiny, zapnuté věci (Efekty, Stack s vrstvami...) dál limetkové, vypnuté ikony šedé
- [ ] Import SRT (2026-11-30, v dalším TestFlight buildu): Titulky > Importovat SRT (bez titulků i s nimi), v nástrojích stopy titulků Importovat SRT > Nahradit / Přidat, zkusit český soubor ze staré Windows appky (Windows-1250), Undo. Na Macu přetáhnout .srt do střižny.
- [ ] TestFlight build 2611291826 (2026-11-29, LOG záběry): importovat Apple Log klip (iPhone i Blackmagic Camera), zkusit obě volby, "A už se mě neptej" a řádek LOG záběry v Nastavení, Výchozí hodnoty
- [ ] TestFlight build 2611291917 (2026-11-29): VHS efekt a filtr VHS, nové přechody Záblesk / Třes / Light leak / Glitch, předělaný Zoom / Posun / Pop (posuvníky Ostrost pohybu a Motion blur), Camera Shake s motion blurem už neztmavuje obraz
- [ ] Otestovat build z TestFlightu na iPhonu (seznamy "To check on device" v backlogu)
- [ ] STK-01: potvrdit dva předpoklady (vrstva ve Stacku dostane všechno ze Stacku, jako složený klip; vrstvy se do Stacku přidávají klepnutím a nástrojem Vrstvy)
- [ ] AUD-03: křivka je zatím uvnitř spodního okraje klipu. Sedí to, nebo radši tenký řádek pod klipy?
- [ ] Auto mix: hudba zatím netestovaná. Otestovat znovu efekty a hlasitost exportu po opravě.
- [ ] AUD-02: opakovaný záběr přes starý voiceover jde zatím do nového řádku (ne nahrazení). Stačí to?

Další na řadě (pořadí podle plánu z 2026-11-29):
- [x] LOG záběry: rozpoznání Apple Log při importu, otázka s "A už se mě neptej", volba v Nastavení, Výchozí hodnoty (2026-11-29)
  - [ ] Později: Apple Log 2 (nejnovější iPhony, potřebuje vlastní převodní filtry) a otázka i u videa přidaného jako vrstva **Přesunuto do 1.5 (Krystof 2026-12-05).**
- [x] AUD-04 Bombo Library (2026-12-03, iOS 1.4 17, větev `claude/ios-14-17-bombo-library`, čeká na sloučení): Knihovna zvuků v appce (Hudba / Zvukové efekty / Oblíbené, kategorie, hledání, náhled, + na playhead, srdíčko, offline cache), přibalená startovní sada, plná knihovna z veřejného repa `krechkry/bombo-library` (GitHub Pages, stahuje a ověřuje GitHub Action). Lišta: "Přidat zvuk" a "Knihovna zvuků" místo "Zvuk". **Přesunuto do 1.5 (Krystof 2026-12-05).**
  - [x] ~~Krystof: projít první knihovnu~~ Nahrazeno kurátorskou knihovnou (iOS 1.5 04, 2026-12-13): `https://krechkry.github.io/bombo-library/v2/` (náhledová stránka k poslechu), seznam `curated.json`, audit `audit-2026-12.md`. Appka na větvi `claude/ios-15-04-knihovna` čte `v2/`.
  - [x] Krystof poslechl `v2/` a schválil (2026-12-13, "jinak super! pojďme dál"), větev `claude/ios-15-04-knihovna` sloučená do `v1.5`.
  - [ ] Android a Mac čtou pořád první knihovnu (kořen webu): přejít na `v2/` (Krystof: ano, ale až bude iOS fakt hotové) (kategorie, podtypy, pořadí, české názvy z manifestu, zmizelé oblíbené). Až Krystof schválí obsah.
  - [ ] Až všechny appky čtou `v2/`: první knihovnu z webu stáhnout (`sources.json` a `tools/build.py` přesunout do archivu).
  - [ ] Později: Freesound CC0 (potřebuje API klíč, Krystof 2026-12-13: teď ne), BPM u hudby
  - [x] V 1.4 schovaná přepínačem `SoundLibraryFeature.on = false`, přijde v 1.5 (Krystof 2026-12-05, iOS 1.4 28, větev `ios-14-28-lista-barvy`). Při slučování do `v1.5` přepnout na `true`.
  - [ ] Mac: lišta po kategoriích má pořád "Zvuk"; přidat "Přidat zvuk" a "Knihovna zvuků" (pro Mac mastera)
  - [x] Android: Knihovna zvuků a Přidat zvuk hotové 2026-12-04 (Android 12, větev `claude/android-12-parita`)
- [x] Hudba (robo písničky) z 1.4 vypnutá (2026-12-03, Krystof "Robo music zatím vzdáme"): přepínač `MusicFeature.robo = false`, kód zůstává, viz Robo Proxy Music níže
- [ ] Systém efektů (pravidla v backlogu: jeden efekt na klip, pamatuje si poslední nastavení, efekty i na adjustment vrstvách, nesmí shodit appku)
  - [x] Základ (2026-11-29): nástroj Efekty u klipu, jeden efekt na klip, pamatuje si poslední nastavení, Reset
  - [x] Efekty na adjustment vrstvách a na Stacku (iOS 1.5 24, 2026-12-15, větev `ios-15-24-fx-adjustment-stack`, sloučeno do `v1.5`). Vrstva úprav: Otřesy kamery, VHS, Dadcam, Nízká kvalita, Rozmazání objektivu, Helios na všechno pod ní. Stack: totéž plus Stín a Stín na zemi. Bez Cenzury, Stop motion a Dlouhé závěrky (ty zůstávají na klipech). Na iPhonu otestovat.
  - [x] Android: efekty na vrstvě úprav a na Stacku (2026-12-15 noc, Android 1.5 parita, ve `v1.5`; Stack: na každý jeho klip, bez jeho vrstev)
  - [ ] Mac: efekty na vrstvě úprav a na Stacku (parita). Nestavět, dokud o to Krystof nepožádá
  - [x] AutoZoom a Vyplnit u vrstev (iOS 1.5 26, 2026-12-16, sloučeno do `v1.5`). Na iPhonu otestovat.
  - [x] Průběh zvuku u video vrstev na timeline (iOS 1.5 26, 2026-12-16, sloučeno do `v1.5`). Na iPhonu otestovat i rolování s hodně vrstvami. Android doplnit.
  - [x] Vlastní GIFy (iOS 1.5 26 GIFy, inbox 2026-12-17, 2026-12-18, sloučeno do `v1.5`): Samolepky přejmenované na GIFy, Moje (import z Fotek a Souborů, v každém projektu, mazání podržením), Vytvořit vlastní (úsek videa, Lidé / Hlavní objekt, průhledný GIF), kopie vlastností nikdy jako link (nová id keyframů, testy). Na iPhonu otestovat, hlavně Vytvořit vlastní (v simulátoru Vision masky nejdou). Mac a Android: GIFy v Moje a Vytvořit vlastní zatím ne. Kopie jako link se v kódu nenašla: když ji Krystof uvidí znovu, poslat přesné kroky.
  - [ ] Video vrstva jako klip, zbytek (1.5 26, proč ne hned je v decisions 2026-12-16): Stabilizovat (analýza na videu vrstvy), Rozmazání pohybem (render vrstev), Zmrazit, Řeč, Zvuk z videa. Titulky ze zvuku vrstvy spíš ne. Android: AutoZoom a Vyplnit u vrstev doplnit.
  - [x] Inbox 2026-12-15 (iOS 1.5 24, sloučeno do `v1.5`): kopírování vlastností mezi všemi typy (klip, vrstva, vrstva úprav, Stack), Použít na v Transformaci, Stack jen z vrstev, klip ze Stacku do jiného Stacku (přesun; 2026-12-16: starý Stack s jedinou věcí a bez vzhledu se rozpustí), Do skupiny, Zmrazit / Pozpátku / Kopírovat jako overlay na konec lišty. Na iPhonu otestovat.
  - [ ] Stack z vrstev: táhnout celou skupinu v časové ose najednou (teď se vrstvy posouvají po jedné v otevřeném Stacku); výběrový rámeček v náhledu kolem jeho vrstev, ne kolem celého plátna
  - [ ] Mac: kopírování mezi typy, Stack z vrstev, Do skupiny, nové pořadí lišty (parita). Nestavět, dokud o to Krystof nepožádá. Android hotovo 2026-12-23, Android 1.5.2 01
  - [x] Pojistky pro těžké efekty (rozpočet na snímek, hlídání paměti): iOS 1.5 25, 2026-12-15, `HeavyFX` (Rozmazání objektivu a Helios při přehrávání lehčí, v pauze a exportu beze změny). Maska postavy se při přehrávání bere znovu pro 1 až 2 snímky (2026-12-16). Ověřit na iPhonu v TestFlightu. Další těžké efekty (Tracker HUD) mají jít přes `HeavyFX` taky. Mac a Android: zatím ne.
  - [ ] EFF-01 Tracker HUD (otázka: jeden efekt se třemi přepínači Coordinates / Boxes / Lines?) **Přesunuto do 1.5 (Krystof 2026-12-05).**
  - [x] EFF-02 Camera Shake (2026-11-29). Oprava 2026-11-29: s motion blurem byl obraz moc tmavý (v buildu 2611291712), opraveno.
  - [x] EFF-03 VHS Overlay plus filtr VHS ve Filtrech (2026-11-29)
  - [x] EFF-04 Mosaic Blur (2026-11-29, zatím na celý obraz, oblast podle masky / ořezu později)
  - TestFlight build 2611291712 (2026-11-29): inbox opravy + efekty
  - [x] EFF-05 Dadcam (2026-12-05, větev `ios-14-22-dadcam`, sloučeno do `v1.4`; Mac zatím ne, Android hotovo 2026-12-05 v Android 17, jemnější výchozí podle iOS 22b 2026-12-06 v Android 18)
    - [x] Jemnější podle feedbacku z TestFlightu (2026-12-05, větev `ios-14-22b-dadcam-jemnejsi`, čeká na sloučení do `v1.4` a test): výchozí 360p, bez špinavého objektivu, bez přidaného přepalování, záře jen jemně na hranách, malé hvězdice jen z přepálených světel. Android má ještě starý vzhled, do parity.
  - [x] EFF-06 Drop shadow, EFF-07 Stop motion, EFF-08 Slow shutter (2026-12-05, iOS 1.4 24, větev `ios-14-24-efekty`, sloučeno do `v1.4` 2026-12-05). Jen na klipu v hlavní stopě; na vrstvě a Stacku až s efekty na vrstvách. Mac zatím ne, Android hotovo 2026-12-05 (Android 17).
  - [ ] Otestovat na iPhonu: Stín na zmenšeném a oříznutém (Elipsa) klipu, Stop motion s keyframy pozice a posouvání po časové ose, Slow shutter na záběru s pohybem, náhled i export
- [ ] Přechody (pravidla: rychlá bezier křivka, skutečný motion blur 180°, žádný zoom blur, pamatují si nastavení)
  - [x] TRANS-00 Předělat Zoom, Pop in a Swipe (2026-11-29)
  - [x] TRANS-01 Flash (2026-11-29)
  - [x] TRANS-02 Camera Shake (2026-11-29)
  - [x] TRANS-03 Film Light Leak (2026-11-29, 4 palety barev)
  - [x] TRANS-04 Glitch Flash (2026-11-29)
  - [ ] TRANS-05 Flash Mask
  - [ ] TRANS-06 Paper Cutout **Přesunuto do 1.5 (Krystof 2026-12-05).**
  - [ ] TRANS-07 Depth Pass (otázka: vadí model na hloubku navíc ve velikosti appky?) **Přesunuto do 1.5 (Krystof 2026-12-05).**
  - [x] TRANS-08 Inverted Frame (Negativ) a TRANS-09 Subject Slide In (Vjezd postavy) (2026-12-05, iOS 1.4 25, větev `ios-14-25-prechody-2`, sloučeno do `v1.4` 2026-12-05)
    - [ ] Otestovat na iPhonu: oba přechody mezi klipy, Negativ krátký i dlouhý s nádechem, Vjezd postavy ze všech 4 stran s člověkem i bez, motion blur, náhled i export
    - [ ] Mac: zatím ne. Android hotovo 2026-12-05 (Android 17, celý klip vjíždí místo postavy)
  - [x] Přechody s maskou začínají na Hlavní objekt, Maska osoby bez černého snímku, Použít na Všechny / Vybrat střihy (2026-12-05, iOS 1.4 25b, větev `ios-14-25b-maska-hlavni-objekt`, čeká na sloučení do `v1.4`)
    - [x] Android: ztmavení 0,65, výchozí Hlavní objekt, Použít na Všechny / Vybrat střihy (2026-12-05, Android 17)
    - [ ] Mac: zatím ne
  - [x] Efekty: Použít na Všechny klipy / Vybrat klipy (2026-12-06, iOS 1.4 30, větev `ios-14-30-efekty-pouzit-na`, čeká na sloučení do `v1.4`)
  - [x] Kategorie a Oblíbené v knihovnách Efekty a Přechody (2026-12-07, iOS 1.4 31, větev `ios-14-31-kategorie-oblibene`, čeká na sloučení do `v1.4`). Android a Mac zatím ne.
    - [ ] Otestovat na iPhonu. Mac: zatím ne. Android hotovo (2026-12-15 noc)
- [x] Osm výchozích presetů titulků (2026-12-02, Krystof): Clean, Brainrot, Box highlight, Mixed font, Cinematic, Cinematic 2, Write on basic, Popping. Nové animace Poskakování a Vyskakující slova.
  - [ ] Otestovat na iPhonu: každý preset v náhledu i v exportu, starý projekt s Punch / Box (vzhled zůstane), karty presetů
  - [x] Presety podruhé (2026-12-03, iOS 1.4 12, větev `claude/ios-14-12-presety-nahledy`): Brainrot Luckiest Guy a všechna slova barevná, Box highlight se stínem a pop animací, Mixed font opravdu mixuje písma, Cinematic 2 Barlow a pruh těsně u písmen, Popping Nunito Black
  - [x] Brainrot bílá slova a mluvené slovo v barvě ze sady (nastavitelná), Mixed font write on po slovech, mluvené slovo druhým písmem, volba Písmo 1 / Písmo 2 (2026-12-03, iOS 1.4 14, větev `claude/ios-14-14-brainrot-mixed`, čeká na sloučení do v1.4)
  - [ ] Otestovat na iPhonu: Brainrot barvy a jejich nastavení, Mixed font naskakování a obě písma, náhled i export
  - [x] Pohyblivé náhledy místo ikonek v Animaci (In / Out), přechodech a efektech (2026-12-03, stejná větev)
  - [ ] Otestovat na starším iPhonu: plynulé posouvání řad s náhledy
  - [ ] Stejné presety na Macu (zatím nestavět)
  - [x] Stejné presety na Androidu (2026-12-02, větev `claude/android-02-screens-v14`). Druhá verze presetů, Mluvené slovo barevně, Dvě písma a karty kreslené rendererem 2026-12-03 (Android 11, větev `claude/android-11-parita`)
- [x] BPM projektu (2026-12-02, nápad diváka): ruční tempo jako v DAW, tap tempo, první doba podle playheadu, takt, mřížka dob a taktů na timeline, přichytávání k ní (má přednost před dobami hudby). Výchozí vypnuto. Nástroj BPM v liště bez výběru a v panelu Beats.
  - [ ] Otestovat na iPhonu: zadat BPM ručně, vyťukat, První doba tady, mřížka při zoomu, přichytávání střihu, textu a zvuku, vypnout a zapnout
  - [ ] BPM projektu na Mac: zatím ne. Android: model, nástroj BPM, mřížka a přichytávání hotové 2026-12-02 (větev `claude/android-02-screens-v14`, sloučeno do v1.4)
- [x] Hlasitost v dB (2026-12-02, Krystof): -32 až +32 dB, výchozí 0 dB, přes 0 dB zesílení (fried audio), dvojklik vrátí 0 dB. Větev `ios-1.4-08-hlasitost-db`.
- [x] Motion blur a Maska bez osoby (2026-12-04, iOS 1.4 20, větev `ios-14-20-blur-maska`, čeká na sloučení): víc mezisnímků motion blur podle rychlosti pohybu (náhled do 16, export do 64), Maska osoby bez člověka jen záblesk, silueta se rozsvítí postupně (posuvník Rozsvícení masky), živé posuvníky přechodů (smyčka při tažení), Play v panelu přechodu jen smyčka přechodu.
- [x] Ořez > Křivka Smooth / Choppy (2026-12-05, iOS 1.4 26, Krystof, větev `ios-14-26-custom-maska`, čeká na sloučení): Choppy rovné čáry a ostré rohy (výchozí u nových), Smooth oblá čára (staré nakreslené křivky). Mac: zatím ne. Android hotovo 2026-12-05 (Android 17).
- [x] Ořez a maska na vrstvě s trackingem (2026-12-05, iOS 1.4 21, Krystof, větev `ios-14-21-tracking-overlay-orez`, čeká na sloučení): tracking a stabilizace vrstvy zapečené do jejího obrazu, ořez a maska až na přerámovaný obraz, rámeček sedí na výřezu, poloha vrstvy a připnutí beze změny.
  - [ ] Otestovat na iPhonu: klip s trackingem přetáhnout do vrstvy, Oříznout Obdélník / Elipsa / Křivka, Maska osoby a Custom, připnutí, export
  - [x] Hlavní stopa: ořez zůstává na surovém záběru (tracking pak posouvá obraz i s výřezem), "nejdřív tracking, pak ořez" platí jen ve vrstvách. Krystof 2026-12-05: "Tak nechat."
  - [ ] Mac: ověřit, jestli vrstva s trackingem / stabilizací nemá stejnou chybu (ořez před stabilizací, rámeček bez ní), a sjednotit pořadí tracking, ořez a maska, transformace vrstvy. Android hotovo 2026-12-05 (Android 17: stabilizace a tracking přerámují vlastní obraz vrstvy před ořezem).
- [x] Půl kuličky přechodu a tracking (2026-12-04, iOS 1.4 19, Krystof, větev `ios-14-19-kulicka-tracking`, čeká na sloučení): půlka tlačítka přechodu na začátku a konci videa (příchod z černé / odchod do černé, panel Příchod / Odchod), nová ikona (kolečko napůl vyplněné), subjektový tracking se ve vrstvách nepoužije (už nepřetahuje připnutou vrstvu), po návratu do main platí.
  - [ ] Otestovat na iPhonu: půlky na krajích, panel Příchod / Odchod, ikona, tracking main klipu + připnutá video vrstva v náhledu i exportu
  - [ ] Mac: půlky na krajích a nová ikona zatím ne. Android hotovo 2026-12-05 (Android 17)
- [x] Přechody, Crop a Helper trim (2026-12-04, iOS 1.4 18, Krystofův feedback k TF 2612032257, větev `ios-14-18-prechody`, čeká na sloučení): přechod Maska osoby (TRANS-05), menu přechodů a efektů jako knihovna s Upravit, Délka nahoře, bez Začátek / Konec a popisků, Oříznout zase samostatně. Helper (oprava cyklení prohlídek, Slide v trimování) na větvi `ios-15-18-helper-trim` z `v1.5`.
- [x] Tlačítko přechodu na střihu (2026-12-03, iOS 1.4 13, Krystof, větev `claude/ios-14-13-tlacitko-prechodu`, čeká na sloučení): bez výběru kulaté tlačítko na každém střihu hlavní stopy, šedé = přidá prolínačku a otevře panel, bílé = otevře přechod.
  - [x] Jen čisté ťuknutí a bez automatické prolínačky (2026-12-14, iOS 1.5 10, Krystof k TF 1.5 2612140646, ve `v1.5`): scrub, zoom ani zastavení timeline tlačítko nespustí, ťuk otevře panel se zvoleným Žádný. Otestovat na iPhonu. Mac: zatím ne. Android hotovo (2026-12-15 noc).
  - [ ] Otestovat na iPhonu: přidání, úprava, zoom ven (tlačítka mizí u úzkých klipů), Stack, trim a tažení klipů kolem tlačítka
  - [ ] Mac: zatím ne. Android hotovo 2026-12-03 (Android 11, větev `claude/android-11-parita`)
- [x] Oprava titulků "Operace zastavena" u klipu se Zvukem z videa a Titulky vedle Rozdělit (2026-12-03, iOS 1.4 11, větev `claude/ios-14-11-titulky-oprava`, čeká na sloučení). Opravu převzít i do `main` (1.3.3) a v1.5. Android opraveno stejně 2026-12-03 (Android 08, větev `claude/android-08-parita`).
  - [ ] Otestovat na iPhonu: klip, Stack, video vrstva a zvuk na +12 a +32 dB v náhledu i exportu, fade a Auto mix, starý projekt
  - [ ] Stejné na Macu (zatím nestavět)
  - [x] Android: dB posuvník -32 až +32 a zesílení nad 0 dB v náhledu i exportu (2026-12-02, větev `claude/android-02-screens-v14`)
- [ ] Další presety titulků (otázka pro všechny: "Animate by" Row / Word / Character?)
  - [x] SUBS-01 Yellow Box (2026-12-05, iOS 1.4 23, větev `ios-14-23-yellow-box`, sloučeno do `v1.4` 2026-12-05)
    - [ ] Otestovat na iPhonu: preset v knihovně (živý náhled dlaždice), dva řádky s háčky a čárkami, změna barvy textu / boxu a písma, export
    - [ ] Mac: zatím ne. Android hotovo 2026-12-05 (Android 17)
  - [x] SUBS-02 Stacked Emphasis (2026-12-05, iOS 1.4 27, větev `ios-14-27-subs-02-04`, sloučeno do `v1.4` 2026-12-05)
  - [x] SUBS-03 Box Karaoke (2026-12-05, iOS 1.4 27, stejná větev)
  - [x] SUBS-04 VHS Retro (2026-12-05, iOS 1.4 27, stejná větev)
  - [x] Mixed font: druhé písmo pevně na nejdelším slově, ne na mluveném (2026-12-05, iOS 1.4 27, stejná větev). Android hotovo 2026-12-05 (Android 17).
  - [ ] SUBS-02 až 04 na Mac. Android hotovo 2026-12-05 (Android 17)
  - [ ] Otázka pro Krystofa: obecný přepínač "Animate by" Řádek / Slovo / Znak pro všechny presety, nebo stačí, co má který preset?
- [ ] Běží od 2026-12-05 (Krystof "pusť"): iOS 1.4 22 Dadcam (EFF-05), 24 efekty Drop shadow, Stop motion, Slow shutter, 25 přechody Inverted frame a Subject slide in, 26 Ořez > Křivka Smooth / Choppy
- [ ] TEXT-01 Snap Bar (v appce nesmí být jméno Snapchat) **Přesunuto do 1.5 (Krystof 2026-12-05).**
- [ ] TXT-01 Styl jednotlivých písmen v textu (otázka: které vlastnosti jdou po písmenech, návrh je v backlogu) **Přesunuto do 1.5 (Krystof 2026-12-05).**
- [ ] TXT-02 Animace textu Write on (otázka: nová volba "In" ve stávající záložce Animation, nebo vlastní sekce?) **Přesunuto do 1.5 (Krystof 2026-12-05).**
- [ ] AUD-00 Záložka Effects v audio nástrojích **Přesunuto do 1.5 (Krystof 2026-12-05).**
- [x] AUD-01 Autotune (tvrdý, robotický, tónina se pozná sama), hotovo 2026-12-05 ve větvi `ios-14-29-autotune` (iOS 1.4 29), sloučeno do `v1.4` 2026-12-05 a test na iPhonu. Po testu (TF 2612052243) 2026-12-06: pevně 0 ms, k tomu posuvníky Vocoder a Robo (větev `ios-14-29c-autotune-vocoder-robo`, čeká na sloučení a test na iPhonu). Android hotovo 2026-12-06 (Android 18, větev `android-18-autotune`, čeká na sloučení), Mac zatím ne.

Průběžně:
- [ ] Do `v1.4` slučovat opravy z `main`
- [ ] Android: novinky 1.4 portované jen zčásti. 2026-12-02 večer (větev `claude/android-03-parita`): Speech, nástroje Stacku, rychlost a reverse zvuku, Composite, Disable, Motion blur. 2026-12-02 noc (větev `claude/android-04-parita`, čeká na sloučení): Stabilize, Track na vrstvách, AutoZoom, Adjust a Filters pro vrstvy, adjustment layer, titulky pro vybrané klipy, importovaná a oblíbená písma, kreslený ořez. 2026-12-02 noc 2 (větev `claude/android-05-parita`, z android-04, čeká na sloučení): maska objektu (offline modely), Behind subject, video vrstvy a jejich výřez, překlad titulků offline, Track u klipu, písma a LUTy v .bbc. 2026-12-02 noc 3 (větev `claude/android-06-parita`, z v1.4, čeká na sloučení): Chroma key, Stack (maska, Stabilize, AutoZoom, Track, vrstvy, Open stack), tažení v náhledu, export výřezu a matte, filmové efekty a zrno / vinětace filtrů, Adjust Effects, vlastní filtry, ořez vrstev, keyframované barvy, plynulost pro Stacky a vrstvy, písmo na celou obrazovku, oprava času efektů u dalších klipů. 2026-12-03 (větev `claude/android-07-parita`, z v1.4, čeká na sloučení): Adjust Advanced (křivky, HSL), živý náhled posuvníků, Adjust pro Stack a s keyframy, menu filtru s posuvníky, ořez Stacku, pinStackLayers, look Stacku na jeho vrstvách, filmové efekty obrázkových vrstev, průhlednost a příchod / odchod klipu a Stacku, Stack Speed / Captions / Sound from video / Transition / Freeze, Slip vrstvy, Apply to (All + Pick clips) v dalších panelech, předvolby textu, délka klipu v Speed. Zbytek (malovaná maska, Smooth slow motion, prolnutí video vrstev a Enhance voice odložené) viz android.md. 2026-12-03 (větev `claude/android-08-parita`, z v1.4, čeká na sloučení): oprava titulků se Zvukem z videa, Pick clips u Mask / Motion blur / AutoZoom / Speech, Apply to u vrstev a zvuků, ořez Stacku na textech a obrázcích, barvy Stacku s keyframy na video vrstvách. 2026-12-03 (větev `claude/android-09-parita`, z v1.4, čeká na sloučení): Apply to výběrem vrstev a zvuků, Apply to u vzhledu vrstvy, ořez Stacku na video vrstvách, Export s vlastním nastavením, záložky v panelu textu. 2026-12-03 (větev `claude/android-10-parita`, z v1.4, čeká na sloučení): titulky jednoho klipu s výběrem stopy, styl titulků v sekcích, oprava křivek a HSL (nekreslily se), stabilizace Stacku u vrstev, export podle prvního klipu. 2026-12-03 (větev `claude/android-11-parita`, z v1.4, čeká na sloučení): panel titulků se záložkami a vlastními presety, presety titulků podruhé (Brainrot, Box highlight, Mixed font, Cinematic 2, Popping), Mluvené slovo barevně, Dvě písma, dlaždice animací, tlačítko přechodu na střihu, Titulky za Rozdělit, závěrečná karta, opravy pádu náhledu a titulků u klipu bez zvuku. 2026-12-04 (větev `claude/android-12-parita`, z v1.4, čeká na sloučení): Smooth slow motion, záře záložky Translate, Koupit a mít kartu vypnutou, Přidat zvuk, Knihovna zvuků (Bombo Library), v emulátoru ověřené titulky jednoho klipu s řečí a presety v náhledu. 2026-12-04 (větev `claude/android-13-parita`, z v1.4, čeká na sloučení): plus u řádku zvuku, HDR export, Smooth slow motion v náhledu ověřen. 2026-12-04 (větev `claude/android-14-parita`, z v1.4, čeká na sloučení): sloupec plusů vlevo od časové osy jako iOS, zrcadlení Stacku na vrstvách, pohyblivé zrno na obrázkových vrstvách. 2026-12-04 (větev `claude/android-15-parita`, z v1.4, čeká na sloučení): malovaná maska (Custom) přes EfficientSAM-Ti se sledováním po klipu, příchod / odchod vrstvy ve zrcadleném Stacku zrcadlený, zrcadlený Stack ověřen v emulátoru i v exportu. Zbytek viz android.md (prolnutí video vrstev a Enhance voice odložené) 2026-12-04 (Android 16, větev `android-16-parita`, čeká na sloučení): přechod Maska osoby, menu přechodů a efektů jako knihovna, Oříznout samostatně, rychlejší sledování Custom masky na statickém záběru. 2026-12-05 (Android 17, větev `android-17-parita`, z v1.4 370f7bf7, čeká na sloučení): CI v1.4 zase zelené (čtení projektů iOS 21 až 29), parita s iOS 19 až 29 kromě Autotune (nastavení se jen zachová): nové efekty a přechody, Fine-tune pohybu, půlky tlačítka přechodu, lišta podle barev, Křivka Sekaně / Plynule, vrstva s trackingem, presety titulků SUBS-01 až 04, Mixed font. Další: Autotune na Androidu, iOS 20 (až bude ve v1.4), karta importu s tipy, Track u Stacku po střihu.

## Robo Proxy Music (ODLOŽENO 2026-12-03, kód je ve `v1.4` vypnutý přepínačem `MusicFeature.robo`)

Krystof 2026-12-03: "Robo music zatím vzdáme. Je to hodně práce a nikam to nevede." Zapnutí později: `MusicFeature.robo = true`, vrátit text mikrofonu a privacy (návrh v `docs/app-store.md`).

Zadání: Krystofův dokument "Bombocut Robo Proxy Music" a jeho upřesnění z 2026-12-02 (celá písnička, ne 30 s smyčka). Zatím jen iOS.

- [x] Celá písnička (2026-12-02, iOS 1.4 09): hledání Deezer + iTunes, `SongMap` (vyměnitelná vrstva časování: délka, BPM, první takt, části, důrazy, tónina), BPM z Deezeru ověřené analýzou ukázky (ukázka jen v temp, hned smazaná), struktura z časů LRCLIB (texty se hned zahodí) nebo odhad, robo stopa přes celou délku (8-bit, každý refrén stejná robo melodie, BOMBO před dropem, deterministická), části a doby na timeline, BPM projektu, výběr začátku písničky, posun rytmu, tap to sync, export bez robo stopy s info "pusť písničku od 0:47". Testy v `Tests/RoboSongTests.swift`.
- [x] Název a verze: "Music" / "Hudba", půjde do 1.4, výjimka z offline jen pro hledání (2026-12-02)
- [x] Shrnutí podmínek Deezer, iTunes, LRCLIB v `docs/music-zdroje.md`, zdroj uvedený pod výsledky, User-Agent pro LRCLIB (2026-12-02)
- [ ] Krystof: rozhodnout Deezer (písemný souhlas, nebo náhrada) a iTunes (jen metadata) podle `docs/music-zdroje.md`, ověřit licenci LRCLIB
- [ ] Krystof: potvrdit text do privacy.html a App Privacy štítek (návrh v `docs/app-store.md`, sekce Music), pak ho vložit
- [ ] Krystof: poslechnout a otestovat na iPhonu (Zvuk > Hudba)
- [ ] Zpřesnění časování (research hotový, měření v decisions.md 2026-12-02). Zdroj se vymění v `SongMapSource`, generátor, timeline a export zůstanou.
  - [x] ShazamKit u App ID `cz.krechler.bombocut` je zapnutý (ověřeno 2026-12-02 přes App Store Connect API: SHAZAM_KIT). Vypínač v kódu `RoboShazam.serviceOn`.
  - [x] ShazamKit v appce (2026-12-02, iOS 1.4 10): poloha ukázky v písničce (mřížka z ukázky přes celou písničku, `RoboAnalysis.placed`) a začátek poslechu (Poslouchej od kteréhokoli místa, přepínač "Rozpoznat písničku (potřebuje internet)"). Bez internetu nebo bez služby vše jede dál bez něj.
  - [x] Změřeno, odkud jsou ukázky (2026-12-02, simulátor): Deezer skoro vždy kolem 48 s písničky (9 z 10 poznáno), iTunes různě podle verze (10 z 10). Čísla v decisions.md.
  - [ ] Na iPhonu (TestFlight, podepsaný build) ověřit, že chyby 401 zmizí a jak přesně sedí `matchOffset` proti slyšené mřížce (research: možné zpoždění 1 až 3 s; kdyby ujížděl, přidat kontrolu proti taktům z LRCLIB)
  - [x] Lepší detektor dob a taktů (2026-12-02, iOS 1.4 10, větev `ios-robo-poslouchej`): Beat This! (malý model, MIT) v Core ML (`Models/BeatThis`, 10 MB), převod `bench/beatthis/convert.py`, měření `bench/beatthis/`. Fáze dob 10 z 10 písniček (starý detektor 9 z 10), takt 9 z 10; se simulovaným mikrofonem doby 10 z 10 (starý 7 z 10), takt 8 z 10. Tempo z ukázky do 0,2 BPM u všech 10. Napojené v `SongMapSource.withGrid` a `RoboAnalysis.placed` (mřížka z ukázky, až ShazamKit řekne, odkud ukázka je).
  - [ ] All-In-One (sekce z modelu): zatím ne, potřebuje rozdělení na stopy (Demucs, stovky MB). Sekce dál z LRCLIB + hlasitosti taktů při poslechu.
  - [x] Režim "Poslouchej" (2026-12-02, iOS 1.4 10): tlačítko "Poslouchej pravou písničku" v Music library (u připravené písničky) a v panelu robo písničky. Mikrofon jen do paměti (nikdy soubor), `.playAndRecord` + `.mixWithOthers` + `.measurement` (bez voice processing), Beat This! přes celou písničku, tempo z celé písničky, takty, velké momenty z hlasitosti taktů, nahrávka se zahodí hned po rozboru. Bez ShazamKitu se písnička pouští od začátku po Startu. Testy `Tests/ListenTests.swift`.
  - [x] Rychlé Poslouchej (2026-12-02, iOS 1.4 10, Krystofův feedback): poslech asi 10 s a sám skončí (ShazamKit, dvě shodné odpovědi, Beat This! z pár sekund, zbytek z mapy, tempo ze dvou míst v písničce). Nově Záznam obrazovky a Soubor s písničkou, přečte celou písničku za pár sekund i s velkými momenty. Měření v `docs/decisions.md`.
  - [x] Jen údaje z Deezeru a iTunes (2026-12-02, Krystof "b)"): ukázky se nestahují ani nerozebírají, tempo, doby, takty a tónina jen z Poslouchej, záznamu obrazovky nebo souboru. LRCLIB vypnutý přepínačem v kódu (`SongMapSource.lrclibOn`), části jsou obvyklé rozložení.
  - [ ] Krystof: rozhodnout o LRCLIB (zapnout jen po jasné licenci dat), o Deezeru (komerční souhlas) a o obalech
  - [ ] Krystof: vyzkoušet rychlé Poslouchej a záznam obrazovky na iPhonu (z jiného telefonu i ze Spotify v tomtéž iPhonu) na pár písničkách, jestli sedí doby a takty a jestli je to dost rychlé
  - [ ] Změřit Poslouchej na 10 písničkách z reproduktoru (skutečný mikrofon, jen na iPhonu)
- [ ] Před vydáním: podmínky Deezer API a LRCLIB pro komerční appku, právní kontrola
- [x] Slip (posun obsahu) u zvuků už existoval; u robo písničky s ním jede mřížka BPM (2026-12-02)
- [x] Bombo Library (AUD-04): hotová samostatně jako Knihovna zvuků (2026-12-03), už není záložka v Hudbě
- [ ] Fáze 3: u exportu s robo stopou end card nebo vodoznak? plnější robo paleta, robot hlas "verse / chorus / drop" na začátcích částí
- [ ] Android později (SongMap, struktura a syntéza jsou čistý kód bez UI, jde přenést)

## 1.5 (větev `v1.5`)

- [x] Bombova simulace (iOS 1.5 21, 2026-12-15, Krystof): interaktivní průvodci běží v Bombově cvičném projektu (opona dovnitř a ven, měkká limetková linka), projekt uživatele se nemění. Bombo sedí v hlavičce panelu. Bublina nezakrývá, o čem Bombo mluví (každý krok každého průvodce vyfocený v CI na 16 Pro a SE, 3 kola s kritikem v CI a 4. kolo 2026-12-16 v simulátoru iPhone 17). 2026-12-16 podle feedbacku z TestFlightu: průvodci jdou dovnitř funkcí (noví Keyframy a Tracking, Přechody, Úpravy, Rychlost a Titulky s Bombovou řečí). Krystof otestuje v dalším buildu. Android a Mac Bomba nemají
- [x] Android noční test a titulky podle iOS (Android 1.5 02, 2026-12-16, Krystof 2026-12-15, poznámky `docs/android-test-2026-12-16.md`): posuvníky s kuličkou, titulky (mezera za čárkou, čísla, beam search, vynechaná řeč v jiném jazyce poslechnutá znovu, kontrola písma), Slova nahoru, nová stopa jako iOS (1 řádek na výšku, pamatované přepínače), stránka titulků jako iOS, upozornění na menší export. Sloučeno do `v1.5`
  - [ ] iOS: rozdělení klipu zkrátí řádek titulků přes místo střihu na 0,04 s (`Captions.remapped`, konec řádku se
    nepřenese do druhého kousku). Android opraveno 2026-12-16 (`model/Remap.kt`, `SplitKeepsCaptionsTest`)
  - [ ] iOS: stejná chyba s vynechanou větou v jiném jazyce (česko-anglický klip: anglická věta chybí). Oprava jako na Androidu (`Transcriber.missed`). Krystof rozhodne
  - [x] Android: pilulka s průběhem titulků nahoře, zastavení přehrávání při generování, barvy, Písmo, Překlad kolečkem, export titulků menu, tah titulků v náhledu (2026-12-16 noc)
  - [x] Android noc 2: titulky čtou zvuk přímo z klipů (2x rychlejší), playhead na bližší okraj při výběru (iOS nearestEdge), dlouhé bloky na timeline v plné délce, ukázka animace In / Out (iOS playOnce), 59 případů z historie chyb iOS a 10 postupů (výsledky v poznámkách)
  - [x] Android ráno 16. 12.: panely jako iOS (nejvýš půl obrazovky, video nad nimi, při psaní malý panel nad klávesnicí), živé barvy a tloušťka písma titulků, nabídka barvy přes panel, názvy stop v exportu titulků, nový text rovnou s klávesnicí, posuvníky a barvy textu živě bez čísla
  - [x] Android: Stack má úchyty na zkrácení začátku a konce i zavřený, hotovo 2026-12-23, Android 1.5.2 01
  - [ ] iOS: titulky na useknutém kousku slova vymyslí slovo ("Tinha" na 0,8 s z "Přijel"), Android nenapíše nic. Krystof rozhodne

- [x] Čistý layout a lupa (iOS 1.5 22, 2026-12-15, Krystof, inbox `2026-12-15-ikony-krive-lupa.jpg`): tlačítko nápovědy je lupa (domov i střižna), ikony vpravo nahoře ve stejném rámečku a velikosti, v celé střižně sjednocené velikosti a rohy stejných tlačítek (seznam v decisions.md). Sloučeno do `v1.5`
  - [ ] Na iPhonu projít (TestFlight): domov vpravo nahoře, panely Rychlost, Filtry, Efekty (Pořadí), Titulky, Sledování, Ticho, Slip a Voiceover
  - [ ] Zbývá na kontrolu na iPhonu: horní odsazení panelů se liší (Překrytí 8, Filtry 18, Beaty 4, Překlad 12, ostatní 20), velká / malá písmena malých tlačítek v hlavičkách
- [x] Rozmazání objektivu a Helios (iOS 1.5 16, 2026-12-15, větev `claude/ios-15-16-lensblur-helios`, sloučeno do `v1.5`): dva nové efekty v Efektech (kategorie Kamera, Helios i Retro). Skutečné bokeh (světla se rozevřou do tvaru clony), lamely Kulatá / 5 až 9, Nedokonalosti, Světla, Použít subjekt (Lidé / Hlavní objekt zůstane ostrý). Helios: ostrý střed, ovály kolem středu, Vír, Ostrá oblast, subjekt ostrý (zapnuto). Klipy i obrázky / videa ve vrstvách, ne texty. Helios předělaný po testu na TF 2612151118 (2026-12-15): kulatý bokeh, jen kroužky se ke krajům mění v kočičí oči podél kruhů, silnější, obraz se nerozmazává do boku. Krystof otestuje v dalším buildu
  - [ ] Na iPhonu otestovat (TestFlight): plynulost náhledu na iPhonu 13 až 15 s Použít subjekt, vzhled na skutečných záběrech se světly
  - [x] Android: Rozmazání objektivu a Helios (GLSL kernel podle iOS, Použít subjekt přes masku lidí / hlavního objektu, 2026-12-15 noc, Android 1.5 parita, ve `v1.5`)
  - [ ] Mac: Rozmazání objektivu a Helios (parita, Core Image kernel jde použít beze změny). Nestavět, dokud o to Krystof nepožádá
- [x] Animace titulků Slova nahoru / Word rise (iOS 1.5 19, 2026-12-15, Krystof: "Word by Word slide up ... subtle motion blur, dynamic ease in, each word masked with a rectangle with a soft edge"). Každé slovo vyjede ve svůj čas zpod neviditelné měkké hrany pod řádkem, křivka podle DaVinci (prudký začátek, dlouhé usazení, 0,6 s), jemný svislý motion blur jen v rychlé části. Sloučeno do `v1.5`
  - [ ] Na iPhonu otestovat (TestFlight): vzhled a rychlost na skutečných titulcích, s obrysem, boxem, stínem, rotací, VHS a Za subjektem
  - [x] Android: hotovo 2026-12-16 (Android 1.5 02, Krystof chtěl titulky na Androidu stejné jako iOS)
  - [ ] Mac: chybí (parita). Nestavět, dokud o to Krystof nepožádá
- [x] Efekt Nízká kvalita (iOS 1.5 17, 2026-12-15, Krystof: "low quality, chci něco znekvalitnit"): Pixelace, Ztráta barev, Ztráta ostrosti, Doostření, Šum. Na klipy i vrstvy včetně textů, kostičky měřené na plátně (text sedí k záběru). Sloučeno do `v1.5`
  - [ ] Na iPhonu otestovat (TestFlight): záběr + text se stejným nastavením, export, HDR záběr
  - [x] Android: Nízká kvalita na klipech i vrstvách včetně textů (2026-12-15 noc, Android 1.5 parita, ve `v1.5`)
  - [ ] Mac: chybí (parita). Nestavět, dokud o to Krystof nepožádá
- [x] Dadcam: rozlišení posuvníkem 144p až 720p (iOS 1.5 18, 2026-12-15, větev `claude/ios-15-18-dadcam-slider`, sloučeno do `v1.5`): jeden posuvník místo tří tlačítek, skáče na 144p / 240p / 360p / 480p / 576p / 720p, jemné cvaknutí na každém kroku. Staré projekty (240 / 360 / 480) se otevřou stejně
- [x] Android: Dadcam posuvník 144p až 720p (2026-12-15 noc, Android 1.5 parita, ve `v1.5`)
- [ ] Mac: Dadcam posuvník 144p až 720p (parita). Nestavět, dokud o to Krystof nepožádá
- [ ] Pomalé HSL u uživatele (iOS 1.5 15, 2026-12-15): iPhone 15 Pro Max, jeden klip Full HD 3 s, jen HSL (izolace žluté), náhled 3 fps a export 18 minut. Nepodařilo se zopakovat: HSL je jedna 3D LUT na GPU (kostka se staví 2 ms a drží se v paměti), na Macu 1 ms na snímek s HSL i bez, a test `HSLSpeedTests` (skutečný compositor, Full HD SDR i HEVC 10 bit HLG, export, HDR export i náhled) ukazuje, že HSL není dražší než změna expozice. Kód HSL je stejný na `main`, `v1.4` i `v1.5`. Čeká se na odpovědi uživatele: verze appky, jestli je pomalý i bez HSL (nebo s jinou úpravou, třeba Expozice), formát záznamu (4K / 1080p, 30 / 60 / 120 / 240 fps, Zpomalené video, Filmový režim, Akční režim, HDR / Dolby Vision, ProRes), Režim nízké spotřeby a jestli byl telefon horký. Ideálně ten soubor.

- [x] Efekty jdou na sebe (iOS 1.5 13, 2026-12-14, větev `ios-15-13-stack-efektu`, sloučeno do `v1.5`): víc efektů na klipu i vrstvě, ťuk zapne / vypne (bez Žádná), čísla na dlaždicích, Pořadí s přetahováním, oranžová upozornění, Použít na s celým stackem
- [x] Android: víc efektů na klipu i vrstvě, Pořadí, čísla na dlaždicích, oranžová upozornění, Použít na s celým stackem (2026-12-15 noc, Android 1.5 parita, ve `v1.5`)
- [ ] Mac: víc efektů na klipu (parita). Nestavět, dokud o to Krystof nepožádá

- [ ] App Store 1.5 (2026-12-18): verze 1.5 v App Store Connect založená, build 2612180920, What's New a promo text EN + CS vyplněné (en-US, en-GB, en-AU, cs), vydání ručně. Zbývá Krystof: zkontrolovat texty a screenshoty, Add for Review, Submit.
- [ ] TestFlight build 1.5 (2612180920, 2026-12-18, z `v1.5` 809f9dcf): všechno z 2612160932 plus vlastní GIFy (Samolepky = GIFy, Moje, import z Fotek a Souborů, Vytvořit vlastní z videa s výstřižkem), kopie vlastností nikdy jako link (iOS 1.5 26). CI iPhonu zelené. Krystof testuje na iPhonu, hlavně Vytvořit vlastní.
- [x] TestFlight build 1.5 (2612160932, 2026-12-16, z `v1.5` 85497d00): všechno z 2612160856 plus Bombo průvodci uvnitř funkcí (nové Keyframy a Tracking, Přechody s Délkou, celé Úpravy, Rychlost s rampou, Titulky s Bombovou řečí). CI iPhonu ve frontě, lokálně build a 765 testů zelené. Nahrazený buildem 2612180920.
- [x] TestFlight build 1.5 (2612160856, 2026-12-16, z `v1.5` 127f9fa0): všechno z noci 15./16. 12.: Bombo cvičný projekt a prsty u gest (iOS 21), plynulejší přehrávání a maska postavy jednou za 2 až 3 snímky (iOS 25), Stack jen z vrstev, Přidat do Stacku, přesun mezi Stacky, Kopírovat cokoliv kamkoliv, pořadí lišty klipu (iOS 24), AutoZoom a Vyplnit na vrstvách (iOS 26), průběh zvuku u video vrstev (iOS 27). Nahráno z lokálního archivu, CI iPhonu bylo ve frontě (lokálně build a testy zelené). Nahrazený buildem 2612160932.
- [x] TestFlight build 1.5 (2612160835, 2026-12-16, z `v1.5` d66d7b36): totéž bez AutoZoomu na vrstvách a průběhu zvuku. Nahrazený buildem 2612160856.
- [x] TestFlight build 1.5 (2612151953, 2026-12-15, z `v1.5` 334e30a1): všechno z 2612151828 plus čistý layout a lupa místo Bomba (iOS 1.5 22). Nahrazený buildem 2612160835.
- [x] TestFlight build 1.5 (2612151828, 2026-12-15, z `v1.5` f854bf59): všechno z 2612151118 plus předělaný Helios, Cenzura 2 se otevře hned po ťuknutí, In / Out ikony B a klidnější vzhled. Nahráno z lokálního archivu, CI bylo ve frontě. Nahrazený buildem 2612151953.
- [x] TestFlight build 1.5 (2612151118, 2026-12-15, z `v1.5` 9d709d20): všechno z 2612141643 plus Lens Blur, Helios, Nízká kvalita, posuvník rozlišení u Dadcam (144p až 720p), animace titulků Slova nahoru (Word rise), test rychlosti HSL. Krystof testoval na iPhonu. Nahrazený buildem 2612151828.
- [x] TestFlight build 1.5 (2612141643, 2026-12-14, z `v1.5` da2f5dcf): stackování efektů, Cenzura 1 a 2 se sledováním vybraného cíle, export části (nové ikony a popup), přechod jen čistým ťuknutím, Chroma Key v liště, Magická maska schovaná. Krystof testuje na iPhonu. Nahrazený buildem 2612151118.
- [x] TestFlight build 1.5 (2612140646, 2026-12-14, z `v1.5` 212ed4b7): všechno z 2612132158 plus Cenzura (dřív Mozaika: oblast, sledování, obličeje, lidi, pruh přes oči). Krystof testuje na iPhonu (What to Test vyplněné, seznam v `docs/co-testovat.md`). Nahrazený buildem 2612141643.
- [x] TestFlight build 1.5 (2612132158, 2026-12-13, z `v1.5` 482282d3): Bombo zná 1.4.1, Magická maska, Knihovna zvuků v2, GIFy, náhledy a trim vrstev, samolepky Bombo a tančící samolepky, export části timeline, Stín na zemi, oko před / po. Krystof testuje na iPhonu (What to Test vyplněné, seznam v `docs/co-testovat.md`). Nahrazený buildem 2612140646.

Založená 2026-11-30 z `v1.4`. První velká věc: Helper. Plán a stav bloků: [helper.md](helper.md).

- [x] Helper 01: kulička, ztlumení, kotvy, průvodce krok po kroku, `?` vpravo nahoře, 10 průvodců s hledáním (2026-11-30)
- [x] Helper 02: znalostní báze generovaná z kódu a textů (123 položek), hledání s "Ukaž mi", kontrola báze a kotev v CI (2026-11-30)
- [x] Helper 03: otázky vlastními slovy přes Apple Foundation Models (iPhone 15 Pro a novější), česky připravené odpovědi (Apple Intelligence češtinu neumí) (2026-11-30)
- [x] Helper 04: hlas, poslouchá (offline rozpoznání řeči, mikrofon v poli) i mluví (hlasy systému, dá se vypnout) (2026-11-30)
- [x] Helper 05: průvodce učí a nerozbije se (feedback z TestFlightu 2611302157): bez "Další" u kroků s akcí, radostný poskok a sám dál, ťuká se jen na ukázanou věc, nový projekt přes Fotky i Soubory, zvýraznění klipů, rady podle obrazovky, karta nad klávesnicí (2026-12-01)
- [x] Helper 06: prohlídka domovské obrazovky sama při prvním spuštění (a jednou po updatu), jde přeskočit; Helper sám otevře Nastavení, Úložiště, Export a panel Efekty, "Vezmi mě tam"; průvodci Nastavení a Uvolnit místo (2026-12-01)
- [x] Helper 07: kulička naznačí gesto: posun jezdí jako prst, pinch se rozdělí na dvě půlky, ťuknutí a podržení zamáčkne; Snížit pohyb jen značka (2026-12-01)
- [x] Helper 08: průvodce drží obrazovku (feedback z TestFlightu 2612012302): kroky s akcí bez "Další", tvrdé zamčení mimo ukázanou věc, krok jen na své obrazovce (jinak pauza a "Vezmi mě zpátky"), bublina z kuličky s ocáskem a limetkovým obrysem, úvod jako vedená prohlídka Úložiště a Nastavení, širší prohlídky (Střih a trimování, Rychlost a čas, Titulky a text, Zvuk a hudba, Vzhled, Export a sdílení). Ve větvi `claude/ios-15-08-helper-obrazovka`, do `v1.5` až po Krystofově ano (2026-12-02)
- [ ] Helper 09: doladění (kotvy v panelech) a Android. Popisy panelů v bázi hotové 2026-12-13 (iOS 1.5 03)
- [x] Bombo podle 1.4.1 (iOS 1.5 03, 2026-12-13): báze zná všechny nástroje lišty s větou, co dělají (CI hlídá nové), Autotune a Vypnout, bez robo písničky; nová prohlídka Přechody (kulaté tlačítko na střihu, půlky tlačítka); prohlídky ukazují Duplikovat projekt, Kopírovat jako překrytí, Vypnout, Oříznout, Autotune, knihovnu efektů; bez "Další", když krok něco zakrývá. Mac a Android Bombo zatím nemají (Mac: Helper vůbec, Android: Helper vůbec), viz [helper.md](helper.md)
- [x] Helper je Bombo (iOS 1.5 09, 2026-12-05): jméno Bombo, tagline "Bombo is here to help!" / "Bombo ti poradí", nová ikona usměvavá bublina s limetkovým Bombem (vlastní kresba), tlačítko první vpravo nahoře před Úložištěm, prodleva po správném kroku 0,4 s. Ve větvi `ios-15-09-bombo`, do `v1.5` až po Krystofově ano. Mac a Android: zatím ne
- [ ] Místa, kde se průvodce zasekává: Krystof posílá postupně (inbox), opravy v `HelperFlow` / `HelperGuides`
- [x] Magic Mask v 1.5 schovaná (iOS 1.5 12, 2026-12-14, Krystof: "Magic mask dej zatím pryč. Není to blízko hotovému."): přepínač `MagicMask.enabled = false`, kód zůstává, viz sekce 1.6
- [x] Chroma Key jako samostatný nástroj v liště (iOS 1.5 12, 2026-12-14, Krystof): ikona vedle Masky u klipu, Stacku a obrázku / videa (Pokročilý režim), svítí, když je zapnutý; z panelu Maska pryč. Bombo, tip při importu a rychlé menu ho znají
  - [ ] Na iPhonu otestovat (TestFlight): `docs/co-testovat.md`, část Chroma Key v liště
  - [ ] Mac: dostane ho sám (stejný kód lišty), zkontrolovat. Android hotovo (vlastní tlačítko vedle Masky u klipu, Stacku, obrázku a videa, 2026-12-15 noc, Android 1.5 parita, ve `v1.5`)
- [x] Magic Mask (iOS 1.5 02, 2026-12-13, Krystof: "Postav to"): maska Magická maska v panelu Maska u klipu a video vrstvy. Model EdgeTAM (Meta, Apache 2.0) jako volitelné stažení asi 28 MB (Úložiště nebo přímo v panelu), ťuk nebo tah na první snímek, maska se hned ukáže, doladění tahy + a −, Analyzovat klip s průběhem a Zrušit, masky v cache podle času zdroje, náhled i export z cache, Invert, Měkkost, Zmenšit / zvětšit. Jen iPhony se 6 GB a víc. Měření a převod v `bench/magicmask/`, model v GitHub release `krechkry/bombo-models`
  - [ ] Na iPhonu otestovat (TestFlight): první příprava modelu, rychlost analýzy, teplo, paměť, kvalita (`docs/co-testovat.md`)
  - [x] Repo `krechkry/bombo-models` a release `magicmask-edgetam-v1` založené (2026-12-13, Krystof: "Jo"), manifest i zip ověřené (velikost, SHA-256, stahování po kouscích)
  - [ ] Později: Magic Mask pro Stack, pro fotky (jen jeden snímek), jemnější okraj pro 4K (maska má 256 × 256 bodů), přenos masek v .bbc (teď se po otevření na jiném telefonu analyzuje znovu)
  - [ ] Mac: chybí (model jde na Macu použít stejně, potřebuje panel a stažení). Android: chybí (EdgeTAM by šel přes ONNX / LiteRT, dnes má Android Custom masku přes EfficientSAM-Ti)
- [x] GIFy a vrstvy (iOS 1.5 05, 2026-12-13): animované GIFy jako klip i vrstva (z Fotek, Souborů i vložením), průhlednost zůstává, přichytávání na konec celé smyčky se značkami na timeline; náhledy u vrstev (obrázek, video, GIF); trim vrstvy ukazuje snímek na okraji
  - [x] Výběr vrstvy, zvuku, titulku nebo Stacku mimo playhead: playhead jde na bližší okraj (za vrstvou na její konec), jako u klipů (2026-12-13, Krystofovo upřesnění inboxu)
  - [x] Samolepky Bombo (2026-12-13, Krystof "všechny co jsme měli vytvořené doposud"): 12 memů včetně zelenýho týpka, Bombo dvakrát, Absolute Cinema, pohyblivé, barva, nástroj Samolepky
  - [ ] Na iPhonu otestovat (TestFlight): `docs/co-testovat.md`, části GIFy, vrstvy a samolepky
  - [ ] Mac: chybí (GIF jako obrázek, bez přichytávání na smyčky; náhledy a trim vrstev na Macu zkontrolovat zvlášť). Android: GIF vrstva se hýbe (obrázková vrstva), GIF jako klip v hlavní stopě je smyčka videa (na černé, Android neumí video s průhledností) s přichytáváním na celé smyčky a značkami, náhled na začátku vrstvy, trim vrstvy bez náhledu snímku; samolepky Bombo i tančící hotové (2026-12-15 noc). Mac: samolepky chybí
- [x] Export části timeline (iOS 1.5 08, 2026-12-13, Krystof: "Jak píšeš tak udělej", "In/out points by měly určitě snapovat na clips"): tlačítka [ Začátek a Konec ] vedle Play (jen když není nic vybrané), × zruší; limetkový pásek na pravítku s úchyty, které se přichytí na střihy (vždy), beaty / BPM mřížku a playhead; mimo část je timeline ztmavená. Export: nahoře "Exportuješ jen část", přepínač Celé video, před renderem otázka Exportovat kousek / celé. Snímek po snímku přesně, koncová karta za částí, zvuk na okrajích bez cvaknutí, SRT oříznuté a posunuté na 0. Uloženo v projektu (`exportRange`), jde vrátit
  - [x] Krystofův feedback k TF 2612140646 (iOS 1.5 14, 2026-12-14): ikony místo nápisů (6 návrhů v `inbox/2026-12-14-inout-ikony-navrhy.png`, výchozí A Vlajky, změna = `RangeMarkStyle.current`), tlačítka ve vlastní kapsli, čára čárkovaná a nenápadná na horní hraně pravítka, značky sedí přesně na čáře a při držení se zvětší a rozsvítí, chytit jdou jen značky (posun celé části zrušený), na exportu jen oranžové upozornění (bez přepínače Celé video), vlastní okno před exportem (část na jednom řádku, zelená Exportovat část, šedá Exportovat celé, červená Zrušit)
  - [ ] Krystof vybere ikonu z návrhů A až F
  - [x] Krystof vybral ikonu B (Hrana a šipka), nasazeno (iOS 1.5 20, 2026-12-15)
  - [x] Feedback k TF 2612151118 (iOS 1.5 20, 2026-12-15): ikony velikosti zpět / znovu, menší čas, tišší × blíž ikonám, ikony se nebarví (jen obrys a podklad), zpět / znovu ve stejné orámované skupince, jedno zaoblení pro orámovaná tlačítka
  - [ ] Na iPhonu otestovat (TestFlight): `docs/co-testovat.md`, část Export části timeline
  - [ ] Mac: chybí (projekt s částí otevře, export jde celý). Android hotovo (tlačítka u Play, značky na pravítku, otázka před exportem, část + karta, SRT části; 2026-12-15 noc, Android 1.5 parita, ve `v1.5`)

- [x] Cenzura / Censor Blur (iOS 1.5 09, 2026-12-13, Krystof: "Tohle je pro 1.5"): Mozaika přejmenovaná na Cenzuru (staré projekty se otevřou beze změny). Vzhled Čtverce nebo Rozmazání, síla. Oblast: Celý obraz, Obdélník nebo Elipsa nakreslená v náhledu (posun, změna velikosti za rohy). Sledovat oblast: Vision sleduje, co je pod oblastí, a hýbe se OBLAST, obraz stojí (jinak než sledování u vrstvy). Rychle: Cenzurovat obličeje (najde a sleduje každý obličej v klipu) a Cenzurovat lidi (celé postavy, Maska osoby snímek po snímku). Měkký okraj. Analýza s průběhem a Zrušit, výsledek uložený u klipu, po trimu delším než analýza, jiném záběru nebo přesunuté oblasti tlačítko Analyzovat znovu. Klip i video vrstva, náhled = export, oko před / po
  - [x] Pruh přes oči / Censor stripe (2026-12-13, Krystof přes INBOX): v Cenzuře přepínač Pruh přes oči. Lidé: body obličeje Vision (střed každého oka), kočky a psi: póza zvířete Vision (dva body očí). Pruh podél spojnice očí (natáčí se s hlavou), Výška, Délka, Barva (černá). Analýza a cache stejně jako obličeje
  - [ ] Pruh přes oči u jiných zvířat než koček a psů: Vision v telefonu oči jiných zvířat nezná, potřeboval by vlastní model (nestavět, dokud o to Krystof nepožádá)
  - [x] Cenzura 1 a 2, sledování (iOS 1.5 11, 2026-12-14, Krystof po testu 2612140646): pruh přes oči jako samostatný efekt Cenzura 2 (staré projekty jen s pruhem se otevřou jako Cenzura 2), Vybrat, co sledovat (druhý rámeček), oblast drží velikost (Zvětšovat a zmenšovat s ním volitelně), uklidněná cesta sledování, Rozmazání jen pro oči v Cenzuře 1
  - [x] Cenzura 2 se po ťuknutí rovnou otevře a hledá oči (2026-12-15, Krystof po testu 2612151118)
  - [ ] Na iPhonu otestovat (TestFlight): `docs/co-testovat.md`, části Cenzura 1 a 2 a Cenzura
  - [ ] Později: obličeje na fotce (jeden snímek), oblast u video vrstvy, která sama sleduje (Track) nebo je stabilizovaná: rámeček v náhledu se pak nekryje s obrazem (cenzura sedí na záběru, rámeček na vrstvě)
  - [ ] Mac: chybí (projekt s Cenzurou otevře jako Mozaiku přes celý obraz, nastavení oblasti nezná). Android hotovo (Cenzura 1 a 2, analýzy přes bodový tracker a android.media.FaceDetector, oblast posuvníky; 2026-12-15 noc, Android 1.5 parita, ve `v1.5`)
- [x] Stín na zemi / Contact Shadow (iOS 1.5 07, 2026-12-13): nový efekt v knihovně efektů (Stylizace). Spodní hrana obrazu (s alfou: výřez Magické masky i Masky osoby, samolepka, GIF, PNG, text, ořez; jinak obdélník) se překlopí dolů (Dopředu) nebo položí dozadu (Dozadu), zkrátí, nakloní, černá výplň, rozmazání a mizení rostou se vzdáleností od místa dotyku. Nastavení: Směr, Úhel, Délka, Krytí, Rozmazání, Mizení. Klip v hlavní stopě, vrstvy (obrázek, video, GIF, samolepka, text), klipy ve Stacku
  - [ ] Na iPhonu otestovat (TestFlight): `docs/co-testovat.md`, část Stín na zemi
  - [ ] Později: keyframy nastavení efektů (systém efektů je zatím nemá, platí pro všechny efekty), barva stínu (Krystof chtěl černou)
  - [ ] Mac: chybí. Android hotovo (klip, text, obrázek, Stack; 2026-12-15 noc, Android 1.5 parita, ve `v1.5`)
- [x] Tančící samolepky (iOS 1.5 06, 2026-12-13): sekce Tančící ve výběru Samolepky, Deadpan mává, Dřep, Kývání a Mexická vlna (všechno Deadpan, schválené), na 132 BPM nebo BPM projektu, přesná smyčka 4 doby. Generátor `art/bombo-dance/`, soubory na sítě (GIF, MOV s průhledností) v `BOMBOCUT/assets/bombo-dance/`
  - [x] Dřep (dolů-dolů-nahoru-nahoru, rychle nahoru s bouncebackem): schválený na týpkovi z EndCard, pak všechno Deadpan (Krystof: "pokaždé ten deadpan týpek s totálně deadpan výrazem")
  - [x] Kývání (kývá se ze strany na stranu, ruce malinko vrtí): schválené nejdřív u kamery, pak bez kamery (Krystof: "odstraň tu kameru")
  - [x] Mexická vlna rukama (místo zamítnuté žížaly): vlna za 2 doby, 2 doby pauza, tam a zpátky, smyčka 8 dob, tělo jede s vlnou od začátku (návrh 11 schválený)
  - [x] Ramena bez hranek: tělo se bere jen uvnitř obrysu z `gen.py`, žádné zbytky původních rukou (Krystof: "malý hranky přesahy")
  - [x] Finální GIF a MOV na sítě: `BOMBOCUT/assets/bombo-dance/final/`
  - [ ] Na iPhonu otestovat (TestFlight): `docs/co-testovat.md`, část Tančící samolepky
  - [ ] Další tance a postavičky podle Krystofa
  - [ ] Mac: chybí. Android hotovo (APNG rozložené v appce, na rytmus projektu, 2026-12-15 noc)

Plán 1.5 (Krystof 2026-12-13), čtyři hlavní věci:
1. Bombo (Helper)
2. Knihovna zvuků (Bombo Library, přesunutá z 1.4, ještě se doladí; ve `v1.5` musí zůstat zapnutá i po slučování `v1.4`, ve `v1.4` ji schovává iOS 1.4 28)
3. Magic Mask (2026-12-14 schovaná, přesunuto do 1.6)
4. Hudba (robo hudba, nejvíc změn, v rámci 1.5 odložená na později)

Pořadí: nejdřív sloučení `v1.4` do `v1.5` (hotovo 2026-12-13, iOS 1.5 01). Souběžně měření Magic Mask v session "iOS / 1.5 / 02 / Magic Mask měření" (hotovo, doporučen EdgeTAM, `bench/magicmask/README.md`), pak stavba (hotovo 2026-12-13, čeká na test na iPhonu). Bombo a Knihovna zvuků začnou po sloučení.

Zbytek backlogu 1.4 (pro 1.5 teď nejmenovaný, zůstává v seznamu pod hlavními čtyřmi): EFF-01 Tracker HUD, TRANS-06 Paper Cutout, TRANS-07 Depth Pass, TEXT-01 Snap Bar, TXT-01, TXT-02, AUD-00, efekty na adjustment vrstvách a Stacku, pojistky pro těžké efekty, Apple Log 2. Zadání v `docs/1.4-backlog.md`. Dřívější plán z 2026-12-05 je v `docs/decisions.md`.

Další nápady pro 1.5 (nestavět, dokud Krystof neřekne):

Čeká na Krystofa:
- [ ] Otestovat Helper 01 až 04 na iPhonu: TestFlight build 2611302157 (2026-11-30, v TestFlightu vedený jako 1.4, protože `v1.5` ještě nezvedla číslo verze). Seznamy "Na iPhonu vyzkoušet" v [helper.md](helper.md)

Průběžně:
- [x] `v1.4` (1.4.1, včetně opravy exportu se závěrečnou kartou) sloučená do `v1.5` (2026-12-13, iOS 1.5 01). Knihovna zvuků je ve `v1.5` zapnutá, verze appky 1.5
- [ ] Do `v1.5` dál slučovat `v1.4` (a opravy z `main`)

- [x] Android parita s iOS 1.5 24 (2026-12-16 noc, ve `v1.5`): pořadí lišty, Přidat do skupiny, čisté přesunutí klipu do jiné skupiny, skupina jen z vrstev, Kopírovat na mezi druhy. Vybrat napříč druhy hotové. Nově z iOS (2026-12-16): starý Stack s jedinou věcí a bez vzhledu se po přesunu rozpustí (`Project.putStack`), na Androidu hotové 2026-12-16 ráno. Export části má zase kartu za částí a druhý krok trvá zlomek sekundy. Zbývá: export části pořád kóduje začátek před částí, ale klipy víc než 3 s před ní hraje jako malé černé video (nedekódují se ani nepočítají efekty), pád dekodéru koncové karty v emulátoru ověřit na telefonu. Hotové 2026-12-16 ráno: Track a Maska u fotky v hlavní stopě, Upravit u textu, Rozpustit u klipu se starou vnořenou skupinou, Efekty a AutoZoom u skupiny jen z vrstev (efekty přes celou skupinu jako iOS, a už neukazuje Zapnout, jako by byla vypnutá), lehčí Rozmazání objektivu při přehrávání (HeavyFX)

## 1.6 (větev `v1.6`)

Větev je založená 2026-12-23 z `v1.5`, číslo verze 1.6. Opravy 1.5.2 jdou dál na `v1.5` a odtud se slučují sem, opačně nic.

- [ ] Lepší stabilizace (Krystof 2026-12-23: "stejně dobře jako DaVinci", iPhone, Mac i Android, na Macu navíc gyro). Zadání, jak to funguje, čísla a slabá místa: [stabilizace.md](stabilizace.md)
  - [x] Nový motor z obrazu a panel s režimy na iPhonu (iOS 1.6 01, 2026-12-23, na `v1.6`). Šest srovnávacích videí je v `assets/nahledy/stabilizace-2026-12/` (mimo git). Celá sada testů, parity i build na `v1.6` prošly na GitHubu 2026-12-23
  - [ ] Krystof: podívat se na srovnávací videa a vyzkoušet na iPhonu, až bude build 1.6. Hlavně: rychlost analýzy na telefonu, jestli Automaticky vybírá dobře, jestli výchozí zoom do 25 % není moc, posuvníky při přehrávání, Stativ, Na objekt tam a zpátky, Stack, zpomalený záběr, otevření staršího projektu (musí vypadat stejně)
  - [ ] Změřit čas a paměť na skutečném iPhonu (zatím jen Mac Studio a simulátor)
  - [ ] Srovnání s DaVinci na stejných záběrech (nikdo zatím nedělal)
  - [ ] Chůze se širokáčem: na 16 ze 74 přeměřených záběrů zbylo otřesu o něco víc než dřív (cukání je menší na 71). Možný další krok i čísla jsou v stabilizace.md, část Čísla. Nejdřív se na to podívat okem na iPhonu
  - [ ] Před vydáním 1.6 nechat ověřit patenty (rozbor je v stabilizace.md)
  - [ ] Mac: panel s režimy a gyro (test gyra je hotový, Mac / 2.0 / 04, větev `claude/mac-20-04-gyro-830b98`, nesloučeno)
  - [ ] Android: přepsat motor podle `shared/parity/stabilizer.json`. Do té doby projekt z 1.6 stabilizuje postaru
- [ ] Audio FX: nová sekce efektů na zvuk, Autotune je v ní jeden z nich (Krystof 2026-12-24, starší plán AUD-00). Efekty, zapojení a čísla: [audio-fx.md](audio-fx.md)
  - [x] 16 efektů v kódu a testy (iOS 1.6 02, 2026-12-24). Ukázky a kresba obrazovky jsou v `assets/nahledy/audio-fx-2026-12/` (mimo git)
  - [x] Komár: ze tří pokusů zůstávají dva (Krystof 2026-12-24: "1 + 3 jsou super. Zachovej oba."), jmenují se Komár (Mosquito) a Bzučák (Buzzer)
  - [x] V appce (iOS 1.6 02, 2026-12-24, na `v1.6`, Krystof schválil "Ano."): jedno tlačítko místo Autotune u klipu, Stacku, zvuku a videa ve vrstvě, pořadí, Oblíbené, Použít na, náhled i export, dozvuk za koncem klipu, dlouhé zvuky po kouscích, Bombo efekty najde
  - [ ] Krystof: vyzkoušet na iPhonu, až bude build 1.6 (seznam je v audio-fx.md). Když pošle reelsko, Komár se podle něj ještě doladí
  - [ ] Změřit rychlost a paměť na iPhonu (zatím jen Mac Studio: deset minut stereo zvuku nejvýš 149 MB)
  - [ ] Mac: soubory z `Engine/AudioFX` si vezme, jak jsou, obrazovku má vlastní
  - [ ] Android: přepsat efekty a obrazovku, seznam je v [android.md](android.md). Do té doby projekt otevře a efekty v něm nechá, jen nehrají
- [x] Křížky a fajfky: jedno tlačítko pro zavření panelů a menu ve vzhledu křížku z GIFů, křížek nebo fajfka podle toho, jestli změny už platí (iOS 1.6 03, 2026-12-24). Tabulka: [decisions.md](decisions.md). Snímky před a po: `assets/nahledy/krizky-2026-12/` (mimo git), jsou z okna na Macu ve velikosti iPhonu, protože se simulátory ten den nerozběhly
  - [ ] Krystof: vyzkoušet na iPhonu, až bude build 1.6. Odstranit ticho má křížek a zavře se bez střihu. Titulky mají křížek, po vytvoření se změní na fajfku, Vytvořit znovu ho vrátí. Stabilizace a Tracking stejně. Úpravy, Rychlost, Hlasitost a Oříznout mají fajfku. GIFy, Knihovna zvuků, Písma, Barva, Nastavení a Úložiště: tlačítko vypadá stejně jako v panelech. Čitelnost nad světlým a pohyblivým videem. Trefí se na něj palcem
  - [ ] Android převzít: [android.md](android.md), "Převzít z iOS 1.6: křížky a fajfky"
- [x] Skupina z jakýchkoliv dvou médií, iPhone i Android (iOS 1.6 05, 2026-12-24)
  - [ ] Krystof: na iPhonu v projektu s jedním klipem a textem ťuknout na Seskupit, vybrat oba. Totéž se dvěma GIFy a s klipem a textem, který leží jinde (přidají se klipy mezi nimi)
- [x] Timeline začíná a končí textem, fotkou, videem nebo GIFem, prázdný projekt, iPhone i Android (iOS 1.6 05, na `v1.6`, schváleno Krystofem 2026-12-24). Chování: [decisions.md](decisions.md). Snímky: `assets/nahledy/timeline-zacatek-konec-2026-12/` (mimo git). Android jen v emulátoru, body pro telefon jsou v [android.md](android.md)
  - [ ] Krystof: na iPhonu přetáhnout text před první klip a GIF za poslední, vrátit je zpátky, smazat. Rychle přitáhnout text na začátek (nesmí se nic posunout). Vybrat mezeru a zavřít ji. Založit prázdný projekt, začít textem, přidat klip. Otevřít starý projekt s dlouhou hudbou (stejná délka). Export videa, které začíná titulem. Projekt z Macu s mezerami tam a zpátky přes iCloud
  - [ ] Mac: při sloučení `v1.6` do `mac-native` zůstane jedna definice `Clip.gapFile`, `isGap`, `gap(_:)`, `gapMin`, `hasGaps` (dnes jsou i v `Mac/Edit/ProjectDoc.swift` a `Mac/App/Cuts.swift`)
- [x] Ikony u Stacku: Layers s plusem, Open stack s pootevřenou vrchní vrstvou (iOS 1.6 03, 2026-12-24)
  - [ ] Krystof: na iPhonu vybrat Stack a podívat se, jestli jdou Otevřít skupinu a Vrstvy v liště od sebe poznat na první pohled. Totéž v rychlé nabídce (druhé ťuknutí na vybraný Stack) a s vrstvami ve Stacku, kdy jsou Vrstvy limetkové
- [x] Úpravy na LOG záběrech pracují s celým rozsahem kamery, Apple Log v 10 bitech (iOS 1.6 04, na `v1.6`, schváleno Krystofem 2026-12-24). Co se u kterého nástroje rozhodlo a čísla: [decisions.md](decisions.md)
  - [x] Kód a testy: expozice proti výpočtu v S-Log3 a Apple Logu, návrat přepalu, hladký přechod, staré projekty, keyframy, kopírování, stejné barvy ve všech místech appky
  - [x] Krystof viděl obrázky expozice a teploty před a po: "Ano, do 1.6" (2026-12-24). Všechny jsou v `assets/nahledy/log-upravy-2026-12/` (popis je v `co-je-co.txt`)
  - [ ] Vyzkoušet na iPhonu, až bude build 1.6: seznam je v [co-testovat.md](co-testovat.md). Hlavně rychlost a paměť ve 4K a skutečný záběr v Apple Logu, i ProRes
  - [ ] Mac: `LogCurve.swift` a `LogGrade.swift` jsou společné, vezme si je při dalším sloučení. Projekt musí mít na klipu `log` (`fillLogs` po otevření, `treat` při importu) a po každé úpravě zavolat `settleLooks()`, jinak se počítá postaru. Vlastní obrazovky kreslit přes `LogGrade.apply`, ne přímo `EffectsRenderer.color`
  - [ ] Android: přepsat podle `shared/parity/loggrade.json`, viz [android.md](android.md). Do té doby počítá postaru
- [ ] Menší chyby z auditu 1.5.2, seznam "Počká do 1.6" a "Podezření" v [audit-1.5.2.md](audit-1.5.2.md)
- [ ] Barvy textů, podkladů, samolepek, Základních GIFů, obrázků jako vrstva a pozadí podle originálu (dnes 34 vyjde jako 52, 128 jako 146). Krystof 2026-12-23: "až v 1.6 a jen u nových projektů". Projekt si musí pamatovat, podle čeho se kreslí, starý vypadá pořád stejně, i zkopírovaný nebo otevřený na jiném zařízení. Stejně na Macu a Androidu (`OverlayRenderer.swift`, `Ink.kt`). Měření: decisions.md, iOS 1.5.2 43.
- [ ] Upscaler (Krystof 2026-12-23, do 1.6, když bude na mobil moc těžký, tak aspoň Mac). Srovnání modelů na záběrech je hotové (Mac / 2.0 / 05, na `v1.6`): [upscaler.md](upscaler.md). **Krystof vybral 2026-12-23 jen PiperSR**, Real-ESRGAN ani model Applu se nepoužijí. Do appky se zatím nic nestaví
  - [ ] Změřit PiperSR ve skutečném iPhonu (čas, zahřívání, paměť). Podle toho se rozhodne, jestli bude i na iPhonu, nebo jen na Macu
  - [ ] Zadání a stavba v appce, až řekne Krystof
- [ ] Magická maska: připomenout Krystofovi při přípravě 1.6. Kód je ve `v1.5` hotový a vypnutý přepínačem `MagicMask.enabled` (`Bombocut/Engine/MagicMask.swift`). Krystof 2026-12-14: "Není to blízko hotovému." Před zapnutím otestovat na iPhonu (rychlost, kvalita, paměť) a projít body "Později" u Magic Mask v sekci 1.5.

## Android

Viz [android.md](android.md).

## iPad

- [ ] Nápad (Krystof, 2026-12-02, nestavět): iPad by měl mít layout spíš jako Mac verze než jako zvětšený iPhone: rozložení oken (panely, inspector, timeline), práce s myší a trackpadem, klávesové zkratky. iPhone zůstává jak je (magnetická hlavní stopa, vrstvy zvlášť, viz decisions 2026-12-02).

## macOS

- [ ] Zpětná vazba od uživatele (2026-11-29): appka na MacBooku. Nejrychlejší cesta: iPhone/iPad appka na Macu s Apple čipem ("Designed for iPad"). Krystof v App Store Connect (Pricing and Availability) zkontroluje, že je dostupnost na Macu zapnutá. Pak vyzkoušet na Macu: import z Fotek a Souborů, export, klávesové zkratky, velikost okna. Vlastní Mac verze zatím ne.

## Nápady od uživatelů (nerozhodnuté)

- [x] LOG záznam (2026-11-29, uživatel, verze 1.4): hotové na `v1.4` (viz Další na řadě).

## AI střih podle textového zadání (nápad, 1.5 nebo 1.6, rozhodnuto 2026-12-10 zapsat)

- [ ] Uživatel napíše zadání ("30s verze na TikTok, bez ticha a přeřeknutí, střihy do beatu") a appka navrhne střih z vlastních nástrojů (střih, smazat, přechod, titulky, Auto Mix, BPM). Vše offline v iPhonu, výsledek jsou normální úpravy na timeline, jedno Zpět.
- Postup: přepis řeči (už máme kvůli titulkům) + detekce ticha, přeřeknutí, opakovaných pokusů a střihů záběrů + popis záběrů malým modelem v telefonu + jazykový model v telefonu (Apple Foundation Models, iOS 26+) naplánuje kroky. AI sama nic negeneruje, jen ovládá vestavěné nástroje (stejný princip jako zaparkovaný AI asistent z 1.3).
- Rychlé kroky i bez jazykového modelu: střih podle textu (smažu slovo v přepisu, zmizí z videa), vyhodit ticha a přeřeknutí jedním ťuknutím, automatický střih do beatu.
- Před stavbou: deep research (2026-12-10, `BOMBOCUT/reports/`), co reálně jde offline v iPhonu, které modely, výkon, konkurence.

## Firemní verze (BOMBOCUT pro firmy)

Viz [business/README.md](business/README.md).

## Otevřené otázky

- [x] Cena je od 2026-11-29 9.99 (dřív 149 Kč), v docs i v kódu (náhradní text v `Purchases.swift` a `Purchases.kt`, testovací `Bombocut.storekit`).
- [ ] Time Machine na Mac Studiu nemá zálohovací disk (2026-11-29), `BOMBOCUT/assets/` a `backups/` nejsou zálohované.
