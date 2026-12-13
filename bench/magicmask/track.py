"""Track one object through a clip from a single tap, with the official PyTorch video predictor.

Used for the quality part of the Magic Mask bench (speed is measured on Core ML, see measure.py).
Masks are saved as small PNGs (320 px wide) so they can be compared between models.

  python track.py MODEL CLIPDIR OUTDIR X Y
MODEL: edgetam | sam21_t | sam21_s | sam21_l | etam_ti | etam_s | etam_ti_512 | etam_s_512
X, Y: the tap on frame 0, in pixels of the clip frames.
MM_START_MASK=path.png instead starts from that mask (every model gets the same start).
MM_TAP_WHOLE=1: the tap, but of the model's 3 guesses (part, bigger part, whole) the biggest is taken.
Paths to the model repos and checkpoints come from env: MM_SRC (repo clones), MM_CKPT (checkpoints).
"""
import json
import os
import sys
import time

import numpy as np
import torch
from PIL import Image

SRC = os.environ["MM_SRC"]
CKPT = os.environ["MM_CKPT"]

MODELS = {
    "edgetam": ("EdgeTAM", "sam2", "configs/edgetam.yaml", "edgetam.pt"),
    "sam21_t": ("sam2", "sam2", "configs/sam2.1/sam2.1_hiera_t.yaml", "sam2.1_hiera_tiny.pt"),
    "sam21_s": ("sam2", "sam2", "configs/sam2.1/sam2.1_hiera_s.yaml", "sam2.1_hiera_small.pt"),
    "sam21_l": ("sam2", "sam2", "configs/sam2.1/sam2.1_hiera_l.yaml", "sam2.1_hiera_large.pt"),
    "etam_ti": ("EfficientTAM", "etam", "configs/efficienttam/efficienttam_ti.yaml", "efficienttam_ti.pt"),
    "etam_s": ("EfficientTAM", "etam", "configs/efficienttam/efficienttam_s.yaml", "efficienttam_s.pt"),
    "etam_ti_512": ("EfficientTAM", "etam", "configs/efficienttam/efficienttam_ti_512x512.yaml", "efficienttam_ti_512x512.pt"),
    "etam_s_512": ("EfficientTAM", "etam", "configs/efficienttam/efficienttam_s_512x512.yaml", "efficienttam_s_512x512.pt"),
}


def build(name, device):
    repo, kind, cfg, ck = MODELS[name]
    sys.path.insert(0, os.path.join(SRC, repo))
    ckpt = os.path.join(CKPT, ck)
    if kind == "sam2":
        from sam2.build_sam import build_sam2_video_predictor
        return build_sam2_video_predictor(cfg, ckpt, device=device)
    from efficient_track_anything.build_efficienttam import build_efficienttam_video_predictor
    return build_efficienttam_video_predictor(cfg, ckpt, device=device)


def main():
    name, clip, out, x, y = sys.argv[1], sys.argv[2], sys.argv[3], float(sys.argv[4]), float(sys.argv[5])
    device = os.environ.get("MM_DEVICE", "mps" if torch.backends.mps.is_available() else "cpu")
    os.makedirs(out, exist_ok=True)
    pred = build(name, device)
    t0 = time.time()
    with torch.inference_mode():
        state = pred.init_state(video_path=clip, offload_video_to_cpu=True)
        start = os.environ.get("MM_START_MASK")
        if start:  # same first-frame mask for every model: measures only the tracking
            m0 = Image.open(start).convert("L").resize((state["video_width"], state["video_height"]), Image.BILINEAR)
            pred.add_new_mask(state, frame_idx=0, obj_id=1, mask=torch.from_numpy(np.array(m0) > 127))
        elif os.environ.get("MM_TAP_WHOLE"):  # a single tap, whole object: of the 3 guesses take the biggest
            if MODELS[name][1] == "sam2":
                from sam2.sam2_image_predictor import SAM2ImagePredictor as IP
            else:
                from efficient_track_anything.efficienttam_image_predictor import EfficientTAMImagePredictor as IP
            ip = IP(pred)
            first = sorted(f for f in os.listdir(clip) if f.endswith(".jpg"))[0]
            ip.set_image(np.array(Image.open(os.path.join(clip, first)).convert("RGB")))
            ms, _, _ = ip.predict(point_coords=np.array([[x, y]], np.float32), point_labels=np.array([1]),
                                  multimask_output=True)
            big = ms[int(np.argmax([m.sum() for m in ms]))] > 0
            pred.add_new_mask(state, frame_idx=0, obj_id=1, mask=torch.from_numpy(big))
        else:  # a single tap
            pred.add_new_points_or_box(state, frame_idx=0, obj_id=1,
                                       points=np.array([[x, y]], dtype=np.float32),
                                       labels=np.array([1], dtype=np.int32))
        n = 0
        for idx, _, logits in pred.propagate_in_video(state):
            m = (logits[0, 0] > 0).cpu().numpy().astype(np.uint8) * 255
            h, w = m.shape
            Image.fromarray(m).resize((320, round(320 * h / w)), Image.NEAREST).save(f"{out}/{idx:05d}.png")
            n += 1
    dt = time.time() - t0
    json.dump({"model": name, "device": device, "frames": n, "seconds": round(dt, 2)},
              open(f"{out}/run.json", "w"))
    print(name, os.path.basename(clip), n, "frames", round(dt, 1), "s on", device)


if __name__ == "__main__":
    main()
