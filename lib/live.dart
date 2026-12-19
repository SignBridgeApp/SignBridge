import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

import 'engine.dart';
import 'pose_view.dart';

/// Cuts a running speech transcript into phrases to sign while the person is still talking. Recognisers keep
/// revising the last words, so those are held back until more words arrive, a pause, or the final result.
class LiveChunker {
  LiveChunker({this.minWords = 4, this.holdBack = 2, this.maxWords = 10});

  final int minWords;
  final int holdBack;
  final int maxWords;
  static const _boundary = {
    'and', 'then', 'but', 'so', 'because', 'after', 'when', 'while', 'if', 'or', 'before', 'until', 'which', 'that',
  };

  int _committed = 0;

  List<String> _words(String text) => text.trim().isEmpty ? const [] : text.trim().split(RegExp(r'\s+'));

  /// New phrases ready to sign after the transcript grew to [text].
  List<String> update(String text, {bool isFinal = false}) {
    final words = _words(text);
    if (_committed > words.length) _committed = words.length;
    final stable = isFinal ? words.length : words.length - holdBack;
    final out = <String>[];
    while (stable - _committed >= (isFinal ? 1 : minWords)) {
      var end = _committed + maxWords < stable ? _committed + maxWords : stable;
      // Break before a conjunction near the end instead of in the middle of a clause.
      if (end < words.length || !isFinal) {
        for (var i = end - 1; i >= end - 3 && i > _committed + 2; i--) {
          if (_boundary.contains(words[i].toLowerCase())) {
            end = i;
            break;
          }
        }
      }
      out.add(words.sublist(_committed, end).join(' '));
      _committed = end;
    }
    if (isFinal) _committed = 0;
    return out;
  }

  /// Everything not yet emitted: called when the speaker pauses.
  List<String> flush(String text) {
    final words = _words(text);
    if (_committed >= words.length) return const [];
    final rest = words.sublist(_committed).join(' ');
    _committed = words.length;
    return [rest];
  }

  void reset() => _committed = 0;
}

/// Turns live speech into a queue of signed phrases played back to back. When the speaker is faster than the
/// signer the queue grows and playback speeds up (up to 2.5x) instead of falling further behind.
class LiveSigner {
  LiveSigner({required this.engine, required this.controller, required this.toEnglish, this.onPlan});

  final SignEngine engine;
  final PoseController controller;
  final Future<String> Function(String spoken) toEnglish;

  /// A phrase starts playing: the plan, its English text, and the words that were said.
  final void Function(SignPlan plan, String english, String spoken)? onPlan;

  final _chunker = LiveChunker();
  final _queue = Queue<(SignPlan, String, String)>();
  Future<void> _order = Future.value();
  Timer? _pause;
  String _text = '';
  bool _disposed = false;
  bool _firstInUtterance = true;

  /// Seconds of signing waiting behind the phrase that is playing.
  double get backlogSeconds =>
      _queue.fold<double>(0, (sum, e) => sum + e.$1.animation.frames / e.$1.animation.fps);

  /// Live playback: phrases play once, back to back.
  void begin() {
    controller
      ..loop = false
      ..onEnd = _pump;
  }

  /// Drops everything waiting and hands the controller back to looping playback (typed text).
  void clear() {
    _pause?.cancel();
    _queue.clear();
    _chunker.reset();
    _text = '';
    _firstInUtterance = true;
    controller
      ..onEnd = null
      ..boost = 1.0
      ..loop = true;
  }

  void onSpeech(String text, {required bool isFinal}) {
    _pause?.cancel();
    _text = text;
    for (final chunk in _chunker.update(text, isFinal: isFinal)) {
      _enqueue(chunk);
    }
    if (isFinal) {
      _text = '';
      _order = _order.then((_) => _firstInUtterance = true);
    } else {
      _pause = Timer(const Duration(milliseconds: 700), finish);
    }
  }

  /// The recogniser session ended: a new one starts counting words from zero.
  void endUtterance() {
    finish();
    _chunker.reset();
    _text = '';
    _order = _order.then((_) => _firstInUtterance = true);
  }

  /// Signs whatever has not been signed yet (a pause, or the user stopped listening).
  void finish() {
    _pause?.cancel();
    for (final chunk in _chunker.flush(_text)) {
      _enqueue(chunk);
    }
  }

  void _enqueue(String spoken) {
    // Translation is async; chaining keeps phrases in the order they were said.
    _order = _order.then((_) async {
      if (_disposed) return;
      try {
        final english = await toEnglish(spoken);
        final first = _firstInUtterance;
        _firstInUtterance = false;
        final plan = engine.plan(english, markPast: first);
        if (plan == null || _disposed) return;
        _queue.add((plan, english, spoken));
        _adapt();
        if (!controller.playing) _pump();
      } catch (_) {
        // A phrase that cannot be translated is skipped; the next one continues.
      }
    });
  }

  void _pump() {
    if (_disposed || controller.playing || _queue.isEmpty) {
      _adapt();
      return;
    }
    final (plan, english, spoken) = _queue.removeFirst();
    controller.load(plan.animation);
    _spelling = _spellingSpeed(plan);
    _adapt();
    if (!kReleaseMode) {
      debugPrint('signbridge: live phrase "$spoken" -> ${plan.chips.join(' ')} '
          '(${(plan.animation.frames / plan.animation.fps).toStringAsFixed(1)} s, behind ${backlogSeconds.toStringAsFixed(1)} s, '
          '${controller.boost.toStringAsFixed(2)}x)');
    }
    onPlan?.call(plan, english, spoken);
  }

  // Fingerspelling is slow clip by clip; real signers spell about twice as fast as the isolated letters play.
  double _spelling = 1.0;

  static double _spellingSpeed(SignPlan plan) {
    final a = plan.animation;
    var letters = 0;
    for (var i = 0; i < a.segments.length; i++) {
      if (a.words[i].startsWith('#')) letters += a.segments[i].$2 - a.segments[i].$1;
    }
    return letters > a.frames / 2 ? 1.6 : 1.0;
  }

  void _adapt() {
    final behind = backlogSeconds;
    controller.boost = ((behind <= 1.5 ? 1.0 : (1 + (behind - 1.5) / 4).clamp(1.0, 2.5)) * _spelling).clamp(1.0, 3.0);
  }

  void dispose() {
    _disposed = true;
    _pause?.cancel();
    controller
      ..onEnd = null
      ..boost = 1.0
      ..loop = true;
  }
}
