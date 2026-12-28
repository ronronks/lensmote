import 'dart:ui';

import '../l10n/de.dart';
import '../l10n/es.dart';
import '../l10n/fr.dart';
import '../l10n/it.dart';
import '../l10n/pt.dart';

/// Every language the app speaks, by its own name. To add one, copy a file in `lib/l10n`,
/// translate the right-hand side and list it here and in [translations].
const languageNames = {
  'en': 'English',
  'de': 'Deutsch',
  'es': 'Español',
  'fr': 'Français',
  'it': 'Italiano',
  'pt': 'Português',
};

const translations = {'de': german, 'es': spanish, 'fr': french, 'it': italian, 'pt': portuguese};

/// Language code picked in the app. Null follows the device.
String? chosenLanguage;

String get _language => chosenLanguage ?? PlatformDispatcher.instance.locale.languageCode;

/// Translates interface text. The English sentence is its own key, so the code stays readable
/// and a missing translation falls back to English.
String tr(String english) => translations[_language]?[english] ?? english;

String formatDay(DateTime day) {
  String two(int value) => '$value'.padLeft(2, '0');
  return switch (_language) {
    'de' => '${two(day.day)}.${two(day.month)}.${day.year}',
    'es' || 'fr' || 'it' || 'pt' => '${two(day.day)}/${two(day.month)}/${day.year}',
    _ => '${day.year}-${two(day.month)}-${two(day.day)}',
  };
}

String formatTime(DateTime time) =>
    '${'${time.hour}'.padLeft(2, '0')}:${'${time.minute}'.padLeft(2, '0')}';
