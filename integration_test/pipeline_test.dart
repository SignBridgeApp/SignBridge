import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:signbridge/engine.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('text to animation latency on device', (tester) async {
    final load = Stopwatch()..start();
    final engine = await SignEngine.load();
    load.stop();
    // ignore: avoid_print
    print('BENCH load engine: ${load.elapsedMilliseconds} ms');

    const sentences = [
      'What is your name?',
      'I do not want to go to school tomorrow.',
      'How are you?',
      'My mother went to Mumbai yesterday.',
      'If it rains, I will stay home and read a book.',
      'Call me when you get home.',
      'My brother, who lives in Mumbai, called me last night.',
      'The food was cooked by my grandmother.',
    ];
    for (final pass in ['cold', 'warm']) {
      for (final s in sentences) {
        final sw = Stopwatch()..start();
        final plan = engine.plan(s)!;
        sw.stop();
        // ignore: avoid_print
        print('BENCH $pass ${sw.elapsedMilliseconds} ms  ${plan.animation.frames} frames  ${plan.chips.join(' ')}');
        expect(plan.animation.frames, greaterThan(0));
      }
    }
  });
}
