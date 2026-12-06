import 'dart:io';

import 'package:signbridge_core/signbridge_core.dart';
import 'package:test/test.dart';

void main() {
  final dir = Directory('../../app/assets');
  final lexicon = Lexicon(
    File('${dir.path}/lexicon/lexicon.bin').readAsBytesSync(),
    File('${dir.path}/lexicon/lexicon.json').readAsStringSync(),
  );
  final glosser = AslGlosser.fromJson(
    lexicon.words,
    File('${dir.path}/lemmas.json').readAsStringSync(),
    File('${dir.path}/pos_tagger.json.gz').readAsBytesSync(),
  );

  String run(String text) => [
        for (final s in glosser.gloss(text)) s.glosses.map((g) => g.replaceAll(' ', '_')).join(' '),
      ].join(' | ');

  // test/golden.tsv: sentence, expected glosses, sentence type(s)
  final golden = [
    for (final line in File('test/golden.tsv').readAsLinesSync())
      if (line.isNotEmpty && !line.startsWith('#')) line.split('\t'),
  ];

  test('golden set has 100+ sentences', () => expect(golden.length, greaterThanOrEqualTo(100)));

  for (final [sentence, expected, type] in golden) {
    test(sentence, () {
      expect(run(sentence), expected);
      expect(glosser.gloss(sentence).map((s) => s.type.name).join('+'), type);
    });
  }

  test('unknown words are fingerspelled', () {
    final signs = glosser.toSigns(glosser.gloss('Bipin'), has: lexicon.contains);
    expect(signs, ['#b', '#i', '#p', '#i', '#n']);
  });

  test('every sign produced exists in the lexicon', () {
    for (final [sentence, _, _] in golden) {
      for (final s in glosser.toSigns(glosser.gloss(sentence), has: lexicon.contains)) {
        expect(lexicon.contains(s), isTrue, reason: '$sentence -> $s');
      }
    }
  });
}
