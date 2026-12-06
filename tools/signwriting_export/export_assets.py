"""Write everything the Dart package needs into packages/signwriting_mt: models, vocabularies, BPE ranks, fixtures.

Usage: uv run export_assets.py [--models onnx_int8b]
"""
import argparse
import gzip
import json
import shutil
from pathlib import Path

import tiktoken
from onnx_decode import OnnxTranslator, vocab  # sets up sys.path for the ref/ clones
from signwriting_translation.tokenizer import tokenize_spoken_text

PKG = Path(__file__).resolve().parents[2] / "packages" / "signwriting_mt"

TOKENIZER_CASES = [
    "Hello", "Hello, how are you?", "My name is John.", "I don't know", "It's 5 o'clock", "Call 911 now!",
    "I have 1234567 dollars", "  leading and trailing  ", "Tab\tseparated", "New\nline", "Two\n\nlines",
    "Café au lait", "naïve résumé", "日本語のテキスト", "Привет, мир", "مرحبا", "हिंदी में लिखा", "Emoji 😀 test",
    "UPPER lower MiXeD", "snake_case and kebab-case", "e.g. i.e. U.S.A.", "50% off!!!", "(parentheses) [brackets] {braces}",
    "She said: \"hello\"", "http://example.com/a?b=c", "I'LL WE'VE THEY'RE", "x" * 40, "a  b   c", "",
]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--models", type=Path, default=Path("onnx_int8b"))
    args = ap.parse_args()
    ref = json.loads(Path("fixtures/reference.json").read_text())
    model_dir = Path(ref["model_path"])
    assets = PKG / "assets"
    assets.mkdir(parents=True, exist_ok=True)
    (PKG / "test" / "fixtures").mkdir(parents=True, exist_ok=True)

    for name in ("encoder", "decoder"):
        shutil.copy(args.models / f"{name}.onnx", assets / f"{name}.onnx")

    src = vocab(model_dir, "src.0")
    by_id = [None] * len(src)
    for token, i in src.items():
        by_id[i] = token
    assert None not in by_id
    (assets / "vocab_src.json").write_text(json.dumps(by_id, ensure_ascii=False, separators=(",", ":")))
    trg = []
    for i in range(5):
        v = vocab(model_dir, f"trg.{i}")
        ordered = [None] * len(v)
        for token, idx in v.items():
            ordered[idx] = token
        trg.append(ordered)
    (assets / "vocab_trg.json").write_text(json.dumps(trg, ensure_ascii=False, separators=(",", ":")))

    ranks = Path("/tmp/data-gym-cache/9b5ad71b2ce5302211f9c61530b329a4922fc6a4")
    enc = tiktoken.get_encoding("cl100k_base")
    assert ranks.exists() and enc.n_vocab == 100277
    (assets / "cl100k_base.tiktoken.gz").write_bytes(gzip.compress(ranks.read_bytes(), 9))

    tr = OnnxTranslator(Path("onnx"), model_dir)  # fp32 graphs are only used for the vocab ids here
    cases = []
    for text in TOKENIZER_CASES + ref["sentences"]:
        pieces = [enc.decode([t]).replace(" ", "Ġ") for t in enc.encode(text)]
        tokens = f"$en $ase {tokenize_spoken_text(text)}".split()  # sockeye splits on any whitespace
        ids = [tr.src.get(t, 1) for t in tokens] + [3]
        cases.append({"text": text, "pieces": pieces, "ids": ids})
    fixtures = {
        "tokenizer": cases,
        "translate": [{"text": s, "beam1": b1, "beam5": b5}
                      for s, b1, b5 in zip(ref["sentences"], ref["beam1"], ref["beam5"], strict=True)],
    }
    (PKG / "test" / "fixtures" / "parity.json").write_text(json.dumps(fixtures, ensure_ascii=False))
    for f in sorted(assets.iterdir()):
        print(f.name, round(f.stat().st_size / 1e6, 2), "MB")


if __name__ == "__main__":
    main()
