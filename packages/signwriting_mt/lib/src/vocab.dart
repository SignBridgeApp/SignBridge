import 'dart:convert';

/// Sockeye special ids.
const padId = 0, unkId = 1, bosId = 2, eosId = 3;

/// Python's `str.split()` splits on any Unicode whitespace; Sockeye does this to its input, which silently drops
/// whitespace-only BPE tokens such as "\n".
final RegExp _pythonWhitespace = RegExp(r'[ \t\n\v\f\r\x1c-\x1f\x85\xa0\u1680\u2000-\u200a\u2028\u2029\u202f\u205f\u3000]+');

List<String> pythonSplit(String text) => text.split(_pythonWhitespace).where((s) => s.isNotEmpty).toList();

class Vocabularies {
  Vocabularies(String sourceJson, String targetJson) {
    final src = List<String>.from(jsonDecode(sourceJson) as List);
    for (var i = 0; i < src.length; i++) {
      _source[src[i]] = i;
    }
    target = [
      for (final v in jsonDecode(targetJson) as List) List<String>.from(v as List),
    ];
  }

  final Map<String, int> _source = {};

  /// Index 0 is the primary stream, 1-4 are the target factors.
  late final List<List<String>> target;

  int get targetSize => target[0].length;
  List<int> get factorSizes => [for (final t in target.skip(1)) t.length];

  /// Source ids for already tokenised input, with `</s>` appended.
  List<int> sourceIds(Iterable<String> tokens) => [for (final t in tokens) _source[t] ?? unkId, eosId];
}
