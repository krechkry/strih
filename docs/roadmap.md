# Roadmap a aktuální stav

Poslední aktualizace: 2026-11-30. Tady je vždy aktuální stav a otevřené úkoly. Hotové věci jdou do [changelog.md](changelog.md).

## 1.3.2 (větev `main`)

Opravy a drobnosti po 1.3.1. `MARKETING_VERSION` je 1.3.2.

Hotovo (2026-11-28 až 30):
- přichytávání k titulkům, vypnutí jednoho řádku titulků, Disable na konci lišty a v Quick menu
- import ze Souborů si pamatuje, co už přišlo (žádný klip ze záznamu dvakrát)
- celá obrazovka: vodorovné video se otočí s iPhonem
- úklid hlasu (Voice cleanup), šetřič baterie, synchronizace s iCloudem nejvýš jednou za 5 minut
- opravy: pád titulků na iPhonech se 4 GB RAM, zaseklý export, mrtvé přehrávání po resetu médií
- inbox 2026-11-29: klepnutí do prázdné timeline zruší i výběr skupiny, ťuknutí na nevybraný text v náhledu jen pustí / zastaví video
- inbox 2026-11-30: iPhone SE a mini, editor se vejde i se zvětšeným písmem
- 2026-11-30: pády na starých iPhonech (XS, 4 GB): víc paměti od iOS, model na titulky jen když je potřeba, hlídání paměti s hláškou místo pádu

Otevřené:
- [ ] Otestovat titulky a velký projekt na iPhonu se 4 GB (XS, 11, 12, 13), ideálně TestFlight u uživatele s XS
- [ ] Otestovat na iPhonu a odeslat do App Store (promo text EN + CS, "NEW IN 1.3.2")

## 1.4 (větev `v1.4`)

Velké novinky: SUBS (titulky), TRANS (překlad), EFF (efekty), Bombo Library (hudba).

Hotovo na větvi:
- Export titulků (SRT soubor nebo text)
- Live voiceover, nahrávání hlasu za běhu videa (AUD-02)
- Auto Mix, zvukový mix jedním klepnutím (AUD-05)
- Stacks pro všechny stopy, keyframe a Easing v řádku přehrávání (STK-01, STK-02)

Otevřené:
- [ ] Zbytek plánu 1.4 (podrobný seznam úkolů je v claude.ai Projektu, sem doplnit z `project-docs/`)
- [ ] Do `v1.4` průběžně slučovat opravy z `main`

## Android

Viz [android.md](android.md).

## macOS

- [ ] Zatím jen nápad, bez plánu v repu.

## Firemní verze (BOMBOCUT pro firmy)

Viz [business/README.md](business/README.md).

## Otevřené otázky

- [x] Cena je od 2026-11-29 9.99 (dřív 149 Kč), v docs i v kódu (náhradní text v `Purchases.swift` a `Purchases.kt`, testovací `Bombocut.storekit`).
- [ ] Time Machine na Mac Studiu nemá zálohovací disk (2026-11-29), `BOMBOCUT/assets/` a `backups/` nejsou zálohované.
