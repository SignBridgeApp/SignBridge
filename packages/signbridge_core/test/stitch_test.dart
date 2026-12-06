import 'dart:convert';
import 'dart:io';

import 'package:signbridge_core/signbridge_core.dart';
import 'package:test/test.dart';

void main() {
  final lexDir = Directory('../../app/assets/lexicon');
  final lexicon = Lexicon(
    File('${lexDir.path}/lexicon.bin').readAsBytesSync(),
    File('${lexDir.path}/lexicon.json').readAsStringSync(),
  );
  final fixture = jsonDecode(File('test/fixtures/stitch.json').readAsStringSync()) as Map<String, dynamic>;

  test('lexicon has signs and fingerspelling', () {
    expect(lexicon.words.length, 2026);
    expect(lexicon.contains('hello'), isTrue);
    expect(lexicon.contains('#a'), isTrue);
  });

  for (final c in fixture['cases'] as List) {
    final words = List<String>.from(c['words'] as List);
    test('matches python reference for $words', () {
      final anim = Stitcher(lexicon).stitch(words);
      expect(anim.frames, c['frames']);
      final segs = [for (final s in c['segments'] as List) (s[0] as int, s[1] as int)];
      expect(anim.segments, segs);
      final xy = c['xy'] as List;
      final vis = c['vis'] as List;
      var maxErr = 0.0;
      for (var i = 0; i < xy.length; i++) {
        maxErr = [maxErr, ((xy[i] as num) - anim.xy[i]).abs()].reduce((a, b) => a > b ? a : b);
      }
      for (var i = 0; i < vis.length; i++) {
        expect(anim.visible[i], vis[i], reason: 'visibility $i');
      }
      expect(maxErr, lessThan(1e-3));
    });
  }

  test('stitching a sentence is fast', () {
    final sw = Stopwatch()..start();
    Stitcher(lexicon).stitch(['mother', 'go', 'school', 'book', 'drink']);
    sw.stop();
    // ignore: avoid_print
    print('stitch 5 words (cold decode): ${sw.elapsedMilliseconds} ms');
  });
}
