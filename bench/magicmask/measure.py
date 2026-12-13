"""Speed, memory and size of the Core ML parts made by export_coreml.py.

  python measure.py speed  MODELDIR [MODELDIR ...]   -> ms per call for each part and compute unit
  python measure.py memory MODELDIR UNIT              -> peak memory of one model run (one process each)
  python measure.py compress MODELDIR                 -> 8-bit / 6-bit / 4-bit weight variants (size, speed, accuracy)

One tracked frame = image_encoder + memory_attention + mask_decoder + memory_encoder (+ perceiver for EdgeTAM).
The first frame (the tap) skips memory_attention. Times are medians of 20 calls after 3 warm-up calls.
"""
import glob
import json
import os
import resource
import subprocess
import sys
import time

import numpy as np
import coremltools as ct

UNITS = {"ANE": ct.ComputeUnit.CPU_AND_NE, "GPU": ct.ComputeUnit.CPU_AND_GPU,
         "ALL": ct.ComputeUnit.ALL, "CPU": ct.ComputeUnit.CPU_ONLY}
if os.environ.get("MM_UNITS"):  # e.g. GPU,CPU (SAM 2.1 Hiera: the Neural Engine compiler did not finish in 20+ min)
    UNITS = {u: UNITS[u] for u in os.environ["MM_UNITS"].split(",")}
PARTS = ["image_encoder", "memory_attention", "mask_decoder", "memory_encoder", "perceiver"]


def dir_size(p):
    return sum(os.path.getsize(f) for f in glob.glob(os.path.join(p, "**"), recursive=True) if os.path.isfile(f))


def time_part(path, feed, unit, n=20):
    m = ct.models.MLModel(path, compute_units=UNITS[unit])
    for _ in range(3):
        m.predict(feed)
    ts = []
    for _ in range(n):
        t = time.perf_counter()
        m.predict(feed)
        ts.append((time.perf_counter() - t) * 1000)
    return round(float(np.median(ts)), 1)


def feed_of(d, part):
    z = np.load(os.path.join(d, f"{part}_inputs.npz"))
    return {k: z[k] for k in z.files}


def speed(dirs):
    res = {}
    for d in dirs:
        name = os.path.basename(d.rstrip("/"))
        r = {"size_mb": {}, "ms": {}}
        for part in PARTS:
            p = os.path.join(d, f"{part}.mlpackage")
            if not os.path.exists(p):
                continue
            r["size_mb"][part] = round(dir_size(p) / 1e6, 1)
            feed = feed_of(d, part)
            r["ms"][part] = {u: time_part(p, feed, u) for u in UNITS}
            print(name, part, r["size_mb"][part], "MB", r["ms"][part], flush=True)
        r["size_mb"]["total"] = round(sum(r["size_mb"].values()), 1)
        best = {}
        for u in UNITS:
            best[u] = round(sum(r["ms"][p][u] for p in r["ms"]), 1)
        r["ms_per_frame"] = best
        res[name] = r
        print(name, "per tracked frame", best, flush=True)
    return res


def memory(d, unit):
    base = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss
    models = []
    for part in PARTS:
        p = os.path.join(d, f"{part}.mlpackage")
        if os.path.exists(p):
            models.append((ct.models.MLModel(p, compute_units=UNITS[unit]), feed_of(d, part)))
    for _ in range(5):
        for m, f in models:
            m.predict(f)
    peak = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss  # bytes on macOS
    print(json.dumps({"model": os.path.basename(d.rstrip('/')), "unit": unit,
                      "peak_mb": round(peak / 1e6), "added_mb": round((peak - base) / 1e6)}))


def compress(d):
    from coremltools.optimize.coreml import (OpLinearQuantizerConfig, OpPalettizerConfig,
                                             OptimizationConfig, linear_quantize_weights, palettize_weights)
    out = {}
    variants = {
        "int8": lambda m: linear_quantize_weights(m, OptimizationConfig(OpLinearQuantizerConfig(mode="linear_symmetric"))),
        "pal6": lambda m: palettize_weights(m, OptimizationConfig(OpPalettizerConfig(nbits=6, mode="kmeans"))),
        "pal4": lambda m: palettize_weights(m, OptimizationConfig(OpPalettizerConfig(nbits=4, mode="kmeans", granularity="per_grouped_channel", group_size=16))),
    }
    for v, fn in variants.items():
        vd = d.rstrip("/") + f"_{v}"
        os.makedirs(vd, exist_ok=True)
        info = {"size_mb": {}, "corr": {}}
        for part in PARTS:
            p = os.path.join(d, f"{part}.mlpackage")
            if not os.path.exists(p):
                continue
            m = ct.models.MLModel(p, compute_units=ct.ComputeUnit.CPU_ONLY)
            q = fn(m)
            qp = os.path.join(vd, f"{part}.mlpackage")
            q.save(qp)
            os.system(f'cp "{d}/{part}_inputs.npz" "{vd}/"')
            feed = feed_of(d, part)
            a, b = m.predict(feed), ct.models.MLModel(qp, compute_units=ct.ComputeUnit.CPU_ONLY).predict(feed)
            cs = []
            for k in a:
                x, y = np.asarray(a[k]).ravel().astype(np.float64), np.asarray(b[k]).ravel().astype(np.float64)
                if x.std() > 0:
                    cs.append(round(float(np.corrcoef(x, y)[0, 1]), 4))
            info["size_mb"][part] = round(dir_size(qp) / 1e6, 1)
            info["corr"][part] = min(cs) if cs else None
        info["size_mb"]["total"] = round(sum(info["size_mb"].values()), 1)
        out[v] = info
        print(os.path.basename(d), v, info, flush=True)
    return out


if __name__ == "__main__":
    cmd = sys.argv[1]
    if cmd == "speed":
        r = speed(sys.argv[2:])
        print("JSON", json.dumps(r))
    elif cmd == "memory":
        memory(sys.argv[2], sys.argv[3])
    elif cmd == "compress":
        print("JSON", json.dumps(compress(sys.argv[2])))
