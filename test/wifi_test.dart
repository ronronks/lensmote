import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lensmote/ptp/transport.dart';
import 'package:lensmote/sony/prop.dart';
import 'package:lensmote/transport/simulator.dart';
import 'package:lensmote/transport/wifi_transport.dart';

import 'support/fakes.dart';

void main() {
  final clientId = Uint8List.fromList(List.generate(16, (i) => i));
  late SimulatedCamera body;
  late PtpIpServer server;

  setUp(() async {
    body = simulatedCamera();
    server = await PtpIpServer.start(body);
  });
  tearDown(() => server.stop());

  Future<WifiTransport> connect() =>
      WifiTransport.connect('127.0.0.1', port: server.port, clientId: clientId);

  test('runs a whole session over a real socket', () async {
    final camera = sessionWith(await connect());
    addTearDown(camera.close);
    await camera.connect();
    expect(server.clientId, clientId);
    expect(camera.model, 'ZV-E10');
    expect((await camera.readLiveView()).picture, picture);
    await camera.set(Prop.iso, 1600);
    expect(body.value(Prop.iso), 1600);
    final arrived = camera.images.first;
    await camera.takePhoto();
    expect((await arrived).bytes, picture);
  });

  test('explains a refused phone', () async {
    server.refusesClient = true;
    await expectLater(
      connect(),
      throwsA(isA<TransportException>().having((e) => e.message, 'message', contains('Pair it'))),
    );
  });

  test('reports a dropped connection', () async {
    final link = await connect();
    await server.stop();
    await link.lost.timeout(const Duration(seconds: 2));
    await link.close();
  });

  test('explains that nobody is there', () async {
    final port = server.port;
    await server.stop();
    await expectLater(
      WifiTransport.connect('127.0.0.1', port: port, clientId: clientId),
      throwsA(isA<TransportException>()),
    );
  });
}
