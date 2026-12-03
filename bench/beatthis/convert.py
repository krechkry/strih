# Beat This! (CPJKU, MIT licence, code and weights) to Core ML for BOMBOCUT.
#
# Setup (outside the repo):
#   python3 -m venv ~/.local/venvs/beatthis
#   ~/.local/venvs/beatthis/bin/pip install torch torchaudio coremltools numpy soundfile einops rotary-embedding-torch
#   git clone https://github.com/CPJKU/beat_this ~/.local/src/beat_this
#   checkpoint: https://cloud.cp.jku.at/public.php/dav/files/7ik4RrBKTS273gp/small0.ckpt
# Run:
#   ~/.local/venvs/beatthis/bin/python bench/beatthis/convert.py ~/.local/src/beatthis-ckpt/small0.ckpt Models/BeatThis
#
# The model takes a log mel spectrogram (1 x 1500 frames x 128 bins, 50 frames a second, 22 050 Hz) and gives
# beat and downbeat logits per frame. The spectrogram is made in Swift (BeatThisModel.melSpectrogram); this script
# also writes `shared/beatthis/mel_fixture.json` so a test can check the Swift one against torchaudio.
import json
import os
import subprocess
import sys

sys.path.insert(0, os.path.expanduser("~/.local/src/beat_this"))

import numpy as np
import torch
import coremltools as ct

from beat_this.inference import load_model
from beat_this.preprocessing import LogMelSpect

CHUNK = 1500

# Core ML can't convert rotary_embedding_torch's einsum('..., f -> ... f') (an outer product): use a broadcast.
import rotary_embedding_torch.rotary_embedding_torch as _rot

_einsum = _rot.einsum


def _outer(eq, *ops):
    if eq.replace(" ", "") == "...,f->...f":
        return ops[0][..., None] * ops[1]
    return _einsum(eq, *ops)


_rot.einsum = _outer


class Wrapped(torch.nn.Module):
    def __init__(self, m):
        super().__init__()
        self.m = m

    def forward(self, spect):
        out = self.m(spect)
        return out["beat"], out["downbeat"]


def main(ckpt, out_dir):
    model = load_model(ckpt, "cpu").eval()
    w = Wrapped(model).eval()
    example = torch.randn(1, CHUNK, 128) * 2 + 3
    with torch.no_grad():
        traced = torch.jit.trace(w, example, check_trace=False)
        ref_b, ref_d = w(example)
    ml = ct.convert(
        traced,
        inputs=[ct.TensorType(name="spect", shape=(1, CHUNK, 128), dtype=np.float32)],
        outputs=[ct.TensorType(name="beat", dtype=np.float32), ct.TensorType(name="downbeat", dtype=np.float32)],
        minimum_deployment_target=ct.target.iOS17,
        compute_precision=ct.precision.FLOAT32,
        convert_to="mlprogram",
    )
    ml.author = "CPJKU Beat This! (MIT), converted for BOMBOCUT"
    ml.short_description = "Beat and downbeat logits, 50 fps, from a 128 bin log mel spectrogram"
    os.makedirs(out_dir, exist_ok=True)
    pkg = os.path.join(out_dir, "BeatThis.mlpackage")
    ml.save(pkg)
    p = ml.predict({"spect": example.numpy()})
    print("max diff beat", float(np.abs(p["beat"] - ref_b.numpy()).max()),
          "downbeat", float(np.abs(p["downbeat"] - ref_d.numpy()).max()))
    subprocess.run(["xcrun", "coremlcompiler", "compile", pkg, out_dir], check=True)
    subprocess.run(["rm", "-rf", pkg], check=True)

    # mel fixture: a 1 s chirp + clicks at 22 050 Hz, and torchaudio's log mel of it
    sr = 22050
    t = np.arange(sr) / sr
    x = 0.3 * np.sin(2 * np.pi * (200 + 1800 * t) * t)
    x[::5512] += 0.8
    spect = LogMelSpect()(torch.tensor(x, dtype=torch.float32)).numpy()
    fx = {"sampleRate": sr, "samples": [round(float(v), 6) for v in x],
          "frames": int(spect.shape[0]), "mel": [[round(float(v), 4) for v in row] for row in spect]}
    os.makedirs("shared/beatthis", exist_ok=True)
    with open("shared/beatthis/mel_fixture.json", "w") as f:
        json.dump(fx, f)
    print("frames", spect.shape)


if __name__ == "__main__":
    main(os.path.expanduser(sys.argv[1]), sys.argv[2])
