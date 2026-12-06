import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:signwriting_mt/signwriting_mt.dart';

void main() {
  final fixtures = jsonDecode(File('test/fixtures/parity.json').readAsStringSync()) as Map<String, dynamic>;
  final tokenizer = Cl100kTokenizer.fromGzip(Uint8List.fromList(File('assets/cl100k_base.tiktoken.gz').readAsBytesSync()));
  final vocab = Vocabularies(File('assets/vocab_src.json').readAsStringSync(), File('assets/vocab_trg.json').readAsStringSync());

  group('cl100k_base matches tiktoken', () {
    for (final c in fixtures['tokenizer'] as List) {
      test(jsonEncode(c['text']), () {
        expect(tokenizer.pieces(c['text'] as String), List<String>.from(c['pieces'] as List));
      });
    }
  });

  group('source ids match sockeye input handling', () {
    for (final c in fixtures['tokenizer'] as List) {
      test(jsonEncode(c['text']), () {
        final tokens = pythonSplit('\$en \$ase ${tokenizer.pieces(c['text'] as String).join(' ')}');
        expect(vocab.sourceIds(tokens), List<int>.from(c['ids'] as List));
      });
    }
  });

  test('tokens_to_text', () {
    expect(
      tokensToFsw('M p500 p500 S106 c0 r0 p487 p476 S206 c0 r0 p501 p496'.split(' ')),
      'M500x500S10600487x476S20600501x496',
    );
  });

  test('vocabularies', () {
    expect(vocab.targetSize, 656);
    expect(vocab.factorSizes, [16, 24, 416, 744]);
  });
}
