# Building Lensmote

One Flutter codebase for Android, iOS, iPadOS, and macOS, plus a browser demo. No third-party Dart packages, no API keys.

## Requirements

| Target | Needed |
|---|---|
| Everything | [Flutter](https://docs.flutter.dev/get-started/install) 3.44 or newer |
| Android | Android SDK and JDK 21 (included with [Android Studio](https://developer.android.com/studio)) |
| iOS / iPadOS | macOS, [Xcode](https://developer.apple.com/xcode/), CocoaPods, Apple ID |
| macOS | macOS, Xcode, CocoaPods |

Run `flutter doctor` to check what's missing.

## Running it

From the repo root:

```bash
flutter pub get
flutter run
```

To run the UI in Chrome without a phone or camera:

```bash
flutter run -d chrome
```

Pick **Try it without a camera** on the home screen. Browser builds only support Demo Mode since browsers can't talk raw USB PTP or PTP/IP.

## Android

Requires Android 10 (API 29) or newer. Plug in your phone with USB debugging enabled:

```bash
flutter run
```

For an optimized build installed directly onto your connected phone:

```bash
flutter run --release
```

### Common Gradle issues

**Build fails at `JdkImageTransform` or `jlink`**
Flutter picked up a JDK version that's too new (Java 26 breaks `jlink`; JDK 21 works). Point Flutter to JDK 21:

```bash
flutter config --jdk-dir /path/to/jdk-21
```

**Gradle wants a different NDK version**
If you already have an NDK installed and want Gradle to use it, add this to `~/.gradle/gradle.properties`:

```properties
lensmoteNdkVersion=27.0.12077973
```

## iOS and iPadOS

Requires iOS 16 or newer.

1. Open `ios/Runner.xcworkspace` in Xcode.
2. Select **Runner** → **Signing & Capabilities** and choose your team.
3. If Xcode complains that `app.lensmote.camera` is taken, change the bundle identifier to your own.
4. Plug in your device and run:

   ```bash
   flutter run --release
   ```

With a free Apple ID, the app stops opening after 7 days and you'll have to run `flutter run --release` again.

## macOS

Requires macOS 12 or newer.

```bash
flutter run -d macos --release
```

Or build the `.app` bundle locally at `build/macos/Build/Products/Release/Lensmote.app`:

```bash
flutter build macos --release
```

## Tests and checks

```bash
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test
```

Tests run against the built-in ZV-E10 simulator, so no camera or phone is needed.

To run the Android Kotlin USB unit tests (you need at least one Android build first so `android/gradlew` exists):

```bash
(cd android && ./gradlew :app:testDebugUnitTest)
```

## Latency tracing

To log per-frame timing (queue wait, camera wait, byte transfer in microseconds):

```bash
flutter run --release --dart-define=LENSMOTE_TRACE=true
```

Lines are prefixed with `LENSMOTE`.

## Regenerating assets

Screenshots (generated from Demo Mode):

```bash
flutter test tool/screenshots_test.dart
```

App icons (needs Python and Pillow):

```bash
python3 tool/make_icons.py
```
