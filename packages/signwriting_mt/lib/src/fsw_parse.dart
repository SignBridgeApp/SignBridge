import 'dart:typed_data';

/// A symbol of a sign: its key (e.g. `S14c20`) and top-left position.
class FswSymbol {
  const FswSymbol(this.key, this.x, this.y);

  final String key;
  final int x;
  final int y;

  /// `signwriting.formats.fsw_to_swu.key2id`
  int get id {
    final base = int.parse(key.substring(1, 4), radix: 16);
    final fill = int.parse(key[4], radix: 16);
    final rotation = int.parse(key[5], radix: 16);
    return ((base - 0x100) * 96) + (fill * 16) + rotation + 1;
  }

  /// Code points in the Sutton SignWriting Line and Fill fonts.
  String get lineGlyph => String.fromCharCode(id + 0xF0000);
  String get fillGlyph => String.fromCharCode(id + 0x100000);
}

/// Rendered size of every symbol, from `assets/symbol_sizes.bin` (see tools/signwriting_export).
class SymbolSizes {
  SymbolSizes(this._bytes);

  final Uint8List _bytes;

  (int, int) of(FswSymbol symbol) {
    final i = (symbol.id - 1) * 2;
    return i + 1 < _bytes.length ? (_bytes[i], _bytes[i + 1]) : (30, 30);
  }
}

class FswSign {
  const FswSign(this.box, this.boxX, this.boxY, this.symbols);

  /// `M`, `L`, `R` or `B`: which lane the sign belongs to.
  final String box;
  final int boxX;
  final int boxY;
  final List<FswSymbol> symbols;

  int get minX => symbols.map((s) => s.x).reduce((a, b) => a < b ? a : b);
  int get minY => symbols.map((s) => s.y).reduce((a, b) => a < b ? a : b);

  /// Rendered size of the tight box around the symbols (the model's own `M500x500` box is not meaningful).
  (double, double) size(SymbolSizes sizes) {
    var maxX = 0, maxY = 0;
    for (final s in symbols) {
      final (w, h) = sizes.of(s);
      if (s.x + w > maxX) maxX = s.x + w;
      if (s.y + h > maxY) maxY = s.y + h;
    }
    return ((maxX - minX).toDouble(), (maxY - minY).toDouble());
  }
}

final RegExp _sign = RegExp(r'([BLMR])(\d{3})x(\d{3})((?:S[0-9a-f]{5}\d{3}x\d{3})*)');
final RegExp _symbol = RegExp(r'(S[0-9a-f]{5})(\d{3})x(\d{3})');

/// Parses a (possibly multi-sign) FSW string. Signs without symbols are skipped.
List<FswSign> parseFsw(String fsw) {
  final signs = <FswSign>[];
  for (final m in _sign.allMatches(fsw)) {
    final symbols = [
      for (final s in _symbol.allMatches(m[4]!)) FswSymbol(s[1]!, int.parse(s[2]!), int.parse(s[3]!)),
    ];
    if (symbols.isEmpty) continue;
    signs.add(FswSign(m[1]!, int.parse(m[2]!), int.parse(m[3]!), symbols));
  }
  return signs;
}
