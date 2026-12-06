"""Run upstream sockeye on sentences, save FSW reference outputs (beam 5 and beam 1) to fixtures."""
import json, sys, time
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "ref" / "signwriting-translation"))
from huggingface_hub import snapshot_download
from signwriting_translation.bin import process_translation_output
from signwriting_translation.tokenizer import tokenize_spoken_text
from sockeye.inference import make_input_from_plain_string
from sockeye.translate import load_translator_from_args, parse_translation_arguments

MODEL = "sign/sockeye-text-to-factored-signwriting"
SENTENCES = [
    "Hello", "Hello, how are you?", "My name is John.", "What is your name?", "I want to drink water.",
    "Thank you", "Good morning", "Where is the bathroom?", "I love my mother.", "Do you like ice cream?",
    "I am happy.", "I do not understand.", "Please help me.", "See you tomorrow.", "How old are you?",
    "I am learning sign language.", "Yes", "No", "Sorry", "Nice to meet you.",
    "The book is on the table.", "I am going to school.", "She is my friend.", "We eat dinner at six.",
    "Can you repeat that?", "I need a doctor.", "It is cold today.", "Happy birthday!", "Where do you live?",
    "I work in a hospital.",
]


def load(beam: int):
    path = snapshot_download(MODEL, ignore_patterns=["optimizer_best.pkl", "lr_scheduler_best.pkl"])
    args = parse_translation_arguments(["-m", path, "--beam-size", str(beam), "--use-cpu"])
    return load_translator_from_args(args, True), path


def run(translator, texts):
    inputs = [make_input_from_plain_string(i, f"$en $ase {tokenize_spoken_text(t)}") for i, t in enumerate(texts)]
    t0 = time.time()
    outs = translator.translate(inputs)
    return [process_translation_output(o) for o in outs], time.time() - t0


if __name__ == "__main__":
    result = {"model_path": None, "sentences": SENTENCES}
    for beam in (5, 1):
        tr, path = load(beam)
        fsw, secs = run(tr, SENTENCES)
        result[f"beam{beam}"] = fsw
        print(f"beam {beam}: {secs / len(SENTENCES) * 1000:.0f} ms/sentence (cpu)")
        result["model_path"] = path
    Path("fixtures").mkdir(exist_ok=True)
    Path("fixtures/reference.json").write_text(json.dumps(result, indent=1))
    for s, a, b in list(zip(SENTENCES, result["beam5"], result["beam1"]))[:4]:
        print(s, "\n  b5:", a[:90], "\n  b1:", b[:90])
    print("beam5==beam1:", sum(a == b for a, b in zip(result["beam5"], result["beam1"])), "/", len(SENTENCES))
