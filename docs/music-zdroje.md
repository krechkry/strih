# Music: odkud jsou data o písničkách a co smíme

Stav k 2. 12. 2026. Shrnutí podmínek služeb, které používá Music (robo písničky). Není to právní rada: před vydáním to ať projde právník (viz konec).

Co appka posílá: jen hledaný text a ID vybrané písničky (LRCLIB je od 2. 12. 2026 vypnutý, viz níže). Nic o uživateli ani jeho videích.

**Rozhodnutí Krystofa 2. 12. 2026: "b) jen údaje".** Z Deezeru a iTunes bere appka jen údaje o písničce: název, interpret, album, délka, BPM (Deezer) a obal. Žádná ukázka (preview) se nestahuje, nerozebírá, nepřehrává ani nedává do videa, ani se neposílá ShazamKitu. Tempo, doby, takty a tónina jsou jen z rozboru zvuku, který pustí uživatel sám (Poslouchej pár sekund, záznam obrazovky nebo soubor). Části písničky: obvyklé rozložení, dokud je LRCLIB vypnutý. Obal a BPM jen pokud to podmínky dovolují (Deezer: komerční použití bez souhlasu nejde, viz níže, ověřit před vydáním).

## Deezer API (hledání, BPM, 30s ukázka)
Zdroj: developers.deezer.com/termsofuse (verze z 27. 10. 2026), developers.deezer.com/guidelines, /guidelines/logo.

Smíme:
- jen jako schválený vývojář (registrace aplikace na developers.deezer.com, Deezer může odmítnout),
- jen nekomerčně, komerční použití jen s písemným souhlasem Deezeru.

Nesmíme (podle textu podmínek):
- vydělávat na službě nebo jejích datech, placená appka sem spadá (III.1),
- spojovat obsah Deezeru s videem nebo obrazem (III.2),
- dělat lokální kopie obsahu, ani dočasné (III.4); ukládat zvuk je výslovně zakázané,
- pouštět zvuk jinak než přes Deezer Widget (III.3),
- odvozená díla a vytěžování dat z obsahu (III.8, III.10), rozbor tempa a tóniny z ukázky to může zasáhnout,
- obcházet limity počtu dotazů.

Uvedení zdroje: v appce musí být jasně vidět logo Deezeru (jen aktuální verze z deezerbrand.com).

**Pozor: dnešní řešení s podmínkami Deezeru nejspíš nesedí.** Appka je placená, stahuje ukázku do dočasného souboru a rozebírá ji, a výsledek jde pod video. Bez písemného souhlasu Deezeru to do App Store nepouštět. Možnosti: (a) napsat Deezeru o komerční licenci, (b) Deezer vyhodit a hledat jinde (viz iTunes níže, jen metadata), (c) tempo brát z Poslouchej (mikrofon, session 10) a ShazamKitu místo ukázky.

## iTunes Search API (záloha, když Deezer nic nenajde)
Zdroj: performance-partners.apple.com/search-api (sekce Legal).

Smíme:
- hledat v iTunes Store a ukazovat výsledky, asi 20 dotazů za minutu.

Nesmíme:
- ukázky (preview) stahovat, ukládat, cachovat ani spojovat s videem, smí se jen streamovat (Legal iv),
- používat ukázky pro zábavu, jen na propagaci prodeje té písničky (Legal i, v, vi).

Uvedení zdroje: u ukázek text "provided courtesy of iTunes" a vedle odznak "Download on iTunes" / "Apple Music" s odkazem na koupi.

**Pozor:** stahování ukázky z iTunes kvůli tempu je podle těchto podmínek zakázané. Bezpečnější je brát z iTunes jen název, interpreta, obal a délku (to podmínky přímo neřeší, ověřit).

## LRCLIB (časy textu na části písničky)
Zdroj: lrclib.net a lrclib.net/docs.md.

Smíme:
- volně, bez klíče, i z appky v telefonu (volitelně registrace na lrclib.net/developers pro vyšší limity a potvrzení pro App Review).

Musíme:
- poslat User-Agent s názvem appky, verzí a odkazem (hotovo: `Bombocut/<verze> (https://github.com/krechkry/strih)`),
- při odpovědi 429 počkat podle Retry-After, dotazy posílat po jednom (appka posílá jen 1 až 2 dotazy na vybranou písničku).

Nenašli jsme: licenci dat ani výslovné povolení komerčního použití.

**Výsledek ověření (2. 12. 2026):** licence dat není nikde uvedená, MIT platí jen pro kód serveru, issues #111, #134 a #145 (dotazy na licenci dat a komerční použití) jsou bez odpovědi autora, PR #74 s označením "non-commercial" je otevřený. **Proto je LRCLIB v appce vypnutý** jedním přepínačem v kódu (`SongMapSource.lrclibOn = false`, ne v nastavení appky), dokud Krystof nerozhodne jinak. Music bez něj plně funguje: části jsou obvyklé rozložení (intro, sloky, refrény, outro podle délky a tempa) a Poslouchej nebo záznam obrazovky srovná doby, takty a velké momenty. Text o LRCLIB pod výsledky se ukazuje jen se zapnutým přepínačem.

Uvedení zdroje: nevyžadují, uvádíme ze slušnosti.

## Co je v appce
- Pod výsledky hledání drobný text: "Hledání písniček: Deezer.", u výsledků z iTunes "Některé výsledky poskytuje iTunes." a "Části písničky podle časů textu z LRCLIB (lrclib.net)."
- Logo Deezeru zatím chybí: obrázek loga musí stáhnout Krystof z deezerbrand.com (podmínky značky), přidá se, jen pokud Deezer zůstane.
- Text "Song search is online. Your videos never leave your phone." je nad výsledky.

## Co rozhodnout před vydáním
1. Deezer: požádat o komerční souhlas, nebo ho nahradit.
2. iTunes: hotovo 2. 12., ukázky se nestahují (jen údaje).
3. LRCLIB: vypnutý (2. 12.), zapnout jen po jasné licenci dat nebo souhlasu autora.
4. Celé Music nechat projít právníkem (hudební práva, ochranné známky jmen písniček).
