# Auto Mix on Android: how CED tiny (through sherpa-onnx) sorts the test recordings (cases/, make_cases.py), with
# the same windows (1 s, half overlap), thresholds and guess rules as engine/AutoMixAnalyzer.kt + model/AutoMix.kt.
# Writes cases/android-results.json. See README.md.
import json, os
import numpy as np, soundfile as sf, sherpa_onnx as so

here = os.path.dirname(os.path.abspath(__file__))
D = os.environ.get("CED", os.path.join(here, "sherpa-onnx-ced-tiny-audio-tagging-2024-04-19"))
tg = so.AudioTagging(so.AudioTaggingConfig(model=so.AudioTaggingModelConfig(ced=D + "/model.int8.onnx", num_threads=2),
                                           labels=D + "/class_labels_indices.csv", top_k=527))
SPEECH = set(map(int, os.environ.get("SPEECH", "0,1,2,3,4,5").split(",")))
MUSIC = set(map(int, os.environ.get("MUSIC", "137,27").split(",")))
TS = float(os.environ.get("TS", "0.22")); TM = float(os.environ.get("TM", "0.5"))
MOS = os.environ.get("MOS", "1") == "1"   # music only in windows without speech

def windows(x, sr):
    out = []
    w, h = sr, sr // 2
    starts = range(0, len(x) - w + 1, h) if len(x) >= w else [0]
    for s in starts:
        st = tg.create_stream(); st.accept_waveform(sr, x[s:s + w].astype(np.float32))
        p = {e.index: e.prob for e in tg.compute(st, top_k=527)}
        sp = max(p.get(i, 0) for i in SPEECH); mu = max(p.get(i, 0) for i in MUSIC)
        out.append((s / sr, sp > TS, mu > TM and (not MOS or not sp > TS)))
    return out

def guess(speech, music, length, vo=False):
    if vo: return "dialogue"
    if speech >= 0.3 and speech >= music: return "dialogue"
    if music >= 0.35: return "music"
    if speech >= 0.15: return "dialogue"
    return "effects" if length <= 8 else "ambience"

cases = json.load(open(os.path.join(here, "cases", "cases.json")))
results, ok = [], 0
for c in cases:
    x, sr = sf.read(os.path.join(here, "cases", c["file"]), dtype="float32")
    ws = windows(x, sr); n = max(1, len(ws))
    s = sum(w[1] for w in ws) / n; m = sum(w[2] for w in ws) / n
    g = guess(s, m, len(x) / sr)
    ok += g == c["expected"]
    results.append({"file": c["file"], "name": c["name"], "expected": c["expected"], "category": g,
                    "speechShare": round(s, 2), "musicShare": round(m, 2)})
    print(f"{'OK' if g == c['expected'] else 'XX'}  {c['name']:34s} expected {c['expected']:9s} got {g:9s} speech {s:.2f} music {m:.2f}")
json.dump(results, open(os.path.join(here, "cases", "android-results.json"), "w"), indent=1)
print(f"Android: {ok}/{len(cases)} right")
