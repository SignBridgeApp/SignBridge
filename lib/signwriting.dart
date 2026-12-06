import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:signwriting_mt/signwriting_mt.dart';

/// Loads the on-device SignWriting model in the background. Failures are not fatal: the animation works without it.
class SignWritingService {
  SignWritingService._(this._translator);

  final SignWritingTranslator _translator;

  static Future<SignWritingService?> load() async {
    try {
      // The cache directory, not Application Support: iOS backs the latter up to iCloud, and these 74 MB are
      // copied from the bundle again whenever they are missing.
      final dir = await getApplicationCacheDirectory();
      final translator = await SignWritingTranslator.load(
        readAsset: (name) async {
          final data = await rootBundle.load('packages/signwriting_mt/assets/$name');
          return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
        },
        cacheDirectory: '${dir.path}/signwriting',
      );
      return SignWritingService._(translator);
    } catch (e) {
      debugPrint('signbridge: SignWriting unavailable: $e');
      return null;
    }
  }

  Future<String> translate(String english) => _translator.translate(english);

  void dispose() => _translator.dispose();
}
