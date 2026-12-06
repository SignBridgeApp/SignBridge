"""Tag a spread of sentences with the original NLTK tagger, for the Dart parity test."""
import json
from pathlib import Path

from nltk.tag.perceptron import PerceptronTagger

ROOT = Path(__file__).resolve().parents[2]
SENTENCES = [
    "I do not want to go to school tomorrow .", "What is your name ?", "How are you ?", "If it rains , I will stay home .",
    "My brother , who lives in Mumbai , called me last night .", "Although it was raining , we went for a walk .",
    "She told me that she would arrive at six .", "He is taller than his father .", "Don't forget to bring your umbrella .",
    "How long have you been learning sign language ?", "They have lived here for thirty years .",
    "The quick brown fox jumps over the lazy dog .", "Can you help me ?", "I saw him three days ago .",
    "Call me when you get home .", "the doctor said i must rest", "Where are you from ?", "I like to read books .",
    "The children are playing outside .", "Is there a pharmacy near here ?", "It 's been a long day and I 'm exhausted .",
    "We 're going to the cinema , do you want to come ?", "I have 25 books .", "In 1999 the well-known author died .",
    "Neither of my parents can drive .", "Whoever finishes first gets a prize .", "Turn left at the second traffic light .",
]
tagger = PerceptronTagger()
out = [{"tokens": s.split(), "tags": [t for _, t in tagger.tag(s.split())]} for s in SENTENCES]
path = ROOT / "packages" / "signbridge_core" / "test" / "fixtures" / "tags.json"
path.write_text(json.dumps(out))
print(len(out), "sentences ->", path)
