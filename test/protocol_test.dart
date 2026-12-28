import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lensmote/ptp/bytes.dart';
import 'package:lensmote/ptp/data_type.dart';
import 'package:lensmote/ptp/queue.dart';
import 'package:lensmote/sony/catalog.dart';
import 'package:lensmote/sony/live_view_frame.dart';
import 'package:lensmote/sony/prop.dart';
import 'package:lensmote/sony/property.dart';
import 'package:lensmote/sony/sony_camera.dart';

void main() {
  group('Property dataset', () {
    /// One entry written by hand, byte by byte, so the parser is not checked against the
    /// project's own writer.
    Uint8List dataset(List<int> entry) => Uint8List.fromList([1, 0, 0, 0, 0, 0, 0, 0, ...entry]);
    const wb = [
      0x05, 0x50, 0x04, 0x00, 0x00, 0x01, // Code, type uint16, get/set, enabled.
      0x02, 0x00, 0x04, 0x00, // Default AWB, current Daylight.
      0x02, 0x03, 0x00, 0x02, 0x00, 0x04, 0x00, 0x12, 0x80, // List of three.
    ];

    test('reads value and options', () {
      final all = SonyProperty.parseAll(dataset(wb), SonyProtocol.v2);
      final property = all[Prop.whiteBalance]!;
      expect(property.intValue, 4);
      expect(property.options, [2, 4, 0x8012]);
      expect(property.writable, isTrue);
    });

    test('takes the second list of newer bodies as the choices', () {
      final entry = [...wb, 0x01, 0x00, 0x04, 0x00];
      final all = SonyProperty.parseAll(dataset(entry), SonyProtocol.v3);
      expect(all[Prop.whiteBalance]!.writable, isFalse);
      expect(all[Prop.whiteBalance]!.options, [4]);
    });

    test('does not mistake the next property for a second list', () {
      final all = SonyProperty.parseAll(
        dataset([...wb, ...wb]..[wb.length] = 0x0B),
        SonyProtocol.v2,
      );
      expect(all.keys, [Prop.whiteBalance, 0x500B]);
    });

    test('keeps complete entries when the data is cut short', () {
      final cut = dataset([...wb, 0x07, 0x50, 0x04, 0x00, 0x00, 0x01, 0x02]);
      expect(SonyProperty.parseAll(cut, SonyProtocol.v2).keys, [Prop.whiteBalance]);
      expect(SonyProperty.parseAll(Uint8List(3), SonyProtocol.v2), isEmpty);
    });

    test('reads negative compensation', () {
      final writer = ByteWriter();
      DataType.write(writer, -1300, DataType.int16);
      expect(DataType.read(ByteReader(writer.take()), DataType.int16), -1300);
    });
  });

  group('Live view object', () {
    test('uses the header, not the first JPEG marker', () {
      final object = Uint8List.fromList([
        12, 0, 0, 0, 4, 0, 0, 0, //
        0xFF, 0xD8, 9, 9, // Metadata that looks like a picture.
        0xFF, 0xD8, 1, 2, 0, 0,
      ]);
      expect(extractLiveViewImage(object), [0xFF, 0xD8, 1, 2]);
    });

    test('searches for the picture when the header is wrong', () {
      final object = Uint8List.fromList([255, 255, 0, 0, 4, 0, 0, 0, 5, 0xFF, 0xD8, 1]);
      expect(extractLiveViewImage(object), [0xFF, 0xD8, 1]);
    });

    test('returns null without a picture', () {
      expect(extractLiveViewImage(Uint8List(4)), isNull);
      expect(extractLiveViewImage(Uint8List(64)), isNull);
    });
  });

  group('Queue', () {
    test('lets the user overtake waiting video', () async {
      final queue = PtpQueue();
      final order = <String>[];
      final gate = Completer<void>();
      final jobs = [
        queue.run(Priority.video, () => gate.future.then((_) => order.add('running video'))),
        queue.run(Priority.video, () async => order.add('video')),
        queue.run(Priority.sync, () async => order.add('sync')),
        queue.run(Priority.user, () async => order.add('user 1')),
        queue.run(Priority.user, () async => order.add('user 2')),
      ];
      gate.complete();
      await Future.wait(jobs);
      expect(order, ['running video', 'user 1', 'user 2', 'sync', 'video']);
    });

    test('carries on after a failure', () async {
      final queue = PtpQueue();
      await expectLater(queue.run(Priority.user, () => throw StateError('x')), throwsStateError);
      expect(await queue.run(Priority.user, () async => 3), 3);
    });

    test('fails waiting work when closed', () async {
      final queue = PtpQueue();
      final gate = Completer<void>();
      final running = queue.run(Priority.user, () => gate.future);
      final waiting = expectLater(queue.run(Priority.video, () async {}), throwsStateError);
      queue.close();
      await waiting;
      gate.complete();
      await running;
      await expectLater(queue.run(Priority.user, () async {}), throwsStateError);
    });
  });

  group('Readings', () {
    int time(int numerator, int denominator) => numerator * 0x10000 + denominator;

    test('shutter', () {
      expect(formatShutter(time(1, 50)), '1/50');
      expect(formatShutter(time(300, 10)), '30"');
      expect(formatShutter(time(4, 10)), '0.4"');
      expect(formatShutter(time(1, 4000)), '1/4000');
      expect(formatShutter(0), 'BULB');
    });

    test('aperture, ISO and compensation', () {
      expect(formatAperture(180), 'F1.8');
      expect(formatAperture(400), 'F4');
      expect(formatAperture(1100), 'F11');
      expect(formatAperture(0xFFFF), 'F--');
      expect(formatIso(0xFFFFFF), 'AUTO');
      expect(formatIso(0x01000000 + 800), '800 NR');
      expect(formatStops(0), '±0');
      expect(formatStops(300), '+0.3');
      expect(formatStops(-1700), '−1.7');
    });

    test('drive mode brackets', () {
      final drive = infoFor(Prop.driveMode);
      expect(drive.describe(1), 'Single');
      expect(drive.describe(0x8337), 'BRK C 0.3 EV ×3');
      expect(drive.describe(0x8310), 'BRK S 1.0 EV ×3');
    });

    test('unknown values are shown raw', () {
      expect(infoFor(Prop.whiteBalance).describe(0x9999), '0x9999');
      expect(infoFor(0xD2FF).label, '0xD2FF');
    });

    test('8 seconds has two spellings', () {
      expect(sameValue(Prop.shutterSpeed, time(80, 10), time(8, 1)), isTrue);
      expect(sameValue(Prop.shutterSpeed, time(1, 50), time(1, 60)), isFalse);
      expect(sameValue(Prop.shutterSpeed, 0, time(1, 60)), isFalse);
    });

    test('a range becomes choices, an unlimited one does not', () {
      SonyProperty range(int max, int step) => SonyProperty(
        code: Prop.colorTemperature,
        type: DataType.uint16,
        value: 5500,
        writable: true,
        min: 2500,
        max: max,
        step: step,
      );
      expect(choicesFor(range(9900, 100)), hasLength(75));
      expect(choicesFor(range(65535, 1)), isEmpty);
    });
  });
}
