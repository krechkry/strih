# Roadmap a aktuální stav

Poslední aktualizace: 2026-11-29. Tady je vždy aktuální stav a otevřené úkoly. Hotové věci jdou do [changelog.md](changelog.md).

## 1.3.2 (větev `main`)

Opravy a drobnosti po 1.3.1. `MARKETING_VERSION` je 1.3.2.

Hotovo (2026-11-28 a 29):
- přichytávání k titulkům, vypnutí jednoho řádku titulků, Disable na konci lišty a v Quick menu
- import ze Souborů si pamatuje, co už přišlo (žádný klip ze záznamu dvakrát)
- celá obrazovka: vodorovné video se otočí s iPhonem
- úklid hlasu (Voice cleanup), šetřič baterie, synchronizace s iCloudem nejvýš jednou za 5 minut
- opravy: pád titulků na iPhonech se 4 GB RAM, zaseklý export, mrtvé přehrávání po resetu médií

Otevřené:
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

- [ ] Cena je od 2026-11-29 9.99 (dřív 149 Kč). V kódu ještě zbývá: náhradní text ceny v `Bombocut/App/Purchases.swift` ("149 Kč", když se cena z App Store nenačte) a `Bombocut.storekit` (testovací cena 149).
- [ ] Time Machine na Mac Studiu nemá zálohovací disk (2026-11-29), `BOMBOCUT/assets/` a `backups/` nejsou zálohované.
