import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lensmote/ui/strings.dart';

void main() {
  tearDown(() => chosenLanguage = null);

  test('every language says everything', () {
    final keys = translations['it']!.keys.toSet();
    for (final MapEntry(key: code, value: words) in translations.entries) {
      expect(words.keys.toSet(), keys, reason: code);
      expect(words.values.where((text) => text.trim().isEmpty), isEmpty, reason: code);
    }
    expect(languageNames.keys.toSet(), {'en', ...translations.keys});
  });

  test('every text in the interface has a translation', () {
    final direct = RegExp(r"\btr\(\s*'((?:[^'\\]|\\.)*)'");
    for (final file in Directory('lib').listSync(recursive: true).whereType<File>()) {
      for (final match in direct.allMatches(file.readAsStringSync())) {
        expect(translations['it'], contains(match[1]), reason: file.path);
      }
    }
  });

  test('the choice in the app wins over the device', () {
    chosenLanguage = 'fr';
    expect(tr('Gallery'), 'Galerie');
    chosenLanguage = 'it';
    expect(tr('Gallery'), 'Galleria');
    expect(formatDay(DateTime(2026, 3, 7)), '07/03/2026');
    chosenLanguage = 'en';
    expect(tr('Gallery'), 'Gallery');
  });
}
