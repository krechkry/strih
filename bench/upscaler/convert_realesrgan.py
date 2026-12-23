"""Převod Real-ESRGAN general-x4v3 (soubor .pth od autorů) do Core ML.

Použití: python -I convert_realesrgan.py realesr-general-x4v3.pth SLOZKA_VYSTUPU

Soubor .pth je pickle, proto se načítá jen omezeně (weights_only=True): vezmou se z něj čísla a nic se
nespouští. Síť je napsaná tady podle popisu autorů (SRVGGNetCompact: 34 konvolucí 3x3, PReLU, na konci
pixel shuffle 4x a přičtený zvětšený vstup), z jejich repa se nic nestahuje ani nepouští.
Potřebuje torch a coremltools (na Mac Studiu už jsou v ~/.local/venvs/beatthis).
"""
import sys
from pathlib import Path

import coremltools as ct
import numpy as np
import torch
import torch.nn as nn
import torch.nn.functional as F

CHANNELS, CONVS, SCALE = 64, 32, 4
# Velikosti vstupu, na které je model připravený (výška, šířka). Neurální čip chce pevné tvary.
SIZES = [(256, 256), (512, 512), (720, 1280)]


class Compact(nn.Module):
    def __init__(self):
        super().__init__()
        layers = [nn.Conv2d(3, CHANNELS, 3, 1, 1), nn.PReLU(CHANNELS)]
        for _ in range(CONVS):
            layers += [nn.Conv2d(CHANNELS, CHANNELS, 3, 1, 1), nn.PReLU(CHANNELS)]
        layers.append(nn.Conv2d(CHANNELS, 3 * SCALE * SCALE, 3, 1, 1))
        self.body = nn.ModuleList(layers)

    def forward(self, x):
        y = x
        for layer in self.body:
            y = layer(y)
        return F.pixel_shuffle(y, SCALE) + F.interpolate(x, scale_factor=float(SCALE), mode="nearest")


def main():
    source, out = Path(sys.argv[1]), Path(sys.argv[2])
    state = torch.load(source, map_location="cpu", weights_only=True)
    state = state.get("params_ema", state.get("params", state))
    net = Compact()
    net.load_state_dict(state, strict=True)
    net.eval()
    print("parametrů:", sum(p.numel() for p in net.parameters()))

    # other sizes can be named after the folders: 1920x1080
    sizes = [tuple(int(n) for n in a.split("x"))[::-1] for a in sys.argv[3:]] or SIZES
    for h, w in sizes:
        traced = torch.jit.trace(net, torch.rand(1, 3, h, w))
        model = ct.convert(
            traced,
            inputs=[ct.TensorType(name="input", shape=(1, 3, h, w), dtype=np.float16)],
            outputs=[ct.TensorType(name="output", dtype=np.float16)],
            compute_precision=ct.precision.FLOAT16,
            minimum_deployment_target=ct.target.iOS18,
            compute_units=ct.ComputeUnit.CPU_AND_GPU,
        )
        model.author = "Real-ESRGAN (Xintao Wang a další), převod Bombocut"
        model.license = "BSD-3-Clause"
        path = out / f"RealESRGAN_general_x4v3_{w}x{h}.mlpackage"
        model.save(str(path))

        torch.manual_seed(1)
        x = F.interpolate(torch.rand(1, 3, h // 8, w // 8), size=(h, w), mode="bicubic").clamp(0, 1)
        with torch.no_grad():
            want = net(x).numpy()
        got = model.predict({"input": x.numpy().astype(np.float16)})["output"].astype(np.float32)
        error = np.abs(got - want)
        print(f"{w}x{h}: největší rozdíl proti originálu {error.max():.4f}, průměrný {error.mean():.5f}")


if __name__ == "__main__":
    main()
