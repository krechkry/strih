# Srovnání upscalerů

Malý program pro Mac, který stejné záběry zvětší obyčejně (Lanczos) a třemi modely (PiperSR, Real-ESRGAN, Apple Super Resolution), změří je a složí obrázky vedle sebe. Není součástí appky. Výsledky a rozhodnutí: [docs/upscaler.md](../../docs/upscaler.md).

**Do appky půjde jen PiperSR** (Krystof 2026-12-23). Real-ESRGAN a Apple jsou tu jen kvůli srovnání.

V gitu je jen kód. Modely, záběry, obrázky a videa patří do `assets/` vedle repa.

## Co je potřeba
- macOS 26 nebo novější, Xcode. Nic dalšího se neinstaluje.
- Složka s modely (`MODELY`):
  - `pipersr/PiperSR_2x_256.mlpackage` z https://huggingface.co/ModelPiper/PiperSR-2x
  - jen pro zopakování srovnání: `realesrgan/realesr-general-x4v3.pth` z https://github.com/xinntao/Real-ESRGAN/releases/tag/v0.2.5.0
- Převod do Core ML (Python s `torch`, `coremltools` a `numpy`, stačí jednou):
  - `python -I convert_pipersr.py MODELY/pipersr MODELY/pipersr-coreml`
  - `python -I convert_realesrgan.py MODELY/realesrgan/realesr-general-x4v3.pth MODELY/realesrgan-coreml`
  - Soubor `.pth` je pickle. Skript z něj čte jen čísla (`weights_only=True`), nic v něm nespouští.
- Model od Applu stáhne macOS: `upscalerbench apple`

**Pozor na PiperSR:** autorova verze pro video (`PiperSR_2x_video_720p.mlpackage`) je jiná a výrazně horší síť než verze pro fotky, posouvá barvy. Nepoužívat. `convert_pipersr.py` bere váhy z verze pro fotky a dělá z nich model na celý snímek.

## Použití
```
swift build -c release
.build/release/upscalerbench srovnani MODELY ZABERY.json ../../Bombocut/Resources/LogNeutral.cube VYSTUP [jméno záběru ...]
.build/release/upscalerbench rychlost MODELY piper 1280x720 2 30 1280x720 ane
swift test
UPSCALER_MODELS=MODELY swift test
```
Testy kreslí umělé obrázky. Bez `UPSCALER_MODELS` se testy modelů přeskočí, a který model ve složce chybí, ten se netestuje.

`ZABERY.json` je seznam záběrů (`Shot` v `Compare.swift`): soubor, čas, výřez, `shrink` (zmenšit, aby byl originál k porovnání), `kbps` (navíc zkomprimovat), `scale` (2 nebo 4), `log` (S-Log3), `views` (co ukázat na 100 %), `video` (udělat i video).

## Co znamenají čísla
- **podobnost** (SSIM, PSNR): jak blízko je výsledek skutečnému originálu, počítá se z jasu.
- **detail**: kolik jemné kresby má výsledek proti originálu. 1 = stejně, víc než 1 = model kreslí víc, než tam bylo.
- **správně**: jestli je ta jemná kresba na správném místě a správná (1 = přesně jako originál).
- **zrno**: změna každého bodu mezi snímky tam, kde scéna stojí, ve stupních 0 až 255. Počítá i jemný šum.
- **blikání**: totéž, ale jen u věcí větších než asi 4 body, tedy to, co uvidí oko.

## Jak to počítá
- Sítě běží po dlaždicích s okrajem, který se zahodí, takže nejsou vidět švy (hlídá to test).
- PiperSR umí 2x, na 4x jede dvakrát za sebou. Real-ESRGAN a Apple umí 4x, na 2x se výsledek zmenší.
- Apple nebere video na výšku, obraz se otočí a zase vrátí.
- S-Log3 se převádí stejným kódem jako v appce (`SLog3.swift` je odkaz do `Bombocut/`).
