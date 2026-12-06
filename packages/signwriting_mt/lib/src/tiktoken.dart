import 'dart:convert';
import 'dart:io' show gzip;
import 'dart:typed_data';

/// Pure Dart port of tiktoken's `cl100k_base` encoder.
///
/// Dart has no possessive quantifiers or inline `(?i:)` groups, so the original pattern is rewritten into an
/// equivalent form (the possessive parts never change what is matched, see the comments below).
class Cl100kTokenizer {
  Cl100kTokenizer._(this._ranks, this._bytesOfRank);

  /// [gzippedRanks] is `cl100k_base.tiktoken` (lines of `base64(token bytes) rank`), gzip compressed.
  factory Cl100kTokenizer.fromGzip(Uint8List gzippedRanks) {
    final text = utf8.decode(gzip.decode(gzippedRanks));
    final ranks = <String, int>{};
    final bytesOfRank = <int, Uint8List>{};
    for (final line in const LineSplitter().convert(text)) {
      if (line.isEmpty) continue;
      final space = line.indexOf(' ');
      final bytes = base64.decode(line.substring(0, space));
      final rank = int.parse(line.substring(space + 1));
      ranks[String.fromCharCodes(bytes)] = rank;
      bytesOfRank[rank] = bytes;
    }
    return Cl100kTokenizer._(ranks, bytesOfRank);
  }

  final Map<String, int> _ranks;
  final Map<int, Uint8List> _bytesOfRank;

  // Original: '(?i:[sdmt]|ll|ve|re)|[^\r\n\p{L}\p{N}]?+\p{L}+|\p{N}{1,3}| ?[^\s\p{L}\p{N}]++[\r\n]*|\s*[\r\n]|\s+(?!\S)|\s+
  static final RegExp _pattern = RegExp(
    r"'(?:[sdmtSDMT]|[lL][lL]|[vV][eE]|[rR][eE])"
    r'|[^\r\n\p{L}\p{N}]?\p{L}+'
    r'|\p{N}{1,3}'
    r'| ?[^\s\p{L}\p{N}]+[\r\n]*'
    r'|\s*[\r\n]'
    r'|\s+(?!\S)'
    r'|\s+',
    unicode: true,
  );

  List<int> encode(String text) {
    final tokens = <int>[];
    for (final match in _pattern.allMatches(text)) {
      final bytes = utf8.encode(match[0]!);
      final whole = _ranks[String.fromCharCodes(bytes)];
      if (whole != null) {
        tokens.add(whole);
      } else {
        tokens.addAll(_bytePairEncode(bytes));
      }
    }
    return tokens;
  }

  List<int> _bytePairEncode(List<int> bytes) {
    final parts = <String>[for (final b in bytes) String.fromCharCode(b)];
    while (parts.length > 1) {
      var best = -1, bestRank = 1 << 30;
      for (var i = 0; i < parts.length - 1; i++) {
        final rank = _ranks[parts[i] + parts[i + 1]];
        if (rank != null && rank < bestRank) {
          bestRank = rank;
          best = i;
        }
      }
      if (best < 0) break;
      parts[best] = parts[best] + parts[best + 1];
      parts.removeAt(best + 1);
    }
    return [for (final p in parts) _ranks[p]!];
  }

  /// `tiktoken.decode([token])`: undecodable bytes become U+FFFD.
  String decodeToken(int token) => utf8.decode(_bytesOfRank[token]!, allowMalformed: true);

  /// Tokens as SignWriting-MT expects them: one string per BPE token with spaces replaced by `Ġ`.
  List<String> pieces(String text) => [for (final t in encode(text)) decodeToken(t).replaceAll(' ', 'Ġ')];
}
