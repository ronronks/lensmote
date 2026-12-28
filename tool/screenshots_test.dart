/// Draws the pictures of the documentation from the demo. Run from the project folder:
///
///     flutter test tool/screenshots_test.dart
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lensmote/app/controller.dart';
import 'package:lensmote/app/preferences.dart';
import 'package:lensmote/main.dart';
import 'package:lensmote/ui/controls.dart';

const _upright = Size(360, 780);
const _sideways = Size(780, 360);

void main() {
  final page = GlobalKey();

  setUpAll(() async {
    Future<ByteData> file(String path) async => ByteData.sublistView(File(path).readAsBytesSync());
    final text = FontLoader('Lensmote');
    for (final weight in ['Light', 'Regular', 'Bold']) {
      text.addFont(file('assets/fonts/RobotoCondensed-$weight.ttf'));
    }
    await text.load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });

  Future<void> settle(WidgetTester tester, [int times = 12]) async {
    for (var i = 0; i < times; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<ui.Image> shoot(WidgetTester tester) async {
    final boundary = page.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    return (await tester.runAsync(() => boundary.toImage(pixelRatio: 2)))!;
  }

  /// Puts pictures of the same height side by side, with round corners like a phone.
  Future<void> save(WidgetTester tester, String path, List<ui.Image> pictures) async {
    const height = 640.0;
    const gap = 40.0;
    double width(ui.Image image) => image.width * height / image.height;
    final total = pictures.fold(gap, (sum, image) => sum + width(image) + gap);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..drawColor(const Color(0xFF3A3A3A), BlendMode.src);
    var left = gap;
    for (final image in pictures) {
      final place = Rect.fromLTWH(left, gap, width(image), height);
      canvas
        ..save()
        ..clipRRect(RRect.fromRectAndRadius(place, const Radius.circular(24)))
        ..drawImageRect(
          image,
          Offset.zero & Size(image.width * 1.0, image.height * 1.0),
          place,
          Paint()..filterQuality = FilterQuality.medium,
        )
        ..restore();
      left += width(image) + gap;
    }
    final sheet = recorder.endRecording();
    await tester.runAsync(() async {
      final image = await sheet.toImage(total.round(), (height + 2 * gap).round());
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File(path).writeAsBytesSync(png!.buffer.asUint8List());
    });
  }

  testWidgets('pictures for the documentation', (tester) async {
    debugDisableShadows = false;
    tester.view
      ..physicalSize = _upright
      ..devicePixelRatio = 1;
    final messenger = tester.binding.defaultBinaryMessenger;
    for (final name in ['lensmote/usb/events', 'lensmote/ble/events']) {
      messenger.setMockStreamHandler(
        EventChannel(name),
        MockStreamHandler.inline(onListen: (_, _) {}),
      );
    }

    final app = AppController(Preferences());
    await tester.pumpWidget(
      RepaintBoundary(
        key: page,
        child: LensmoteApp(controller: app),
      ),
    );
    await settle(tester, 4);
    final home = await shoot(tester);

    await tester.runAsync(app.startDemo);
    await settle(tester);
    await tester.tap(
      find.byWidgetPredicate((widget) => widget is TriggerButton && widget.label == 'Take photo'),
    );
    await settle(tester, 60);
    app.preferences.peaking = true;
    await settle(tester);
    final monitor = await shoot(tester);
    await tester.tap(find.byTooltip('All settings'));
    await settle(tester);
    final settings = await shoot(tester);
    await tester.tap(find.byTooltip('Close'));

    tester.view.physicalSize = _sideways;
    await settle(tester);
    final sideways = await shoot(tester);

    await save(tester, 'docs/monitor.png', [monitor, sideways]);
    await save(tester, 'docs/screens.png', [home, monitor, settings]);

    app.leave().ignore();
    await settle(tester);
    await tester.pumpWidget(const SizedBox());
    app.dispose();
    debugDisableShadows = true;
  });
}
