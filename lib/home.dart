import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:signbridge_core/signbridge_core.dart';
import 'package:signwriting_mt/signwriting_mt.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_to_text.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'engine.dart';
import 'launch.dart';
import 'live.dart';
import 'settings.dart';
import 'signwriting.dart';
import 'pose_view.dart';
import 'theme.dart';
import 'translation.dart';


class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final PoseController _pose = PoseController(this);
  final _speech = SpeechToText();
  final _translation = Translation();
  final _text = TextEditingController();
  final _focus = FocusNode();
  Timer? _debounce;

  final _engineLoad = SignEngine.load();
  SignEngine? _engine;
  final _signWriting = SignWritingManager();
  String? _fsw;
  String _englishText = '';
  bool _fswBusy = false;
  SignPlan? _plan;
  SpokenLanguage _language = languages.first;
  bool _speechReady = false;
  bool _listening = false;
  bool _mirror = false;
  String? _busy;
  String? _english;
  String? _message;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _engineLoad.then((e) {
      if (mounted) setState(() => _engine = e);
    });
    WidgetsBinding.instance.addObserver(this);
    loadLanguage().then((l) {
      if (mounted) setState(() => _language = l);
    });
    _signWriting.addListener(_onSignWriting);
    _signWriting.init();
    Launch.init(onListen: _startLive);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _debounce?.cancel();
    _watchdog?.cancel();
    _signer?.dispose();
    if (_live) WakelockPlus.disable();
    _pose.dispose();
    _text.dispose();
    _focus.dispose();
    _translation.dispose();
    _signWriting.removeListener(_onSignWriting);
    _signWriting.dispose();
    super.dispose();
  }

  void _setMessage(String? m) {
    if (mounted) setState(() => _message = m);
  }

  /// Live mode: the mic stays on while somebody talks. Each pause or finished phrase is signed straight away and
  /// listening restarts by itself, until the user taps stop.
  bool _live = false;
  LiveSigner? _signer;

  bool _restartPending = false;

  // The mic is only used while the app is on screen.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused && _live) _stopLive(sign: true);
  }

  void _onSpeechStatus(String status) {
    debugPrint('signbridge: speech status $status');
    _lastSpeechEvent = DateTime.now();
    if (status != 'done' && status != 'notListening') return;
    if (!mounted || !_listening) return;
    setState(() => _listening = false);
    if (_live) {
      _signer?.endUtterance();
      _restartSoon();
    } else {
      _sign(_text.text);
    }
  }

  DateTime _lastSpeechEvent = DateTime.now();
  Timer? _watchdog;

  /// The recogniser sometimes ends a session without telling us (after a final result, or on a stalled start). Live
  /// mode must not hang on that: cancel it and listen again.
  Future<void> _forceRestart() async {
    if (!_live || !mounted) return;
    debugPrint('signbridge: restarting the recogniser');
    await _speech.cancel();
    if (!mounted || !_live) return;
    _listening = false;
    _signer?.endUtterance();
    _restartSoon();
  }

  void _startWatchdog() {
    _watchdog?.cancel();
    _watchdog = Timer.periodic(const Duration(seconds: 2), (_) {
      if (_live && _listening && DateTime.now().difference(_lastSpeechEvent) > const Duration(seconds: 7)) {
        _forceRestart();
      }
    });
  }

  void _restartSoon() {
    if (_restartPending) return;
    _restartPending = true;
    Future.delayed(const Duration(milliseconds: 300), () {
      _restartPending = false;
      if (mounted && _live && !_listening) _listenOnce();
    });
  }

  // Waiting for somebody to start talking times out again and again: that is normal in live mode.
  static const _benignErrors = {'error_speech_timeout', 'error_no_match', 'error_busy', 'error_network_timeout'};

  void _onSpeechError(SpeechRecognitionError e) {
    debugPrint('signbridge: speech error ${e.errorMsg} permanent=${e.permanent}');
    if (_live && _benignErrors.contains(e.errorMsg)) {
      if (_listening) setState(() => _listening = false);
      _signer?.endUtterance();
      _restartSoon();
      return;
    }
    if (!e.permanent) return;
    _stopLive();
    _setMessage('Speech error: ${e.errorMsg}');
  }

  Future<void> _toggleMic() async {
    HapticFeedback.mediumImpact();
    _focus.unfocus();
    if (_live) {
      await _stopLive(sign: true);
    } else {
      await _startLive();
    }
  }

  Future<void> _startLive() async {
    if (_live) return;
    _focus.unfocus();
    // Permissions are requested here, on first use, not at launch.
    if (!_speechReady) {
      _speechReady = await _speech.initialize(onStatus: _onSpeechStatus, onError: _onSpeechError);
    }
    if (!_speechReady) {
      _setMessage('Speech recognition is not available. Check the microphone and speech permissions in Settings.');
      return;
    }
    if (!await _ensureLanguage()) return;
    _setMessage(null);
    _live = true;
    _signer ??= LiveSigner(
      engine: _engine ?? await _engineLoad,
      controller: _pose,
      toEnglish: (spoken) => _language.mlkit == null ? Future.value(spoken) : _translation.toEnglish(_language, spoken),
      onPlan: _onLivePlan,
    );
    _signer!.begin();
    WakelockPlus.enable();
    _startWatchdog();
    await _listenOnce();
  }

  Future<void> _stopLive({bool sign = false}) async {
    _live = false;
    _watchdog?.cancel();
    WakelockPlus.disable();
    if (_listening) await _speech.stop();
    if (mounted) setState(() => _listening = false);
    // What was said but not signed yet still plays; the queue empties by itself.
    if (sign) _signer?.finish();
  }

  void _onLivePlan(SignPlan plan, String english, String spoken) {
    if (!mounted) return;
    _englishText = english;
    final request = ++_request;
    setState(() {
      _fsw = null;
      _plan = plan;
      _english = _language.mlkit == null ? null : english;
      _message = null;
    });
    _writeSigns(english, request);
  }

  Future<void> _listenOnce() async {
    if (!mounted || !_live) return;
    setState(() => _listening = true);
    await _speech.listen(
      listenOptions: SpeechListenOptions(
        partialResults: true,
        cancelOnError: false,
        listenMode: ListenMode.dictation,
        localeId: _language.speechLocale,
      ),
      onResult: (r) {
        final words = r.recognizedWords;
        if (!kReleaseMode) debugPrint('signbridge: heard "$words" final=${r.finalResult}');
        _lastSpeechEvent = DateTime.now();
        if (words.trim().isEmpty) return;
        _text.text = words;
        _signer?.onSpeech(words, isFinal: r.finalResult);
        if (r.finalResult) {
          // The session is over. Its 'done' status normally restarts listening; if that never comes, do it ourselves.
          final at = _lastSpeechEvent;
          Future.delayed(const Duration(milliseconds: 900), () {
            if (_live && _listening && _lastSpeechEvent == at) _forceRestart();
          });
        }
      },
    );
  }

  Future<bool> _ensureLanguage() async {
    if (await _translation.isReady(_language)) return true;
    if (!mounted) return false;
    final ok = await showCupertinoDialog<bool>(
      context: context,
      builder: (c) => CupertinoAlertDialog(
        title: Text('Download ${_language.name}?'),
        content: const Text('A one-time download of about 30 MB lets SignBridge translate this language on your device.'),
        actions: [
          CupertinoDialogAction(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          CupertinoDialogAction(isDefaultAction: true, onPressed: () => Navigator.pop(c, true), child: const Text('Download')),
        ],
      ),
    );
    if (ok != true) return false;
    setState(() => _busy = 'Downloading ${_language.name}');
    try {
      await _translation.download(_language);
      return true;
    } catch (_) {
      _setMessage('Download failed. Check your connection and try again.');
      return false;
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  void _onTextChanged(String value) {
    setState(() {});
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 500), () => _sign(value));
  }

  Future<void> _sign(String text) async {
    _signer?.clear();
    final engine = _engine;
    final request = ++_request;
    text = text.trim();
    if (engine == null || text.isEmpty) {
      _pose.load(null);
      setState(() {
        _plan = null;
        _english = null;
        _fsw = null;
        _fswBusy = false;
      });
      return;
    }
    try {
      var english = text;
      if (_language.mlkit != null) {
        if (!await _translation.isReady(_language) && !await _ensureLanguage()) return;
        english = await _translation.toEnglish(_language, text);
      }
      if (request != _request || !mounted) return;
      final plan = engine.plan(english);
      _pose.load(plan?.animation);
      _englishText = english;
      setState(() {
        _fsw = null;
        _plan = plan;
        _english = _language.mlkit == null ? null : english;
        _message = plan == null ? 'Nothing to sign in that sentence.' : null;
      });
      if (plan != null) _writeSigns(english, request);
    } catch (e) {
      _setMessage('Could not translate: $e');
    }
  }

  SignWritingService? _swService;

  /// Turned on, off, downloaded or deleted in Settings. Download progress ticks are ignored here.
  void _onSignWriting() {
    final service = _signWriting.service;
    if (identical(service, _swService)) return;
    _swService = service;
    setState(() {
      if (service == null) {
        _fsw = null;
        _fswBusy = false;
      }
    });
    if (service != null && _plan != null) _writeSigns(_englishText, _request);
  }

  /// SignWriting follows the animation: it runs on its own isolate and never delays it.
  Future<void> _writeSigns(String english, int request) async {
    final service = _signWriting.service;
    if (service == null) return;
    setState(() => _fswBusy = true);
    final watch = Stopwatch()..start();
    try {
      final fsw = await service.translate(english);
      debugPrint('signbridge: SignWriting "$english" in ${watch.elapsedMilliseconds} ms');
      if (mounted && request == _request) setState(() => _fsw = fsw);
    } catch (e) {
      debugPrint('signbridge: SignWriting failed: $e');
    } finally {
      if (mounted && request == _request) setState(() => _fswBusy = false);
    }
  }

  void _openSettings() {
    HapticFeedback.selectionClick();
    _focus.unfocus();
    SettingsSheet.show(
      context,
      language: _language,
      signWriting: _signWriting,
      onLanguage: (l) {
        setState(() => _language = l);
        saveLanguage(l);
        if (_text.text.isNotEmpty) _sign(_text.text);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final engine = _engine;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: p.dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: p.background,
        resizeToAvoidBottomInset: true,
        body: SafeArea(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: _focus.unfocus,
            child: Column(
              children: [
                _Header(onSettings: _openSettings),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                    child: _Stage(
                      engine: engine,
                      plan: _plan,
                      controller: _pose,
                      mirror: _mirror,
                      busy: _busy,
                      message: _message,
                      onMirror: () {
                        HapticFeedback.selectionClick();
                        setState(() => _mirror = !_mirror);
                      },
                    ),
                  ),
                ),
                AnimatedSize(
                  duration: const Duration(milliseconds: 250),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: _plan == null
                      ? const SizedBox(height: 8)
                      : Column(
                          children: [
                            _Transcript(plan: _plan!, controller: _pose, english: _english),
                            if (_signWriting.service != null) _SignWritingCard(fsw: _fsw, busy: _fswBusy),
                          ],
                        ),
                ),
                _InputBar(
                  controller: _text,
                  focus: _focus,
                  listening: _live,
                  enabled: engine != null,
                  onChanged: _onTextChanged,
                  onSubmitted: _sign,
                  onMic: _toggleMic,
                  onClear: () {
                    _text.clear();
                    _sign('');
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.onSettings});

  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 12, 0),
      child: Row(
        children: [
          const Spacer(),
          CupertinoButton(
            padding: const EdgeInsets.all(10),
            minimumSize: Size.zero,
            onPressed: onSettings,
            child: Icon(CupertinoIcons.gear, size: 24, color: p.accent),
          ),
        ],
      ),
    );
  }
}

/// Height of the playback row at the bottom of the stage card.
const _controlsHeight = 52.0;

class _Stage extends StatelessWidget {
  const _Stage({
    required this.engine,
    required this.plan,
    required this.controller,
    required this.mirror,
    required this.busy,
    required this.message,
    required this.onMirror,
  });

  final SignEngine? engine;
  final SignPlan? plan;
  final PoseController controller;
  final bool mirror;
  final String? busy;
  final String? message;
  final VoidCallback onMirror;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final engine = this.engine;
    return Container(
      decoration: BoxDecoration(
        color: p.card,
        borderRadius: BorderRadius.circular(32),
        boxShadow: [
          if (!p.dark) BoxShadow(color: Colors.black.withValues(alpha: 0.06), blurRadius: 24, offset: const Offset(0, 8)),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          if (engine != null)
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              bottom: plan != null ? _controlsHeight : 0,
              child: PoseView(
                controller: controller,
                lexicon: engine.lexicon,
                body: p.label.withValues(alpha: 0.88),
                hands: p.skin,
                face: p.secondary,
                mirror: mirror,
              ),
            ),
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedOpacity(
                opacity: plan == null ? 1 : 0,
                duration: const Duration(milliseconds: 250),
                child: Center(
                  child: engine == null
                      ? const CupertinoActivityIndicator(radius: 14)
                      : Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 32),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Image.asset(p.dark ? 'assets/logo_mark_dark.png' : 'assets/logo_mark_light.png', width: 130),
                              const SizedBox(height: 16),
                              Text(
                                message ?? 'Say or type something',
                                textAlign: TextAlign.center,
                                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: p.secondary),
                              ),
                              if (message == null) ...[
                                const SizedBox(height: 4),
                                Text('Your words become sign language.',
                                    style: TextStyle(fontSize: 15, color: p.tertiary)),
                              ],
                            ],
                          ),
                        ),
                ),
              ),
            ),
          ),
          if (plan case final plan?)
            Positioned(top: 14, left: 14, child: _Badges(plan: plan)),
          if (plan != null)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: _Playback(controller: controller, mirror: mirror, onMirror: onMirror),
            ),
          if (busy != null)
            Positioned(
              bottom: plan != null ? _controlsHeight + 8 : 16,
              left: 0,
              right: 0,
              child: Center(
                child: _Pill(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const CupertinoActivityIndicator(radius: 8),
                      const SizedBox(width: 8),
                      Text(busy!, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: p.label)),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Badges extends StatelessWidget {
  const _Badges({required this.plan});

  final SignPlan plan;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final types = {for (final s in plan.sentences) s.type};
    final labels = [
      if (types.contains(SentenceType.whQuestion) || types.contains(SentenceType.yesNoQuestion)) 'Question',
      if (plan.sentences.any((s) => s.negated)) 'Negative',
    ];
    return Wrap(
      spacing: 6,
      children: [
        for (final l in labels)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(color: p.accent.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(12)),
            child: Text(l, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.accent)),
          ),
      ],
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          color: p.fill,
          child: child,
        ),
      ),
    );
  }
}

/// The sentence as text, with the word being signed lit up, like lyrics.
class _Transcript extends StatelessWidget {
  const _Transcript({required this.plan, required this.controller, this.english});

  final SignPlan plan;
  final PoseController controller;
  final String? english;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final active = plan.chipAt(controller.frame);
        return Padding(
          padding: const EdgeInsets.fromLTRB(24, 18, 24, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (english != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(english!, style: TextStyle(fontSize: 13, color: p.secondary)),
                ),
              Wrap(
                spacing: 10,
                runSpacing: 2,
                children: [
                  for (var i = 0; i < plan.chips.length; i++)
                    AnimatedDefaultTextStyle(
                      duration: const Duration(milliseconds: 160),
                      style: TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 26,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.4,
                        color: i == active ? p.label : p.tertiary,
                      ),
                      child: Text(plan.chips[i]),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class _SignWritingCard extends StatelessWidget {
  const _SignWritingCard({required this.fsw, required this.busy});

  final String? fsw;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 6, 16, 2),
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(color: p.card, borderRadius: BorderRadius.circular(18)),
      child: SizedBox(
        height: 56,
        child: fsw == null
            ? Center(child: busy ? const CupertinoActivityIndicator(radius: 8) : null)
            : SignWritingStrip(fsw: fsw!, lineColor: p.label, fillColor: p.card, height: 56),
      ),
    );
  }
}

class _Playback extends StatelessWidget {
  const _Playback({required this.controller, required this.mirror, required this.onMirror});

  final PoseController controller;
  final bool mirror;
  final VoidCallback onMirror;

  static const _speeds = [0.5, 0.75, 1.0, 1.25, 1.5];

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => Padding(
        padding: const EdgeInsets.fromLTRB(6, 0, 6, 6),
        child: Row(
          children: [
            CupertinoButton(
              padding: const EdgeInsets.all(10),
              minimumSize: Size.zero,
              onPressed: () {
                HapticFeedback.selectionClick();
                controller.playing ? controller.pause() : controller.play();
              },
              child: Icon(controller.playing ? CupertinoIcons.pause_fill : CupertinoIcons.play_fill, size: 24, color: p.label),
            ),
            Expanded(
              child: CupertinoSlider(
                value: controller.fraction,
                activeColor: p.accent,
                onChangeStart: (_) => controller.pause(),
                onChanged: controller.seek,
              ),
            ),
            CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              minimumSize: Size.zero,
              color: p.fill,
              borderRadius: BorderRadius.circular(14),
              onPressed: () {
                HapticFeedback.selectionClick();
                final next = _speeds[(_speeds.indexOf(controller.speed) + 1) % _speeds.length];
                controller.setSpeed(next);
              },
              child: Text(
                '${controller.speed == controller.speed.roundToDouble() ? controller.speed.toInt() : controller.speed}×',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: p.label),
              ),
            ),
            CupertinoButton(
              padding: const EdgeInsets.all(10),
              minimumSize: Size.zero,
              onPressed: onMirror,
              child: Icon(CupertinoIcons.arrow_left_right_square, size: 24, color: mirror ? p.accent : p.secondary),
            ),
          ],
        ),
      ),
    );
  }
}

class _InputBar extends StatelessWidget {
  const _InputBar({
    required this.controller,
    required this.focus,
    required this.listening,
    required this.enabled,
    required this.onChanged,
    required this.onSubmitted,
    required this.onMic,
    required this.onClear,
  });

  final TextEditingController controller;
  final FocusNode focus;
  final bool listening;
  final bool enabled;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmitted;
  final VoidCallback onMic;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
      child: Row(
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(26),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
                child: Container(
                  height: 52,
                  decoration: BoxDecoration(color: p.card, borderRadius: BorderRadius.circular(26)),
                  child: CupertinoTextField(
                    controller: controller,
                    focusNode: focus,
                    enabled: enabled,
                    onChanged: onChanged,
                    onSubmitted: onSubmitted,
                    textInputAction: TextInputAction.done,
                    placeholder: listening ? 'Listening…' : 'Type or tap the mic',
                    placeholderStyle: TextStyle(fontSize: 17, color: p.tertiary),
                    style: TextStyle(fontFamily: 'Inter', fontSize: 17, color: p.label),
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    decoration: null,
                    cursorColor: p.accent,
                    suffix: controller.text.isEmpty
                        ? null
                        : CupertinoButton(
                            padding: const EdgeInsets.only(right: 14),
                            minimumSize: Size.zero,
                            onPressed: onClear,
                            child: Icon(CupertinoIcons.xmark_circle_fill, size: 20, color: p.tertiary),
                          ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          GestureDetector(
            onTap: enabled ? onMic : null,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOut,
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: listening ? p.red : p.accent,
                boxShadow: [
                  BoxShadow(
                    color: (listening ? p.red : p.accent).withValues(alpha: 0.35),
                    blurRadius: listening ? 22 : 12,
                    spreadRadius: listening ? 4 : 0,
                  ),
                ],
              ),
              child: Icon(listening ? CupertinoIcons.stop_fill : CupertinoIcons.mic_fill, color: Colors.white, size: 24),
            ),
          ),
        ],
      ),
    );
  }
}
