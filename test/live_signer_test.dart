import 'package:flutter_test/flutter_test.dart';
import 'package:signbridge/engine.dart';
import 'package:signbridge/live.dart';
import 'package:signbridge/pose_view.dart';

// Speech at a real pace (about 150 words a minute) fed through the whole live pipeline with a simulated clock.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const talk = 'so yesterday I went to the market with my brother and we bought some fresh vegetables then we came home '
      'and cooked dinner for the whole family after that we watched a movie and my mother told us about her trip to '
      'the mountains last summer it was really beautiful and she wants to go again next year with all of us';

  test('keeps up with 150 words per minute and never queues unboundedly', () async {
    final engine = await SignEngine.load();
    final player = PoseController();
    final plans = <String>[];
    var t = 0.0;
    var lastStart = 0.0;
    var doneAt = 0.0;
    final signer = LiveSigner(
      engine: engine,
      controller: player,
      toEnglish: (s) async => s,
      onPlan: (plan, english, spoken) {
        plans.add(spoken);
        lastStart = t;
        // ignore: avoid_print
        print('t=${t.toStringAsFixed(1)} ${plan.animation.frames / plan.animation.fps} s, ${plan.animation.words.length} signs: ${plan.chips.join(' ')}');
      },
    )..begin();

    final words = talk.split(' ');
    var said = 0;
    var maxBacklog = 0.0;
    var maxBoost = 1.0;
    const dt = 0.05;
    // 2.5 words a second, partial results grow word by word, final result at the end.
    while (t < 60) {
      final target = (t * 2.5).floor().clamp(0, words.length);
      if (target > said) {
        said = target;
        signer.onSpeech(words.take(said).join(' '), isFinal: said == words.length);
      }
      await Future<void>.delayed(Duration.zero);
      player.advance(dt);
      if (player.playing || signer.backlogSeconds > 0) doneAt = t;
      if (signer.backlogSeconds > maxBacklog) maxBacklog = signer.backlogSeconds;
      if (player.boost > maxBoost) maxBoost = player.boost;
      t += dt;
    }
    final spoken = plans.join(' ').split(' ').length;
    // ignore: avoid_print
    print('phrases ${plans.length}, words signed $spoken of ${words.length}, max backlog ${maxBacklog.toStringAsFixed(1)} s, '
        'max boost ${maxBoost.toStringAsFixed(2)}x, finished at ${player.playing ? 'still playing' : 'idle'}');
    // ignore: avoid_print
    print('last phrase started at ${lastStart.toStringAsFixed(1)} s; speech ended at ${(words.length / 2.5).toStringAsFixed(1)} s; signing ended at ${doneAt.toStringAsFixed(1)} s');
    expect(spoken, words.length);
    expect(plans.first.split(' ').length, lessThanOrEqualTo(10));
    expect(player.playing, isFalse);
    signer.dispose();
  });
}
