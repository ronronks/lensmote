# Contributing

You don't need to write code to help. Testing on another camera or fixing a translation is just as useful.

## Report your camera

So far this has only been tested on one Sony ZV-E10. Reports from other Sony bodies, phones, or Apple devices are the most useful thing right now.

1. Connect the camera and open **All settings → Camera → Copy camera report**.
2. Open an issue with the **Camera report** template and paste it in.
3. Mention how you connected (USB-C, Wi-Fi, or Bluetooth) and what worked or broke.

The report only contains property IDs and values, no serial number.

If the camera won't connect at all, copy the text under **Technical details** on the home screen instead.

If a setting shows a raw number instead of a name, mention what the camera's own screen says for that value so it can be added to the catalog.

## Translations

Translations are in `lib/l10n`, one file per language. English string on the left, translation on the right. Native fixes for German, Spanish, French, and Portuguese are welcome (only Italian gets used daily right now).

To add a language:

1. Copy a file in `lib/l10n` and translate the right-hand side.
2. Add it to `languageNames` and `translations` in `lib/ui/strings.dart`.
3. Run `flutter test` to check nothing is missing.

## Code changes

See [docs/building.md](docs/building.md) and [docs/how-it-works.md](docs/how-it-works.md). You don't need a camera to work on it since Demo Mode and the tests use the simulated ZV-E10.

Before opening a PR:

```bash
dart format lib test
flutter analyze
flutter test
```

If you changed Android Kotlin files, run its unit tests too (after at least one Android build):

```bash
(cd android && ./gradlew :app:testDebugUnitTest)
```

A few house rules:

- **Keep Sony logic in Dart.** Kotlin and Swift only shuttle bytes, so protocol fixes apply everywhere.
- **Reproduce quirks in the simulator first.** Update `lib/transport/simulator.dart`, write a failing test, then fix it.
- **Only name values you can verify.** Add labels to `lib/sony/catalog.dart` only if seen on real hardware or backed by a source.
- **No third-party packages.** Open an issue first if you really think one is needed.
- **Keep translations in sync.** Add new strings to every file in `lib/l10n` (English placeholder is fine if you note it in the PR).

By contributing you agree to license your changes under the [MIT License](LICENSE).
