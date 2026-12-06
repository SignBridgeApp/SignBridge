"""Compare SignWriting outputs with signwriting-evaluation's similarity metric (1.0 = identical).

Candidates: sockeye beam5 / beam1 (fixtures), ONNX fp32 greedy, ONNX int8 greedy (+ variants given as dirs).

Usage: uv run eval_quality.py onnx onnx_int8 [more dirs]
"""
import json
import sys
from pathlib import Path

from onnx_decode import OnnxTranslator, fsw_from_tokens  # sets up sys.path for the ref/ clones
from signwriting_evaluation.metrics.similarity import SignWritingSimilarityMetric  # noqa: E402
from signwriting_translation.tokenizer import tokenize_spoken_text  # noqa: E402

ref = json.loads(Path("fixtures/reference.json").read_text())
metric = SignWritingSimilarityMetric()
cands = {"sockeye_beam5": ref["beam5"], "sockeye_beam1": ref["beam1"]}
for d in sys.argv[1:] or ["onnx", "onnx_int8"]:
    tr = OnnxTranslator(Path(d), Path(ref["model_path"]))
    for beam in (1, 5):
        cands[f"{d}_b{beam}"] = [
            fsw_from_tokens(tr.beam(f"$en $ase {tokenize_spoken_text(s)}".split(" "), beam)) for s in ref["sentences"]
        ]


def mean_sim(a: list[str], b: list[str]) -> float:
    return sum(metric.score(x, y) for x, y in zip(a, b, strict=True)) / len(a)


names = list(cands)
print("mean similarity (row vs column)")
print(" " * 22 + "".join(f"{n[:14]:>16}" for n in names))
for a in names:
    print(f"{a[:20]:<22}" + "".join(f"{mean_sim(cands[a], cands[b]):>16.3f}" for b in names))
