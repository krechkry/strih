"""Convert the parts of a video tracking model (SAM 2 family) to Core ML.

Parts, the same for every candidate:
  image_encoder    frame -> features (the heavy part, runs once per frame)
  mask_decoder     features (+ tap) -> mask
  memory_encoder   features + mask -> memory of this frame
  perceiver        EdgeTAM only: squeezes the memory of a frame into few tokens
  memory_attention features of this frame + memory of earlier frames -> features that know the object

How: run the real PyTorch tracker on 30 frames, catch the inputs each part gets on the last frame
(steady state: memory bank full), trace each part with exactly those shapes and convert it.
Each Core ML part is checked against PyTorch on the same inputs (correlation of outputs).
RoPE in the memory attention uses complex numbers, which Core ML does not have: a small stand-in
does the same math with real numbers (cos / sin).

  python export_coreml.py MODEL CLIPDIR OUTDIR
"""
import json
import os
import sys

import numpy as np
import torch
from torch.utils import _pytree as pytree

import coremltools as ct
from coremltools.converters.mil.frontend.torch import ops as _ops

# coremltools 9 bug: int(x) on a folded 1-element array fails. Take the single value.
_orig_cast = _ops._cast


def _cast_fixed(context, node, dtype, dtype_name):
    x = _ops._get_inputs(context, node, expected=1)[0]
    if x.can_be_folded_to_const() and np.size(x.val) == 1 and not isinstance(x.val, dtype):
        context.add(_ops.mb.const(val=dtype(np.asarray(x.val).reshape(-1)[0]), name=node.name), node.name)
        return
    _orig_cast(context, node, dtype, dtype_name)


_ops._cast = _cast_fixed

sys.path.insert(0, os.path.dirname(__file__))
from track import MODELS, SRC, CKPT  # noqa: E402


# ---------- complex numbers with real tensors (for RoPE) ----------
class CP:
    def __init__(self, re, im):
        self.re, self.im = re, im

    shape = property(lambda s: s.re.shape)
    ndim = property(lambda s: s.re.ndim)
    device = property(lambda s: s.re.device)
    is_cuda = False

    def _m(self, f, *a, **k):
        return CP(getattr(self.re, f)(*a, **k), getattr(self.im, f)(*a, **k))

    def view(self, *a): return self._m("view", *a)
    def reshape(self, *a): return self._m("reshape", *a)
    def unsqueeze(self, *a): return self._m("unsqueeze", *a)
    def expand(self, *a): return self._m("expand", *a)
    def flatten(self, *a): return self._m("flatten", *a)
    def repeat(self, *a): return self._m("repeat", *a)
    def to(self, *a, **k): return self._m("to", *a, **k)
    def size(self, *a): return self.re.size(*a)
    def __getitem__(self, i): return CP(self.re[i], self.im[i])

    def __mul__(self, o):
        return CP(self.re * o.re - self.im * o.im, self.re * o.im + self.im * o.re)


class TorchProxy:
    def __getattr__(self, n):
        return getattr(torch, n)

    def view_as_complex(self, x): return CP(x[..., 0], x[..., 1])
    def view_as_real(self, c): return torch.stack([c.re, c.im], -1)
    def polar(self, a, ang): return CP(a * torch.cos(ang), a * torch.sin(ang))

    def cat(self, ts, dim=0):
        if isinstance(ts[0], CP):
            return CP(torch.cat([t.re for t in ts], dim), torch.cat([t.im for t in ts], dim))
        return torch.cat(ts, dim)


def realify(model, pkg):
    """Swap complex RoPE math for the real-valued stand-in."""
    import importlib
    for mod in ("modeling.position_encoding", "modeling.sam.transformer"):
        importlib.import_module(f"{pkg}.{mod}").torch = TorchProxy()
    for m in model.modules():
        for a in ("freqs_cis", "freqs_cis_q", "freqs_cis_k"):
            t = getattr(m, a, None)
            if isinstance(t, torch.Tensor) and t.is_complex():
                setattr(m, a, CP(t.real.float().contiguous(), t.imag.float().contiguous()))


# ---------- catching inputs ----------
def clone(x):
    return pytree.tree_map(lambda t: t.detach().clone() if isinstance(t, torch.Tensor) else t, x)


class Wrap(torch.nn.Module):
    """Calls `fn` with the caught args / kwargs, tensors taken from the positional inputs."""

    def __init__(self, fn, args, kwargs, keep=None):
        super().__init__()
        self.fn = fn
        leaves, self.spec = pytree.tree_flatten((args, kwargs))
        self.slots = [i for i, v in enumerate(leaves) if isinstance(v, torch.Tensor)]
        self.const = leaves
        self.example = [leaves[i] for i in self.slots]
        self.keep = keep

    def forward(self, *xs):
        leaves = list(self.const)
        for i, x in zip(self.slots, xs):
            leaves[i] = x
        args, kwargs = pytree.tree_unflatten(leaves, self.spec)
        out = self.fn(*args, **kwargs)
        if self.keep:
            out = self.keep(out)
        outs = [o for o in pytree.tree_leaves(out) if isinstance(o, torch.Tensor)]
        return tuple(outs)


def main():
    name, clip, out = sys.argv[1], sys.argv[2], sys.argv[3]
    repo, kind, cfg, ck = MODELS[name]
    sys.path.insert(0, os.path.join(SRC, repo))
    pkg = "sam2" if kind == "sam2" else "efficient_track_anything"
    if kind == "sam2":
        from sam2.build_sam import build_sam2_video_predictor as build
    else:
        from efficient_track_anything.build_efficienttam import build_efficienttam_video_predictor as build
    pred = build(cfg, os.path.join(CKPT, ck), device="cpu")
    pred.eval()

    caught = {}
    parts = {"mask_decoder": "sam_mask_decoder", "memory_encoder": "memory_encoder",
             "memory_attention": "memory_attention", "perceiver": "spatial_perceiver"}
    for part, attr in parts.items():
        mod = getattr(pred, attr, None)
        if mod is None:
            continue

        def hook(m, args, kwargs, part=part):
            caught[part] = (clone(args), clone(kwargs))
        mod.register_forward_pre_hook(hook, with_kwargs=True)

    with torch.inference_mode():
        st = pred.init_state(video_path=clip)
        h, w = st["video_height"], st["video_width"]
        pred.add_new_points_or_box(st, frame_idx=0, obj_id=1, points=np.array([[w * 0.42, h * 0.57]], np.float32),
                                   labels=np.array([1], np.int32))
        for _ in pred.propagate_in_video(st):
            pass
    res = pred.image_size
    print(name, "image size", res, "caught", list(caught))

    realify(pred, pkg)
    # Hiera (SAM 2.1): position embedding is resized with bicubic, which Core ML lacks. It is a constant: work it out now.
    for m in pred.modules():
        if hasattr(m, "_get_pos_embed") and hasattr(m, "pos_embed"):
            with torch.no_grad():
                cache = {}
                orig = m._get_pos_embed

                def fixed(hw, orig=orig, cache=cache):
                    key = tuple(int(v) for v in hw)
                    if key not in cache:
                        cache[key] = orig(key).detach().clone()
                    return cache[key]
                fixed((res // 4, res // 4))
                m._get_pos_embed = fixed
    pred.requires_grad_(False)
    img = torch.randn(1, 3, res, res)

    def enc_keep(o):
        return list(o["backbone_fpn"]) + [o["vision_pos_enc"][-1]]

    todo = {"image_encoder": Wrap(pred.forward_image, (img,), {}, keep=enc_keep)}
    for part in parts:
        if part in caught:
            a, k = caught[part]
            todo[part] = Wrap(getattr(pred, parts[part]), a, k)

    os.makedirs(out, exist_ok=True)
    info = {"model": name, "image_size": res, "parts": {}}
    for part, wrap in todo.items():
        wrap.eval()
        ex = [torch.from_numpy(e.numpy().copy()) for e in wrap.example]
        ex = [e.float() if e.is_floating_point() else e for e in ex]
        with torch.no_grad():
            ref = wrap(*ex)
            traced = torch.jit.trace(wrap, tuple(ex), check_trace=False, strict=False)
        mlm = ct.convert(traced,
                         inputs=[ct.TensorType(name=f"in{i}", shape=e.shape,
                                               dtype=np.float32 if e.is_floating_point() else np.int32)
                                 for i, e in enumerate(ex)],
                         outputs=[ct.TensorType(name=f"out{i}") for i in range(len(ref))],
                         minimum_deployment_target=ct.target.iOS18,
                         compute_precision=ct.precision.FLOAT16, convert_to="mlprogram")
        path = os.path.join(out, f"{part}.mlpackage")
        mlm.save(path)
        # check against PyTorch
        feed = {f"in{i}": e.numpy().astype(np.float32 if e.is_floating_point() else np.int32) for i, e in enumerate(ex)}
        got = mlm.predict(feed)
        corr = []
        for i, r in enumerate(ref):
            g = np.asarray(got[f"out{i}"]).reshape(-1).astype(np.float64)
            rr = r.numpy().reshape(-1).astype(np.float64)
            corr.append(round(float(np.corrcoef(g, rr)[0, 1]), 5) if rr.std() > 0 else None)
        np.savez(os.path.join(out, f"{part}_inputs.npz"), **feed)
        info["parts"][part] = {"inputs": [list(e.shape) for e in ex],
                               "outputs": [list(r.shape) for r in ref], "corr_vs_torch": corr}
        print(part, info["parts"][part])
    json.dump(info, open(os.path.join(out, "export.json"), "w"), indent=1)


if __name__ == "__main__":
    main()
