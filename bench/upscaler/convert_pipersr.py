"""PiperSR-2x pro celý snímek, z vah obrázkové verze.

Použití: python -I convert_pipersr.py SLOZKA_PIPERSR SLOZKA_VYSTUPU

Autor dává dva druhy souborů. Obrázkové (PiperSR_2x a PiperSR_2x_256) mají stejné váhy a odpovídají zveřejněným
číslům, ale berou jen dlaždice 128 a 256 bodů v 8 bitech. Soubor PiperSR_2x_video_720p je úplně jiná síť:
váhy s obrázkovou vůbec nesouvisí, posouvá barvy a je o 2 až 5 dB horší. Proto se tady dobré váhy vyndají
z obrázkové verze a složí se z nich stejná síť pro větší snímky, s čísly v poloviční přesnosti místo 8 bitů.
Potřebuje torch a coremltools (na Mac Studiu už jsou v ~/.local/venvs/beatthis).
"""
import sys
from pathlib import Path

import coremltools as ct
import numpy as np
import torch
import torch.nn as nn
import torch.nn.functional as F
from coremltools.converters.mil.frontend.milproto import load as milproto

SIZES = [(256, 256), (360, 640), (720, 1280)]   # výška, šířka


class Piper(nn.Module):
    def __init__(self, weights):
        super().__init__()
        self.convs = nn.ModuleList()
        for w, b in weights:
            layer = nn.Conv2d(w.shape[1], w.shape[0], 3, 1, 1)
            layer.weight.data = torch.tensor(w)
            layer.bias.data = torch.tensor(b)
            self.convs.append(layer)

    def forward(self, x):
        head = self.convs[0](x)
        y = head
        for i in range(1, 13, 2):
            y = y + self.convs[i + 1](F.silu(self.convs[i](y)))
        return F.pixel_shuffle(self.convs[13](y + head), 2).clamp(0, 1)


def weights_of(package):
    model = ct.models.MLModel(str(package), skip_model_load=True)
    program = milproto.load(model.get_spec(), model.get_spec().specificationVersion, model.weights_dir)
    layers = [op for op in program.functions["main"].operations if op.op_type == "conv"]
    assert len(layers) == 14
    return [(op.weight.val.astype(np.float32), op.bias.val.astype(np.float32)) for op in layers]


def main():
    source, out = Path(sys.argv[1]), Path(sys.argv[2])
    out.mkdir(parents=True, exist_ok=True)
    net = Piper(weights_of(source / "PiperSR_2x_256.mlpackage")).eval()
    print("parametrů:", sum(p.numel() for p in net.parameters()))
    # other sizes can be named after the folders: 1920x1080
    sizes = [tuple(int(n) for n in a.split("x"))[::-1] for a in sys.argv[3:]] or SIZES
    for h, w in sizes:
        model = ct.convert(
            torch.jit.trace(net, torch.rand(1, 3, h, w)),
            inputs=[ct.TensorType(name="input", shape=(1, 3, h, w), dtype=np.float16)],
            outputs=[ct.TensorType(name="output", dtype=np.float16)],
            compute_precision=ct.precision.FLOAT16,
            minimum_deployment_target=ct.target.iOS18,
            compute_units=ct.ComputeUnit.CPU_AND_GPU,
        )
        model.author = "PiperSR (Ben Racicot, modelpiper.com), složení pro celý snímek Bombocut"
        model.license = "CC BY 4.0"
        model.save(str(out / f"PiperSR_2x_frame_{w}x{h}.mlpackage"))
        torch.manual_seed(1)
        x = F.interpolate(torch.rand(1, 3, h // 8, w // 8), size=(h, w), mode="bicubic").clamp(0, 1)
        with torch.no_grad():
            want = net(x).numpy()
        got = model.predict({"input": x.numpy().astype(np.float16)})["output"].astype(np.float32)
        print(f"{w}x{h}: průměrný rozdíl proti přesnému výpočtu {np.abs(got - want).mean():.5f}, největší {np.abs(got - want).max():.4f}")


if __name__ == "__main__":
    main()
