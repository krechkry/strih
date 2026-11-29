# BOMBOCUT pro Mac

Stav a plán Mac verze. Větev `mac`. Začato 2026-11-29.

## Jak to děláme

Mac Catalyst: ta samá appka (stejný kód jako iPhone a iPad), jen postavená pro macOS. Žádná druhá appka, žádný přepis. Na Macu vypadá jako iPad verze v okně, postupně ji "zmacujeme" (klávesy, menu, myš).

Proč ne zvlášť appka pro Mac (AppKit): byl by to přepis celé appky, měsíce práce a dvojí údržba. Catalyst dá funkční Mac verzi hned a každá novinka z iPhonu je automaticky i na Macu.

Nastavení (v `project.yml`):
- `SUPPORTS_MACCATALYST: YES`
- jen Apple Silicon (M1 a novější): modely na titulky a úklid hlasu na Intelu nejedou (Float16), Intel Macy navíc končí s macOS 26
- macOS 26 a novější: překlad titulků (Apple Translation) na Macu potřebuje macOS 26
- `Config/Info-mac.plist`: stejné jako `Info.plist`, jen macOS chce, aby appka otevírala soubory projektů "na místě" (appka je jen čte, nic nepřepisuje)
- stejné bundle ID jako iPhone = **jedna koupě platí na iPhonu, iPadu i Macu** (universal purchase)

## Fáze

### 0. Postavit a spustit (hotovo 2026-11-29)
- [x] Mac build projde (Debug, bez podpisu, Xcode 27.2)
- [x] Appka se na Mac Studiu spustí: úvod, výběr jazyka, iCloud krok, stažení modelů "Později", domovská obrazovka, okno pro výběr souborů (nativní Mac okno)
- [ ] CI: workflow "Build Mac app" (`.github/workflows/mac.yml`) je připravený lokálně, ale GitHub ho nepustil: přihlášení `gh` na Mac Studiu nemá právo "workflow". Po `gh auth refresh -s workflow` ho Claude pushne.

### 1. Projít appku na Macu (další krok, Krystof)
Testovací build: `BOMBOCUT/backups/mac-test/BOMBOCUT.app` (dvojklik). Je bez podpisu, takže **iCloud a nákup v něm nefungují**, to je v pořádku. Vyzkoušet:
- [ ] import z Fotek a ze Souborů (Finder)
- [ ] přehrávání, střih, timeline (myš, trackpad: zoom dvěma prsty, posun)
- [ ] text, hudba, rychlost, keyframy
- [ ] titulky: stažení modelu (650 MB) a přepis
- [ ] úklid hlasu (Voice cleanup), stabilizace
- [ ] export: do Fotek a do souboru
- [ ] co je rozbité nebo divné: screenshot do `inbox/` s poznámkou "mac"

### 2. Zmacovat (Claude, po fázi 1)
Co Mac uživatel čeká a teď chybí:
- [ ] klávesy: mezerník = play/pause, Cmd+Z / Shift+Cmd+Z, šipky = po snímcích, Cmd+B nebo S = střih, Delete = smazat, J/K/L
- [ ] menu nahoře: File > New Project / Import / Export, Edit > Undo, View > zoom timeline
- [ ] kolečko myši a trackpad v timeline (posun, zoom), kurzor nad úchyty klipů
- [ ] přetažení videí z Finderu rovnou do okna
- [ ] export "Uložit jako..." do libovolné složky
- [ ] texty: "on your iPad" / "on your iPhone" na Macu jako "on your Mac"
- [ ] minimální velikost okna, rozumná výchozí velikost
- [ ] vodorovné (široké) rozložení střižny pro velké okno, teď je to iPad na výšku

### 2b. Konec rozdílu Overlay vs. klip (Krystof 2026-11-29, velké, zatím nestavět)
Krystof: na Macu nedává smysl rozlišovat Overlay a normální klip. Na mobilu to šetří místo a zjednodušuje zobrazení, na desktopu to omezuje funkce. Cíl: video stopy jako v klasické střižně (V1, V2, V3...), každý klip v jakékoli stopě umí všechno.

Co je teď v kódu (2026-11-29):
- `Clip` (`Model/Models.swift`) umí všechno: rychlost a křivky, efekty, filtry, keyframy, maska, chroma key, úklid hlasu, přechody, Stacks, zpětný chod, crop...
- `Overlay` (`Model/Overlay.swift`) je chudší vrstva nad klipy: text, obrázek, video nebo adjustment, jen pozice, průhlednost, blend a keyframy. Video v overlayi tedy nemá rychlost, efekty, masku ani většinu dalšího.
- "overlay" se objevuje v 56 souborech (model, kompozitor, export, timeline, projektové soubory).

Na co pozor:
- Projekty se sdílí mezi iPhonem a Macem (iCloud, soubory .bbc). Když Mac změní model a iPhone ne, projekty mezi nimi přestanou fungovat. Proto nejspíš: změnit **sdílený model** (video v horní stopě je plnohodnotný `Clip`), na Macu ukázat jako stopy V1, V2..., na iPhonu nechat kompaktní zobrazení, jaké je teď.
- Staré projekty s overlayi se musí otevřít (převod při načtení).
- Je to práce na několik session. Rozdělit: 1) model a převod, 2) kompozitor a export, 3) Mac timeline se stopami, 4) iPhone zobrazení.

Rozhodnuto (Krystof 2026-11-29): **platí všude, i na iPhonu.** Video v jakékoli stopě je plnohodnotný klip. Overlay zůstává jen pro text a obrázky (a adjustment vrstvu). iPhone si nechá kompaktní zobrazení, Mac ukáže stopy V1, V2...

Protože se to týká i iPhonu, patří to do další velké verze (s `v1.4` nebo po ní), ne jen na větev `mac`.

### 3. Vydání (Krystof klikne, Claude připraví)
- [ ] App Store Connect: k appce BOMBOCUT přidat platformu macOS (stejný záznam, universal purchase)
- [ ] podpis pro Mac + App Sandbox (přístup k vybraným souborům, Fotky, síť jen na stažení modelů)
- [ ] `upload.sh` pro Mac: archive pro Mac Catalyst, nahrání do App Store Connect, TestFlight na Macu
- [ ] Mac screenshoty (min. 1280x800), texty
- [ ] Pozor: dokud Mac verze nevyjde, Macy s M čipem si můžou stáhnout iPad verzi ("Designed for iPad"), pokud to v App Store Connect není vypnuté. Mac verze ji pak nahradí.

## Otevřené otázky
- Universal purchase (jedna koupě 9.99 pro všechna zařízení) je výchozí volba. Kdyby měl být Mac placený zvlášť, musí to být jiné bundle ID a zvlášť appka v App Store Connect. Rozhodnout před fází 3.
- Kdy sloučit `mac` do `main`: až fáze 1 projde. Změny pro Mac nijak nemění iPhone build.
