import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:signwriting_mt/signwriting_mt.dart';

/// The two SignWriting model files, attached to the v0.0 release of SignBridgeApp/models. Checksums are in
/// packages/signwriting_mt/assets/models.sha256.
const _releaseUrl = String.fromEnvironment(
  'SIGNBRIDGE_MODELS_URL',
  defaultValue: 'https://github.com/SignBridgeApp/models/releases/download/v0.0',
);

class _ModelFile {
  const _ModelFile(this.name, this.bytes, this.sha256);
  final String name;
  final int bytes;
  final String sha256;
}

const _files = [
  _ModelFile('encoder.onnx', 46941922, 'e6386e2c6a4a567d2f63640bc80236c69fad9cd91c769f1190c6abed1a4fafde'),
  _ModelFile('decoder.onnx', 27524673, 'ff72820cf47ffa33bdb9bce5586780627c98ab5b2421d80072c3bc509290457c'),
];

final _totalBytes = _files.fold<int>(0, (sum, f) => sum + f.bytes);

enum SignWritingStatus { notInstalled, downloading, installed }

/// Optional SignWriting: a 74 MB download the user starts in Settings, then turns on or off. Failures are not
/// fatal: the animation works without it.
class SignWritingManager extends ChangeNotifier {
  SignWritingStatus status = SignWritingStatus.notInstalled;
  bool enabled = false;
  double progress = 0;
  String? error;

  SignWritingTranslator? _translator;
  bool _cancel = false;
  late Directory _dir;
  late SharedPreferences _prefs;

  /// Non-null while SignWriting is installed, switched on and loaded.
  SignWritingService? get service => enabled ? _service : null;
  SignWritingService? _service;

  String get sizeLabel => '${(_totalBytes / 1e6).round()} MB';

  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    // The cache directory, not Application Support: iOS backs the latter up to iCloud. The OS may clear it, in
    // which case the files are simply offered for download again.
    _dir = Directory('${(await getApplicationCacheDirectory()).path}/signwriting');
    if (_installed()) {
      status = SignWritingStatus.installed;
      enabled = _prefs.getBool('signwriting') ?? true;
      if (enabled) await _load();
    }
    notifyListeners();
  }

  bool _installed() => _files.every((f) {
        final file = File('${_dir.path}/${f.name}');
        return file.existsSync() && file.lengthSync() == f.bytes;
      });

  Future<void> _load() async {
    if (_translator != null) return;
    try {
      _translator = await SignWritingTranslator.load(
        readAsset: (name) async {
          final data = await rootBundle.load('packages/signwriting_mt/assets/$name');
          return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
        },
        encoderPath: '${_dir.path}/encoder.onnx',
        decoderPath: '${_dir.path}/decoder.onnx',
      );
      _service = SignWritingService._(_translator!);
      error = null;
    } catch (e) {
      debugPrint('signbridge: SignWriting unavailable: $e');
      error = 'SignWriting could not start on this device.';
      enabled = false;
    }
  }

  Future<void> setEnabled(bool value) async {
    if (status != SignWritingStatus.installed || value == enabled) return;
    enabled = value;
    await _prefs.setBool('signwriting', value);
    if (value) {
      await _load();
    } else {
      _unload();
    }
    notifyListeners();
  }

  Future<void> download() async {
    if (status == SignWritingStatus.downloading) return;
    status = SignWritingStatus.downloading;
    progress = 0;
    error = null;
    _cancel = false;
    notifyListeners();
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    try {
      _dir.createSync(recursive: true);
      var done = 0;
      for (final f in _files) {
        final target = File('${_dir.path}/${f.name}');
        if (target.existsSync() && target.lengthSync() == f.bytes) {
          done += f.bytes;
          continue;
        }
        final part = File('${target.path}.part');
        final request = await client.getUrl(Uri.parse('$_releaseUrl/${f.name}'));
        final response = await request.close();
        if (response.statusCode != 200) {
          await response.drain<void>();
          throw HttpException('HTTP ${response.statusCode}');
        }
        final sink = part.openWrite();
        final digest = _DigestSink();
        final hash = sha256.startChunkedConversion(digest);
        var got = 0;
        try {
          await for (final chunk in response) {
            if (_cancel) throw const _Cancelled();
            sink.add(chunk);
            hash.add(chunk);
            got += chunk.length;
            progress = (done + got) / _totalBytes;
            notifyListeners();
          }
          await sink.flush();
        } finally {
          await sink.close();
        }
        hash.close();
        if (got != f.bytes || digest.value.toString() != f.sha256) {
          part.deleteSync();
          throw const FormatException('checksum mismatch');
        }
        part.renameSync(target.path);
        done += f.bytes;
      }
      status = SignWritingStatus.installed;
      enabled = true;
      await _prefs.setBool('signwriting', true);
      await _load();
    } on _Cancelled {
      status = SignWritingStatus.notInstalled;
    } catch (e) {
      debugPrint('signbridge: SignWriting download failed: $e');
      status = SignWritingStatus.notInstalled;
      error = 'Download failed. Check your connection and try again.';
    } finally {
      client.close(force: true);
      notifyListeners();
    }
  }

  void cancelDownload() => _cancel = true;

  Future<void> remove() async {
    _unload();
    enabled = false;
    status = SignWritingStatus.notInstalled;
    if (_dir.existsSync()) _dir.deleteSync(recursive: true);
    notifyListeners();
  }

  void _unload() {
    _translator?.dispose();
    _translator = null;
    _service = null;
  }

  @override
  void dispose() {
    _unload();
    super.dispose();
  }
}

class _DigestSink implements Sink<Digest> {
  late Digest value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}

class _Cancelled implements Exception {
  const _Cancelled();
}

class SignWritingService {
  SignWritingService._(this._translator);

  final SignWritingTranslator _translator;

  Future<String> translate(String english) => _translator.translate(english);
}
