import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../ptp/bytes.dart';
import '../sony/prop.dart';
import '../sony/sony_camera.dart' show shutterSeconds;
import '../transport/simulator.dart';

const _width = 720;
const _height = 480;
final _clock = Stopwatch()..start();

/// Paints a small interview set that reacts to the simulated camera's exposure, color, focus
/// and zoom, so every control has a visible effect without a camera.
Future<Uint8List> renderDemoScene(SimulatedCamera camera) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  const bounds = ui.Rect.fromLTWH(0, 0, _width * 1.0, _height * 1.0);
  canvas.clipRect(bounds);
  canvas.saveLayer(bounds, ui.Paint()..colorFilter = ui.ColorFilter.matrix(_grade(camera)));

  final zoom = camera.value(Prop.zoomScale) / 1000;
  canvas
    ..translate(_width / 2, _height / 2)
    ..scale(zoom)
    ..translate(-_width / 2, -_height / 2);

  final aperture = camera.value(Prop.aperture) / 100;
  final isManual = camera.value(Prop.focusMode) == 1;
  final focus = isManual ? camera.value(Prop.focusPosition) : 50;
  final blur = 14 / aperture;
  _blurred(canvas, bounds, blur * (100 - focus) / 50, _paintRoom);
  _blurred(canvas, bounds, blur * (focus - 50).abs() / 25, _paintSubject);

  canvas.restore();
  final picture = recorder.endRecording();
  final image = await picture.toImage(_width, _height);
  picture.dispose();
  final pixels = await image.toByteData();
  image.dispose();
  return _bitmap(pixels!.buffer.asUint8List());
}

/// Exposure relative to 1/50, F2.8, ISO 800, plus white balance and a flat look for S-Log.
List<double> _grade(SimulatedCamera camera) {
  final aperture = camera.value(Prop.aperture) / 100;
  final shutter = math.min(shutterSeconds(camera.value(Prop.shutterSpeed)), 30);
  final rawIso = camera.value(Prop.iso) & 0xFFFFFF;
  final bias = camera.value(Prop.exposureBias) / 1000;
  final stops = rawIso == 0xFFFFFF
      ? bias
      : _log2(shutter * 50) + _log2(rawIso / 800) - 2 * _log2(aperture / 2.8) + bias;
  final gain = math.pow(2, stops / 2.2).toDouble();

  final kelvin = switch (camera.value(Prop.whiteBalance)) {
    0x8012 => camera.value(Prop.colorTemperature).toDouble(),
    0x0006 => 3200.0,
    0x8010 => 6300.0,
    0x8011 => 7200.0,
    0x8002 => 4300.0,
    _ => 5500.0,
  };
  final warmth = (_log2(kelvin / 5500) * 0.32).clamp(-0.4, 0.4);
  final red = gain * (1 + warmth);
  final blue = gain * (1 - warmth);

  final isLog = {7, 8, 9}.contains(camera.value(Prop.pictureProfile));
  final contrast = isLog ? 0.48 : 1.0;
  final lift = isLog ? 58.0 : 0.0;
  return [
    red * contrast, 0, 0, 0, lift, //
    0, gain * contrast, 0, 0, lift, //
    0, 0, blue * contrast, 0, lift, //
    0, 0, 0, 1, 0,
  ];
}

double _log2(num value) => math.log(value) / math.ln2;

void _blurred(ui.Canvas canvas, ui.Rect bounds, double sigma, void Function(ui.Canvas) paint) {
  if (sigma < 0.4) return paint(canvas);
  final filter = ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: ui.TileMode.decal);
  canvas.saveLayer(bounds.inflate(40), ui.Paint()..imageFilter = filter);
  paint(canvas);
  canvas.restore();
}

ui.Paint _fill(int color) => ui.Paint()..color = ui.Color(color);

void _paintRoom(ui.Canvas canvas) {
  canvas.drawRect(
    const ui.Rect.fromLTWH(-40, -40, 800, 560),
    ui.Paint()
      ..shader = ui.Gradient.linear(const ui.Offset(0, 0), const ui.Offset(720, 420), const [
        ui.Color(0xFF4B5A5C),
        ui.Color(0xFF27302F),
      ]),
  );
  // Window: bright enough to trigger zebra.
  canvas.drawRect(const ui.Rect.fromLTWH(44, 50, 150, 210), _fill(0xFFF4F7F8));
  canvas.drawRect(const ui.Rect.fromLTWH(115, 50, 7, 210), _fill(0xFF59615F));
  canvas.drawRect(const ui.Rect.fromLTWH(44, 150, 150, 7), _fill(0xFF59615F));
  // Lamp and its glow.
  canvas.drawCircle(
    const ui.Offset(610, 140),
    120,
    ui.Paint()
      ..shader = ui.Gradient.radial(const ui.Offset(610, 140), 120, const [
        ui.Color(0xAAFFC76B),
        ui.Color(0x00FFC76B),
      ]),
  );
  canvas.drawRect(const ui.Rect.fromLTWH(606, 170, 8, 240), _fill(0xFF1E2423));
  canvas.drawPath(
    ui.Path()..addPolygon(const [
      ui.Offset(582, 100),
      ui.Offset(638, 100),
      ui.Offset(660, 172),
      ui.Offset(560, 172),
    ], true),
    _fill(0xFFFFDD9E),
  );
  // Shelf with books.
  canvas.drawRect(const ui.Rect.fromLTWH(262, 132, 190, 8), _fill(0xFF74573D));
  const books = [0xFF9C4A3C, 0xFF3F6C86, 0xFFC9A24B, 0xFF5B7F56, 0xFF7C5A84, 0xFFB7B2A4];
  for (var i = 0; i < 11; i++) {
    final height = 50.0 + (i * 17) % 24;
    canvas.drawRect(ui.Rect.fromLTWH(270 + i * 15, 132 - height, 12, height), _fill(books[i % 6]));
  }
  canvas.drawRect(const ui.Rect.fromLTWH(-40, 408, 800, 120), _fill(0xFF5E4835));
}

void _paintSubject(ui.Canvas canvas) {
  final time = _clock.elapsedMilliseconds / 1000;
  final sway = math.sin(time * 1.1) * 7;
  canvas
    ..save()
    ..translate(sway, 0);
  canvas.drawPath(
    ui.Path()
      ..moveTo(232, 490)
      ..cubicTo(236, 372, 300, 344, 360, 342)
      ..cubicTo(420, 344, 484, 372, 488, 490)
      ..close(),
    _fill(0xFF2F5D73),
  );
  // Knit pattern: fine contrast for focus peaking.
  final knit = ui.Paint()
    ..color = const ui.Color(0x55CDE4EC)
    ..strokeWidth = 1.4;
  for (var x = 262.0; x < 462; x += 9) {
    canvas.drawLine(ui.Offset(x, 398), ui.Offset(x + 5, 480), knit);
  }
  canvas.drawRect(const ui.Rect.fromLTWH(334, 296, 52, 62), _fill(0xFFC08F70));
  canvas.drawOval(const ui.Rect.fromLTWH(298, 172, 124, 154), _fill(0xFFD9A98A));
  canvas.drawPath(
    ui.Path()
      ..moveTo(292, 252)
      ..cubicTo(280, 150, 340, 140, 366, 146)
      ..cubicTo(436, 146, 438, 210, 428, 256)
      ..cubicTo(420, 214, 396, 200, 356, 204)
      ..cubicTo(322, 206, 304, 222, 292, 252)
      ..close(),
    _fill(0xFF33241C),
  );
  final blink = time % 4 < 0.14 ? 0.8 : 5.0;
  for (final x in const [334.0, 384.0]) {
    canvas.drawOval(
      ui.Rect.fromCenter(center: ui.Offset(x, 246), width: 10, height: blink * 2),
      _fill(0xFF221A16),
    );
  }
  canvas.drawArc(
    const ui.Rect.fromLTWH(338, 272, 44, 26),
    0.35,
    2.4,
    false,
    ui.Paint()
      ..color = const ui.Color(0xFF8E4F44)
      ..style = ui.PaintingStyle.stroke
      ..strokeWidth = 3.4,
  );
  canvas.restore();

  // Color chart, for judging white balance and false color.
  const patches = [
    0xFF735244, 0xFFC29682, 0xFF627A9D, 0xFF576C43, 0xFFD67E2C, 0xFF505BA6, //
    0xFFF3F3F2, 0xFFC8C8C8, 0xFFA0A0A0, 0xFF7A7A7A, 0xFF555555, 0xFF343434,
  ];
  canvas.drawRect(const ui.Rect.fromLTWH(536, 356, 134, 50), _fill(0xFF121212));
  for (var i = 0; i < patches.length; i++) {
    canvas.drawRect(
      ui.Rect.fromLTWH(540 + (i % 6) * 21.5, 360 + (i ~/ 6) * 22, 18.5, 19),
      _fill(patches[i]),
    );
  }
}

/// Wraps raw RGBA pixels as an uncompressed BMP: instant to write, and every platform reads it.
Uint8List _bitmap(Uint8List pixels) {
  const headerSize = 14 + 108;
  final writer = ByteWriter()
    ..u16(0x4D42)
    ..u32(headerSize + pixels.length)
    ..u32(0)
    ..u32(headerSize)
    ..u32(108)
    ..u32(_width)
    ..u32(-_height & 0xFFFFFFFF) // Negative: rows go from top to bottom.
    ..u16(1)
    ..u16(32)
    ..u32(3) // Channel masks follow.
    ..u32(pixels.length)
    ..u32(2835)
    ..u32(2835)
    ..u32(0)
    ..u32(0)
    ..u32(0x000000FF)
    ..u32(0x0000FF00)
    ..u32(0x00FF0000)
    ..u32(0xFF000000)
    ..u32(0x73524742) // sRGB
    ..bytes(Uint8List(48))
    ..bytes(pixels);
  return writer.take();
}
