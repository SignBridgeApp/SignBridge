import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'fsw_parse.dart';

const _package = 'signwriting_mt';
const _fontSize = 30.0;

/// Draws one sign with the Sutton SignWriting fonts: fill glyphs, then line glyphs, at each symbol's position.
class _SignPainter extends CustomPainter {
  _SignPainter(this.sign, this.lineColor, this.fillColor, this.scale);

  final FswSign sign;
  final Color lineColor;
  final Color fillColor;
  final double scale;

  TextPainter _glyph(String text, String family, Color color) => TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(fontFamily: family, package: _package, fontSize: _fontSize, color: color, height: 1),
        ),
        textDirection: TextDirection.ltr,
      )..layout();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(scale);
    final dx = sign.minX, dy = sign.minY;
    for (final s in sign.symbols) {
      final at = Offset((s.x - dx).toDouble(), (s.y - dy).toDouble());
      _glyph(s.fillGlyph, 'SuttonSignWritingFill', fillColor).paint(canvas, at);
      _glyph(s.lineGlyph, 'SuttonSignWritingLine', lineColor).paint(canvas, at);
    }
  }

  @override
  bool shouldRepaint(_SignPainter old) =>
      old.sign != sign || old.lineColor != lineColor || old.fillColor != fillColor || old.scale != scale;
}

Future<SymbolSizes>? _sizes;

Future<SymbolSizes> _loadSizes() => _sizes ??= rootBundle
    .load('packages/$_package/assets/symbol_sizes.bin')
    .then((d) => SymbolSizes(d.buffer.asUint8List(d.offsetInBytes, d.lengthInBytes)));

/// A row of signs scaled to [height], scrolling horizontally. [fillColor] should match the surface behind it so
/// overlapping symbols hide what is under them.
class SignWritingStrip extends StatelessWidget {
  const SignWritingStrip({
    super.key,
    required this.fsw,
    required this.lineColor,
    required this.fillColor,
    this.height = 96,
    this.gap = 12,
    this.padding = const EdgeInsets.symmetric(horizontal: 16),
  });

  final String fsw;
  final Color lineColor;
  final Color fillColor;
  final double height;
  final double gap;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final signs = parseFsw(fsw);
    return SizedBox(
      height: height,
      child: FutureBuilder<SymbolSizes>(
        future: _loadSizes(),
        builder: (context, snapshot) {
          final sizes = snapshot.data;
          if (sizes == null) return const SizedBox.shrink();
          return ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: padding,
            itemCount: signs.length,
            separatorBuilder: (_, _) => SizedBox(width: gap),
            itemBuilder: (_, i) {
              final sign = signs[i];
              final (w, h) = sign.size(sizes);
              final scale = height / h;
              return ClipRect(
                child: CustomPaint(
                  size: Size(w * scale, height),
                  painter: _SignPainter(sign, lineColor, fillColor, scale),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
