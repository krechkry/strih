#!/usr/bin/env python3
"""Rewrites Google's BlazeFace (short range, Apache 2.0) from TensorFlow Lite to ONNX, so the ONNX Runtime the app already has
can run it. Only the file format changes: the same layers, the same weights (they stay in half floats).

  python3 -m venv venv && venv/bin/pip install numpy==2.0.2 onnx==1.19.1 tflite==2.18.0
  curl -LO https://huggingface.co/litert-community/MediaPipe-FaceDetector-BlazeFace-Short-Range/resolve/1ab2d0325e858c9aa0bbf89e85a759ec7e394f25/blaze_face_short_range.tflite
  venv/bin/python android/tools/blazeface.py blaze_face_short_range.tflite android/app/src/main/assets/faces/blazeface_short.onnx

Input "image": 1 x 3 x 128 x 128, RGB from -1 to 1. Outputs: "boxes" 1 x 896 x 16 (middle, size and six points, in pixels from
the anchor), "scores" 1 x 896 x 1 (before the sigmoid).
"""
import hashlib
import sys

import numpy as np
import onnx
from onnx import TensorProto, helper, numpy_helper
from tflite import (ActivationFunctionType as A, AddOptions, BuiltinOperator as B, ConcatenationOptions, Conv2DOptions,
                    DepthwiseConv2DOptions, Model, Padding as P, Pool2DOptions)

SOURCE = "b4578f35940bf5a1a655214a1cce5cab13eba73c1297cd78e1a04c2380b0152f"

src, out = sys.argv[1:3]
data = open(src, "rb").read()
assert hashlib.sha256(data).hexdigest() == SOURCE, "not the BlazeFace file this was written for"
model = Model.GetRootAs(data, 0)
g = model.Subgraphs(0)

nodes, inits = [], []
half = {}       # tensor -> its half float weights (NHWC order, as stored)


def options(cls, op):
    o = cls()
    t = op.BuiltinOptions()
    o.Init(t.Bytes, t.Pos)
    return o


def stored(i):
    t = g.Tensors(i)
    b = model.Buffers(t.Buffer()).DataAsNumpy()
    kind = {0: np.float32, 1: np.float16, 2: np.int32}[t.Type()]
    return np.frombuffer(b.tobytes(), kind).reshape(t.ShapeAsNumpy())


def weight(i, order=None):
    """A weight as a half float in the file, a float while it runs."""
    w = half[i]
    w = np.ascontiguousarray(w.transpose(order) if order else w)
    name = f"w{i}"
    inits.append(numpy_helper.from_array(w, name + "h"))
    nodes.append(helper.make_node("Cast", [name + "h"], [name], to=TensorProto.FLOAT))
    return name


def shape(i):
    return [int(x) for x in g.Tensors(i).ShapeAsNumpy()]


def same(size, kernel, stride):
    total = max((-(-size // stride) - 1) * stride + kernel - size, 0)
    return total // 2, total - total // 2


def pads(padding, x, k, s):
    if padding != P.SAME:
        return [0, 0, 0, 0]
    (t, b), (l, r) = same(shape(x)[1], k[0], s[0]), same(shape(x)[2], k[1], s[1])
    return [t, l, b, r]


def add(kind, inputs, i, activation=A.NONE, **kw):
    assert activation in (A.NONE, A.RELU)
    name = f"t{i}" + ("a" if activation == A.RELU else "")
    nodes.append(helper.make_node(kind, inputs, [name], **kw))
    if activation == A.RELU:
        nodes.append(helper.make_node("Relu", [name], [f"t{i}"]))


for n in range(g.OperatorsLength()):
    op = g.Operators(n)
    code = model.OperatorCodes(op.OpcodeIndex())
    code = max(code.BuiltinCode(), code.DeprecatedBuiltinCode())
    x, o = op.Inputs(0), op.Outputs(0)
    if code == B.DEQUANTIZE:
        half[o] = stored(x)
    elif code in (B.CONV_2D, B.DEPTHWISE_CONV_2D):
        deep = code == B.DEPTHWISE_CONV_2D
        c = options(DepthwiseConv2DOptions if deep else Conv2DOptions, op)
        assert c.DilationHFactor() == 1 and c.DilationWFactor() == 1
        w = shape(op.Inputs(1))
        k, s = w[1:3], [c.StrideH(), c.StrideW()]
        if deep:
            assert c.DepthMultiplier() == 1 and w[0] == 1
        # depthwise 1HWC -> C1HW, normal OHWI -> OIHW
        add("Conv", [f"t{x}", weight(op.Inputs(1), (3, 0, 1, 2) if deep else (0, 3, 1, 2)), weight(op.Inputs(2))], o, c.FusedActivationFunction(),
            kernel_shape=k, strides=s, pads=pads(c.Padding(), x, k, s), group=w[3] if deep else 1)
    elif code == B.ADD:
        add("Add", [f"t{x}", f"t{op.Inputs(1)}"], o, options(AddOptions, op).FusedActivationFunction())
    elif code == B.RELU:
        add("Relu", [f"t{x}"], o)
    elif code == B.MAX_POOL_2D:
        c = options(Pool2DOptions, op)
        k, s = [c.FilterHeight(), c.FilterWidth()], [c.StrideH(), c.StrideW()]
        add("MaxPool", [f"t{x}"], o, c.FusedActivationFunction(), kernel_shape=k, strides=s, pads=pads(c.Padding(), x, k, s))
    elif code == B.PAD:
        p = stored(op.Inputs(1))[[0, 3, 1, 2]]       # NHWC -> NCHW
        inits.append(numpy_helper.from_array(p.T.astype(np.int64).reshape(-1), f"p{o}"))
        add("Pad", [f"t{x}", f"p{o}"], o)
    elif code == B.RESHAPE:
        # the numbers of one place lie next to each other only with the channels last
        nodes.append(helper.make_node("Transpose", [f"t{x}"], [f"t{x}n{o}"], perm=[0, 2, 3, 1]))
        inits.append(numpy_helper.from_array(np.array(shape(o), np.int64), f"s{o}"))
        add("Reshape", [f"t{x}n{o}", f"s{o}"], o)
    elif code == B.CONCATENATION:
        c = options(ConcatenationOptions, op)
        assert c.Axis() == 1
        add("Concat", [f"t{op.Inputs(k)}" for k in range(op.InputsLength())], o, c.FusedActivationFunction(), axis=1)
    else:
        raise SystemExit(f"a layer this can't rewrite: {code}")

names = {f"t{g.Inputs(0)}": "image"}
for k in range(g.OutputsLength()):
    names[f"t{g.Outputs(k)}"] = "boxes" if shape(g.Outputs(k))[2] == 16 else "scores"
for n in nodes:
    for part in (n.input, n.output):
        for k, v in enumerate(part):
            part[k] = names.get(v, v)
graph = helper.make_graph(nodes, "blazeface_short", [helper.make_tensor_value_info("image", TensorProto.FLOAT, [1, 3, 128, 128])],
                          [helper.make_tensor_value_info("boxes", TensorProto.FLOAT, [1, 896, 16]),
                           helper.make_tensor_value_info("scores", TensorProto.FLOAT, [1, 896, 1])], inits)
m = helper.make_model(graph, opset_imports=[helper.make_opsetid("", 13)], producer_name="bombocut android/tools/blazeface.py")
m.ir_version = 8
m.doc_string = ("BlazeFace (short range) by Google, MediaPipe, Apache License 2.0. Changed for Bombocut: rewritten from TensorFlow "
                "Lite to ONNX, same layers and weights. " + SOURCE)
onnx.checker.check_model(m, full_check=True)
b = m.SerializeToString(deterministic=True)
open(out, "wb").write(b)
print(out, len(b), hashlib.sha256(b).hexdigest())
