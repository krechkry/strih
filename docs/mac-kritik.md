# KRITIK: opakovatelná kontrola UI a UX Mac verze

> 2026-12-22: cíl "nesmí být děsivé jako DaVinci" už neplatí pro klávesy a chování při střihu. Tam má být Bombocut jako Resolve (Krystof). Pro vzhled a přehlednost platí dál. Od stejného dne se na téhle (Catalyst) verzi dál nestaví, viz `docs/mac.md` "Audit 1.5.2".

Blok 24 (2026-12-01). Postup, který po každé větší změně Mac verze udělá snímky a nechá je zhodnotit "kritikem" (Claude subagent) podle pravidel z researche. Výsledek je seznam problémů seřazený podle závažnosti. Nic se tím nemění v kódu ani v nastavení Clauda.

## 1. Snímky

```bash
scripts/mac-kritik.sh
```

- Postaví Mac Debug build (Mac Catalyst, bez podpisu, derived data v `BOMBOCUT/backups/mac-kritik-build/`) a udělá 42 snímků přes DebugSnap (`App/DebugSnap.swift`). Trvá zhruba 10 minut (build 3 až 5, snímky po 12 s).
- Snímky jdou mimo git do `BOMBOCUT/assets/mac-kritik/<datum-čas>-<commit>/`, seznam je v `index.md` v té složce.
- **1 pixel snímku = 1 bod obrazovky Macu** (`BOMBO_SNAP_PX` = šířka okna). Velikost písma, tlačítek a řádků jde tak měřit přímo v pixelech a porovnat s pravidly v bodech.
- Dvě velikosti okna:
  - `13-*`: okno 1470 x 920 bodů (13" MacBook Air, výchozí rozlišení 1470 x 956 minus lišta menu), Velikost ovládání Normální (výchozí na displeji užším než 2000 bodů).
  - `4k-*`: okno 2560 x 1400 bodů (27" 4K nebo 5K monitor jako 2560 x 1440), Velikost ovládání Větší.
- Obrazovky v obou velikostech: domov, editor bez výběru, vybraný klip, workspace Efekty, Přechody a Assety, panely Text, Titulky (Text a Styl), Úpravy, Filtry, Rychlost, Hlasitost, Nastavení, Export a bohatý projekt (`-demo pro`). Navíc úvod v malém okně: Vítej, jazyky, režim, paywall.
- Volby: `KRITIK_SKIP_BUILD=1` (bez nového buildu), `KRITIK_LANG=en` (anglicky, výchozí čeština, která je delší a víc prověří místo), `KRITIK_ONLY=13` / `4k` / `setup`, první argument = jiná výstupní složka.
- Úvodní okno si velikost určuje samo (720 x 560), jeho snímky skript zmenší z bodů appky na body obrazovky (x 0,77).
- Demo režimy jsou jen v Debug buildu (`Demo.mode`, v TestFlightu a App Store nejsou). Pro kritika přibyl `-demo text` (panel Text tak, jak se otevře) a v bloku 26 `-macOpenCategory look|text|frame|sound|other` (rozbalená kategorie lišty nástrojů, snímky `*-17` až `*-19`, jinak se kategorie otevírá jen najetím myši). DebugSnap vkládá obraz videa do vrstvy přehrávače, takže co leží nad videem (otevřená kategorie), je na snímku nad ním. DebugSnap navíc posune vysoké okno výš, aby ho macOS na monitoru 1440 nezmenšil (dřív vždy na pozici 80, 80). Workspace záložka se vybírá argumentem `-macWorkspaceTab media|effects|transitions|assets`, velikost ovládání `-macControlSize normal|larger|largest`.
- Když snímek chybí (`CHYBÍ` v `index.md`), appka do 60 s neuložila okno. Obvykle stačí skript pustit znovu s `KRITIK_SKIP_BUILD=1`.
- Appka běží s vlastním testovacím domovem v dočasné složce (`CFFIXED_USER_HOME`, mimo Plochu: z Plochy macOS appce nedovolí číst videa a demo projekt by nevznikl). Napřed se jednou spustí naprázdno, aby demo projekt (3 klipy z `art/store/footage/`) vznikl.
- Kontroly v `index.md`: "STEJNÝ JAKO DOMOV" (demo se neotevřelo), "okno je jen ..." (displej je menší než okno; sada 4K potřebuje displej 2560 x 1440 bodů, na 1920 x 1080 vyjde okno 2560 x 1051), "demo projekt nevznikl". S takovým varováním snímky kritikovi neposílat, nejdřív opravit.

Známá mezera (2026-12-01): Nastavení (`13-14`, `4k-14`) a Export (`*-15`) jsou sheety a DebugSnap je zatím nezachytí, na snímku je domov nebo editor bez nich. Zkoušel jsem kreslit všechna okna scény, nepomohlo. Opravit v DebugSnap (najít, kde Catalyst sheet kreslí), pak jde snímek pustit samostatně: `KRITIK_MATCH='nastaveni|export' KRITIK_SKIP_BUILD=1 scripts/mac-kritik.sh`.

Co skript neumí: kontextová menu (pravé tlačítko), menu v liště, hover, tažení, přehrávání. To kritik hodnotí z kódu a z popisu v `docs/mac.md`, nebo to zapíše jako "nejde posoudit ze snímku".

## 2. Kritik

Claude (hlavní session) spustí subagenta typu `general-purpose` se zadáním níže. Doplní cestu ke složce se snímky. Subagent nic nemění, jen čte a vrací text.

Zadání pro kritika (zkopírovat celé):

```text
Jsi KRITIK uživatelského rozhraní Mac verze appky BOMBOCUT (střihač videa, Mac Catalyst, režim "jako iPad",
Mac vše zmenšuje na 77 %). Cíl appky: jednoduchá a hravá, ne strašidelná jako DaVinci. Nejmenší displej je
13" MacBook (okno 1470 x 920 bodů): tam musí všechno dávat smysl, větší monitor jen přidává místo.

Vstupy (jen čti, nic neměň):
1. Snímky: <SLOŽKA>/index.md a všechny PNG v ní. 1 pixel = 1 bod obrazovky Macu. 13-* = okno 1470 x 920,
   Velikost ovládání Normální. 4k-* = okno 2560 x 1400, Větší. setup-* = úvodní okno.
2. Pravidla: docs/mac.md, sekce "Research z bloku 23" (pravidla R-xx s čísly) a "Plán z bloku 18" (tabulky měr).
3. Zamýšlené míry v kódu: Bombocut/App/MacMetrics.swift (body v kódu x 0,77 = body na obrazovce).
4. Poslední výsledek kritika: docs/mac.md, sekce "KRITIK" (ať je vidět, co se opravilo a co je nové).

Postup:
- Každý snímek si prohlédni celý. Měř: výšku písma (výška velkých písmen je asi 0,7 velikosti písma),
  výšku a šířku klikacích prvků, výšky řad timeline, šířky sloupců, mezery, kolik % plochy co zabírá.
- Porovnej s pravidly R-xx. Hledej hlavně: příliš malé nebo příliš velké věci, prázdná místa, nacpaná místa,
  zdvojené ovládání, nekonzistence mezi panely (jiný slider, jiné nadpisy, jiné mezery), text, který se nevejde
  nebo je useknutý, nejasné ikony bez popisku, co na 13" chybí nebo se nevejde, co na 4K neroste.
- Porovnej 13 a 4k verzi téže obrazovky: co se rozumně zvětšilo, co zůstalo malé, kam jde přidané místo.
- Co ze snímku nejde posoudit (menu, hover, tažení), napiš zvlášť, nehádej.

Výstup česky, bez dlouhé pomlčky (em dash), v tomto formátu:

## KRITIK <datum>, commit <commit>
Shrnutí: 3 věty (celkový dojem, největší problém, co se zlepšilo od minula).

### Problémy podle závažnosti
Závažnost: P1 = brání práci nebo vypadá rozbitě, P2 = zdržuje, mate nebo je zjevně nepoměrné,
P3 = kosmetika a konzistence.
Každý problém jeden blok:
K-<číslo>. [P1|P2|P3] <krátký název>
- Snímek: <soubor(y)>
- Co je špatně: <konkrétně, s mírou v bodech, např. "popisky sekcí 10 bodů, řádek slideru 22 bodů">
- Pravidlo: <R-xx> (<zdroj z researche>)
- Návrh: <konkrétní oprava s čísly, kde v kódu, pokud to víš>
- Blok: <25 | 22 | 19b | jiný>

Seřaď P1, pak P2, pak P3; uvnitř podle toho, jak často to uživatel uvidí. Nejvýš 40 problémů,
podobné slouč do jednoho.

### Top 10
Deset nejdůležitějších K-čísel, každé jedna věta.

### Co je dobře
Nejvýš 5 bodů, ať se to při opravách nerozbije.

### Nejde posoudit ze snímků
Seznam.

### Oproti minulému běhu
Opraveno: K-čísla z minula. Nové: K-čísla.
```

## 3. Zápis výsledku

- Výstup kritika jde do `docs/mac.md`, sekce "KRITIK" pod blokem 25. Nový běh nahradí starý (historie zůstane v gitu), na začátek sekce datum, commit a složka se snímky.
- Problémy P1 a P2 se stanou úkoly bloku 25 (nebo 22, 19b). Opravený problém se při dalším běhu objeví v "Opraveno".
- Pouštět po každé větší změně Mac UI (blok 19b, 22, 25 a dál) a před každým testovacím buildem pro Krystofa.

## 4. Proč takhle

- Snímky jdou udělat bez přístupu k obrazovce (Claude nemá myš na Macu), stejná cesta jako store snímky (blok 05).
- Měřítko 1 pixel = 1 bod: pravidla v researchi jsou v bodech, kritik tak nemusí přepočítávat 77 %.
- Kritik je subagent s čistou hlavou: nevidí, jak se UI stavělo, hodnotí jen výsledek proti pravidlům. Pravidla s čísly (ne dojmy) dělají výsledek opakovatelný.
