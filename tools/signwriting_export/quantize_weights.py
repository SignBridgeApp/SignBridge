"""Weight-only int8: store MatMul / embedding weights as int8 + per-channel scale, dequantise to float in the graph.

Activations stay float, which avoids the accuracy loss of dynamic activation quantisation.

Usage: uv run quantize_weights.py [--src onnx] [--dst onnx_w8] [--keep output_layer factor_output_layers embedding_target]
"""
import argparse
from pathlib import Path

import numpy as np
import onnx
from onnx import TensorProto, helper, numpy_helper

ap = argparse.ArgumentParser()
ap.add_argument("--src", type=Path, default=Path("onnx"))
ap.add_argument("--dst", type=Path, default=Path("onnx_w8"))
ap.add_argument("--keep", nargs="*", default=["output_layer", "factor_output_layers", "embedding_target"])
args = ap.parse_args()
args.dst.mkdir(exist_ok=True)


def quantise(model: onnx.ModelProto, keep: list[str]) -> int:
    inits = {i.name: i for i in model.graph.initializer}
    new_nodes, count = [], 0
    for node in model.graph.node:
        if any(k in node.name for k in keep) or node.op_type not in ("MatMul", "Gather"):
            new_nodes.append(node)
            continue
        wi = 1 if node.op_type == "MatMul" else 0
        name = node.input[wi]
        if name not in inits or inits[name].data_type != TensorProto.FLOAT or len(inits[name].dims) != 2:
            new_nodes.append(node)
            continue
        w = numpy_helper.to_array(inits[name])
        axis = 1 if node.op_type == "MatMul" else 0  # per output column / per embedding row
        reduce_axis = 0 if axis == 1 else 1
        scale = np.maximum(np.abs(w).max(axis=reduce_axis, keepdims=True), 1e-8) / 127.0
        q = np.clip(np.round(w / scale), -127, 127).astype(np.int8)
        base = name.replace("/", "_").replace(":", "_")
        model.graph.initializer.extend([
            numpy_helper.from_array(q, f"{base}_q"),
            numpy_helper.from_array(scale.reshape(-1).astype(np.float32), f"{base}_scale"),
            numpy_helper.from_array(np.zeros(scale.size, np.int8), f"{base}_zp"),
        ])
        new_nodes.append(helper.make_node("DequantizeLinear", [f"{base}_q", f"{base}_scale", f"{base}_zp"],
                                          [f"{base}_dq"], name=f"{base}_dequant", axis=axis))
        node.input[wi] = f"{base}_dq"
        new_nodes.append(node)
        count += 1
    del model.graph.node[:]
    model.graph.node.extend(new_nodes)
    used = {i for n in model.graph.node for i in n.input}
    kept = [i for i in model.graph.initializer if i.name in used]
    del model.graph.initializer[:]
    model.graph.initializer.extend(kept)
    return count


for name, keep in (("encoder", []), ("decoder", args.keep)):
    m = onnx.load(str(args.src / f"{name}.onnx"))
    n = quantise(m, keep)
    out = args.dst / f"{name}.onnx"
    onnx.save(m, str(out))
    print(name, round(out.stat().st_size / 1e6, 1), "MB,", n, "tensors int8")
