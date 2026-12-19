import 'dart:ui' show PointMode;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:signbridge_core/signbridge_core.dart';

/// Plays a [SignAnimation]. With a [TickerProvider] it runs itself; without one (a background service has no
/// frames) the owner calls [advance]. Frames are painted live, nothing is rasterised or encoded.
class PoseController extends ChangeNotifier {
  PoseController([TickerProvider? vsync]) {
    _ticker = vsync?.createTicker(_onTick);
  }

  Ticker? _ticker;
  SignAnimation? _animation;
  Duration _last = Duration.zero;
  double _position = 0;
  bool playing = false;

  /// The user's choice (0.5x to 1.5x).
  double speed = 1.0;

  /// Added on top of [speed] by live mode to catch up when speech outruns the signing.
  double boost = 1.0;

  /// Loop the animation (typed text) or stop on the last frame and call [onEnd] (live mode).
  bool loop = true;
  VoidCallback? onEnd;

  void setSpeed(double value) {
    speed = value;
    notifyListeners();
  }

  int _frame = 0;

  SignAnimation? get animation => _animation;
  int get frame => _frame;

  void load(SignAnimation? animation, {bool autoplay = true}) {
    _animation = animation;
    _position = 0;
    _frame = 0;
    if (animation != null && autoplay) {
      play();
    } else {
      pause();
    }
    notifyListeners();
  }

  void play() {
    final a = _animation;
    if (a == null) return;
    if (_position >= a.frames - 1) _position = 0;
    playing = true;
    _last = Duration.zero;
    final t = _ticker;
    if (t != null && !t.isActive) t.start();
    notifyListeners();
  }

  void pause() {
    playing = false;
    final t = _ticker;
    if (t != null && t.isActive) t.stop();
    notifyListeners();
  }

  void seek(double fraction) {
    final a = _animation;
    if (a == null) return;
    _position = fraction.clamp(0.0, 1.0) * (a.frames - 1);
    _frame = _position.round();
    notifyListeners();
  }

  double get fraction {
    final a = _animation;
    return a == null || a.frames < 2 ? 0 : _position / (a.frames - 1);
  }

  void _onTick(Duration elapsed) {
    final dt = _last == Duration.zero ? 0.0 : (elapsed - _last).inMicroseconds / 1e6;
    _last = elapsed;
    advance(dt);
  }

  /// Moves the playhead by [seconds] of real time.
  void advance(double seconds) {
    final a = _animation;
    if (a == null || !playing) return;
    _position += seconds * a.fps * speed * boost;
    final end = (a.frames - 1).toDouble();
    if (_position >= end) {
      if (loop) {
        _position = 0;
      } else {
        _position = end;
        _frame = a.frames - 1;
        pause();
        onEnd?.call();
        return;
      }
    }
    final f = _position.floor();
    if (f != _frame) {
      _frame = f;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _ticker?.dispose();
    super.dispose();
  }
}

class PoseView extends StatelessWidget {
  const PoseView({
    super.key,
    required this.controller,
    required this.lexicon,
    required this.body,
    required this.hands,
    required this.face,
    this.mirror = false,
  });

  final PoseController controller;
  final Lexicon lexicon;
  final Color body;
  final Color hands;
  final Color face;
  final bool mirror;

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: RepaintBoundary(
        child: CustomPaint(
          painter: PosePainter(controller, lexicon, body, hands, face, mirror),
          size: Size.infinite,
        ),
      ),
    );
  }
}

class PosePainter extends CustomPainter {
  PosePainter(this.controller, this.lexicon, this.body, this.hands, this.face, this.mirror, {this.strokeBoost = 1.0})
      : super(repaint: controller);

  final PoseController controller;
  final Lexicon lexicon;
  final Color body;
  final Color hands;
  final Color face;
  final bool mirror;

  /// Thicker lines for small renderings such as the home-screen widget.
  final double strokeBoost;

  // Visible area in shoulder-width units, centred on the shoulders (y grows downwards).
  static const _minX = -1.15, _maxX = 1.1, _minY = -1.1, _maxY = 1.5;

  @override
  void paint(Canvas canvas, Size size) {
    final a = controller.animation;
    if (a == null) return;
    final frame = controller.frame.clamp(0, a.frames - 1);
    final scale = (size.width / (_maxX - _minX)).clamp(0.0, size.height / (_maxY - _minY));
    final dx = size.width / 2 - scale * (_minX + _maxX) / 2;
    final dy = size.height / 2 - scale * (_minY + _maxY) / 2;
    final p = a.points;
    Offset at(int k) {
      final x = a.xy[(frame * p + k) * 2];
      final y = a.xy[(frame * p + k) * 2 + 1];
      return Offset((mirror ? -x : x) * scale + dx, y * scale + dy);
    }

    bool visible(int k) => a.visible[frame * p + k] == 1;

    final stroke = (scale / 100).clamp(1.2, 5.0) * strokeBoost;
    for (final c in lexicon.components) {
      final isFace = c.name == 'FACE_LANDMARKS';
      final isHand = c.name.endsWith('HAND_LANDMARKS');
      final paint = Paint()
        ..color = isFace ? face : (isHand ? hands : body)
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..isAntiAlias = true
        ..strokeWidth = isHand ? stroke * 1.5 : (isFace ? stroke * 0.7 : stroke * 3.2);
      final path = Path();
      for (final l in c.limbs) {
        // The hips are cut off by the frame; drawing them only adds clutter below the torso.
        if (c.name == 'POSE_LANDMARKS' && (l[0] >= 6 || l[1] >= 6)) continue;
        final i = c.start + l[0], j = c.start + l[1];
        if (!visible(i) || !visible(j)) continue;
        final o = at(i);
        path
          ..moveTo(o.dx, o.dy)
          ..lineTo(at(j).dx, at(j).dy);
      }
      canvas.drawPath(path, paint);
      if (isHand) {
        final dots = <Offset>[
          for (var k = 0; k < c.count; k++)
            if (visible(c.start + k)) at(c.start + k),
        ];
        canvas.drawPoints(
          PointMode.points,
          dots,
          Paint()
            ..color = hands
            ..strokeWidth = stroke * 2.6
            ..strokeCap = StrokeCap.round,
        );
      }
    }
  }

  @override
  bool shouldRepaint(PosePainter old) => old.body != body || old.hands != hands || old.face != face || old.mirror != mirror || old.controller != controller;
}
