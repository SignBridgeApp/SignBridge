import 'dart:typed_data';

import 'backend.dart';
import 'beam.dart';
import 'fsw.dart';
import 'tiktoken.dart';
import 'vocab.dart';

/// Text to FSW on the calling isolate. Blocking; use `SignWritingTranslator` from UI code.
class SignWritingEngine {
  SignWritingEngine({
    required this.tokenizer,
    required this.vocabularies,
    required this.backend,
    this.spokenLanguage = 'en',
    this.signedLanguage = 'ase',
  });

  final Cl100kTokenizer tokenizer;
  final Vocabularies vocabularies;
  final TranslationBackend backend;
  final String spokenLanguage;
  final String signedLanguage;

  /// Source ids exactly as `signwriting_translation.bin.text_to_signwriting` + Sockeye build them.
  Int64List sourceIds(String text) {
    final tokens = pythonSplit('\$$spokenLanguage \$$signedLanguage ${tokenizer.pieces(text).join(' ')}');
    return Int64List.fromList(vocabularies.sourceIds(tokens));
  }

  String translate(String text, {int beam = 5}) {
    final steps = beamSearch(backend, sourceIds(text), beam: beam);
    return rowsToFsw(unshift(steps, vocabularies.target));
  }
}
