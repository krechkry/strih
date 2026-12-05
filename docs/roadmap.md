# Roadmap a aktuální stav

Poslední aktualizace: 2026-12-05. Tady je vždy aktuální stav a otevřené úkoly. Hotové věci jdou do [changelog.md](changelog.md).

## 1.3.3 (větev `main`)

1.3.3 je venku v App Store (vydaná 2026-12-05, build 2612030839, obsahuje i opravu titulků "Operace zastavena"). 1.3.2 vyšla 2026-11-30. Na `main` jdou teď jen drobné opravy do podverze 1.3.3, novinky do 1.4. `MARKETING_VERSION` je 1.3.3.

Hotovo (2026-11-29 a 30, po buildu vydané 1.3.2):
- inbox 2026-11-29: klepnutí do prázdné timeline zruší i výběr Stacku, ťuknutí na nevybraný text v náhledu jen pustí / zastaví video
- inbox 2026-11-30: iPhone SE a mini, editor se vejde i se zvětšeným písmem
- inbox 2026-12-01: masky (ořez) se keyframují, u klipu i Stacku (vrstvy zatím ne, Android později)
- pády na starých iPhonech (XS, 4 GB): víc paměti od iOS, model na titulky jen když je potřeba, hlídání paměti s hláškou místo pádu

Stav 2026-12-05: 1.3.3 vydaná (build 2612030839). Dřív, 2026-12-02: 1.3.3 byla připravená k odeslání (cíl pátek 4. 12.). CI zelené na 79ab384, texty a checklist v [app-store.md](app-store.md#release-133). Zbývá: `./upload.sh` (až Krystof řekne), kontrola v TestFlightu, odeslání v App Store Connect (klikne Krystof).

Otevřené:
- [x] Nahrát build 1.3.3 (build 2612030839, 2026-12-03)
- [x] Odeslat 1.3.3 ke kontrole a vydat (Krystof, vydaná 2026-12-05)
- [ ] Otestovat titulky a velký projekt na iPhonu se 4 GB (XS, 11, 12, 13), ideálně TestFlight u uživatele s XS
- [x] Rozhodnuto: 1.3.3 jde ven samostatně (2026-12-02). Opravy z `main` se dál sloučí do `v1.4`.

## 1.3.2 (vydaná)

Vydaná v App Store 2026-11-30, build 2611290909 (kód do commitu 9e7ed7b, 29. 11. ráno). Co v ní je: [changelog.md](changelog.md).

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
