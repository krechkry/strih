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

- Opravy z 1.3.2 (`main`) sloučené do `v1.4` (2026-11-29)
- První TestFlight build 1.4 (2026-11-29, build 2611291421), na test: voiceover, Auto Mix, Stacky s vrstvami, keyframe v řádku přehrávání, export titulků

Otevřené:
- [ ] Krystof otestuje 1.4 build z TestFlightu na iPhonu (seznam výše)
- [ ] Zbytek plánu 1.4: podrobný seznam úkolů (kódy jako AUD-02, STK-01, CAP-01) je jen v claude.ai Projektu. Krystof ho vloží do `BOMBOCUT/project-docs/` nebo do chatu, pak ho sem přepsat a pokračovat podle něj.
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
