import 'dart:math' as math;
import 'dart:typed_data';

import 'backend.dart';
import 'vocab.dart';

/// Sockeye's `length_ratio_mean + 2 * length_ratio_std` for this model: caps the output at
/// `ceil(factor * source length incl. </s>)` steps.
const lengthFactor = 1.4462363190719616 + 2 * 0.8476478699398606;

/// One decoded step: primary token id followed by the four factor ids.
typedef StepRow = List<int>;

/// Beam search with the same scoring as Sockeye 3 (`beam_search.py`):
/// primary-stream costs, finished hypotheses padded and length-normalised when they finish, factors chosen greedily
/// and not scored. Returns the best hypothesis' step rows up to and including `</s>`.
List<StepRow> beamSearch(
  TranslationBackend backend,
  Int64List sourceIds, {
  int beam = 5,
  int maxLength = 513,
}) {
  final encoded = backend.encode(sourceIds);
  final session = backend.startDecoding(encoded, beam);
  try {
    return _search(session, sourceIds.length, beam, maxLength);
  } finally {
    session.close();
  }
}

List<StepRow> _search(DecoderSession session, int sourceLength, int beam, int maxLength) {
  final maxOut = math.min(maxLength, (lengthFactor * sourceLength).ceil());
  var words = Int64List(beam * 5);
  for (var i = 0; i < words.length; i++) {
    words[i] = bosId;
  }
  var selfKv = [for (var i = 0; i < decoderLayers; i++) Float32List(0)];
  var acc = List<double>.filled(beam, 0);
  var finished = List<bool>.filled(beam, false);
  var lengths = List<int>.filled(beam, 0);
  final history = <(List<int>, List<StepRow>)>[];

  for (var t = 1; t <= maxOut; t++) {
    final out = session.step(words, t - 1, selfKv);
    final vocab = out.logits.length ~/ beam;
    final scores = Float64List(beam * vocab);

    for (var b = 0; b < beam; b++) {
      final o = b * vocab;
      if (finished[b]) {
        for (var v = 0; v < vocab; v++) {
          scores[o + v] = double.infinity;
        }
        scores[o + padId] = acc[b];
        continue;
      }
      var max = double.negativeInfinity;
      for (var v = 0; v < vocab; v++) {
        if (out.logits[o + v] > max) max = out.logits[o + v];
      }
      var sum = 0.0;
      for (var v = 0; v < vocab; v++) {
        sum += math.exp(out.logits[o + v] - max);
      }
      final logSum = math.log(sum);
      for (var v = 0; v < vocab; v++) {
        scores[o + v] = acc[b] + logSum - (out.logits[o + v] - max);
      }
    }

    lengths = [for (var b = 0; b < beam; b++) lengths[b] + (finished[b] ? 0 : 1)];
    for (var b = 0; b < beam; b++) {
      if (!finished[b] && lengths[b] >= maxOut) {
        // Out of room: only </s> may be chosen.
        final keep = scores[b * vocab + eosId];
        for (var v = 0; v < vocab; v++) {
          scores[b * vocab + v] = double.infinity;
        }
        scores[b * vocab + eosId] = keep;
      }
    }
    if (t == 1) {
      for (var i = vocab; i < scores.length; i++) {
        scores[i] = double.infinity;
      }
    }

    final order = List<int>.generate(scores.length, (i) => i)
      ..sort((a, b) {
        final c = scores[a].compareTo(scores[b]);
        return c != 0 ? c : a.compareTo(b);
      });
    final top = order.sublist(0, beam);
    final parent = [for (final i in top) i ~/ vocab];
    final word = [for (final i in top) i % vocab];
    final newAcc = [for (final i in top) scores[i]];

    final wasFinished = [for (final p in parent) finished[p]];
    lengths = [for (final p in parent) lengths[p]];
    acc = newAcc;
    finished = [for (final w in word) w == padId || w == eosId];
    for (var b = 0; b < beam; b++) {
      // Hypotheses that just finished are length-normalised, which is what ranks them against unfinished ones.
      if (finished[b] && !wasFinished[b]) acc[b] = acc[b] / lengths[b];
    }

    final rows = <StepRow>[];
    words = Int64List(beam * 5);
    for (var b = 0; b < beam; b++) {
      final row = [word[b], for (var f = 0; f < factorCount; f++) _argmax(out.factorLogits[f], parent[b], beam)];
      rows.add(row);
      for (var j = 0; j < 5; j++) {
        words[b * 5 + j] = row[j];
      }
    }
    history.add((parent, rows));
    if (finished.every((f) => f)) break;
    selfKv = [for (final kv in out.selfKv) _reorder(kv, beam, parent)];
  }

  var best = 0;
  for (var b = 1; b < beam; b++) {
    if (acc[b] < acc[best]) best = b;
  }
  final rows = <StepRow>[];
  for (final (parent, stepRows) in history.reversed) {
    rows.add(stepRows[best]);
    best = parent[best];
  }
  return rows.reversed.toList();
}

int _argmax(Float32List logits, int row, int beam) {
  final size = logits.length ~/ beam;
  var best = 0;
  var bestValue = double.negativeInfinity;
  for (var i = 0; i < size; i++) {
    final v = logits[row * size + i];
    if (v > bestValue) {
      bestValue = v;
      best = i;
    }
  }
  return best;
}

Float32List _reorder(Float32List kv, int beam, List<int> parent) {
  final steps = kv.length ~/ (beam * kvWidth);
  final out = Float32List(kv.length);
  for (var t = 0; t < steps; t++) {
    for (var b = 0; b < beam; b++) {
      out.setRange((t * beam + b) * kvWidth, (t * beam + b + 1) * kvWidth, kv, (t * beam + parent[b]) * kvWidth);
    }
  }
  return out;
}

/// Sockeye emits each word's factors one step late; shift them back and drop `</s>`
/// (`sockeye.inference._unshift_target_factors`). Returns token rows of primary + 4 factor strings.
List<List<String>> unshift(List<StepRow> steps, List<List<String>> targetVocab) {
  final rows = <List<String>>[];
  for (var t = 0; t < steps.length; t++) {
    if (steps[t][0] == eosId) break;
    final factors = t + 1 < steps.length ? steps[t + 1].sublist(1) : List.filled(factorCount, eosId);
    final ids = [steps[t][0], ...factors];
    rows.add([for (var i = 0; i < 5; i++) targetVocab[i][ids[i]]]);
  }
  return rows;
}
