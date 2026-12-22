# Pokusy k nové Mac appce (NA ZAHOZENÍ)

Kód, kterým vznikla čísla v [docs/mac-native.md](../../docs/mac-native.md). Není součástí žádné appky, nic ho nestaví a CI ho nespouští. Až padne rozhodnutí, složka se může smazat.

Měřeno 2026-12-22 a 23 na Mac Studiu (M2 Ultra, 64 GB, macOS 27.0.1, Xcode 27.3), zatímco na něm běžely další sessions. Média v gitu nejsou: jeden záběr ze Sony A7 V (4K, H.264 4:2:2 10 bitů, 11 s) a tři z iPhonu.

| Složka | Otázka | Výsledek |
|---|---|---|
| `package/` | Jde jádro iPhone appky přeložit jako balíček pro nativní Mac? | Ano. 224 chyb na začátku, pak `core.patch` (168 řádků), pět vynechaných souborů, náhražky v `Host/` a `UIKit/` (chybí tu ikony a obrázky meme, 786 řádků, jsou to kopie z Editoru) |
| `package/Bench` | 3 vrstvy 4K, přehrávání, skok, úprava | vykreslení 139 snímků/s; přehrávání 245 z 245; skok 87 až 114 ms; po úpravě 225 / 616 / 1 615 ms při 50 / 300 / 1 000 klipech |
| `package/Bench/Words.swift` | Jak přesné jsou časy slov z přepisu? | 126 ze 132 slov, začátek vedle o 134 ms (medián), 274 ms (95 %), nejhůř 428. Do jednoho snímku 10 %, s jednoduchým dohledáním podle zvuku 50 % |
| `frames/decode.swift` | Dekóduje Mac Sony 4:2:2 v čipu? | Ano, 169 snímků/s, 6 proudů po 60 |
| `frames/own-reader.swift` | Vlastní čtení snímků bez AVPlayeru | úprava v 1 000 x 3 klipech 110 ms; 20 s, 3 stopy, střih každou vteřinu: 0 pozdních z 500 (první verze 139) |
| `frames/avplayer-kept-open.swift` | Totéž přes AVPlayer, když se soubory nechají otevřené | 1 stopa 167 / 186 / 229 ms, 3 stopy 209 / 237 / 293 ms při 50 / 300 / 1 000 klipech. Pomalá byla stavba dnešního jádra, ne AVPlayer |
| `sound/system-clock.swift` | Dá se spolehnout na systémový přehrávač zvuku? | Jen v rychlosti 1x a 0,5x. Při 2x a 4x se zachováním výšky se hodiny rozešly o vteřiny |
| `sound/own-mixer.swift` | Vlastní mixér | start 18 ms (nejhůř 24), žádný výpadek, 16 stop do 0,5 ms z 10. Karta běží o 0,13 % rychleji než systémové hodiny |
| `sound/picture-and-sound.swift` | Obraz a zvuk spolu, hodiny určuje zvuk | zvuk bez výpadku; obraz přeskočil 41 až 81 z 1 500 při vytížení 34 až 125, 109 až 360 při vytížení přes 200 |
| `timeline/` | Timeline v Metalu proti běžnému kreslení | 0,04 až 0,09 ms proti 10 ms na snímek; 5 000 klipů: 1 vynechaný snímek z 600 |
| `mouse/` | Umí si appka poslat myš sama sobě? | Ano, 50 kroků tažení posunulo klip ze 100 na 250 |
| `commands/` | Příkazy, návrhy a MCP | dva modely udělaly stejných 6 střihů (69 s na 35 s), 5 a 12 volání, 22 a 104 vteřin. Přijetí části, zámek, zastaralá verze a zpět fungují |
| `commands/random-test.swift` | Člověk stříhá dál, zatímco návrh čeká | 20 000 náhodných běhů, 97 % změn podle slov šlo pořád přijmout, zbytek označen, žádný rozbitý stav. Trimy v návrhu to nezkouší a tam chyba je: čísla nových klipů vznikají až při přijetí, takže trim může trefit jiný klip |
| `mockups/` | Zdroje obrázků okna | vykreslí se přes Chrome bez okna (`shot.sh`) |

Spuštění: `swiftc -O -swift-version 5 soubor.swift -o x`, čtečky chtějí jako první argument složku s médii. `package/Bench still` nakreslí snímek s titulky a textem (vypadá správně). Balíček potřebuje kopie `Bombocut/Engine`, `Model` a `Import` v `Sources/BomboCore/`, na ně `core.patch`.
