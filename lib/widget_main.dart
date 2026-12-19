import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'engine.dart';
import 'live.dart';
import 'pose_view.dart';
import 'translation.dart';

/// Entry point of the background Flutter engine that ListenService starts for the home-screen widget. It has no
/// screen: Android's speech recogniser sends text in, and the signer is drawn to bitmaps sent back out to the widget.
@pragma('vm:entry-point')
Future<void> widgetMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  await _WidgetSession().run();
}

class _WidgetSession {
  static const _channel = MethodChannel('signbridge/widget');

  // The widget's picture: about 0.88 as wide as it is tall, like the signer's visible area.
  static const _width = 300, _height = 340;
  static const _frameInterval = Duration(milliseconds: 100);

  late final SignEngine _engine;
  late final PoseController _player;
  late final LiveSigner _signer;
  late final SpokenLanguage _language;
  final _translation = Translation();
  final _clock = Stopwatch();
  Timer? _timer;
  bool _dark = true;
  bool _drawing = false;
  int _lastFrame = -1;
  Object? _lastAnimation;

  Future<void> run() async {
    _language = await loadLanguage();
    _engine = await SignEngine.load();
    _player = PoseController();
    _signer = LiveSigner(
      engine: _engine,
      controller: _player,
      toEnglish: (spoken) => _language.mlkit == null ? Future.value(spoken) : _translation.toEnglish(_language, spoken),
      onPlan: (plan, english, spoken) => _channel.invokeMethod('phrase', {'spoken': spoken, 'english': english}),
    )..begin();
    _channel.setMethodCallHandler(_onCall);
    if (_language.mlkit != null && !await _translation.isReady(_language)) {
      await _channel.invokeMethod('notice', 'Open SignBridge once to download ${_language.name}.');
    }
    // Android starts the recogniser when this call arrives.
    await _channel.invokeMethod('ready', {'locale': _language.speechLocale});
    _clock.start();
    _timer = Timer.periodic(_frameInterval, (_) => _tick());
  }

  Future<dynamic> _onCall(MethodCall call) async {
    switch (call.method) {
      case 'speech':
        final args = call.arguments as Map;
        if (!kReleaseMode) debugPrint('signbridge: widget heard "${args['text']}" final=${args['final']}');
        _signer.onSpeech(args['text'] as String, isFinal: args['final'] as bool);
      case 'endUtterance':
        _signer.endUtterance();
      case 'dark':
        _dark = call.arguments as bool;
        _lastFrame = -1;
      case 'stop':
        _timer?.cancel();
        _signer.dispose();
        _player.dispose();
    }
  }

  Future<void> _tick() async {
    final dt = _clock.elapsedMicroseconds / 1e6;
    _clock.reset();
    _player.advance(dt);
    final animation = _player.animation;
    if (animation == null || _drawing) return;
    // Nothing moved since the last picture: do not send the same frame again.
    if (_player.frame == _lastFrame && identical(animation, _lastAnimation)) return;
    _lastFrame = _player.frame;
    _lastAnimation = animation;
    _drawing = true;
    try {
      final bytes = await _render();
      await _channel.invokeMethod('frame', {'rgba': bytes, 'width': _width, 'height': _height});
    } finally {
      _drawing = false;
    }
  }

  Future<Uint8List> _render() async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    PosePainter(
      _player,
      _engine.lexicon,
      _dark ? const Color(0xE0FFFFFF) : const Color(0xE0000000),
      _dark ? const Color(0xFFFFB86B) : const Color(0xFFE8892B),
      _dark ? const Color(0x99EBEBF5) : const Color(0x993C3C43),
      false,
      strokeBoost: 1.6,
    ).paint(canvas, Size(_width.toDouble(), _height.toDouble()));
    final image = await recorder.endRecording().toImage(_width, _height);
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    return data!.buffer.asUint8List();
  }
}
