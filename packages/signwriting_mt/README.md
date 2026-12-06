# signwriting_mt

On-device English to SignWriting (FSW) translation. It runs upstream's
[`sign/sockeye-text-to-factored-signwriting`](https://huggingface.co/sign/sockeye-text-to-factored-signwriting)
Transformer (6+6 layers, d=512, 70M parameters) through ONNX Runtime, with a pure-Dart tokenizer and a
Sockeye-compatible beam search. No server.

```dart
// The two ONNX files are not bundled (74 MB): download them and pass their paths. Vocabularies are assets.
final translator = await SignWritingTranslator.load(
  readAsset: (name) async => (await rootBundle.load('packages/signwriting_mt/assets/$name')).buffer.asUint8List(),
  encoderPath: '$dir/encoder.onnx',
  decoderPath: '$dir/decoder.onnx',
);
final fsw = await translator.translate('What is your name?'); // M500x500S17911502x550...
// SignWritingStrip(fsw: fsw, lineColor: ..., fillColor: ..., height: 88)
```

Inference runs on a background isolate. Pure-Dart pieces (`Cl100kTokenizer`, `beamSearch`, `parseFsw`) have no
runtime dependency and are unit-tested.

## How it works

| Stage | Where |
|---|---|
| tiktoken `cl100k_base` BPE, spaces replaced by `Ġ`, source split on any whitespace like Sockeye | `tiktoken.dart`, `vocab.dart` |
| Encoder graph, then a decoder-step graph with explicit self-attention caches | `ort_backend.dart` |
| Beam search: Sockeye 3 scoring (primary-stream cost, length-normalised on finish, greedy factors, max length `ceil(3.14 * source)`), factors shifted back one step | `beam.dart` |
| Factored tokens to FSW (`tokens_to_text`) | `fsw.dart` |
| Rendering with the Sutton SignWriting Line and Fill fonts (SIL OFL 1.1) | `signwriting_view.dart` |

The decoder caches are megabytes per step, so tensors are created on and read from native memory directly instead of
through the plugin's nested-`List` API.

## Measured

| | Size | RAM (peak, Python ORT) | Similarity to upstream beam 5* | Exact match |
|---|---|---|---|---|
| fp32 (reference) | 279 MB | 410 MB | 1.000 | 30/30 |
| **int8, shipped** (`onnx_int8b`) | **74 MB** | **162 MB** | 0.897 | 21/30 (18/30 in Dart) |
| weight-only int8 (`quantize_weights.py`) | 76 MB | 284 MB | 0.928 | 23/30 |

\* mean `SignWritingSimilarityMetric` over 30 everyday sentences. For scale, upstream beam 1 vs beam 5 only reach
0.587, so the int8 difference is small next to the choice of decoding.

- The Dart port with the fp32 graphs matches Sockeye exactly: **30/30 at beam 1 and 30/30 at beam 5**.
- 115 ms per sentence at beam 5 on the x86 emulator (profile build); about 75 ms in `flutter test` on the PC.
- The decoder keeps its output heads and target embeddings in fp32 (3 MB): quantising those changed the search
  visibly (0.869 to 0.897).

## Regenerate

```bash
cd tools/signwriting_export
uv run reference.py          # sockeye reference outputs (fixtures/reference.json)
uv run export_onnx.py        # onnx/encoder.onnx, onnx/decoder.onnx
uv run quantize.py --dst onnx_int8b
uv run onnx_decode.py --dir onnx_int8b --beam 5      # parity check without torch
uv run eval_quality.py onnx onnx_int8b                # similarity table
uv run export_assets.py && uv run export_symbol_sizes.py
```

The `.onnx` files are git-ignored (74 MB); `export_assets.py` writes them into `assets/`.

## Testing

```bash
LD_LIBRARY_PATH=$(dirname $(find ~/.pub-cache -name 'libonnxruntime.so.*' | head -1)) flutter test
SW_MODELS=/path/to/fp32/onnx LD_LIBRARY_PATH=... flutter test test/engine_test.dart   # exact-parity run
```

## Android

`onnxruntime` 1.4.1 ships only arm64-v8a and armeabi-v7a. For the x86_64 emulator the app adds the official ORT 1.15.1
`libonnxruntime.so` to `android/app/src/{debug,profile}/jniLibs/x86_64/` (git-ignored; take it from
`com.microsoft.onnxruntime:onnxruntime-android:1.15.1` on Maven Central).
