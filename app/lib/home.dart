import 'dart:async';

import 'package:flutter/material.dart';
import 'package:speech_to_text/speech_to_text.dart';

import 'engine.dart';
import 'pose_view.dart';
import 'translation.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with SingleTickerProviderStateMixin {
  late final PoseController _pose = PoseController(this);
  final _speech = SpeechToText();
  final _translation = Translation();
  final _text = TextEditingController();
  Timer? _debounce;

  SignEngine? _engine;
  SignPlan? _plan;
  SpokenLanguage _language = languages.first;
  bool _speechReady = false;
  bool _listening = false;
  bool _mirror = false;
  bool _busy = false;
  String? _english;
  String? _message;
  int? _lastMs;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    SignEngine.load().then((e) {
      if (mounted) setState(() => _engine = e);
    });
    _speech.initialize(onStatus: _onSpeechStatus, onError: (e) => _setMessage('Speech error: ${e.errorMsg}')).then((ok) {
      if (mounted) setState(() => _speechReady = ok);
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _pose.dispose();
    _text.dispose();
    _translation.dispose();
    super.dispose();
  }

  void _setMessage(String? m) {
    if (mounted) setState(() => _message = m);
  }

  void _onSpeechStatus(String status) {
    if (status == 'done' || status == 'notListening') {
      if (mounted && _listening) {
        setState(() => _listening = false);
        _sign(_text.text);
      }
    }
  }

  Future<void> _toggleMic() async {
    if (_listening) {
      await _speech.stop();
      return;
    }
    if (!_speechReady) {
      _setMessage('Speech recognition is not available on this device.');
      return;
    }
    if (!await _ensureLanguage()) return;
    _setMessage(null);
    setState(() => _listening = true);
    await _speech.listen(
      listenOptions: SpeechListenOptions(
        partialResults: true,
        cancelOnError: true,
        localeId: _language.speechLocale,
      ),
      onResult: (r) {
        _text.text = r.recognizedWords;
        if (r.finalResult) {
          setState(() => _listening = false);
          _sign(r.recognizedWords);
        }
      },
    );
  }

  Future<bool> _ensureLanguage() async {
    if (await _translation.isReady(_language)) return true;
    if (!mounted) return false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Download ${_language.name} pack?'),
        content: const Text('A one-time download of about 30 MB lets SignBridge translate this language on your device.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Download')),
        ],
      ),
    );
    if (ok != true) return false;
    setState(() => _busy = true);
    try {
      await _translation.download(_language);
      return true;
    } catch (e) {
      _setMessage('Download failed. Check your connection and try again.');
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _onTextChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 500), () => _sign(value));
  }

  Future<void> _sign(String text) async {
    final engine = _engine;
    final request = ++_request;
    text = text.trim();
    if (engine == null || text.isEmpty) {
      _pose.load(null);
      setState(() {
        _plan = null;
        _english = null;
      });
      return;
    }
    final watch = Stopwatch()..start();
    try {
      var english = text;
      if (_language.mlkit != null) {
        if (!await _translation.isReady(_language)) {
          if (!await _ensureLanguage()) return;
        }
        english = await _translation.toEnglish(_language, text);
      }
      if (request != _request || !mounted) return;
      final plan = engine.plan(english);
      watch.stop();
      debugPrint('signbridge: "$text" -> ${plan?.chips.join(' ')} in ${watch.elapsedMilliseconds} ms');
      _pose.load(plan?.animation);
      setState(() {
        _plan = plan;
        _english = _language.mlkit == null ? null : english;
        _lastMs = watch.elapsedMilliseconds;
        _message = plan == null ? 'Nothing to sign in that sentence.' : null;
      });
    } catch (e) {
      _setMessage('Could not translate: $e');
    }
  }

  Future<void> _pickLanguage() async {
    final picked = await showModalBottomSheet<SpokenLanguage>(
      context: context,
      showDragHandle: true,
      builder: (c) => ListView(
        children: [
          for (final l in languages)
            ListTile(
              title: Text(l.name),
              selected: l == _language,
              trailing: l == _language ? const Icon(Icons.check) : null,
              onTap: () => Navigator.pop(c, l),
            ),
        ],
      ),
    );
    if (picked != null && picked != _language) {
      setState(() => _language = picked);
      if (_text.text.isNotEmpty) _sign(_text.text);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final engine = _engine;
    return Scaffold(
      appBar: AppBar(
        title: const Text('SignBridge'),
        actions: [
          TextButton.icon(onPressed: _pickLanguage, icon: const Icon(Icons.translate), label: Text(_language.name)),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: engine == null
                  ? const Center(child: CircularProgressIndicator())
                  : Stack(
                      children: [
                        PoseView(controller: _pose, lexicon: engine.lexicon, color: scheme.onSurface, mirror: _mirror),
                        if (_plan == null)
                          Center(
                            child: Text(
                              _message ?? 'Say or type something',
                              style: TextStyle(color: scheme.onSurfaceVariant),
                            ),
                          ),
                        if (_busy) const Center(child: CircularProgressIndicator()),
                      ],
                    ),
            ),
            if (_plan case final plan?) ...[
              if (_english != null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(_english!, style: TextStyle(color: scheme.onSurfaceVariant)),
                ),
              _Chips(controller: _pose, plan: plan),
              _Controls(
                controller: _pose,
                mirror: _mirror,
                onMirror: () => setState(() => _mirror = !_mirror),
                milliseconds: _lastMs,
              ),
            ],
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _text,
                      onChanged: _onTextChanged,
                      onSubmitted: _sign,
                      textInputAction: TextInputAction.done,
                      decoration: InputDecoration(
                        hintText: 'Talk or type',
                        border: const OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(28))),
                        suffixIcon: _text.text.isEmpty
                            ? null
                            : IconButton(
                                icon: const Icon(Icons.clear),
                                onPressed: () {
                                  _text.clear();
                                  _sign('');
                                },
                              ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  IconButton.filled(
                    onPressed: engine == null ? null : _toggleMic,
                    isSelected: _listening,
                    iconSize: 28,
                    icon: const Icon(Icons.mic_none),
                    selectedIcon: const Icon(Icons.stop),
                    tooltip: _listening ? 'Stop' : 'Speak',
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Chips extends StatelessWidget {
  const _Chips({required this.controller, required this.plan});

  final PoseController controller;
  final SignPlan plan;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final active = plan.chipAt(controller.frame);
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Wrap(
            spacing: 6,
            children: [
              for (var i = 0; i < plan.chips.length; i++)
                Chip(
                  label: Text(plan.chips[i]),
                  visualDensity: VisualDensity.compact,
                  backgroundColor: i == active ? scheme.primaryContainer : null,
                  side: i == active ? BorderSide(color: scheme.primary) : null,
                ),
            ],
          ),
        );
      },
    );
  }
}

class _Controls extends StatelessWidget {
  const _Controls({required this.controller, required this.mirror, required this.onMirror, this.milliseconds});

  final PoseController controller;
  final bool mirror;
  final VoidCallback onMirror;
  final int? milliseconds;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => Row(
        children: [
          IconButton(
            icon: Icon(controller.playing ? Icons.pause : Icons.play_arrow),
            onPressed: controller.playing ? controller.pause : controller.play,
          ),
          Expanded(
            child: Slider(value: controller.fraction, onChanged: (v) {
              controller.pause();
              controller.seek(v);
            }),
          ),
          PopupMenuButton<double>(
            tooltip: 'Speed',
            initialValue: controller.speed,
            onSelected: controller.setSpeed,
            itemBuilder: (_) => [for (final s in const [0.5, 0.75, 1.0, 1.25, 1.5]) PopupMenuItem(value: s, child: Text('${s}x'))],
            child: Padding(padding: const EdgeInsets.all(8), child: Text('${controller.speed}x')),
          ),
          IconButton(
            icon: const Icon(Icons.flip),
            isSelected: mirror,
            tooltip: 'Mirror',
            onPressed: onMirror,
          ),
        ],
      ),
    );
  }
}
