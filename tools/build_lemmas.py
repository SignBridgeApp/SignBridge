"""Export the English form -> lemma table (simplemma, MIT) restricted to the sign lexicon.

Only forms whose lemma has a sign are kept, which is all the glosser can use. A form that is itself a sign
is dropped, so "better" or "thanks" stay literal when the lexicon has them.

Usage: uv run build_lemmas.py [--lexicon ../app/assets/lexicon/lexicon.json] [--out ../app/assets/lemmas.json]
"""

import argparse
import json
from pathlib import Path

from simplemma.strategies.dictionaries.dictionary_factory import DefaultDictionaryFactory

ROOT = Path(__file__).resolve().parent.parent


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--lexicon", type=Path, default=ROOT / "app/assets/lexicon/lexicon.json")
    ap.add_argument("--out", type=Path, default=ROOT / "app/assets/lemmas.json")
    args = ap.parse_args()

    words = {e["w"] for e in json.loads(args.lexicon.read_text())["entries"] if not e["w"].startswith("#")}
    single = {w for w in words if " " not in w}
    table = {}
    for form, lemma in DefaultDictionaryFactory().get_dictionary("en").items():
        if form == lemma or form in words or lemma not in single or not form.isalpha():
            continue
        table[form] = lemma
    args.out.write_text(json.dumps(table, separators=(",", ":"), sort_keys=True))
    print(f"{len(table)} forms, {args.out.stat().st_size / 1024:.1f} KB")


if __name__ == "__main__":
    main()
