import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lensmote/app/controller.dart';
import 'package:lensmote/app/demo_scene.dart';
import 'package:lensmote/app/preferences.dart';
import 'package:lensmote/main.dart';
import 'package:lensmote/ptp/codes.dart';
import 'package:lensmote/sony/prop.dart';
import 'package:lensmote/transport/simulator.dart';
import 'package:lensmote/ui/controls.dart';
import 'package:lensmote/ui/dial.dart';
import 'package:lensmote/ui/gallery_screen.dart';
import 'package:lensmote/ui/settings.dart';
import 'package:lensmote/ui/strings.dart';
import 'package:lensmote/ui/viewfinder.dart';

import 'support/fakes.dart';

/// Tests measure text with the font the app really uses.
Future<void> loadFont() async {
  final loader = FontLoader('Lensmote');
  for (final weight in ['Light', 'Regular', 'Bold']) {
    loader.addFont(rootBundle.load('assets/fonts/RobotoCondensed-$weight.ttf'));
  }
  await loader.load();
}

void expectNoOverflow(WidgetTester tester, String where) {
  expect(tester.takeException(), isNull, reason: where);
}

void main() {
  late AppController app;

  setUpAll(loadFont);
  setUp(() {
    TestWidgetsFlutterBinding.instance.defaultBinaryMessenger.setMockStreamHandler(
      const EventChannel('lensmote/usb/events'),
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
  });

  Future<void> settle(WidgetTester tester, [int milliseconds = 60]) async {
    await tester.runAsync(() => Future<void>.delayed(Duration(milliseconds: milliseconds)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// Commands check their own result every 60 ms. Fifteen checks are about a second.
  Future<void> expectSoon(WidgetTester tester, bool Function() condition, String what) async {
    for (var i = 0; i < 15 && !condition(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 60));
    }
    expect(condition(), isTrue, reason: what);
  }

  Future<void> open(WidgetTester tester, Size size, {bool demo = true}) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    app = AppController(Preferences());
    await tester.pumpWidget(LensmoteApp(controller: app));
    if (!demo) return;
    await tester.runAsync(app.startDemo);
    await settle(tester);
  }

  Future<void> close(WidgetTester tester) async {
    var hasLeft = false;
    app.leave().whenComplete(() => hasLeft = true);
    for (var i = 0; i < 20 && !hasLeft; i++) {
      await settle(tester, 5);
    }
    expect(hasLeft, isTrue);
    await tester.pumpWidget(const SizedBox());
    app.dispose();
  }

  testWidgets('a USB failure is retried, then explained with details to copy', (tester) async {
    var opened = 0;
    String? copied;
    final messenger = tester.binding.defaultBinaryMessenger;
    const usb = MethodChannel('lensmote/usb');
    messenger.setMockMethodCallHandler(usb, (call) async {
      switch (call.method) {
        case 'list':
          return [
            {'name': 'usb1', 'product': 'ZV-E10', 'ptp': true, 'permission': true},
          ];
        case 'open':
          opened++;
          return null;
        case 'transact':
          throw PlatformException(code: 'usb', message: 'USB write failed (0x1002, 1500 ms)');
        case 'trace':
          return '0x1002 failed: USB write failed, 1500 ms';
        default:
          return null;
      }
    });
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(usb, null);
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    });

    // The camera is already plugged in and allowed, so Lensmote connects on its own.
    await open(tester, const Size(390, 844), demo: false);
    for (var i = 0; i < 40 && app.problem == null; i++) {
      await settle(tester, 5);
    }
    expect(opened, 2);
    expect(find.textContaining('does not answer over USB'), findsOneWidget);
    expect(find.textContaining('0x1002'), findsNothing);

    await tester.tap(find.text('Technical details'));
    await tester.pump();
    expect(find.textContaining('0x1002 failed'), findsOneWidget);
    expectNoOverflow(tester, 'technical details');
    await tester.tap(find.text('Copy'));
    await tester.pump();
    expect(copied, contains('USB write failed (0x1002, 1500 ms)'));
    await tester.pumpWidget(const SizedBox());
    app.dispose();
  });

  testWidgets('home explains every link', (tester) async {
    await open(tester, const Size(390, 844), demo: false);
    expect(find.text('Plug the camera in'), findsOneWidget);
    await tester.tap(find.text('Bluetooth'));
    await settle(tester, 5);
    expect(find.textContaining('no picture'), findsOneWidget);
    await tester.tap(find.text('Wi-Fi'));
    await settle(tester, 5);
    await tester.ensureVisible(find.text('How to set up the camera'));
    await tester.tap(find.text('How to set up the camera'));
    await settle(tester, 5);
    expect(find.textContaining('PC Remote Cnct Method: Wi-Fi Direct'), findsOneWidget);
    expect(app.preferences.quickWifi, isTrue);
    await tester.ensureVisible(find.text('Fast Wi-Fi'));
    await tester.tap(find.text('Fast Wi-Fi'));
    expect(app.preferences.quickWifi, isFalse);
    expectNoOverflow(tester, 'Wi-Fi setup');
    await tester.pumpWidget(const SizedBox());
    app.dispose();
  });

  testWidgets('a language chosen in the app applies at once', (tester) async {
    addTearDown(() => chosenLanguage = null);
    for (final size in const [Size(360, 640), Size(844, 390), Size(1440, 900)]) {
      await open(tester, size, demo: false);
      for (final MapEntry(key: code, value: name) in languageNames.entries) {
        await tester.tap(find.byIcon(Icons.language));
        await settle(tester, 5);
        await tester.ensureVisible(find.text(name));
        await tester.tap(find.text(name));
        await settle(tester, 5);
        expect(find.text(tr('Plug the camera in')), findsOneWidget, reason: code);
        expectNoOverflow(tester, 'home in $code on $size');
      }
      await tester.pumpWidget(const SizedBox());
      app.dispose();
      chosenLanguage = null;
    }
  });

  testWidgets('the monitor fits in every language', (tester) async {
    addTearDown(() => chosenLanguage = null);
    for (final size in const [Size(360, 640), Size(740, 360)]) {
      await open(tester, size);
      for (final code in languageNames.keys) {
        app.preferences.language = code;
        await settle(tester, 5);
        expectNoOverflow(tester, 'monitor in $code on $size');
      }
      await close(tester);
      chosenLanguage = null;
    }
  });

  testWidgets('a photo reaches the gallery and can be deleted', (tester) async {
    await open(tester, const Size(390, 844));
    await tester.tap(
      find.byWidgetPredicate((widget) => widget is TriggerButton && !widget.isRecord),
    );
    for (var i = 0; i < 40 && app.gallery.photos.isEmpty; i++) {
      await settle(tester, 25);
    }
    expect(app.gallery.photos, hasLength(1));
    await tester.tap(find.byTooltip('Gallery'));
    await settle(tester);
    expect(find.text('Today'), findsOneWidget);
    await tester.tap(find.byType(PhotoTile).last);
    await settle(tester);
    expect(find.text(app.gallery.latest!.name), findsOneWidget);
    // The bar stays at the top and leaves the photo clear.
    expect(tester.getCenter(find.byTooltip('Back').last).dy, lessThan(60));
    await tester.tap(find.byTooltip('Delete'));
    await settle(tester, 5);
    expect(app.gallery.photos, hasLength(1), reason: 'asks first');
    await tester.tap(find.text('Delete'));
    await settle(tester, 5);
    expect(app.gallery.photos, isEmpty);
    expect(find.textContaining('appear here'), findsOneWidget);
    await tester.tap(find.byTooltip('Back'));
    await settle(tester);
    expect(find.byType(Viewfinder), findsOneWidget);
    await close(tester);
  });

  testWidgets('the zoom motor always gets its stop', (tester) async {
    await open(tester, const Size(390, 844), demo: false);
    final link = RecordingTransport(SimulatedCamera(renderScene: renderDemoScene));
    await tester.runAsync(() => app.startDemo(link));
    await settle(tester);
    List<int> zoomed() => [
      for (final entry in link.log)
        if (entry.operation == Op.sonyControl && entry.params.first == Prop.zoom) entry.data!.first,
    ];
    Future<void> expectZoom(List<int> moves, String reason) async {
      for (var i = 0; i < 40 && zoomed().length < moves.length; i++) {
        await settle(tester, 10);
      }
      expect(zoomed(), moves, reason: reason);
      link.log.clear();
    }

    Future<List<TestGesture>> pinchOpen() async {
      final center = tester.getCenter(find.byType(Viewfinder));
      final fingers = [
        await tester.startGesture(center - const Offset(30, 0), pointer: 7),
        await tester.startGesture(center + const Offset(30, 0), pointer: 8),
      ];
      for (var i = 0; i < 6; i++) {
        await fingers[0].moveBy(const Offset(-12, 0));
        await fingers[1].moveBy(const Offset(12, 0));
        await tester.pump();
      }
      return fingers;
    }

    link.log.clear();
    final hold = await tester.startGesture(tester.getCenter(find.text('T')));
    await expectZoom([1], 'holding T');
    await hold.up();
    await expectZoom([0], 'letting go of T');

    var fingers = await pinchOpen();
    for (final finger in fingers) {
      await finger.up();
    }
    await expectZoom([1, 0], 'a whole pinch');

    fingers = await pinchOpen();
    tester.view.physicalSize = const Size(844, 390);
    await tester.pump();
    await expectZoom([1, 0], 'the phone turned during a pinch');
    for (final finger in fingers) {
      await finger.up();
    }

    await tester.runAsync(() => app.camera!.zoom(1));
    link.log.clear();
    await close(tester);
    expect(zoomed(), [0], reason: 'disconnected while zooming');
  });

  testWidgets('tapping the frame rate explains it', (tester) async {
    addTearDown(() => chosenLanguage = null);
    await open(tester, const Size(360, 640));
    for (final code in languageNames.keys) {
      app.preferences.language = code;
      await settle(tester, 5);
      await tester.tap(find.textContaining(' fps '));
      await settle(tester, 5);
      expect(find.text(tr('Speed test')), findsOneWidget, reason: code);
      expectNoOverflow(tester, 'speed sheet in $code');
      await tester.tapAt(const Offset(180, 20));
      await settle(tester, 5);
      await settle(tester, 5);
    }
    await close(tester);
  });

  testWidgets('dragging on the picture changes the exposure', (tester) async {
    await open(tester, const Size(390, 844));
    final before = app.camera![Prop.exposureBias]!.intValue;
    await tester.timedDrag(
      find.byType(Viewfinder),
      const Offset(0, -80),
      const Duration(milliseconds: 300),
    );
    await expectSoon(
      tester,
      () => app.camera![Prop.exposureBias]!.intValue > before,
      'a brighter picture',
    );
    await close(tester);
  });

  testWidgets('a volume key works the large button', (tester) async {
    await open(tester, const Size(844, 390));
    expect(app.camera!.isMovieMode, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeUp, platform: 'android');
    await expectSoon(tester, () => app.camera!.isRecording, 'recording');
    await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeDown, platform: 'android');
    await expectSoon(tester, () => !app.camera!.isRecording, 'stopped');
    await close(tester);
  });

  for (final (name, size) in const [
    ('small phone', Size(360, 640)),
    ('phone upright', Size(390, 844)),
    ('phone sideways', Size(844, 390)),
    ('tablet upright', Size(820, 1180)),
    ('tablet sideways', Size(1180, 820)),
    ('desktop', Size(1440, 900)),
  ]) {
    testWidgets('every tool fits on a $name', (tester) async {
      await open(tester, size);
      expect(app.stage, Stage.monitor);
      expect(find.byType(Viewfinder), findsOneWidget);
      for (final tool in ['Mode', 'Aperture', 'ISO', 'Compensation', 'White balance', 'Focus']) {
        await tester.tap(find.text(tool).first);
        await settle(tester, 5);
        expectNoOverflow(tester, tool);
      }
      if (find.byType(SettingsPanel).evaluate().isEmpty) {
        await tester.tap(find.byTooltip('All settings'));
        await settle(tester, 5);
      }
      expect(find.byType(SettingsPanel), findsOneWidget);
      for (final topic in ['Color', 'Photo', 'Movie', 'Monitor']) {
        final tab = find.descendant(of: find.byType(SettingsPanel), matching: find.text(topic));
        await tester.ensureVisible(tab.first);
        await tester.tap(tab.first);
        await settle(tester, 5);
        expectNoOverflow(tester, topic);
      }
      await close(tester);
    });
  }

  testWidgets('dragging the dial changes the camera', (tester) async {
    await open(tester, const Size(390, 844));
    final before = app.camera![Prop.shutterSpeed]!.intValue;
    await tester.drag(find.byType(Dial), const Offset(-150, 0));
    await tester.pumpAndSettle(
      const Duration(milliseconds: 16),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 3),
    );
    await settle(tester, 400);
    final after = app.camera![Prop.shutterSpeed]!.intValue;
    expect(after, isNot(before));
    expect(app.writer![Prop.shutterSpeed], after);
    await close(tester);
  });

  testWidgets('a button turns the screen, and leaving gives the choice back', (tester) async {
    final asked = <List<Object?>>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemChrome.setPreferredOrientations') {
        asked.add(call.arguments as List<Object?>);
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));

    await open(tester, const Size(360, 780));
    expectNoOverflow(tester, 'upright');
    await tester.tap(find.byTooltip('Turn sideways'));
    expect(asked.last, ['DeviceOrientation.landscapeLeft', 'DeviceOrientation.landscapeRight']);

    tester.view.physicalSize = const Size(780, 360);
    await settle(tester);
    expectNoOverflow(tester, 'sideways');
    await tester.tap(find.byTooltip('Only the picture'));
    await settle(tester);
    expectNoOverflow(tester, 'only the picture');
    await tester.tap(find.byTooltip('Turn upright'));
    expect(asked.last, ['DeviceOrientation.portraitUp']);

    await close(tester);
    expect(asked.last, isEmpty);
  });

  testWidgets('REC lights the tally frame', (tester) async {
    await open(tester, const Size(390, 844));
    await tester.tap(
      find.byWidgetPredicate((widget) => widget is TriggerButton && widget.isRecord),
    );
    await expectSoon(tester, () => app.camera!.isRecording, 'recording');
    expect(find.textContaining('REC 00:0'), findsOneWidget);
    await close(tester);
  });

  testWidgets('keyboard steps the selected value', (tester) async {
    await open(tester, const Size(1440, 900));
    final before = app.camera![Prop.shutterSpeed]!.intValue;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await expectSoon(
      tester,
      () => app.camera![Prop.shutterSpeed]!.intValue != before,
      'another shutter speed',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
    expect(app.preferences.peaking, isTrue);
    await close(tester);
  });

  testWidgets('a lost camera leads back home with an explanation', (tester) async {
    await open(tester, const Size(390, 844), demo: false);
    final body = SimulatedCamera(renderScene: renderDemoScene);
    await tester.runAsync(() => app.startDemo(body));
    await settle(tester);
    expect(app.stage, Stage.monitor);
    body.unplug();
    await settle(tester);
    await settle(tester);
    expect(find.text('The connection to the camera was lost'), findsOneWidget);
    expect(app.camera, isNull);
    await tester.pumpWidget(const SizedBox());
    app.dispose();
  });
}
