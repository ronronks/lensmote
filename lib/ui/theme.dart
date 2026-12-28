import 'package:flutter/material.dart';

/// Neutral grays, so nothing on screen shifts how the picture's colors look. Orange marks what
/// is selected, green means sharp, and red is reserved for recording.
abstract final class Tone {
  static const surround = Color(0xFF1B1B1B);
  static const panel = Color(0xFF262626);
  static const raised = Color(0xFF343434);
  static const line = Color(0xFF414141);

  /// Laid over the picture, under controls.
  static const scrim = Color(0x8C101010);
  static const text = Color(0xFFEDEDED);
  static const muted = Color(0xFFABABAB);
  static const accent = Color(0xFFFF9330);
  static const record = Color(0xFFF03A30);
  static const sharp = Color(0xFF56CC7F);
}

abstract final class Type {
  static const title = TextStyle(fontSize: 40, fontWeight: FontWeight.w300, height: 1.1);
  static const display = TextStyle(fontSize: 30, fontWeight: FontWeight.w400, height: 1.15);
  static const heading = TextStyle(fontSize: 21, fontWeight: FontWeight.w400, height: 1.25);
  static const body = TextStyle(fontSize: 16, height: 1.4);
  static const label = TextStyle(fontSize: 14, height: 1.25, color: Tone.muted);

  /// Digits keep the same width, so readings do not jitter as they change.
  static const reading = TextStyle(
    fontSize: 22,
    height: 1.15,
    fontFeatures: [FontFeature.tabularFigures()],
  );
}

ThemeData buildTheme() => ThemeData(
  brightness: Brightness.dark,
  fontFamily: 'Lensmote',
  scaffoldBackgroundColor: Tone.surround,
  canvasColor: Tone.surround,
  splashFactory: NoSplash.splashFactory,
  colorScheme: const ColorScheme.dark(
    primary: Tone.accent,
    surface: Tone.panel,
    onSurface: Tone.text,
    error: Tone.accent,
  ),
  textSelectionTheme: const TextSelectionThemeData(cursorColor: Tone.accent),
);
