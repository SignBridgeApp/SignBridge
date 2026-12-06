import 'dart:convert';
import 'dart:io' show gzip;
import 'dart:math' as math;
import 'dart:typed_data';

/// Port of NLTK's `PerceptronTagger` (averaged perceptron, Penn Treebank tags). Same features, same tie-breaking,
/// weights exported by `tools/glosser_data/export_tagger.py`.
class PosTagger {
  PosTagger._(this._classes, this._tagdict, this._classIds, this._weights);

  factory PosTagger.fromGzip(Uint8List gzipped) {
    final data = jsonDecode(utf8.decode(gzip.decode(gzipped))) as Map<String, dynamic>;
    final classes = List<String>.from(data['classes'] as List);
    final tagdict = Map<String, String>.from(data['tagdict'] as Map);
    final classIds = <Int16List>[];
    final weights = <Float32List>[];
    final index = <String, int>{};
    for (final entry in (data['features'] as Map<String, dynamic>).entries) {
      final pairs = entry.value as List;
      index[entry.key] = classIds.length;
      classIds.add(Int16List.fromList([for (final p in pairs) (p as List)[0] as int]));
      weights.add(Float32List.fromList([for (final p in pairs) ((p as List)[1] as num).toDouble()]));
    }
    return PosTagger._(classes, tagdict, classIds, weights).._featureIndex.addAll(index);
  }

  final List<String> _classes;
  final Map<String, String> _tagdict;
  final List<Int16List> _classIds;
  final List<Float32List> _weights;
  final Map<String, int> _featureIndex = {};

  static const _start = ['-START-', '-START2-'];
  static const _end = ['-END-', '-END2-'];

  static String _normalize(String word) {
    if (word.contains('-') && word[0] != '-') return '!HYPHEN';
    if (RegExp(r'^[0-9]{4}$').hasMatch(word)) return '!YEAR';
    if (word.isNotEmpty && RegExp(r'^[0-9]').hasMatch(word)) return '!DIGITS';
    return word.toLowerCase();
  }

  static String _last3(String s) {
    final runes = s.runes.toList();
    return String.fromCharCodes(runes.sublist(math.max(0, runes.length - 3)));
  }

  /// Penn Treebank tag for every token, e.g. `["I", "want", "to", "go"]` gives `PRP VBP TO VB`.
  List<String> tag(List<String> tokens) {
    var prev = _start[0], prev2 = _start[1];
    final context = [..._start, for (final t in tokens) _normalize(t), ..._end];
    final scores = Float64List(_classes.length);
    final out = <String>[];
    for (var i = 0; i < tokens.length; i++) {
      final word = tokens[i];
      var tag = _tagdict[word];
      if (tag == null) {
        final c = i + _start.length;
        final features = [
          'bias',
          'i suffix ${_last3(word)}',
          'i pref1 ${word.isEmpty ? '' : String.fromCharCode(word.runes.first)}',
          'i-1 tag $prev',
          'i-2 tag $prev2',
          'i tag+i-2 tag $prev $prev2',
          'i word ${context[c]}',
          'i-1 tag+i word $prev ${context[c]}',
          'i-1 word ${context[c - 1]}',
          'i-1 suffix ${_last3(context[c - 1])}',
          'i-2 word ${context[c - 2]}',
          'i+1 word ${context[c + 1]}',
          'i+1 suffix ${_last3(context[c + 1])}',
          'i+2 word ${context[c + 2]}',
        ];
        scores.fillRange(0, scores.length, 0);
        for (final f in features) {
          final id = _featureIndex[f];
          if (id == null) continue;
          final classes = _classIds[id], w = _weights[id];
          for (var k = 0; k < classes.length; k++) {
            scores[classes[k]] += w[k];
          }
        }
        // max by (score, label): classes are sorted, so a later class wins ties.
        var best = 0;
        for (var k = 1; k < _classes.length; k++) {
          if (scores[k] >= scores[best]) best = k;
        }
        tag = _classes[best];
      }
      out.add(tag);
      prev2 = prev;
      prev = tag;
    }
    return out;
  }
}
