# SignBridge

Flutter Mobile Application for Effortless Real-Time Sign Language Production

<p>
  <img src="docs/screenshot-dark.png" alt="SignBridge in dark mode" width="260"/>
  <img src="docs/screenshot-light.png" alt="SignBridge in light mode" width="260"/>
</p>

Say or type a sentence, in any of 19 languages, and SignBridge signs it: an animated signer plus the SignWriting
for it, highlighted word by word. **Version 2 runs entirely on the device.** v1 sent every sentence through five
server calls (translate, text to gloss, gloss to pose, gloss to SignWriting, SignWriting to image) and drew the result
as pictures. v2 has no server at all.

## What's new in v2

| | v1 | v2 |
|---|---|---|
| Where it runs | Hugging Face Space, 5 requests per sentence | On the phone; the only network use is a one-time ML Kit language pack download |
| Translation | unofficial Google Translate scraper | ML Kit on-device translation (about 30 MB per language, downloaded on first use) |
| English to ASL | neural gloss model on a server | tagger plus grammar rules in Dart ([`packages/signbridge_core`](packages/signbridge_core)) |
| Signer | server-rendered PNG animation | live `CustomPainter` animation from a 22 MB pose lexicon, with joins and smoothing |
| SignWriting | MXNet model on a server | optional: upstream Sockeye model as int8 ONNX, a 74 MB download from Settings, runs in a background isolate ([`packages/signwriting_mt`](packages/signwriting_mt)) |
| Platforms | Android | Android and iOS 15.5+ |
| UI | | rebuilt, light and dark mode, word-by-word highlighting, speed and mirror controls, Settings sheet |

## How to use

```bash
git clone https://github.com/SignBridgeApp/SignBridge
cd SignBridge
flutter pub get
flutter run
```

Requires Flutter 3.35 or newer.

### Platforms

- **Android** (API 24+). Release builds target arm64-v8a and armeabi-v7a: the ONNX Runtime plugin ships ARM libraries
  only. To run on an x86_64 emulator, copy the x86_64 `libonnxruntime.so` (1.15.1, from
  `com.microsoft.onnxruntime:onnxruntime-android` on Maven Central) into `android/app/src/{debug,profile}/jniLibs/x86_64/`;
  that folder is git-ignored.
- **iOS 15.5+** (ML Kit's minimum). The Xcode project, `Podfile`, permission strings and launch screen are set up, and
  CI builds it unsigned on a macOS runner, but it has not been run on an iOS device yet. Things worth checking first
  on a real device: the microphone and speech-recognition prompts, the SignWriting card (it needs
  `STRIP_STYLE = non-global` on the Runner target, which is set, so ONNX Runtime's symbols survive release archiving),
  and the first-run language pack download.

### Live listening: widget, shortcut, mic button

Long-press the home screen, choose **Widgets > SignBridge** and drop the tall *Tap to sign* widget. One tap starts
listening and **the signer plays inside the widget** while people talk, with what was heard under it and a stop button.
Tapping the picture opens the app and carries on there; the app also stops the widget's microphone when it comes to the
front. A foreground service with a notification keeps the microphone on (it stops itself after 5 minutes of silence).
The same action is on the icon's long-press menu (Android shortcut, iOS quick action).

At speaking pace (about 150 words a minute) a sentence cannot wait for its end: the transcript is cut into phrases of
4 to 10 words at natural breaks (before *and*, *then*, *because*...), each phrase is translated and signed as soon as it
is stable, and phrases play back to back. When the speaker gets ahead of the signer, playback speeds up (to 3x at most)
instead of falling behind. A simulated 25-second talk finishes signing about 6 seconds after the speaker. A phrase is
glossed without the rest of the sentence, so grammar that needs the whole sentence (a time word at the end) can be
missed.

Limits: the iOS quick action is untested and there is no iOS widget yet (it needs a WidgetKit extension in Xcode). The
widget redraws at about 10 frames a second, which is choppier than the app. The widget uses Android's own speech
recogniser, so it needs a phone that has one; in other languages it needs the language pack downloaded once in the app.

### SignWriting models (optional download)

SignWriting is off until the user turns it on: **Settings > Download SignWriting** fetches two files (74 MB) from a
release `v0.0` of [`SignBridgeApp/models`](https://github.com/SignBridgeApp/models/releases/tag/v0.0), checks their SHA-256 and keeps them in the app's cache folder. The switch
in Settings turns it on and off, and *Delete download* frees the space. Without it the app is about 74 MB smaller and
everything else works. The files are not committed to git.

To rebuild them from the upstream Hugging Face model, see [`packages/signwriting_mt/README.md`](packages/signwriting_mt/README.md).
`scripts/fetch_signwriting_models.sh` puts them in `packages/signwriting_mt/assets/` for the engine test. To test the
download against a local server, build with `--dart-define=SIGNBRIDGE_MODELS_URL=http://10.0.2.2:8000` (profile and debug
builds allow plain HTTP).

### Releases

The **New Release** workflow builds per-ABI APKs and an unsigned iOS build, and attaches them to a GitHub release
tagged from `pubspec.yaml`. Android builds are signed with the debug key, as in v1, which is fine for sideloading.

**App ID.** v2 is `io.github.signbridgeapp.signbridge`. v1 used the placeholder `com.example.signbridge`, which Google
Play and the App Store do not accept, so v2 installs next to v1 instead of updating it.

## Architecture

```
speech_to_text ──► ML Kit translation (to English) ──► POS tagger + AslGlosser ──► lexicon lookup ──► Stitcher ──► PoseView
                                                                        └──► signwriting_mt (optional download, ONNX, background isolate) ──► SignWritingStrip
```

| Path | What |
|---|---|
| `lib/` | the app: engine, home screen, pose painter, translation |
| `packages/signbridge_core/` | pure Dart: lexicon reader, English to ASL glosser, POS tagger, sign stitcher |
| `packages/signwriting_mt/` | on-device English to SignWriting: tokenizer, beam search, ONNX backend, renderer |
| `tools/` | Python: builds the lexicon, lemma table and tagger weights; exports the SignWriting model |
| `assets/` | logo, pose lexicon (22 MB), lemma table, tagger weights, Inter font |
| `android/`, `ios/` | platform projects |

### How the signing works

- **Lexicon.** 2,000 WLASL signs plus ASL fingerspelling, pre-processed once in Python (reduced holistic landmarks,
  normalised, trimmed, int16 delta coding): 438 MB of poses become 22 MB, with under 0.11 px of quantisation error at
  512 px.
- **Grammar.** A port of NLTK's perceptron tagger feeds rules for clause order (if/when/before clauses first),
  auxiliaries and modals, perfect aspect, relative clauses, passives, comparatives, numbers, time-first and WH-last.
- **Stitching.** Signs are joined at the closest matching frames with velocity-matched curves and low-pass filtering;
  a Python reference and the Dart implementation agree to 1e-3.
- **SignWriting.** Upstream's beam search is reproduced exactly: with the fp32 graphs the Dart port matches Sockeye on
  30 of 30 test sentences.

### Rebuilding the data

```bash
cd tools
uv run build_lexicon.py              # needs data/gloss2pose (SignBridgeApp/models release v0.0) and ref/spoken-to-signed-translation
uv run build_lemmas.py
uv run glosser_data/export_tagger.py
uv run reference_stitch.py           # regenerates the stitcher test fixtures
```

## Testing

```bash
flutter analyze
(cd packages/signbridge_core && dart test)
(cd packages/signwriting_mt && flutter test test/tokenizer_test.dart test/fsw_test.dart)
flutter test integration_test -d <device>      # times the pipeline on a device
```

`packages/signbridge_core/test/golden.tsv` holds 159 sentences with expected glosses. The first 40 were written by
hand; the rest are reviewed output of the glosser, so the file guards against regressions but does not prove accuracy. A
signer should write independent checks.

## Limits

- The glosser does not parse. Deeply nested sentences keep English order, verbs are not inflected, and words outside the
  2,000-sign lexicon are fingerspelled.
- Face expressions that mark questions and negation are labelled but not animated: signs come from isolated clips.
- The APK is mostly the pose lexicon (22 MB) and the ONNX Runtime libraries; SignWriting adds 74 MB only if downloaded.
- The int8 SignWriting model scores 0.90 similarity against the original fp32 output on 30 sentences.
- Indian Sign Language is not supported yet; output is ASL for every input language.

## Credits and licences

- Sign clips: WLASL (Li et al., 2020), reached through the v1 `gloss2pose` release. Check WLASL's data terms before
  redistributing the poses or shipping commercially.
- ASL fingerspelling poses, the rule-based glosser ideas and the pose tooling: [`sign-language-processing`](https://github.com/sign-language-processing)
  (`spoken-to-signed-translation`, `pose`, `signwriting`, `signwriting-translation`).
- SignWriting model: `sign/sockeye-text-to-factored-signwriting` on Hugging Face (Sockeye). Check the model card's licence.
- POS tagger weights: NLTK's pretrained averaged perceptron tagger (trained on Wall Street Journal text).
- Fonts: Inter and the Sutton SignWriting fonts, both under the SIL Open Font License 1.1.
- ONNX Runtime (MIT) through the [`onnxruntime`](https://pub.dev/packages/onnxruntime) plugin; Google ML Kit for translation.
