"""Compare the masks of every model with the reference (SAM 2.1 Large, the biggest and best of the family).

  python compare.py OUTROOT CLIPROOT RESULTSDIR
OUTROOT/<model>/<clip>/*.png come from track.py and vision_baseline.swift.
Writes RESULTS/quality.json and small preview images (every model in a row, a few frames per clip).

J = overlap with the reference (intersection / union), 100 = same mask. Frames where both are empty count 100.
lost = frames where the reference has the object but the model has nothing or almost nothing (J < 10).
ghost = frames where the object is gone (reference empty) but the model still masks something.
"""
import json
import os
import sys

import numpy as np
from PIL import Image, ImageDraw

REF = "sam21_l"
ORDER = ["vision", "edgetam", "etam_ti", "etam_ti_512", "etam_s", "sam21_t", "sam21_s", "sam21_l"]
LABEL = {"vision": "Custom (Vision, dnes)", "edgetam": "EdgeTAM", "etam_ti": "EfficientTAM-Ti",
         "etam_ti_512": "EfficientTAM-Ti 512", "etam_s": "EfficientTAM-S", "sam21_t": "SAM 2.1 tiny",
         "sam21_s": "SAM 2.1 small", "sam21_l": "SAM 2.1 large (ref)"}


def load(d, n):
    return [np.array(Image.open(f"{d}/{i:05d}.png")) > 127 for i in range(n)]


def main():
    out, clips_root, res = sys.argv[1:4]
    tag = sys.argv[4] if len(sys.argv) > 4 else ""
    os.makedirs(res, exist_ok=True)
    clips = sorted(os.listdir(os.path.join(out, REF)))
    q = {}
    for c in clips:
        n = len([f for f in os.listdir(os.path.join(out, REF, c)) if f.endswith(".png")])
        ref = load(os.path.join(out, REF, c), n)
        models = [m for m in ORDER if os.path.exists(os.path.join(out, m, c, "run.json"))]
        masks = {}
        for m in models:
            mm = load(os.path.join(out, m, c), n)
            masks[m] = mm
            js, lost, ghost = [], 0, 0
            for a, b in zip(mm, ref):
                if a.shape != b.shape:
                    a = np.array(Image.fromarray(a.astype(np.uint8) * 255).resize(b.shape[::-1], Image.NEAREST)) > 127
                u = (a | b).sum()
                j = 1.0 if u == 0 else (a & b).sum() / u
                js.append(j)
                if b.sum() > 0 and j < 0.1:
                    lost += 1
                if b.sum() == 0 and a.sum() > 0.002 * a.size:
                    ghost += 1
            q.setdefault(c, {})[m] = {"J": round(100 * float(np.mean(js)), 1), "lost": lost, "ghost": ghost}
        print(c, {m: q[c][m]["J"] for m in models})

        # preview: rows = models, columns = 6 frames
        idx = np.linspace(0, n - 1, 6).astype(int)
        first = Image.open(os.path.join(clips_root, c, "00000.jpg"))
        H = 90
        W = round(H * first.width / first.height)
        lw = 130
        sheet = Image.new("RGB", (lw + W * len(idx), H * len(models)), (20, 20, 20))
        dr = ImageDraw.Draw(sheet)
        for r, m in enumerate(models):
            dr.text((4, r * H + 4), LABEL[m], fill=(230, 230, 230))
            if m in q[c]:
                dr.text((4, r * H + 18), f"J {q[c][m]['J']}", fill=(160, 220, 120))
            for k, i in enumerate(idx):
                fr = Image.open(os.path.join(clips_root, c, f"{i:05d}.jpg")).convert("RGB").resize((W, H))
                mk = Image.fromarray(masks[m][i].astype(np.uint8) * 255).resize((W, H), Image.NEAREST)
                green = Image.new("RGB", (W, H), (120, 255, 40))
                fr = Image.composite(Image.blend(fr, green, 0.55), fr, mk)
                sheet.paste(fr, (lw + k * W, r * H))
        sheet.save(os.path.join(res, f"preview{tag}_{c}.jpg"), quality=70)
    json.dump(q, open(os.path.join(res, f"quality{tag}.json"), "w"), indent=1)


if __name__ == "__main__":
    main()
