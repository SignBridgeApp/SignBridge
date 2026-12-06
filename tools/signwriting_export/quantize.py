"""Dynamic int8 quantisation of the exported graphs (weights int8, MatMul/Gemm/Gather).

Usage: uv run quantize.py [--src onnx] [--dst onnx_int8]
"""
import argparse
from pathlib import Path

from onnxruntime.quantization import QuantType, quantize_dynamic
from onnxruntime.quantization.shape_inference import quant_pre_process

ap = argparse.ArgumentParser()
ap.add_argument("--src", type=Path, default=Path("onnx"))
ap.add_argument("--dst", type=Path, default=Path("onnx_int8"))
args = ap.parse_args()
args.dst.mkdir(exist_ok=True)
for name in ("encoder", "decoder"):
    pre = args.dst / f"{name}.pre.onnx"
    quant_pre_process(str(args.src / f"{name}.onnx"), str(pre), skip_symbolic_shape=True)
    quantize_dynamic(str(pre), str(args.dst / f"{name}.onnx"), weight_type=QuantType.QInt8,
                     op_types_to_quantize=["MatMul", "Gemm", "Gather"], per_channel=True)
    pre.unlink()
    print(name, round((args.dst / f"{name}.onnx").stat().st_size / 1e6, 1), "MB")
