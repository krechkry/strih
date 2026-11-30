# Auto Mix on Android: does it sort sounds like the iPhone?

iOS hears speech and music with Apple's SoundAnalysis; Android with CED tiny (Apache 2.0) through sherpa-onnx.
This checks the Android side on real recordings, with the same 1 s windows (half overlap) and the same guess
rules (`AutoMixPlan.guess`, shared with iOS). Apple's classifier can't run here, so the expected answer is what
the sound is (and what iOS is meant to answer).

## Návod pro Mac (iPhone vs Android na stejných nahrávkách)

Na Macu otevři Terminál, přejdi do složky `strih` a spusť:

```
git fetch && git checkout claude/android-audio-14 && git pull
bench/automix-android/run-mac.sh
```

Co se stane (poprvé pár minut, potřebuje internet, Xcode se simulátorem iPhonu a Python 3, který je na Macu):
1. Do `bench/automix-android/.venv` se nainstalují pomocné nástroje v Pythonu (jen poprvé).
2. Stáhnou se testovací nahrávky a Android model (jen poprvé, nic z toho nejde do gitu ani do appky).
3. Android: vypíše řádek pro každou nahrávku (`OK` = zařadil správně, `XX` = špatně) a nakonec `Android: 31/31 right`.
4. iPhone: v simulátoru se spustí test `AutoMixCompareTests`. Ten pustí na stejné nahrávky skutečný Auto Mix z appky
   (Apple SoundAnalysis). Vypíše to samé a `iPhone: N/31 right`.
5. Porovnání: tabulka s kategorií od iPhonu a od Androidu pro každou nahrávku a souhrn:
   `Same category on both phones`, `Right on iPhone`, `Right on Android`.

Výsledek se uloží do `bench/automix-android/cases/compare.txt`: ten soubor pošli Claudovi.
Když test na iPhonu spadne, skript ukáže konec logu (celý je v `cases/ios-test.log`).

Bez Macu (jen Android): `./fetch.sh`, `pip install sherpa-onnx librosa soundfile numpy`, `python3 make_cases.py`,
`python3 run.py`.

## Results (2026-11-30)

31 recordings: 3 LibriVox readings, 6 music tracks (trumpet, song with vocals, orchestra, ballet, electronic,
drum and bass), the 3 readings over music 12 and 6 dB under the voice, 8 ambiences of 20 s (rain, wind, sea,
train, engine, fire, helicopter, a street of engine + horn + footsteps + siren), 8 single effects of 5 s.

| Android setting | right |
|---|---|
| first port: speech classes 0-3 over 0.35, music over 0.3 | 26 / 31 (5 speech over music heard as music) |
| music over 0.5 (as iOS) | 28 / 31 |
| speech classes 0-5 over 0.25, music over 0.5 only in windows without speech | 30 / 31 |
| speech classes 0-5 over 0.22, music over 0.5 only in windows without speech (shipped) | 31 / 31 |

Speech, music, ambience and effects were right in every setting; only talking over music needed tuning. With the
shipped setting no music or ambience window is heard as speech (speech share 0.00 on all of them), and talking
over music comes out as dialogue (speech share 0.50 to 0.88).
