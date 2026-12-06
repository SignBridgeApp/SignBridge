import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'engine.dart';
import 'ort_backend.dart';
import 'tiktoken.dart';
import 'vocab.dart';

/// Reads a packaged file by name (`encoder.onnx`, `decoder.onnx`, `vocab_src.json`, `vocab_trg.json`,
/// `cl100k_base.tiktoken.gz`). In a Flutter app this is `rootBundle.load('packages/signwriting_mt/assets/$name')`.
typedef AssetReader = Future<Uint8List> Function(String name);

/// On-device English to SignWriting (FSW). All work runs on a background isolate so the UI never blocks.
class SignWritingTranslator {
  SignWritingTranslator._(this._isolate, this._port);

  final Isolate _isolate;
  final SendPort _port;
  final Map<int, Completer<String>> _pending = {};
  int _nextId = 0;
  late final ReceivePort _replies;

  /// [cacheDirectory] receives a copy of the two ONNX files (ONNX Runtime loads models from disk).
  static Future<SignWritingTranslator> load({required AssetReader readAsset, required String cacheDirectory}) async {
    final dir = Directory(cacheDirectory)..createSync(recursive: true);
    final paths = <String>[];
    for (final name in ['encoder.onnx', 'decoder.onnx']) {
      final bytes = await readAsset(name);
      final file = File('${dir.path}/$name');
      if (!file.existsSync() || file.lengthSync() != bytes.length) {
        await file.writeAsBytes(bytes, flush: true);
      }
      paths.add(file.path);
    }
    final init = _Init(
      encoderPath: paths[0],
      decoderPath: paths[1],
      sourceVocab: await readAsset('vocab_src.json'),
      targetVocab: await readAsset('vocab_trg.json'),
      ranks: await readAsset('cl100k_base.tiktoken.gz'),
    );

    final ready = ReceivePort();
    final isolate = await Isolate.spawn(_worker, (ready.sendPort, init), debugName: 'signwriting');
    final first = await ready.first;
    if (first is String) {
      isolate.kill(priority: Isolate.immediate);
      throw StateError('SignWriting worker failed to start: $first');
    }
    final translator = SignWritingTranslator._(isolate, first as SendPort);
    translator._replies = ReceivePort();
    translator._port.send(translator._replies.sendPort);
    translator._replies.listen(translator._onReply);
    return translator;
  }

  void _onReply(dynamic message) {
    final (id, result, error) = message as (int, String?, String?);
    final completer = _pending.remove(id);
    if (error != null) {
      completer?.completeError(StateError(error));
    } else {
      completer?.complete(result!);
    }
  }

  /// FSW for [text], e.g. `M500x500S14c20489x524...`. [beam] 5 matches the upstream model's default.
  Future<String> translate(String text, {int beam = 5}) {
    final id = _nextId++;
    final completer = _pending[id] = Completer<String>();
    _port.send((id, text, beam));
    return completer.future;
  }

  void dispose() {
    _port.send(null);
    _replies.close();
    _isolate.kill();
  }
}

class _Init {
  _Init({
    required this.encoderPath,
    required this.decoderPath,
    required this.sourceVocab,
    required this.targetVocab,
    required this.ranks,
  });

  final String encoderPath;
  final String decoderPath;
  final Uint8List sourceVocab;
  final Uint8List targetVocab;
  final Uint8List ranks;
}

void _worker((SendPort, _Init) args) {
  final (ready, init) = args;
  final commands = ReceivePort();
  SignWritingEngine engine;
  try {
    final vocab = Vocabularies(utf8.decode(init.sourceVocab), utf8.decode(init.targetVocab));
    engine = SignWritingEngine(
      tokenizer: Cl100kTokenizer.fromGzip(init.ranks),
      vocabularies: vocab,
      backend: OrtBackend(
        encoderPath: init.encoderPath,
        decoderPath: init.decoderPath,
        targetSize: vocab.targetSize,
        factorSizes: vocab.factorSizes,
      ),
    );
  } catch (e) {
    ready.send('$e');
    return;
  }
  ready.send(commands.sendPort);
  SendPort? reply;
  commands.listen((message) {
    if (message is SendPort) {
      reply = message;
    } else if (message == null) {
      engine.backend.close();
      commands.close();
    } else {
      final (id, text, beam) = message as (int, String, int);
      try {
        reply!.send((id, engine.translate(text, beam: beam), null));
      } catch (e) {
        reply!.send((id, null, '$e'));
      }
    }
  });
}
