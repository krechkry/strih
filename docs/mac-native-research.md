# Rešerše k nové Mac appce

Podklady k [mac-native.md](mac-native.md). Stav k 2026-12-22. Ceny konkurence jsou veřejné ceny z jejich webů. Appky samotné nikdo neměl v ruce, jen jejich dokumentaci a weby.

## DaVinci Resolve

Manuál 21.1: https://documents.blackmagicdesign.com/UserManuals/DaVinci_Resolve_21.1_Reference_Manual.pdf (čísla stran podle něj, appka je mezitím 21.2.2).

| Co | Klávesa | Strana |
|---|---|---|
| J K L, K + J nebo L pomalu, K + ťuknutí po snímku, Shift J nebo L rychle | | 871 |
| přehrát okolí, smyčka, od I do O | / , Cmd / , Option / | 872 |
| po snímku, po vteřině, předchozí a další střih | šipky, Shift šipky, ↑ ↓ | 870 |
| I, O, zrušit, označit klip, označit výběr | I, O, Option X, X, Shift A | 967 |
| vložit, přepsat, nahradit, nahoru, ripple přepsat, na míru, na konec | F9, F10, F11, F12, Shift F10, Shift F11, Shift F12 | 889, 967 |
| výběr, trim, dynamický trim, slip a slide, žiletka | A, T, W, S, B | 942, 1069 |
| tříbodový a čtyřbodový střih | | 973 až 976 |
| druhy vložení | | 981 až 991 |
| trim myší: nahoře uprostřed slip, jméno slide, střed střihu roll, strana ripple | | 1063 až 1082 |
| kam se vkládá, Auto Select, Sync Lock | | 968 až 970, 1077, 1074 |
| dynamický trim | | 1084 až 1086 |
| Cut stránka | | 680 až 716 |
| proxy, náhrada souborů | | 207 až 216, 402 až 404 |
| správa barev a S-Log3, CST | | 225 až 237, 3543 |
| vlnoměry, kola, křivky | | 3097 až 3101, 3142 až 3156, 3189 |
| přepis, střih podle textu, IntelliScript | | 995, 1004, 1003 |
| připojení AI asistentů (jen Studio) | File > Setup AI Assistants | 4318 |

Další ověřené klávesy: V nejbližší střih, U přepíná stranu, E protáhne střih k playheadu, čárka a tečka posun o snímek (Shift o pět), M značka, N přichytávání, Cmd Shift L propojený výběr, Cmd \ rozdělit, Cmd B žiletka na playheadu, Shift Z celá timeline, Cmd plus a minus zoom, D vypnout klip, Shift D bez barev, Option Cmd K úprava kláves.

- Zdarma je UHD do 60 snímků. Studio (295 dolarů jednou) přidává potlačení šumu, Magic Mask, AI funkce, skripty a připojení AI asistentů.
- Jestli verze zdarma na Macu čte H.264 4:2:2 10 bitů, si oficiální dokumenty odporují. Neověřeno.
- Oficiální propojení s Claude od 21.1: https://www.cined.com/davinci-resolve-21-1-released-ai-assistant-integration-via-mcp-individual-hdr-trims-and-python-scripting-moves-to-studio/ . Claude píše skripty proti jejich rozhraní. To podle nezávislého přepisu dokumentace umí přesný trim, ale ne žiletku, roll, slip, slide ani krok zpět.
- 21.2.2: https://www.newsshooter.com/2026/12/14/blackmagic-design-davinci-resolve-21-2-2/

## Ostatní

| Appka | Podstatné | Zdroj |
|---|---|---|
| Final Cut Pro 13.0.1 | 299,99 dolarů jednou nebo 12,99 měsíčně, žádné oficiální MCP | https://support.apple.com/en-us/102825 |
| Premiere | asistent v betě ("vždy se ptát" nebo "schvalovat samo"), krok zpět po celém tahu, místní MCP v uzavřené betě začátkem 2027, 22,99 dolarů měsíčně | https://news.adobe.com/news/downloads/pdfs/2026/11/creative-cloud-release-max-2026.pdf |
| Palmier Pro 1.1.0 | nativní Swift, macOS 26, 53 nástrojů, zdarma, od verze 0.7.7 uzavřený kód, mění rovnou | https://github.com/palmier-io/palmier-pro , https://www.palmier.io/docs/agent-and-mcp |
| PilotCut | nativní, místní, zdarma, návrh a schválení | https://www.pilotcut.com/ , omezení: https://www.pilotcut.com/blog/palmier-pro-proprietary-agent-comments-vs-pilotcut |

Dál existují WeftCut, Editroom, FilmCraft, ChatCut, Cardboard, Selects, Descript Underlord, Eddie AI, Quickture, Gling, Opus Clip, CapCut EditPilot, Jumper, Cutroom. Většina je webová nebo jen na výběr záběrů.

## Jak dobře dnes AI stříhá

Timeline-Bench (https://arxiv.org/abs/2609.35143): 43 střihačů, 2 582 porovnání naslepo. Člověk vyhrál v 83,5 %. Nejlepší agent vyřešil 15 z 56 úloh. U úprav, které testem neprošly, agenti v 95,5 % případů tvrdili, že je hotovo. Nejhůř dopadl rytmus, výběr záběrů, dotažení a zvuk.

Z toho plyne v plánu: návrh místo přímé změny, kontrola v appce, výběr a rytmus u člověka.

## Propojení a Apple

- MCP, platná verze 2026-07-28: https://modelcontextprotocol.io/specification/2026-07-28/changelog . Místní server musí ověřovat původ požadavku, poslouchat jen na 127.0.0.1 a má chtít ověření.
- Claude Desktop spouští místní servery jen jako program (nebo balíček .mcpb), odpověď do 150 tisíc znaků a 240 vteřin: https://claude.com/docs/connectors/building . Claude Code umí i místní HTTP, výchozí strop odpovědi 25 tisíc tokenů: https://code.claude.com/docs/en/mcp
- Předplatné Claude se v cizí appce použít nesmí: https://code.claude.com/docs/en/legal-and-compliance
- Jak dlouho Anthropic data drží: https://privacy.claude.com/en/articles/7996866-how-long-do-you-store-my-organization-s-data
- Ceny API a počítání obrázků: https://platform.claude.com/docs/en/about-claude/pricing . Arch 1568 x 882 bodů je 1 792 tokenů.
- App Intents nejsou most k cizím agentům a jejich oblast pro video je přehrávání, ne střih: https://developer.apple.com/documentation/updates/appintents . Místní modely Applu mají krátkou paměť (4 až 8 tisíc tokenů) a neumí česky: https://developer.apple.com/documentation/updates/foundationmodels , https://support.apple.com/en-us/121115
- Pravidla App Store, hlavně 2.4.5 (Mac), 3.1.1 (nákupy) a 5.1.2 (souhlas s předáním dat cizí AI): https://developer.apple.com/app-store/review/guidelines/
- Co smí appka mimo App Store: https://developer.apple.com/help/account/reference/supported-capabilities-macos
- GPL: https://www.gnu.org/licenses/gpl-faq.html . Jediný autor smí svůj kód vydat i v App Store, u cizích příspěvků je potřeba souhlas.

## Místní modely a Android (doplněno 2026-12-23)

- LM Studio umí připojit MCP servery a dát je místnímu modelu od verze 0.3.17: https://lmstudio.ai/docs/app/mcp
- Android, automatická záloha appky do 25 MB na uživatele: https://developer.android.com/identity/data/autobackup
- Google Disk jako složka přes systémový výběr na Androidu: podle odpovědi z roku 2019 to nejde, dokumentace o tom mlčí, na zařízení neověřeno. https://developer.android.com/training/data-storage/shared/documents-files
- Velikost záběrů: vlastní měření, délka a velikost čtyř zkušebních souborů (Sony 4K 4:2:2 88 GB za hodinu, iPhone 11 až 12 GB za hodinu).
