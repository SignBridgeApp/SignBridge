import 'package:flutter/services.dart';
import 'package:signbridge_core/signbridge_core.dart';

/// What to play: the stitched animation plus the chips shown under it.
class SignPlan {
  SignPlan(this.animation, this.chips, this.chipOfSign, this.sentences);

  final SignAnimation animation;
  final List<String> chips;

  /// For every sign in [animation] (same order as `animation.words`) the index of its chip.
  final List<int> chipOfSign;
  final List<GlossSentence> sentences;

  int chipAt(int frame) => chipOfSign[animation.wordAt(frame)];
}

class SignEngine {
  SignEngine._(this.lexicon, this.glosser) : _stitcher = Stitcher(lexicon);

  final Lexicon lexicon;
  final AslGlosser glosser;
  final Stitcher _stitcher;

  static Future<SignEngine> load() async {
    final bin = await rootBundle.load('assets/lexicon/lexicon.bin');
    final header = await rootBundle.loadString('assets/lexicon/lexicon.json');
    final lemmas = await rootBundle.loadString('assets/lemmas.json');
    final tagger = await rootBundle.load('assets/pos_tagger.json.gz');
    final lexicon = Lexicon(bin.buffer.asUint8List(bin.offsetInBytes, bin.lengthInBytes), header);
    return SignEngine._(lexicon, AslGlosser.fromJson(
        lexicon.words, lemmas, tagger.buffer.asUint8List(tagger.offsetInBytes, tagger.lengthInBytes)));
  }

  /// English text to animation, or null when nothing can be signed.
  SignPlan? plan(String englishText, {bool markPast = true}) {
    final sentences = glosser.gloss(englishText, markPast: markPast);
    final signs = <String>[];
    final chips = <String>[];
    final chipOfSign = <int>[];
    for (final s in sentences) {
      for (final item in s.items) {
        final keys = glosser.toSigns([
          GlossSentence([item], s.type),
        ], has: lexicon.contains);
        if (keys.isEmpty) continue;
        chips.add(item.gloss.toUpperCase());
        for (final k in keys) {
          signs.add(k);
          chipOfSign.add(chips.length - 1);
        }
      }
    }
    if (signs.isEmpty) return null;
    return SignPlan(_stitcher.stitch(signs), chips, chipOfSign, sentences);
  }
}
