import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:signbridge_core/src/tagger.dart';
import 'package:test/test.dart';

void main() {
  final tagger = PosTagger.fromGzip(Uint8List.fromList(File('../../app/assets/pos_tagger.json.gz').readAsBytesSync()));
  final fixtures = jsonDecode(File('test/fixtures/tags.json').readAsStringSync()) as List;

  var tokens = 0, same = 0;
  for (final f in fixtures) {
    final words = List<String>.from(f['tokens'] as List);
    final want = List<String>.from(f['tags'] as List);
    test(words.join(' '), () {
      final got = tagger.tag(words);
      tokens += words.length;
      for (var i = 0; i < got.length; i++) {
        if (got[i] == want[i]) same++;
      }
      expect(got, want);
    });
  }

  tearDownAll(() => print('tag agreement with NLTK: $same / $tokens'));
}
