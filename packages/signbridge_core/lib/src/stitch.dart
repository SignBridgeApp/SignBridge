import 'dart:math' as math;
import 'dart:typed_data';

import 'lexicon.dart';

/// A stitched sentence. `xy[(frame * points + point) * 2 + axis]`, shoulder width = 1 unit, y grows downwards.
class SignAnimation {
  SignAnimation({
    required this.frames,
    required this.points,
    required this.fps,
    required this.xy,
    required this.visible,
    required this.segments,
    required this.words,
  });

  final int frames;
  final int points;
  final int fps;
  final Float32List xy;
  final Uint8List visible;

  /// Half-open frame range of each requested word, same order as [words].
  final List<(int, int)> segments;
  final List<String> words;

  double get seconds => frames / fps;

  /// Index into [words] that is active at [frame]; the join before a word belongs to the previous word.
  int wordAt(int frame) {
    for (var i = segments.length - 1; i >= 0; i--) {
      if (frame >= segments[i].$1) return i;
    }
    return 0;
  }
}

class _Seq {
  _Seq(this.frames, this.points, this.xy, this.vis);

  final int frames;
  final int points;
  final Float64List xy;
  final Uint8List vis;

  factory _Seq.fromClip(PoseClip c) =>
      _Seq(c.frames, c.points, Float64List.fromList(c.xy), Uint8List.fromList(c.visible));

  _Seq slice(int from, int to) => _Seq(
        to - from,
        points,
        Float64List.sublistView(xy, from * points * 2, to * points * 2),
        Uint8List.sublistView(vis, from * points, to * points),
      );

  static _Seq concat(List<_Seq> parts) {
    final p = parts.first.points;
    final total = parts.fold<int>(0, (s, e) => s + e.frames);
    final xy = Float64List(total * p * 2);
    final vis = Uint8List(total * p);
    var at = 0;
    for (final s in parts) {
      xy.setRange(at * p * 2, (at + s.frames) * p * 2, s.xy);
      vis.setRange(at * p, (at + s.frames) * p, s.vis);
      at += s.frames;
    }
    return _Seq(total, p, xy, vis);
  }
}

/// Joins sign clips into one fluent animation. Mirrors `tools/reference_stitch.py`.
class Stitcher {
  Stitcher(this.lexicon, {this.maxSignSeconds = 0.8}) {
    final lw = lexicon.pointIndex('LEFT_HAND_LANDMARKS/WRIST');
    final rw = lexicon.pointIndex('RIGHT_HAND_LANDMARKS/WRIST');
    for (var i = 0; i < 21; i++) {
      _isHand[lw + i] = 1;
      _isHand[rw + i] = 1;
    }
    final face = lexicon.component('FACE_LANDMARKS');
    _faceStart = face.start;
    _faceEnd = face.start + face.count;
    _wrists = [
      for (final h in ['LEFT', 'RIGHT'])
        (lexicon.pointIndex('${h}_HAND_LANDMARKS/WRIST'), lexicon.pointIndex('POSE_LANDMARKS/${h}_WRIST')),
    ];
  }

  final Lexicon lexicon;
  final double maxSignSeconds;

  late final Uint8List _isHand = Uint8List(lexicon.points);
  late final int _faceStart;
  late final int _faceEnd;
  late final List<(int, int)> _wrists;

  static const _fps = 30;
  // scipy.signal.butter(4, 6 / (30 / 2)) and scipy.signal.lfilter_zi of it.
  static const _b = [
    0.046582906636443676,
    0.1863316265457747,
    0.27949743981866204,
    0.1863316265457747,
    0.046582906636443676,
  ];
  static const _a = [
    1.0,
    -0.7820951980233375,
    0.6799785269162995,
    -0.18267569775303227,
    0.030118875043169235,
  ];
  static const _zi = [0.9534170933635562, -0.015009731205555987, 0.3854713558920814, 0.01646403159327444];
  static const _padlen = 15;

  SignAnimation stitch(List<String> words) {
    if (words.isEmpty) throw ArgumentError('No words to stitch');
    final n = words.length;
    final maxFrames = maxSignSeconds > 0 ? (maxSignSeconds * _fps).round() : 0;
    final proc = <_Seq>[
      for (var i = 0; i < n; i++) _processSign(words[i], i == 0, i == n - 1, maxFrames),
    ];

    final parts = <_Seq>[];
    final segments = <(int, int)>[];
    var start = 0, total = 0;
    for (var i = 0; i < n; i++) {
      int end, next = 0;
      if (i < n - 1) {
        final c = _connectionPoint(proc[i], proc[i + 1]);
        end = c.$1 + 1;
        next = c.$2;
      } else {
        end = proc[i].frames;
      }
      final seg = proc[i].slice(start, end);
      segments.add((total, total + seg.frames));
      parts.add(seg);
      total += seg.frames;
      if (i < n - 1) {
        final gap = _hermiteGap(seg, proc[i + 1].slice(next, proc[i + 1].frames));
        parts.add(gap);
        total += gap.frames;
      }
      start = next;
    }

    final all = _Seq.concat(parts);
    _filterRuns(all);
    _correctWrists(all);
    for (var i = 0; i < all.vis.length; i++) {
      if (all.vis[i] == 0) {
        all.xy[i * 2] = 0;
        all.xy[i * 2 + 1] = 0;
      }
    }
    return SignAnimation(
      frames: all.frames,
      points: all.points,
      fps: _fps,
      xy: Float32List.fromList(all.xy),
      visible: all.vis,
      segments: segments,
      words: List.of(words),
    );
  }

  _Seq _processSign(String word, bool first, bool last, int maxFrames) {
    final entry = lexicon.entry(word)!;
    final clip = _Seq.fromClip(lexicon.clip(word));
    final s = math.max(0, math.min(entry.spanStart, clip.frames - 1));
    final e = math.max(s + 1, math.min(entry.spanEnd, clip.frames));
    var sign = clip.slice(s, e);
    if (maxFrames > 0 && sign.frames > maxFrames) sign = _resample(sign, maxFrames);
    return _Seq.concat([
      if (first && s > 0) clip.slice(0, s),
      sign,
      if (last && e < clip.frames) clip.slice(e, clip.frames),
    ]);
  }

  _Seq _resample(_Seq src, int n) {
    final f = src.frames, p = src.points;
    if (n == f || f < 2) return src;
    final xy = Float64List(n * p * 2);
    final vis = Uint8List(n * p);
    for (var j = 0; j < n; j++) {
      final t = n > 1 ? j * (f - 1) / (n - 1) : 0.0;
      final a = math.min(t.floor(), f - 2);
      final w = t - a;
      for (var k = 0; k < p; k++) {
        final va = src.vis[a * p + k] == 1, vb = src.vis[(a + 1) * p + k] == 1;
        final o = j * p + k;
        if (va && vb) {
          for (var d = 0; d < 2; d++) {
            xy[o * 2 + d] = src.xy[(a * p + k) * 2 + d] * (1 - w) + src.xy[((a + 1) * p + k) * 2 + d] * w;
          }
          vis[o] = 1;
        } else if (va && w < 0.5) {
          xy[o * 2] = src.xy[(a * p + k) * 2];
          xy[o * 2 + 1] = src.xy[(a * p + k) * 2 + 1];
          vis[o] = 1;
        } else if (vb && w >= 0.5) {
          xy[o * 2] = src.xy[((a + 1) * p + k) * 2];
          xy[o * 2 + 1] = src.xy[((a + 1) * p + k) * 2 + 1];
          vis[o] = 1;
        }
      }
    }
    return _Seq(n, p, xy, vis);
  }

  /// Frame pair (end of [s1], start of [s2]) with the smallest distance over hands and body.
  (int, int) _connectionPoint(_Seq s1, _Seq s2) {
    const window = 0.3;
    final p = s1.points;
    final p1 = math.min(window * _fps, s1.frames * window).ceil();
    final p2 = math.min(window * _fps, s2.frames * window).ceil();
    final base = s1.frames - p1;
    var best = double.infinity;
    var bi = 0, bj = 0;
    for (var i = 0; i < p1; i++) {
      for (var j = 0; j < p2; j++) {
        var tot = 0.0, acc = 0.0;
        for (var k = 0; k < p; k++) {
          if (k >= _faceStart && k < _faceEnd) continue;
          if (s1.vis[(base + i) * p + k] == 0 || s2.vis[j * p + k] == 0) continue;
          final dx = s1.xy[((base + i) * p + k) * 2] - s2.xy[(j * p + k) * 2];
          final dy = s1.xy[((base + i) * p + k) * 2 + 1] - s2.xy[(j * p + k) * 2 + 1];
          acc += dx * dx + dy * dy;
          tot += 1;
        }
        if (tot > 0) {
          final d = math.sqrt(acc / tot);
          if (d < best) {
            best = d;
            bi = i;
            bj = j;
          }
        }
      }
    }
    return (base + bi, bj);
  }

  _Seq _hermiteGap(_Seq a, _Seq b) {
    final p = a.points;
    final la = (a.frames - 1) * p;
    var travel = -1.0;
    final both = Uint8List(p);
    for (var k = 0; k < p; k++) {
      if (a.vis[la + k] == 1 && b.vis[k] == 1) {
        both[k] = 1;
        if (_isHand[k] == 1) {
          final dx = a.xy[(la + k) * 2] - b.xy[k * 2];
          final dy = a.xy[(la + k) * 2 + 1] - b.xy[k * 2 + 1];
          travel = math.max(travel, math.sqrt(dx * dx + dy * dy));
        }
      }
    }
    final n = travel < 0 ? 2 : math.min(8, math.max(2, (travel / 0.12).round()));
    final xy = Float64List(n * p * 2);
    final vis = Uint8List(n * p);
    for (var k = 0; k < p; k++) {
      if (both[k] == 0) continue;
      for (var d = 0; d < 2; d++) {
        final pa = a.xy[(la + k) * 2 + d], pb = b.xy[k * 2 + d];
        var ta = 0.0, tb = 0.0;
        if (a.frames > 1 && a.vis[la - p + k] == 1) ta = (pa - a.xy[(la - p + k) * 2 + d]) * (n + 1);
        if (b.frames > 1 && b.vis[p + k] == 1) tb = (b.xy[(p + k) * 2 + d] - pb) * (n + 1);
        for (var s = 1; s <= n; s++) {
          final t = s / (n + 1);
          final t2 = t * t, t3 = t2 * t;
          xy[((s - 1) * p + k) * 2 + d] =
              (2 * t3 - 3 * t2 + 1) * pa + (t3 - 2 * t2 + t) * ta + (-2 * t3 + 3 * t2) * pb + (t3 - t2) * tb;
          vis[(s - 1) * p + k] = 1;
        }
      }
    }
    return _Seq(n, p, xy, vis);
  }

  /// Low-pass every visible run of every non-face point (the face keeps its fast mouthing).
  void _filterRuns(_Seq s) {
    final p = s.points, f = s.frames;
    final buf = Float64List(f);
    final out = Float64List(f);
    for (var k = 0; k < p; k++) {
      if (k >= _faceStart && k < _faceEnd) continue;
      var t = 0;
      while (t < f) {
        if (s.vis[t * p + k] == 0) {
          t++;
          continue;
        }
        var e = t;
        while (e < f && s.vis[e * p + k] == 1) {
          e++;
        }
        final len = e - t;
        if (len >= 3) {
          for (var d = 0; d < 2; d++) {
            for (var i = 0; i < len; i++) {
              buf[i] = s.xy[((t + i) * p + k) * 2 + d];
            }
            if (len > _padlen) {
              _filtfilt(buf, len, out);
            } else {
              _savgol3(buf, len, out);
            }
            for (var i = 0; i < len; i++) {
              s.xy[((t + i) * p + k) * 2 + d] = out[i];
            }
          }
        }
        t = e;
      }
    }
  }

  /// scipy.signal.savgol_filter(x, 3, 1) including its polynomial-fit edge handling.
  void _savgol3(Float64List x, int n, Float64List out) {
    out[0] = (5 * x[0] + 2 * x[1] - x[2]) / 6;
    for (var i = 1; i < n - 1; i++) {
      out[i] = (x[i - 1] + x[i] + x[i + 1]) / 3;
    }
    out[n - 1] = (-x[n - 3] + 2 * x[n - 2] + 5 * x[n - 1]) / 6;
  }

  void _lfilter(Float64List x, int n, double zScale, Float64List y) {
    var z0 = _zi[0] * zScale, z1 = _zi[1] * zScale, z2 = _zi[2] * zScale, z3 = _zi[3] * zScale;
    for (var i = 0; i < n; i++) {
      final xi = x[i];
      final o = _b[0] * xi + z0;
      z0 = _b[1] * xi + z1 - _a[1] * o;
      z1 = _b[2] * xi + z2 - _a[2] * o;
      z2 = _b[3] * xi + z3 - _a[3] * o;
      z3 = _b[4] * xi - _a[4] * o;
      y[i] = o;
    }
  }

  /// Zero-phase Butterworth with odd edge extension, equivalent to scipy.signal.filtfilt.
  void _filtfilt(Float64List x, int n, Float64List out) {
    final m = n + 2 * _padlen;
    final ext = Float64List(m);
    for (var i = 0; i < _padlen; i++) {
      ext[i] = 2 * x[0] - x[_padlen - i];
      ext[_padlen + n + i] = 2 * x[n - 1] - x[n - 2 - i];
    }
    for (var i = 0; i < n; i++) {
      ext[_padlen + i] = x[i];
    }
    final fwd = Float64List(m);
    _lfilter(ext, m, ext[0], fwd);
    final rev = Float64List(m);
    for (var i = 0; i < m; i++) {
      rev[i] = fwd[m - 1 - i];
    }
    final back = Float64List(m);
    _lfilter(rev, m, rev[0], back);
    for (var i = 0; i < n; i++) {
      out[i] = back[m - 1 - (_padlen + i)];
    }
  }

  void _correctWrists(_Seq s) {
    final p = s.points;
    for (final (hw, bw) in _wrists) {
      for (var t = 0; t < s.frames; t++) {
        if (s.vis[t * p + hw] == 1) {
          s.xy[(t * p + bw) * 2] = s.xy[(t * p + hw) * 2];
          s.xy[(t * p + bw) * 2 + 1] = s.xy[(t * p + hw) * 2 + 1];
          s.vis[t * p + bw] = 1;
        }
      }
    }
  }
}
