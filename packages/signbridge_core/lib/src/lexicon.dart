import 'dart:convert';
import 'dart:io' show ZLibCodec;
import 'dart:typed_data';

/// A sign (or part of one) as flat typed arrays: `xy[(frame * points + point) * 2 + axis]`.
class PoseClip {
  PoseClip(this.frames, this.points, this.xy, this.visible);

  final int frames;
  final int points;
  final Float32List xy;
  final Uint8List visible;
}

class LexiconEntry {
  const LexiconEntry({
    required this.word,
    required this.offset,
    required this.length,
    required this.frames,
    required this.spanStart,
    required this.spanEnd,
    required this.source,
  });

  final String word;
  final int offset;
  final int length;
  final int frames;
  final int spanStart;
  final int spanEnd;
  final String source;
}

class PoseComponent {
  const PoseComponent(this.name, this.start, this.count, this.limbs);

  final String name;
  final int start;
  final int count;

  /// Pairs of point indices local to this component.
  final List<List<int>> limbs;
}

/// Reads `lexicon.bin` / `lexicon.json` written by `tools/build_lexicon.py`.
class Lexicon {
  Lexicon(Uint8List binary, String headerJson) : _bin = binary {
    final h = jsonDecode(headerJson) as Map<String, dynamic>;
    fps = (h['fps'] as num).toInt();
    scale = (h['scale'] as num).toDouble();
    pointNames = List<String>.from(h['points'] as List);
    components = [
      for (final c in h['components'] as List)
        PoseComponent(
          c['name'] as String,
          c['start'] as int,
          c['count'] as int,
          [for (final l in c['limbs'] as List) List<int>.from(l as List)],
        ),
    ];
    for (final e in h['entries'] as List) {
      final entry = LexiconEntry(
        word: e['w'] as String,
        offset: e['o'] as int,
        length: e['n'] as int,
        frames: e['f'] as int,
        spanStart: e['s'] as int,
        spanEnd: e['e'] as int,
        source: e['src'] as String,
      );
      _entries[entry.word] = entry;
    }
    for (var i = 0; i < pointNames.length; i++) {
      _index[pointNames[i]] = i;
    }
  }

  final Uint8List _bin;
  final Map<String, LexiconEntry> _entries = {};
  final Map<String, int> _index = {};
  final Map<String, PoseClip> _cache = {};

  late final int fps;
  late final double scale;
  late final List<String> pointNames;
  late final List<PoseComponent> components;

  int get points => pointNames.length;
  Iterable<String> get words => _entries.keys;
  bool contains(String word) => _entries.containsKey(word);
  LexiconEntry? entry(String word) => _entries[word];

  int pointIndex(String name) => _index[name]!;

  PoseComponent component(String name) => components.firstWhere((c) => c.name == name);

  /// Decodes a sign. Decoded clips are cached because stitching reads them repeatedly.
  PoseClip clip(String word) => _cache.putIfAbsent(word, () => _decode(_entries[word]!));

  PoseClip _decode(LexiconEntry e) {
    final raw = Uint8List.fromList(ZLibCodec().decode(Uint8List.sublistView(_bin, e.offset, e.offset + e.length)));
    final p = points, f = e.frames;
    final bd = ByteData.sublistView(raw);
    final xy = Float32List(f * p * 2);
    for (var pt = 0; pt < p; pt++) {
      for (var axis = 0; axis < 2; axis++) {
        var acc = 0;
        final base = (pt * 2 + axis) * f;
        for (var t = 0; t < f; t++) {
          acc = (acc + bd.getInt16((base + t) * 2, Endian.little)).toSigned(16);
          xy[(t * p + pt) * 2 + axis] = acc / scale;
        }
      }
    }
    final bitsOffset = p * 2 * f * 2;
    final visible = Uint8List(f * p);
    for (var i = 0; i < f * p; i++) {
      visible[i] = (raw[bitsOffset + (i >> 3)] >> (i & 7)) & 1;
    }
    return PoseClip(f, p, xy, visible);
  }
}
