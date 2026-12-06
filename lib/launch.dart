import 'dart:io' show Platform;

import 'package:flutter/services.dart';
import 'package:quick_actions/quick_actions.dart';

/// How the app was opened: from the Android home-screen widget or launcher shortcut (a platform channel in
/// MainActivity), or from the iOS home-screen quick action. Each calls [onListen]: start listening right away.
class Launch {
  static const _channel = MethodChannel('signbridge/launch');

  static Future<void> init({required void Function() onListen}) async {
    if (Platform.isAndroid) {
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'action' && call.arguments == 'listen') onListen();
      });
      try {
        if (await _channel.invokeMethod<String>('initialAction') == 'listen') onListen();
      } on MissingPluginException {
        // Not running inside MainActivity (tests).
      }
    } else if (Platform.isIOS) {
      const quick = QuickActions();
      await quick.initialize((type) {
        if (type == 'listen') onListen();
      });
      await quick.setShortcutItems(const [ShortcutItem(type: 'listen', localizedTitle: 'Listen and sign')]);
    }
  }
}
