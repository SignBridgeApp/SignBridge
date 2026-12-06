"""Dynamic int8 quantisation of the exported graphs (weights int8, MatMul/Gemm/Gather).

Nodes whose name contains one of --keep stay fp32. The decoder's output heads and target embeddings are tiny
(under 5 MB) but quantising them visibly changes the search, so they are kept by default.

Usage: uv run quantize.py [--src onnx] [--dst onnx_int8] [--keep output_layer factor_output_layers embedding_target]
"""
import argparse
from pathlib import Path

import onnx
from onnxruntime.quantization import QuantType, quantize_dynamic
from onnxruntime.quantization.shape_inference import quant_pre_process



def strip_unused_domains(path: Path) -> None:
    """The quantiser stamps many opset domains (ai.onnx.ml 5, ...) that older ONNX Runtimes (the Flutter plugin
    ships 1.15) refuse to load, even though no node uses them."""
    model = onnx.load(str(path))
    used = {n.domain or "ai.onnx" for n in model.graph.node}
    keep = [o for o in model.opset_import if (o.domain or "ai.onnx") in used]
    del model.opset_import[:]
    model.opset_import.extend(keep)
    onnx.save(model, str(path))


ap = argparse.ArgumentParser()
ap.add_argument("--src", type=Path, default=Path("onnx"))
ap.add_argument("--dst", type=Path, default=Path("onnx_int8"))
ap.add_argument("--keep", nargs="*", default=["output_layer", "factor_output_layers", "embedding_target"])
ap.add_argument("--keep-encoder", nargs="*", default=[])
args = ap.parse_args()
args.dst.mkdir(exist_ok=True)
for name, keep in (("encoder", args.keep_encoder), ("decoder", args.keep)):
    pre = args.dst / f"{name}.pre.onnx"
    quant_pre_process(str(args.src / f"{name}.onnx"), str(pre), skip_symbolic_shape=True)
    exclude = [n.name for n in onnx.load(str(pre)).graph.node if any(k in n.name for k in keep)]
    quantize_dynamic(str(pre), str(args.dst / f"{name}.onnx"), weight_type=QuantType.QInt8,
                     op_types_to_quantize=["MatMul", "Gemm", "Gather"], per_channel=True,
                     nodes_to_exclude=exclude)
    pre.unlink()
    strip_unused_domains(args.dst / f"{name}.onnx")
    print(name, round((args.dst / f"{name}.onnx").stat().st_size / 1e6, 1), "MB", f"(kept {len(exclude)} nodes fp32)")
