import 'package:flutter_test/flutter_test.dart';
import 'package:lensmote/app/report.dart';
import 'package:lensmote/app/setting_writer.dart';
import 'package:lensmote/ptp/codes.dart';
import 'package:lensmote/ptp/transport.dart';
import 'package:lensmote/sony/catalog.dart';
import 'package:lensmote/sony/prop.dart';
import 'package:lensmote/sony/property.dart';
import 'package:lensmote/sony/sony_camera.dart';
import 'package:lensmote/transport/simulator.dart';

import 'support/fakes.dart';

void main() {
  late SimulatedCamera body;
  late RecordingTransport link;
  late SonyCamera camera;

  setUp(() async {
    body = simulatedCamera();
    link = RecordingTransport(body);
    camera = sessionWith(link);
    await camera.connect();
  });
  tearDown(() => camera.close());

  int time(int numerator, int denominator) => numerator * 0x10000 + denominator;

  test('shakes hands in the order Sony requires', () {
    final steps = [for (final call in link.log.take(7)) (call.operation, call.params.firstOrNull)];
    expect(steps, [
      (Op.openSession, 1),
      (Op.getDeviceInfo, null),
      (Op.sonyConnect, 1),
      (Op.sonyConnect, 2),
      (Op.sonyGetExtDeviceInfo, 300),
      (Op.sonyConnect, 3),
      (Op.sonySetProperty, Prop.priorityMode),
    ]);
    expect(camera.model, 'ZV-E10');
    expect(camera.protocol, SonyProtocol.v2);
  });

  test('joins the value of one property with the choices of its twin', () {
    final iso = camera[Prop.iso]!;
    expect(iso.intValue, 800);
    expect(iso.writable, isTrue);
    expect(iso.options, contains(3200));
  });

  test('writes shutter, ISO and compensation through their direct properties', () async {
    link.log.clear();
    await camera.set(Prop.shutterSpeed, time(1, 100));
    await camera.set(Prop.iso, 3200);
    await camera.set(Prop.exposureBias, -1300);
    final written = [
      for (final call in link.log)
        if (call.operation == Op.sonySetProperty) call.params.first,
    ];
    expect(written, [Prop.shutterSpeedDirect, Prop.isoDirect, Prop.exposureBiasDirect]);
    expect(body.value(Prop.shutterSpeed), time(1, 100));
    expect(body.value(Prop.iso), 3200);
    expect(camera[Prop.exposureBias]!.intValue, -1300);
  });

  test('turns the aperture notch by notch in both directions', () async {
    await camera.set(Prop.aperture, 560);
    expect(body.value(Prop.aperture), 560);
    await camera.set(Prop.aperture, 200);
    expect(body.value(Prop.aperture), 200);
  });

  test('stops at the limit of the lens and says so', () async {
    await expectLater(camera.set(Prop.aperture, 140), throwsA(isA<SettingRefused>()));
    expect(body.value(Prop.aperture), 180);
  });

  test('reports a value the camera ignored', () async {
    await expectLater(camera.set(Prop.whiteBalance, 0x8099), throwsA(isA<SettingRefused>()));
    expect(camera[Prop.whiteBalance]!.intValue, 2);
  });

  test('starts and stops recording', () async {
    await camera.toggleRecording();
    expect(body.isRecording, isTrue);
    expect(camera.isRecording, isTrue);
    await camera.toggleRecording();
    expect(body.isRecording, isFalse);
  });

  test('receives a photo and releases the shutter', () async {
    final arrived = camera.images.first;
    link.log.clear();
    await camera.takePhoto();
    final photo = await arrived;
    expect(photo.name, 'DSC00001.JPG');
    expect(photo.mimeType, 'image/jpeg');
    expect(photo.bytes, picture);
    final presses = [
      for (final call in link.log)
        if (call.operation == Op.sonyControl) (call.params.first, call.data!.first),
    ];
    expect(presses, [
      (Prop.halfPress, 2),
      (Prop.fullPress, 2),
      (Prop.fullPress, 1),
      (Prop.halfPress, 1),
    ]);
  });

  test('never reads a photo before the camera says it is complete', () async {
    await camera.refresh();
    expect(link.log.where((call) => call.params.firstOrNull == SonyObject.capturedImage), isEmpty);
  });

  test('waits for the body to warm up before the first photo', () async {
    final cold = SonyCamera(
      simulatedCamera(),
      settle: const Duration(milliseconds: 1),
      warmUp: const Duration(milliseconds: 150),
    );
    addTearDown(cold.close);
    await cold.connect();
    final watch = Stopwatch()..start();
    await cold.takePhoto();
    expect(watch.elapsedMilliseconds, greaterThan(100));
  });

  test('maps a tap to the focus grid', () async {
    await camera.focusAt(1, 0.5);
    expect(body.focusPoint, (639, 240));
    await camera.focusAt(-3, 9);
    expect(body.focusPoint, (0, 479));
  });

  test('reads live view', () async {
    expect((await camera.readLiveView()).picture, picture);
  });

  test('follows changes made on the camera itself', () async {
    final changed = Future.any([
      Future<void>.delayed(const Duration(seconds: 2)),
      Future.doWhile(() async {
        await Future<void>.delayed(const Duration(milliseconds: 5));
        return camera[Prop.iso]!.intValue != 6400;
      }),
    ]);
    await body.transact(
      Op.sonySetProperty,
      params: [Prop.isoDirect],
      data: picture.sublist(0, 4)..setAll(0, [0x00, 0x19, 0, 0]),
    );
    await changed;
    expect(camera[Prop.iso]!.intValue, 6400);
  });

  test('notices the unplugged cable', () async {
    body.unplug();
    await camera.lost;
    await expectLater(camera.readLiveView(), throwsA(isA<TransportException>()));
  });

  test('a dial turned quickly only sends the first and the last value', () async {
    final refused = <int>[];
    final writer = SettingWriter(camera, onRefused: refused.add);
    link.log.clear();
    for (final iso in [1000, 1250, 1600, 2000, 2500]) {
      writer.write(Prop.iso, iso);
    }
    expect(writer[Prop.iso], 2500);
    while (body.value(Prop.iso) != 2500) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    final writes = link.log.where((call) => call.operation == Op.sonySetProperty);
    expect(writes, hasLength(2));
    expect(refused, isEmpty);
  });

  test('a refused dial falls back to the real value', () async {
    final refused = <int>[];
    final writer = SettingWriter(camera, onRefused: refused.add)..write(Prop.aperture, 100);
    while (refused.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    await Future<void>.delayed(Duration.zero);
    expect(refused, [Prop.aperture]);
    expect(writer[Prop.aperture], 180);
  });

  test('offers every writable setting once, and no status values', () {
    final codes = editableSettings(camera.all, (code) => camera[code]).map((p) => p.code).toList();
    expect(codes.toSet(), hasLength(codes.length));
    expect(codes, containsAll([Prop.shutterSpeed, Prop.aperture, Prop.iso, Prop.colorTemperature]));
    expect(codes, isNot(contains(Prop.batteryLevel)));
    expect(codes, isNot(contains(Prop.isoDirect)));
  });

  test('the report lists settings for bug reports', () {
    final report = cameraReport(camera, null);
    expect(report, contains('ZV-E10, firmware 2.00, Demo, v2'));
    expect(report, contains('0xD21E | ISO | 800'));
  });
}
