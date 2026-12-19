import 'package:google_mlkit_translation/google_mlkit_translation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SpokenLanguage {
  const SpokenLanguage(this.name, this.speechLocale, this.mlkit);

  final String name;

  /// Locale passed to the OS speech recogniser.
  final String speechLocale;

  /// Null for English (no translation needed).
  final TranslateLanguage? mlkit;
}

const languages = <SpokenLanguage>[
  SpokenLanguage('English', 'en_US', null),
  SpokenLanguage('Hindi', 'hi_IN', TranslateLanguage.hindi),
  SpokenLanguage('Bengali', 'bn_IN', TranslateLanguage.bengali),
  SpokenLanguage('Gujarati', 'gu_IN', TranslateLanguage.gujarati),
  SpokenLanguage('Kannada', 'kn_IN', TranslateLanguage.kannada),
  SpokenLanguage('Marathi', 'mr_IN', TranslateLanguage.marathi),
  SpokenLanguage('Tamil', 'ta_IN', TranslateLanguage.tamil),
  SpokenLanguage('Telugu', 'te_IN', TranslateLanguage.telugu),
  SpokenLanguage('Urdu', 'ur_PK', TranslateLanguage.urdu),
  SpokenLanguage('Arabic', 'ar', TranslateLanguage.arabic),
  SpokenLanguage('Chinese', 'zh_CN', TranslateLanguage.chinese),
  SpokenLanguage('French', 'fr_FR', TranslateLanguage.french),
  SpokenLanguage('German', 'de_DE', TranslateLanguage.german),
  SpokenLanguage('Italian', 'it_IT', TranslateLanguage.italian),
  SpokenLanguage('Japanese', 'ja_JP', TranslateLanguage.japanese),
  SpokenLanguage('Korean', 'ko_KR', TranslateLanguage.korean),
  SpokenLanguage('Portuguese', 'pt_BR', TranslateLanguage.portuguese),
  SpokenLanguage('Russian', 'ru_RU', TranslateLanguage.russian),
  SpokenLanguage('Spanish', 'es_ES', TranslateLanguage.spanish),
];

/// The spoken language is remembered, and the home-screen widget's background service reads it too.
Future<SpokenLanguage> loadLanguage() async {
  final name = (await SharedPreferences.getInstance()).getString('language');
  return languages.firstWhere((l) => l.name == name, orElse: () => languages.first);
}

Future<void> saveLanguage(SpokenLanguage language) async =>
    (await SharedPreferences.getInstance()).setString('language', language.name);

/// On-device ML Kit translation into English. Language packs (~30 MB) download once on first use.
class Translation {
  final _manager = OnDeviceTranslatorModelManager();
  final _translators = <TranslateLanguage, OnDeviceTranslator>{};

  Future<bool> isReady(SpokenLanguage language) async {
    final l = language.mlkit;
    if (l == null) return true;
    return await _manager.isModelDownloaded(l.bcpCode) && await _manager.isModelDownloaded(TranslateLanguage.english.bcpCode);
  }

  Future<void> download(SpokenLanguage language) async {
    final l = language.mlkit;
    if (l == null) return;
    await _manager.downloadModel(l.bcpCode);
    await _manager.downloadModel(TranslateLanguage.english.bcpCode);
  }

  Future<String> toEnglish(SpokenLanguage language, String text) {
    final l = language.mlkit;
    if (l == null) return Future.value(text);
    final t = _translators.putIfAbsent(
      l,
      () => OnDeviceTranslator(sourceLanguage: l, targetLanguage: TranslateLanguage.english),
    );
    return t.translateText(text);
  }

  void dispose() {
    for (final t in _translators.values) {
      t.close();
    }
  }
}
