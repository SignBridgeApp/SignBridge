"""Export NLTK's averaged-perceptron POS tagger (Penn Treebank tags) for the Dart glosser.

Weights are rounded and tiny ones dropped; agreement with the original tagger is measured on the NLTK treebank
sample. Output: app/assets/pos_tagger.json.gz (classes, tagdict, sparse weights).

Usage: uv run glosser_data/export_tagger.py [--min-weight 0.05] [--decimals 2]
"""
import argparse
import gzip
import json
from pathlib import Path

import nltk
from nltk.corpus import treebank
from nltk.tag.perceptron import PerceptronTagger

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "app" / "assets" / "pos_tagger.json.gz"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--min-weight", type=float, default=0.05)
    ap.add_argument("--decimals", type=int, default=2)
    args = ap.parse_args()

    nltk.download("averaged_perceptron_tagger_eng", quiet=True)
    nltk.download("treebank", quiet=True)
    tagger = PerceptronTagger()
    classes = sorted(tagger.classes)
    index = {c: i for i, c in enumerate(classes)}

    features = {}
    kept = total = 0
    for feat, weights in tagger.model.weights.items():
        pruned = {index[c]: round(w, args.decimals) for c, w in weights.items() if abs(w) >= args.min_weight}
        total += len(weights)
        pruned = {c: w for c, w in pruned.items() if w != 0}
        if pruned:
            features[feat] = pruned
            kept += len(pruned)
    data = {"classes": classes, "tagdict": tagger.tagdict, "features": {
        f: [[c, w] for c, w in sorted(ws.items())] for f, ws in features.items()}}
    OUT.parent.mkdir(parents=True, exist_ok=True)
    raw = json.dumps(data, separators=(",", ":")).encode()
    OUT.write_bytes(gzip.compress(raw, 9))
    print(f"weights kept {kept}/{total}, {len(raw) / 1e6:.2f} MB json, {OUT.stat().st_size / 1e6:.2f} MB gz")

    # Agreement of the pruned model with the original on held-out-ish text (the treebank sample was part of
    # NLTK's training data, so this measures degradation, not accuracy).
    pruned_tagger = PerceptronTagger(load=False)
    pruned_tagger.classes = set(classes)
    pruned_tagger.tagdict = tagger.tagdict
    pruned_tagger.model.classes = set(classes)
    for feat, ws in features.items():
        pruned_tagger.model.weights[feat] = {classes[c]: w for c, w in ws.items()}
    sents = treebank.sents()[:600]
    same = total_tokens = 0
    for s in sents:
        a = [t for _, t in tagger.tag(list(s))]
        b = [t for _, t in pruned_tagger.tag(list(s))]
        same += sum(x == y for x, y in zip(a, b, strict=True))
        total_tokens += len(a)
    print(f"agreement with original on {total_tokens} tokens: {same / total_tokens:.4f}")


if __name__ == "__main__":
    main()
