import 'package:flutter_test/flutter_test.dart';
import 'package:signbridge/live.dart';

void main() {
  test('holds back the last words while the transcript is still changing', () {
    final c = LiveChunker();
    expect(c.update('can you'), isEmpty);
    expect(c.update('can you tell me where'), isEmpty);
    expect(c.update('can you tell me where the station is'), ['can you tell me where the']);
    expect(c.update('can you tell me where the station is please'), isEmpty);
  });

  test('final result emits the rest, even a single word, and resets', () {
    final c = LiveChunker();
    expect(c.update('see you tomorrow at the office'), ['see you tomorrow at']);
    expect(c.update('see you tomorrow at the office', isFinal: true), ['the office']);
    expect(c.update('okay', isFinal: true), ['okay']);
  });

  test('a pause flushes what was held back', () {
    final c = LiveChunker();
    c.update('where are you going');
    expect(c.flush('where are you going'), ['where are you going']);
    expect(c.flush('where are you going'), isEmpty);
    expect(c.update('where are you going to eat tonight'), isEmpty);
  });

  test('long stretches are split into phrases of at most ten words', () {
    final c = LiveChunker();
    final text = List.generate(25, (i) => 'w$i').join(' ');
    final out = c.update(text, isFinal: true);
    expect(out.map((e) => e.split(' ').length), [10, 10, 5]);
  });

  test('a recogniser that revises its text shorter does not crash', () {
    final c = LiveChunker();
    c.update('one two three four five six seven');
    expect(c.update('one two'), isEmpty);
    expect(c.update('one two three four five six'), isEmpty);
  });
}
