"""ONNX-only translator (no sockeye, no torch) mirroring what the Dart port does. Used to prove parity.

Usage: uv run onnx_decode.py [--dir onnx] [--beam 1]
"""

import argparse
import json
import sys
import time
from pathlib import Path

import numpy as np
import onnxruntime as ort

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "ref" / "signwriting-translation"))
sys.path.insert(0, str(ROOT / "ref" / "signwriting"))

PAD, UNK, BOS, EOS = 0, 1, 2, 3
LENGTH_FACTOR = 1.4462363190719616 + 2 * 0.8476478699398606  # sockeye length_ratio_mean + 2 std
LAYERS = 6


def vocab(path: Path, i: int) -> dict[str, int]:
    return json.loads((path / f"vocab.{i}.json").read_text())


class OnnxTranslator:
    def __init__(self, onnx_dir: Path, model_dir: Path, max_len: int = 513):
        opts = ort.SessionOptions()
        opts.intra_op_num_threads = 4
        self.enc = ort.InferenceSession(str(onnx_dir / "encoder.onnx"), opts, providers=["CPUExecutionProvider"])
        self.dec = ort.InferenceSession(str(onnx_dir / "decoder.onnx"), opts, providers=["CPUExecutionProvider"])
        self.src = vocab(model_dir, "src.0")
        self.trg = [vocab(model_dir, f"trg.{i}") for i in range(5)]
        self.inv = [{v: k for k, v in t.items()} for t in self.trg]
        self.max_len = max_len

    def source_ids(self, tokens: list[str]) -> np.ndarray:
        ids = [self.src.get(t, UNK) for t in tokens] + [EOS]
        return np.array(ids, dtype=np.int64).reshape(1, -1, 1)

    def encode(self, ids: np.ndarray):
        n = ids.shape[1]
        out = self.enc.run(None, {"src_ids": ids, "valid_length": np.array([[n, n]], dtype=np.int64)})
        return out[0], out[1:]

    def step(self, inputs, step, mask, enc_kv, self_kv):
        feed = {"step_input": inputs, "step": step, "src_mask": mask}
        feed.update({f"enc_kv_{i}": enc_kv[i] for i in range(LAYERS)})
        feed.update({f"self_kv_{i}": self_kv[i] for i in range(LAYERS)})
        out = self.dec.run(None, feed)
        return out[0], out[1:5], out[5:]

    def greedy(self, tokens: list[str]) -> list[tuple[str, ...]]:
        mask, enc_kv = self.encode(self.source_ids(tokens))
        self_kv = [np.zeros((0, 1, 1024), np.float32) for _ in range(LAYERS)]
        cur = np.array([[BOS] * 5], dtype=np.int64)
        steps = []  # (primary id, factor ids) per decode step; the EOS step is kept for its factors
        # Sockeye: max output length (incl. bos/eos) = ceil((ratio_mean + 2 * ratio_std) * source length incl. eos);
        # the last step is forced to EOS.
        max_out = min(self.max_len, int(np.ceil(LENGTH_FACTOR * (len(tokens) + 1))))
        for t in range(max_out):
            logits, factors, self_kv = self.step(cur, np.array([[t]], dtype=np.int64), mask, enc_kv, self_kv)
            nxt = [int(logits.argmax())] + [int(f.argmax()) for f in factors]
            if t == max_out - 1:
                nxt[0] = EOS
            steps.append(nxt)
            if nxt[0] == EOS:
                break
            cur = np.array([nxt], dtype=np.int64)
        return self.unshift(steps)

    def unshift(self, steps: list[list[int]]) -> list[tuple[str, ...]]:
        """Sockeye emits each word's factors one step late (see sockeye.inference._unshift_target_factors)."""
        rows = []
        for t, step in enumerate(steps):
            if step[0] == EOS:
                break
            factors = steps[t + 1][1:] if t + 1 < len(steps) else [EOS] * 4
            ids = [step[0], *factors]
            rows.append(tuple(self.inv[i][v] for i, v in enumerate(ids)))
        return rows


def fsw_from_tokens(rows: list[tuple[str, ...]]) -> str:
    from signwriting.tokenizer import SignWritingTokenizer

    symbols = [" ".join(r).replace("M c0 r0", "M") for r in rows]
    return SignWritingTokenizer().tokens_to_text((" ".join(symbols)).split(" "))


if __name__ == "__main__":
    from signwriting_translation.tokenizer import tokenize_spoken_text

    ap = argparse.ArgumentParser()
    ap.add_argument("--dir", type=Path, default=Path("onnx"))
    args = ap.parse_args()
    ref = json.loads(Path("fixtures/reference.json").read_text())
    tr = OnnxTranslator(args.dir, Path(ref["model_path"]))
    hits, t0 = 0, time.time()
    for s, expected in zip(ref["sentences"], ref["beam1"]):
        toks = f"$en $ase {tokenize_spoken_text(s)}".split(" ")
        got = fsw_from_tokens(tr.greedy(toks))
        hits += got == expected
        if got != expected:
            print("MISMATCH", s, "\n  want", expected[:100], "\n  got ", got[:100])
    n = len(ref["sentences"])
    print(f"{args.dir}: greedy exact match vs sockeye beam1: {hits}/{n}, {(time.time() - t0) / n * 1000:.0f} ms/sentence")
