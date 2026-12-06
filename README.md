# SignBridge v2

Speech or text to ASL animation, fully on device. Plan: `SignBridge-v2-PLAN.md` (section 2b).

```
speech_to_text -> ML Kit translation (to English) -> AslGlosser -> lexicon lookup -> Stitcher -> PoseView (CustomPainter)
```

| Path | What |
|---|---|
| `tools/` | Python (uv). `build_lexicon.py` packs the WLASL poses + ASL fingerspelling into `lexicon.bin`; `build_lemmas.py` exports the lemma table; `reference_stitch.py` is the numpy reference the Dart stitcher is tested against |
| `packages/signbridge_core/` | Pure Dart: lexicon reader, English to ASL glosser, sign stitcher. `dart test` |
| `app/` | Flutter app (Android). `flutter test integration_test -d <device>` benchmarks the pipeline on device |
| `ref/`, `data/` | Upstream clones and the v1 model release (git-ignored) |

## Rebuild the data

```bash
cd tools
uv run build_lexicon.py          # needs data/gloss2pose (release v0.0 of SignBridgeApp/models) and ref/spoken-to-signed-translation
uv run build_lemmas.py
uv run reference_stitch.py       # regenerates packages/signbridge_core/test/fixtures/stitch.json
cd ../packages/signbridge_core && dart test
```

## Measured

- Lexicon: 2,026 signs (2,000 WLASL + 26 letters), 178 points incl. face contours, **22.4 MB** (raw poses 438 MB). Worst int16 quantisation error 0.10 px at 512 px.
- Dart stitcher matches the Python reference within 1e-3 on 5 sentences, including frame counts and visibility.
- Text to animation on an x86 emulator, debug build: 3 to 41 ms cold, at most 3 ms warm; engine load 93 ms.

## Not done yet

On-device SignWriting (Sockeye to ONNX), Indian Sign Language, a 100-sentence golden set (40 now, hand-written and tuned alongside the rules), a real-device run, and the Malayalam online fallback (ML Kit has no Malayalam, so it is omitted from the language list).
