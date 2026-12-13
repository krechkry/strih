"""The Magic Mask models the app downloads: EdgeTAM in 4 Core ML parts with inputs Swift can feed directly.

  encoder        image 1024 x 1024 (RGB, 0...255)  -> feat [1,256,64,64], hr0 [1,32,256,256], hr1 [1,64,128,128]
  heads          feat, hr0, hr1, sparse [1,N,256] (N = 1...65), cond [1], multi [1]
                 -> mask [1,1,256,256] (logits), ptr [1,256], score [1,1]
  memory_encoder feat, mask [1,1,256,256], score [1,1], binarize [1] -> mem [1,512,64], mem_pos [1,512,64]
  memory_attention feat, memory [3648,1,64], memory_pos [3648,1,64], bias [1,1,1,3648] -> feat [1,256,64,64]

The prompt points become `sparse` in Swift (a few sines and cosines, constants in constants.json). The memory always
has room for 7 frames (512 tokens each) and 16 object pointers (4 tokens each); empty slots get bias -10000, so
attention ignores them exactly as if they were not there.

`MagicTracker` below is the same loop the app runs (MagicMask.swift), checked here against the original predictor.

  python app_models.py check  CLIPDIR X Y     # Python loop vs original EdgeTAM, mask overlap per frame
  python app_models.py export OUTDIR          # Core ML parts + constants.json, each part checked against PyTorch
"""
import json
import os
import sys

import numpy as np
import torch
import torch.nn.functional as F
from PIL import Image

sys.path.insert(0, os.path.dirname(__file__))
from track import SRC, CKPT  # noqa: E402

sys.path.insert(0, os.path.join(SRC, "EdgeTAM"))
from sam2.build_sam import build_sam2_video_predictor  # noqa: E402
import sam2.modeling.sam.transformer as _tr  # noqa: E402

MEM_FRAMES, MEM_TOKENS, PTRS, PTR_TOKENS = 7, 512, 16, 4
MEM_LEN = MEM_FRAMES * MEM_TOKENS + PTRS * PTR_TOKENS  # 3648
MEAN = torch.tensor([0.485, 0.456, 0.406]).view(1, 3, 1, 1)
STD = torch.tensor([0.229, 0.224, 0.225]).view(1, 3, 1, 1)


# ---------- attention bias for the padded memory ----------
class _FProxy:
    bias = None

    def __getattr__(self, n):
        return getattr(F, n)

    def scaled_dot_product_attention(self, q, k, v, *a, **kw):
        b = _FProxy.bias
        if b is not None and k.shape[-2] == b.shape[-1]:
            kw["attn_mask"] = b.to(q.dtype)
        return F.scaled_dot_product_attention(q, k, v, *a, **kw)


_tr.F = _FProxy()


def load():
    p = build_sam2_video_predictor("configs/edgetam.yaml", os.path.join(CKPT, "edgetam.pt"), device="cpu")
    p.eval()
    p.requires_grad_(False)
    return p


# ---------- the 4 parts ----------
class Encoder(torch.nn.Module):
    def __init__(s, p):
        super().__init__()
        s.p = p

    def forward(s, image):  # [1,3,1024,1024], 0...255
        x = (image / 255.0 - MEAN) / STD
        o = s.p.forward_image(x)
        f = o["backbone_fpn"]
        return f[2], f[0], f[1]


class Heads(torch.nn.Module):
    """`_forward_sam_heads` for one object, multimask chosen by a flag instead of a Python bool."""

    def __init__(s, p):
        super().__init__()
        s.p = p
        s.register_buffer("image_pe", p.sam_prompt_encoder.get_dense_pe().clone())
        s.register_buffer("dense", p.sam_prompt_encoder.no_mask_embed.weight.reshape(1, -1, 1, 1).expand(1, -1, 64, 64).clone())
        s.register_buffer("no_mem", p.no_mem_embed.reshape(1, -1, 1, 1).clone())

    def forward(s, feat, hr0, hr1, sparse, cond, multi):
        p, d = s.p, s.p.sam_mask_decoder
        feat = feat + cond.reshape(1, 1, 1, 1) * s.no_mem
        masks, iou, toks, score = d.predict_masks(image_embeddings=feat, image_pe=s.image_pe,
                                                  sparse_prompt_embeddings=sparse, dense_prompt_embeddings=s.dense,
                                                  repeat_image=False, high_res_features=[hr0, hr1])
        # several guesses (1...3): the best by predicted quality, its token for the pointer
        mi = iou[:, 1:]
        one = (mi >= mi.max(dim=-1, keepdim=True).values).float()
        one = one / one.sum(dim=-1, keepdim=True)
        m_multi = (masks[:, 1:] * one[:, :, None, None]).sum(1, keepdim=True)
        t_multi = (toks[:, 1:] * one[:, :, None]).sum(1)
        # one answer (0), unless it is unstable: then the best guess (dynamic multimask via stability)
        single = masks[:, 0:1]
        thr = d.dynamic_multimask_stability_delta
        inter = (single > thr).float().flatten(-2).sum(-1)
        union = (single > -thr).float().flatten(-2).sum(-1)
        stab = torch.where(union > 0, inter / union.clamp(min=1), torch.ones_like(inter))
        stable = (stab >= d.dynamic_multimask_stability_thresh).float().reshape(1, 1, 1, 1)
        m_single = stable * single + (1 - stable) * m_multi
        t_single = toks[:, 0]
        mm = multi.reshape(1, 1, 1, 1)
        mask = mm * m_multi + (1 - mm) * m_single
        tok = multi.reshape(1, 1) * t_multi + (1 - multi.reshape(1, 1)) * t_single
        appear = (score > 0).float()
        mask = appear.reshape(1, 1, 1, 1) * mask + (1 - appear.reshape(1, 1, 1, 1)) * -1024.0
        ptr = p.obj_ptr_proj(tok)
        ptr = appear * ptr + (1 - appear) * p.no_obj_ptr
        return mask, ptr, score


class MemEnc(torch.nn.Module):
    def __init__(s, p):
        super().__init__()
        s.p = p

    def forward(s, feat, mask, score, binarize):
        p = s.p
        hr = F.interpolate(mask, size=(1024, 1024), mode="bilinear", align_corners=False)
        b = binarize.reshape(1, 1, 1, 1)
        m = b * (hr > 0).float() + (1 - b) * torch.sigmoid(hr)
        m = m * p.sigmoid_scale_for_mem_enc + p.sigmoid_bias_for_mem_enc
        out = p.memory_encoder(feat, m, skip_mask_sigmoid=True)
        f, pos = out["vision_features"], out["vision_pos_enc"][0]
        if p.no_obj_embed_spatial is not None:
            appear = (score > 0).float()
            f = f + (1 - appear[..., None, None]) * p.no_obj_embed_spatial[..., None, None]
        return p.spatial_perceiver(f, pos)


class MemAttn(torch.nn.Module):
    def __init__(s, p, pos):
        super().__init__()
        s.p = p
        s.register_buffer("pos", pos.flatten(2).permute(2, 0, 1).clone())  # [4096,1,256]

    def forward(s, feat, memory, memory_pos, bias):
        _FProxy.bias = bias
        try:
            curr = feat.flatten(2).permute(2, 0, 1)
            out = s.p.memory_attention(curr=[curr], curr_pos=[s.pos], memory=memory, memory_pos=memory_pos,
                                       num_obj_ptr_tokens=PTRS * PTR_TOKENS, num_spatial_mem=MEM_FRAMES)
        finally:
            _FProxy.bias = None
        return out.permute(1, 2, 0).reshape(1, 256, 64, 64)


def constants(p):
    pe = p.sam_prompt_encoder
    return {
        "image_size": 1024,
        "gaussian": pe.pe_layer.positional_encoding_gaussian_matrix.tolist(),  # [2][128]
        "point_neg": pe.point_embeddings[0].weight[0].tolist(),
        "point_pos": pe.point_embeddings[1].weight[0].tolist(),
        "not_a_point": pe.not_a_point_embed.weight[0].tolist(),
        "maskmem_tpos": p.maskmem_tpos_enc.reshape(MEM_FRAMES, 64).tolist(),  # [7][64]
        "mem_frames": MEM_FRAMES, "mem_tokens": MEM_TOKENS, "ptrs": PTRS, "ptr_tokens": PTR_TOKENS,
        "max_ptrs": p.max_obj_ptrs_in_encoder, "tpos_enc_on_ptrs": bool(p.add_tpos_enc_to_obj_ptrs),
    }


def sparse(c, pts):
    """Prompt points (x, y in 1024 space, label 1 keep / 0 remove / -1 none) plus the pad point, like Swift does."""
    g = np.array(c["gaussian"], np.float32)
    rows = []
    for x, y, lab in list(pts) + [(0.0, 0.0, -1)]:
        if lab == -1:
            rows.append(np.array(c["not_a_point"], np.float32))
            continue
        v = np.array([(x + 0.5) / 1024 * 2 - 1, (y + 0.5) / 1024 * 2 - 1], np.float32) @ g * 2 * np.pi
        e = np.concatenate([np.sin(v), np.cos(v)])
        rows.append(e + np.array(c["point_pos" if lab == 1 else "point_neg"], np.float32))
    return torch.from_numpy(np.stack(rows)[None])


# ---------- the tracking loop (same as Swift) ----------
class MagicTracker:
    def __init__(s, run, c):
        s.run, s.c = run, c  # run(part, *inputs) -> outputs
        s.mems, s.ptrs = {}, {}

    def prompt(s, frame, pts):
        feat, hr0, hr1 = s.run("encoder", frame)
        multi = 1.0 if len(pts) == 1 else 0.0
        mask, ptr, score = s.run("heads", feat, hr0, hr1, sparse(s.c, pts), torch.ones(1), torch.tensor([multi]))
        s.mems[0] = s.run("memory_encoder", feat, mask, score, torch.ones(1))
        s.ptrs[0] = ptr
        return mask

    def step(s, i, frame, total):
        """Frame i (1, 2, ... counting away from the prompt frame 0)."""
        feat, hr0, hr1 = s.run("encoder", frame)
        memory = torch.zeros(MEM_LEN, 1, 64)
        mpos = torch.zeros(MEM_LEN, 1, 64)
        bias = torch.full((1, 1, 1, MEM_LEN), -10000.0)
        tp = torch.tensor(s.c["maskmem_tpos"])
        slots = [(0, 0)] + [(t_pos, i - (MEM_FRAMES - t_pos)) for t_pos in range(1, MEM_FRAMES)]
        for k, (t_pos, j) in enumerate(slots):
            if j not in s.mems or (t_pos > 0 and j == 0):
                continue
            m, mp = s.mems[j]
            a = k * MEM_TOKENS
            memory[a:a + MEM_TOKENS, 0] = m[0]
            mpos[a:a + MEM_TOKENS, 0] = mp[0] + tp[MEM_FRAMES - t_pos - 1]
            bias[..., a:a + MEM_TOKENS] = 0
        maxp = min(total, s.c["max_ptrs"])
        plist = [s.ptrs[0]] + [s.ptrs[i - d] for d in range(1, maxp) if i - d > 0 and (i - d) in s.ptrs]
        a0 = MEM_FRAMES * MEM_TOKENS
        for k, ptr in enumerate(plist):
            a = a0 + k * PTR_TOKENS
            memory[a:a + PTR_TOKENS, 0] = ptr.reshape(PTR_TOKENS, 64)
            bias[..., a:a + PTR_TOKENS] = 0
        cf = s.run("memory_attention", feat, memory, mpos, bias)
        mask, ptr, score = s.run("heads", cf, hr0, hr1, sparse(s.c, [(0, 0, -1)]), torch.zeros(1), torch.ones(1))
        s.mems[i] = s.run("memory_encoder", feat, mask, score, torch.zeros(1))
        s.ptrs[i] = ptr
        for j in [j for j in s.mems if 0 < j < i - MEM_FRAMES]:
            del s.mems[j]
        return mask


def frame_tensor(path):
    im = Image.open(path).convert("RGB").resize((1024, 1024))
    return torch.from_numpy(np.array(im, np.float32)).permute(2, 0, 1)[None]


def coreml_runner(d):
    import coremltools as ct
    names = {"encoder": ["image"], "heads": ["feat", "hr0", "hr1", "sparse", "cond", "multi"],
             "memory_encoder": ["feat", "mask", "score", "binarize"],
             "memory_attention": ["feat", "memory", "memory_pos", "bias"]}
    outs = {"encoder": ["feat", "hr0", "hr1"], "heads": ["mask", "ptr", "score"],
            "memory_encoder": ["mem", "mem_pos"], "memory_attention": ["feat_mem"]}
    units = {"encoder": ct.ComputeUnit.ALL, "memory_encoder": ct.ComputeUnit.ALL}
    ms = {k: ct.models.MLModel(os.path.join(d, f"{k}.mlpackage"), compute_units=units.get(k, ct.ComputeUnit.CPU_AND_GPU))
          for k in names}

    def run(k, *a):
        feed = {}
        for n, v in zip(names[k], a):
            feed[n] = Image.fromarray(v[0].permute(1, 2, 0).numpy().astype(np.uint8)) if n == "image" else v.numpy().astype(np.float32)
        o = ms[k].predict(feed)
        r = tuple(torch.from_numpy(np.asarray(o[n], np.float32)) for n in outs[k])
        return r[0] if len(r) == 1 else r
    return run


def check(clip, x, y, more=""):
    """more: extra points "x,y,label;x,y,label" (label 1 keep, 0 remove), like a stroke."""
    p = load()
    c = constants(p)
    files = sorted(f for f in os.listdir(clip) if f.endswith(".jpg"))
    w, h = Image.open(os.path.join(clip, files[0])).size
    parts = {"encoder": Encoder(p), "heads": Heads(p), "memory_encoder": MemEnc(p)}
    pos = p.forward_image(torch.zeros(1, 3, 1024, 1024))["vision_pos_enc"][-1]
    parts["memory_attention"] = MemAttn(p, pos)
    run = lambda k, *a: parts[k](*a)  # noqa: E731
    if os.environ.get("MM_COREML"):  # the same loop on the Core ML parts (what the phone runs)
        run = coreml_runner(os.environ["MM_COREML"])
    mine = []
    with torch.no_grad():
        t = MagicTracker(run, c)
        pts = [(x, y, 1)] + [tuple(float(v) for v in q.split(",")) for q in more.split(";") if q]
        mine.append(t.prompt(frame_tensor(os.path.join(clip, files[0])), [(a / w * 1024, b / h * 1024, int(l)) for a, b, l in pts]))
        for i in range(1, len(files)):
            mine.append(t.step(i, frame_tensor(os.path.join(clip, files[i])), len(files)))
    # the original
    ref = {}
    with torch.inference_mode():
        st = p.init_state(video_path=clip)
        p.add_new_points_or_box(st, frame_idx=0, obj_id=1, points=np.array([q[:2] for q in pts], np.float32),
                                labels=np.array([int(q[2]) for q in pts], np.int32))
        for idx, _, _ in p.propagate_in_video(st):
            ref[idx] = st["output_dict_per_obj"][0]["non_cond_frame_outputs"].get(idx) or \
                st["output_dict_per_obj"][0]["cond_frame_outputs"][idx]
    js = []
    for i, m in enumerate(mine):
        a = (m[0, 0] > 0).numpy()
        b = (ref[i]["pred_masks"][0, 0] > 0).numpy()
        u = (a | b).sum()
        js.append(1.0 if u == 0 else (a & b).sum() / u)
    print("frames", len(js), "mean overlap", round(float(np.mean(js)) * 100, 2), "min", round(float(np.min(js)) * 100, 2))


def export(out):
    import coremltools as ct
    sys.argv = sys.argv[:1]
    from export_coreml import realify  # also fixes coremltools' int cast
    p = load()
    c = constants(p)
    pos = p.forward_image(torch.zeros(1, 3, 1024, 1024))["vision_pos_enc"][-1]
    realify(p, "sam2")
    os.makedirs(out, exist_ok=True)
    json.dump(c, open(os.path.join(out, "constants.json"), "w"))
    feat = torch.randn(1, 256, 64, 64)
    hr0, hr1 = torch.randn(1, 32, 256, 256), torch.randn(1, 64, 128, 128)
    img = torch.from_numpy(np.array(Image.open(os.environ["MM_TEST_FRAME"]).convert("RGB").resize((1024, 1024)),
                                    np.float32)).permute(2, 0, 1)[None]
    with torch.no_grad():
        feat, hr0, hr1 = Encoder(p)(img)
    sp = sparse(c, [(400, 500, 1), (420, 520, 1), (100, 100, 0)])
    mem = torch.randn(MEM_LEN, 1, 64)
    bias = torch.zeros(1, 1, 1, MEM_LEN)
    bias[..., 1024:2048] = -10000
    jobs = {
        "encoder": (Encoder(p), [img], [ct.ImageType(name="image", shape=(1, 3, 1024, 1024), color_layout=ct.colorlayout.RGB)],
                    ["feat", "hr0", "hr1"]),
        "heads": (Heads(p), [feat, hr0, hr1, sp, torch.ones(1), torch.zeros(1)],
                  [ct.TensorType(name="feat", shape=feat.shape), ct.TensorType(name="hr0", shape=hr0.shape),
                   ct.TensorType(name="hr1", shape=hr1.shape),
                   ct.TensorType(name="sparse", shape=(1, ct.RangeDim(1, 65, default=4), 256)),
                   ct.TensorType(name="cond", shape=(1,)), ct.TensorType(name="multi", shape=(1,))],
                  ["mask", "ptr", "score"]),
        "memory_encoder": (MemEnc(p), [feat, torch.randn(1, 1, 256, 256) * 5, torch.ones(1, 1), torch.zeros(1)],
                           [ct.TensorType(name="feat", shape=feat.shape), ct.TensorType(name="mask", shape=(1, 1, 256, 256)),
                            ct.TensorType(name="score", shape=(1, 1)), ct.TensorType(name="binarize", shape=(1,))],
                           ["mem", "mem_pos"]),
        "memory_attention": (MemAttn(p, pos), [feat, mem, torch.randn(MEM_LEN, 1, 64), bias],
                             [ct.TensorType(name="feat", shape=feat.shape), ct.TensorType(name="memory", shape=mem.shape),
                              ct.TensorType(name="memory_pos", shape=mem.shape), ct.TensorType(name="bias", shape=bias.shape)],
                             ["feat_mem"]),
    }
    report = {}
    for name, (mod, ex, inputs, outs) in jobs.items():
        mod.eval()
        with torch.no_grad():
            ref = mod(*ex)
            tr = torch.jit.trace(mod, tuple(ex), check_trace=False, strict=False)
        mlm = ct.convert(tr, inputs=inputs, outputs=[ct.TensorType(name=o) for o in outs],
                         minimum_deployment_target=ct.target.iOS18, compute_precision=ct.precision.FLOAT16,
                         convert_to="mlprogram")
        mlm.short_description = f"BOMBOCUT Magic Mask: EdgeTAM {name} (Meta, Apache 2.0, converted to Core ML)"
        path = os.path.join(out, f"{name}.mlpackage")
        mlm.save(path)
        feed = {}
        for spec, e in zip(inputs, ex):
            if isinstance(spec, ct.ImageType):
                feed[spec.name] = Image.fromarray(e[0].permute(1, 2, 0).numpy().astype(np.uint8))
            else:
                feed[spec.name] = e.numpy().astype(np.float32)
        got = mlm.predict(feed)
        report[name] = [round(float(np.corrcoef(np.asarray(got[o]).ravel(), r.numpy().ravel())[0, 1]), 5)
                        if r.numel() > 1 else [float(np.asarray(got[o]).ravel()[0]), float(r.ravel()[0])]
                        for o, r in zip(outs, ref)]
        print(name, report[name], flush=True)
    json.dump(report, open(os.path.join(out, "check.json"), "w"))


if __name__ == "__main__":
    if sys.argv[1] == "check":
        check(sys.argv[2], float(sys.argv[3]), float(sys.argv[4]), sys.argv[5] if len(sys.argv) > 5 else "")
    else:
        export(sys.argv[2])
