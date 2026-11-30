# The test recordings as plain WAV files (44.1 kHz mono), one per case, plus cases.json: both the iPhone test
# (Tests/AutoMixCompareTests.swift) and the Android run (run.py) hear exactly the same files.
import glob, json, os
import numpy as np, librosa, soundfile as sf

SR = 44100
here = os.path.dirname(os.path.abspath(__file__))
os.chdir(here)
os.makedirs("cases", exist_ok=True)

def load(f, dur=None):
    x, _ = librosa.load(f, sr=SR, mono=True, duration=dur)
    return x

def esc(c):
    return [load(f) for f in sorted(glob.glob(f"esc/{c}__*"))]

def mix(a, b, db):
    n = min(len(a), len(b))
    b = b[:n] * (10 ** (db / 20)) * np.sqrt((a[:n] ** 2).mean() / max((b[:n] ** 2).mean(), 1e-9))
    return a[:n] + b

libri = [load(f) for f in ["5703-47212-0000.ogg", "3436-172162-0000.ogg", "198-209-0000.ogg"]]
music = {os.path.basename(f)[:-4]: load(f, 30) for f in sorted(glob.glob("*.ogg")) if not f[0].isdigit()}
cases = []
for i, x in enumerate(libri): cases.append((f"speech libri{i + 1}", "dialogue", x))
for k, x in music.items(): cases.append((f"music {k[:24]}", "music", x))
ml = list(music.values())
for i, x in enumerate(libri):
    for db in (-12, -6):
        cases.append((f"speech+music libri{i + 1} {db}dB", "dialogue", mix(x, ml[i * 2 % len(ml)], db)))
for c in ["rain", "wind", "sea_waves", "train", "engine", "crackling_fire", "helicopter"]:
    cases.append((f"ambience {c} 20s", "ambience", np.concatenate(esc(c))))
cases.append(("ambience street 20s", "ambience",
              np.concatenate([esc("engine")[0], esc("car_horn")[0], esc("footsteps")[0], esc("siren")[0]])))
for c in ["door_wood_knock", "glass_breaking", "dog", "clapping", "can_opening", "fireworks", "car_horn", "siren"]:
    cases.append((f"effect {c} 5s", "effects", esc(c)[0]))

out = []
for n, (name, exp, x) in enumerate(cases):
    f = f"{n + 1:02d}.wav"
    peak = max(np.abs(x).max(), 1e-9)
    sf.write(os.path.join("cases", f), (x / peak * 0.9 if peak > 0.99 else x).astype(np.float32), SR, subtype="PCM_16")
    out.append({"file": f, "name": name, "expected": exp})
json.dump(out, open("cases/cases.json", "w"), indent=1)
print(f"{len(out)} cases in {here}/cases")
