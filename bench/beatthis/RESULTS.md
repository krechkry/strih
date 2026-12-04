# Beat This! measurement (2026-12-02)

Deezer 30 s previews of 10 songs (downloaded to temp, deleted after). Reference: big Beat This! model (final0, PyTorch). Old = BeatDetector, app = small model in Core ML + BeatFit. 'mic' = simulated phone microphone (below 150 Hz and above 6 kHz cut, room echo, noise at -26 dB). Beat off = beat phase against the reference (ms), bar off = bar line off by that many beats.

```
song | BPM | old: beat off (ms), on grid | Beat This! app: beat off (ms), bar off (beats), hits, ms | mic: old off, app off, app bar
Blinding Lights | 170.8 | -12, 99 % | -2, 0, 100 %, 214 | +26, +18, 0 | tempo 171.0 / mic 170.8 | bar sure 1.00 / mic 1.00
Levels | 126.0 | -20, 96 % | -2, 2, 100 %, 93 | +219, +23, -2 | tempo 126.0 / mic 126.0 | bar sure 0.57 / mic 0.99
Get Lucky | 116.1 | -12, 95 % | +1, 0, 100 %, 94 | -2, +16, 0 | tempo 116.1 / mic 116.1 | bar sure 1.00 / mic 1.00
Billie Jean | 117.1 | -4, 98 % | +5, 0, 100 %, 94 | +1, +20, 0 | tempo 117.0 / mic 117.0 | bar sure 1.00 / mic 0.81
Another One Bites The Dust | 110.0 | -15, 93 % | +4, 0, 100 %, 93 | +2, +19, 0 | tempo 109.9 / mic 109.9 | bar sure 1.00 / mic 0.98
bad guy | 135.1 | +19, 87 % | +12, 0, 100 %, 94 | +27, +37, 0 | tempo 135.0 / mic 135.1 | bar sure 1.00 / mic 1.00
Levitating | 103.0 | +5, 92 % | +6, 0, 100 %, 94 | +10, +11, 0 | tempo 103.0 / mic 103.0 | bar sure 0.77 / mic 0.07
Happy | 160.0 | +177, 58 % | -6, 0, 100 %, 94 | +150, +19, 0 | tempo 160.0 / mic 160.0 | bar sure 1.00 / mic 1.00
Shake It Off | 160.2 | -23, 46 % | -0, 0, 100 %, 93 | +16, +10, 0 | tempo 160.0 / mic 159.9 | bar sure 1.00 / mic 1.00
Shape of You | 95.9 | +46, 27 % | +6, 0, 100 %, 93 | -133, +16, -2 | tempo 96.0 / mic 95.8 | bar sure 0.40 / mic 0.96
beat phase within 50 ms of the reference: old 9/10, app 10/10; with the bar line too: app 9/10
phone mic: old 7/10, app 10/10, with the bar line 8/10
```
