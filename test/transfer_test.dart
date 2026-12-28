import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lensmote/app/preferences.dart';
import 'package:lensmote/ptp/codes.dart';
import 'package:lensmote/ptp/transport.dart';
import 'package:lensmote/sony/prop.dart';
import 'package:lensmote/sony/sony_camera.dart';
import 'package:lensmote/transport/simulator.dart';
import 'package:lensmote/transport/wifi_transport.dart';

import 'support/fakes.dart';

/// What a slow link asks of the session: send less, read settings less often, show progress.
void main() {
  late SimulatedCamera body;
  late PtpIpServer server;

  setUp(() async {
    body = simulatedCamera();
    server = await PtpIpServer.start(body);
  });
  tearDown(() => server.stop());

  Future<(SonyCamera, RecordingTransport)> connect() async {
    final link = RecordingTransport(
      await WifiTransport.connect('127.0.0.1', port: server.port, clientId: Uint8List(16)),
    );
    final camera = sessionWith(link);
    await camera.connect();
    return (camera, link);
  }

  test('lightens transfers over Wi-Fi and puts the settings back afterwards', () async {
    final (camera, _) = await connect();
    await camera.useQuickTransfers();
    expect(body.value(Prop.liveViewQuality), 1);
    expect(body.value(Prop.pcSaveSize), 2);
    // The camera hides this one now, so it could not be put back.
    expect(body.value(Prop.pcSaveFormat), 1);

    await camera.refresh();
    await camera.close();
    expect(body.value(Prop.liveViewQuality), 2);
    expect(body.value(Prop.pcSaveSize), 1);
    expect(body.value(Prop.pcSaveFormat), 1);
  });

  test('never shrinks a photo that exists nowhere else', () async {
    final (camera, _) = await connect();
    addTearDown(camera.close);
    await camera.set(Prop.saveDestination, 0x01);
    await camera.useQuickTransfers();
    expect(body.value(Prop.liveViewQuality), 1);
    expect(body.value(Prop.pcSaveSize), 1);
  });

  test('keeps a choice the user made in the meantime', () async {
    final (camera, _) = await connect();
    await camera.useQuickTransfers();
    await camera.set(Prop.pcSaveSize, 1);
    await camera.set(Prop.liveViewQuality, 2);
    await camera.close();
    expect(body.value(Prop.pcSaveSize), 1);
    expect(body.value(Prop.liveViewQuality), 2);
  });

  test('a burst of camera events costs few reads', () async {
    final link = RecordingTransport(body);
    final camera = SonyCamera(
      link,
      settle: const Duration(milliseconds: 20),
      warmUp: Duration.zero,
    );
    addTearDown(camera.close);
    await camera.connect();
    link.log.clear();
    for (var i = 0; i < 100; i++) {
      await body.transact(
        Op.sonyControl,
        params: [Prop.focusNudge],
        data: Uint8List.fromList([i.isEven ? 1 : 0xFF, i.isEven ? 0 : 0xFF]),
      );
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    final reads = link.log.where((entry) => entry.operation == Op.sonyGetAllProperties).length;
    expect(reads, inInclusiveRange(1, 25));
  });

  test('reports how much of a photo has arrived', () async {
    final (camera, _) = await connect();
    addTearDown(camera.close);
    final seen = <double?>[];
    camera.transfer.addListener(() => seen.add(camera.transfer.value));
    final arrived = camera.images.first;
    await camera.takePhoto();
    await arrived;
    await Future<void>.delayed(const Duration(milliseconds: 5));
    expect(seen.first, 0);
    expect(seen.whereType<double>().last, 1);
    expect(seen.last, isNull);
  });

  test('a slow but steady photo is not taken for a dead link', () async {
    final link = await WifiTransport.connect(
      '127.0.0.1',
      port: server.port,
      clientId: Uint8List(16),
    );
    addTearDown(link.close);
    server.pause = const Duration(milliseconds: 12);
    final reply = await link.transact(Op.getDeviceInfo, timeout: const Duration(milliseconds: 60));
    expect(reply.isOk, isTrue);
    server.isSilent = true;
    await expectLater(
      link.transact(Op.getDeviceInfo, timeout: const Duration(milliseconds: 60)),
      throwsA(isA<TransportException>()),
    );
  });

  test('values changed for speed return even when the first session ended badly', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final body = simulatedCamera();
    final stored = Preferences();
    final first = sessionWith(body);
    await first.connect();
    first.onBorrowed = (borrowed) => stored.rememberBorrowed(first.model, borrowed);
    await first.useQuickTransfers();
    expect(body.value(Prop.liveViewQuality), 1);
    // The app ends here without a goodbye. Only what it stored survives, as JSON.
    final reopened = Preferences(jsonDecode(jsonEncode(stored.toJson())) as Map<String, Object?>);

    final body2 = simulatedCamera();
    final second = sessionWith(body2);
    await second.connect();
    await second.set(Prop.liveViewQuality, 1);
    second
      ..onBorrowed = ((borrowed) => reopened.rememberBorrowed(second.model, borrowed))
      ..recall(reopened.borrowedFrom(second.model));
    await second.useQuickTransfers();
    await second.close();
    expect(body2.value(Prop.liveViewQuality), 2);
    expect(reopened.borrowedFrom(second.model), isEmpty);
    expect(reopened.borrowedFrom('ILCE-7M4'), isEmpty);
    await first.close();
  });
}
