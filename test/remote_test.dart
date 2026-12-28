import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lensmote/remote/ble_remote.dart';

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const channel = MethodChannel('lensmote/ble');
  const events = EventChannel('lensmote/ble/events');
  late List<MethodCall> calls;
  late MockStreamHandlerEventSink camera;
  late BleRemote remote;
  var hasPermission = true;

  setUp(() async {
    calls = [];
    hasPermission = true;
    messenger
      ..setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return switch (call.method) {
          'requestPermissions' => hasPermission,
          'isEnabled' => true,
          _ => null,
        };
      })
      ..setMockStreamHandler(
        events,
        MockStreamHandler.inline(onListen: (_, sink) => camera = sink),
      );
    remote = BleRemote();
    await pumpEventQueue();
  });
  tearDown(() async {
    remote.dispose();
    await pumpEventQueue();
  });

  Future<void> say(Map<String, Object?> event) async {
    camera.success(event);
    await pumpEventQueue();
  }

  Future<void> becomeReady() => say({'type': 'state', 'state': 'ready'});
  List<List<int>> sent() => [
    for (final call in calls)
      if (call.method == 'send') ((call.arguments as Map)['data'] as Uint8List).toList(),
  ];

  test('takes a photo with the full button sequence', () async {
    await becomeReady();
    await remote.takePhoto();
    expect(sent(), [
      [0x01, 0x07],
      [0x01, 0x09],
      [0x01, 0x08],
      [0x01, 0x06],
    ]);
  });

  test('holds zoom until released', () async {
    await becomeReady();
    remote
      ..press(RemoteButton.zoomTele)
      ..press(RemoteButton.zoomTele)
      ..release(RemoteButton.zoomTele)
      ..release(RemoteButton.zoomTele);
    expect(sent(), [
      [0x02, 0x45, 0x20],
      [0x02, 0x44, 0x00],
    ]);
  });

  test('sends nothing before the camera is ready', () async {
    await remote.takePhoto();
    expect(sent(), isEmpty);
  });

  test('follows focus and recording', () async {
    await becomeReady();
    await say({
      'type': 'notify',
      'data': Uint8List.fromList([2, 0x3F, 0x20]),
    });
    await say({
      'type': 'notify',
      'data': Uint8List.fromList([2, 0xD5, 0x20]),
    });
    expect((remote.isFocused, remote.isRecording), (true, true));
    await say({
      'type': 'notify',
      'data': Uint8List.fromList([2, 0xD5, 0x00]),
    });
    expect(remote.isRecording, isFalse);
  });

  test('explains a lost connection', () async {
    await becomeReady();
    await say({'type': 'state', 'state': 'disconnected'});
    expect(remote.state, RemoteState.off);
    expect(remote.problem, RemoteProblem.connectionLost);
  });

  test('stops when permission is denied', () async {
    hasPermission = false;
    await remote.start();
    expect(remote.problem, RemoteProblem.noPermission);
    expect(calls.map((call) => call.method), isNot(contains('startScan')));
  });

  test('goes straight to the known camera', () async {
    await remote.start(lastAddress: 'AA:BB');
    expect(calls.last.method, 'connect');
    expect(calls.map((call) => call.method), isNot(contains('startScan')));
  });

  test('recognizes a camera in pairing mode', () {
    final open = Uint8List.fromList([3, 0, 0x64, 0, 0x45, 0x31, 0x22, 0xEF, 0]);
    final closed = Uint8List.fromList([3, 0, 0x64, 0, 0x45, 0x31, 0x22, 0xAF, 0]);
    expect(RemoteCamera.isInPairingMode(open), isTrue);
    expect(RemoteCamera.isInPairingMode(closed), isFalse);
    expect(RemoteCamera.isInPairingMode(Uint8List(4)), isFalse);
  });
}
