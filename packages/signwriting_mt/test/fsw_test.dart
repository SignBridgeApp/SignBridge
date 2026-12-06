import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:signwriting_mt/signwriting_mt.dart';

void main() {
  test('sign size comes from the symbols', () {
    final sizes = SymbolSizes(Uint8List.fromList(List.filled(62592 * 2, 10)));
    final sign = parseFsw('M500x500S10610487x476S20600501x496').single;
    expect(sign.size(sizes), (24.0, 30.0)); // x 487..511, y 476..506
  });

  test('parses two signs', () {
    final signs = parseFsw('M500x500S10610487x476S20600501x496 M510x520S14c20489x524');
    expect(signs.length, 2);
    expect(signs[0].symbols.map((s) => s.key), ['S10610', 'S20600']);
    expect(signs[0].minX, 487);
    expect(signs[1].boxX, 510);
  });

  test('symbol ids match signwriting key2id', () {
    // key2id('S14c20') = (0x14c-0x100)*96 + 2*16 + 0 + 1
    expect(const FswSymbol('S14c20', 0, 0).id, 76 * 96 + 33);
    expect(const FswSymbol('S10000', 0, 0).id, 1);
    expect(const FswSymbol('S10000', 0, 0).lineGlyph.runes.single, 0xF0001);
    expect(const FswSymbol('S10000', 0, 0).fillGlyph.runes.single, 0x100001);
  });
}
