# Measurement set for the beat detectors: the same 10 songs as on 2026-12-02 (iOS 1.4 09).
# Downloads each Deezer 30 s preview into a temp folder (never into the repo), converts it to 22 050 Hz mono,
# makes a "phone microphone" copy (below 150 Hz and above 6 kHz cut, room echo, noise at -26 dB) and runs the big
# Beat This! model (final0, PyTorch, 32 bit) on it as the reference. Writes <dir>/songs.json.
# The Swift tool (bench/beatthis/Measure.swift) then compares the old detector and the app's model against it,
# and the folder is deleted.
#   ~/.local/venvs/beatthis/bin/python bench/beatthis/reference.py <temp dir>
import json
import os
import subprocess
import sys
import urllib.parse
import urllib.request

sys.path.insert(0, os.path.expanduser("~/.local/src/beat_this"))
import numpy as np
import soundfile as sf
import torch

from beat_this.inference import Audio2Frames
from beat_this.model.postprocessor import Postprocessor

SONGS = [
    ("Blinding Lights", "The Weeknd"), ("Levels", "Avicii"), ("Get Lucky", "Daft Punk"),
    ("Billie Jean", "Michael Jackson"), ("Another One Bites The Dust", "Queen"), ("bad guy", "Billie Eilish"),
    ("Levitating", "Dua Lipa"), ("Happy", "Pharrell Williams"), ("Shake It Off", "Taylor Swift"),
    ("Shape of You", "Ed Sheeran"),
]
UA = {"User-Agent": "Bombocut-bench/1.0"}


def get(url):
    with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=20) as r:
        return r.read()


def mic(x, sr, seed):
    rng = np.random.default_rng(seed)
    n = len(x)
    X = np.fft.rfft(x)
    f = np.fft.rfftfreq(n, 1 / sr)
    X[(f < 150) | (f > 6000)] *= 0.05
    y = np.fft.irfft(X, n)
    ir_len = int(0.35 * sr)
    ir = rng.standard_normal(ir_len) * np.exp(-np.arange(ir_len) / (0.08 * sr)) * 0.25
    ir[0] = 1
    y = np.fft.irfft(np.fft.rfft(y, n + ir_len) * np.fft.rfft(ir, n + ir_len))[:n]
    rms = np.sqrt(np.mean(y ** 2)) + 1e-9
    y += rng.standard_normal(n) * rms * 10 ** (-26 / 20)
    return (y / (np.abs(y).max() + 1e-9) * 0.9).astype(np.float32)


def main(out):
    os.makedirs(out, exist_ok=True)
    a2f = Audio2Frames("final0", device="cpu")
    post = Postprocessor("minimal", fps=50)
    songs = []
    for i, (title, artist) in enumerate(SONGS):
        hits = []
        for q in (f'artist:"{artist}" track:"{title}"', f"{artist} {title}"):
            hits = json.loads(get(f"https://api.deezer.com/search?q={urllib.parse.quote(q)}&limit=5"))["data"]
            if hits:
                break
        hit = hits[0]
        tr = json.loads(get(f"https://api.deezer.com/track/{hit['id']}"))
        mp3 = os.path.join(out, f"{i}.mp3")
        open(mp3, "wb").write(get(tr["preview"]))
        wav = os.path.join(out, f"{i}.wav")
        subprocess.run(["afconvert", "-f", "WAVE", "-d", "LEF32@22050", "-c", "1", mp3, wav], check=True)
        os.remove(mp3)
        x, sr = sf.read(wav, dtype="float32")
        sf.write(os.path.join(out, f"{i}_mic.wav"), mic(x, sr, i), sr, subtype="FLOAT")
        b, d = a2f(x.astype(np.float64), sr)
        beats, downs = post(b, d)
        songs.append({"title": title, "artist": artist, "bpm": tr.get("bpm") or 0, "wav": f"{i}.wav",
                      "mic": f"{i}_mic.wav", "refBeats": [float(t) for t in beats],
                      "refDownbeats": [float(t) for t in downs]})
        print(title, tr.get("bpm"), len(beats), "beats", len(downs), "downbeats", flush=True)
    json.dump(songs, open(os.path.join(out, "songs.json"), "w"), indent=1)


if __name__ == "__main__":
    main(sys.argv[1])
