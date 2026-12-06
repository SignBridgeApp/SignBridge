import 'package:flutter/material.dart';

/// Apple-style system colours and surfaces.
class Palette {
  const Palette._(this.dark);

  factory Palette.of(BuildContext context) => Palette._(Theme.of(context).brightness == Brightness.dark);

  final bool dark;

  Color get background => dark ? const Color(0xFF000000) : const Color(0xFFF2F2F7);
  Color get card => dark ? const Color(0xFF1C1C1E) : Colors.white;
  Color get label => dark ? Colors.white : Colors.black;
  Color get secondary => dark ? const Color(0x99EBEBF5) : const Color(0x993C3C43);
  Color get tertiary => dark ? const Color(0x4DEBEBF5) : const Color(0x4D3C3C43);
  Color get fill => dark ? const Color(0x5C787880) : const Color(0x1F787880);
  Color get accent => dark ? const Color(0xFF0A84FF) : const Color(0xFF007AFF);
  Color get red => dark ? const Color(0xFFFF453A) : const Color(0xFFFF3B30);
  Color get skin => dark ? const Color(0xFFFFB86B) : const Color(0xFFE8892B);
}

ThemeData buildTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final p = Palette._(dark);
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    fontFamily: 'Inter',
    scaffoldBackgroundColor: p.background,
    colorScheme: ColorScheme.fromSeed(seedColor: p.accent, brightness: brightness).copyWith(
      primary: p.accent,
      surface: p.card,
    ),
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
  );
}
