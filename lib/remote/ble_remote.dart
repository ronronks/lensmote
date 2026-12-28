import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Commands of Sony's Bluetooth remote. Each button has one code for down and one for up.
///
/// Protocol notes: https://github.com/coral/freemote and
/// https://gregleeds.com/reverse-engineering-sony-camera-bluetooth/
enum RemoteButton {
  halfPress([0x01, 0x07], [0x01, 0x06]),
  fullPress([0x01, 0x09], [0x01, 0x08]),
  record([0x01, 0x0F], [0x01, 0x0E]),
  autofocus([0x01, 0x15], [0x01, 0x14]),
  custom1([0x01, 0x21], [0x01, 0x20]),
  zoomTele([0x02, 0x45, 0x20], [0x02, 0x44, 0x00]),
  zoomWide([0x02, 0x47, 0x20], [0x02, 0x46, 0x00]),
  focusNear([0x02, 0x6B, 0x20], [0x02, 0x6A, 0x00]),
  focusFar([0x02, 0x6D, 0x20], [0x02, 0x6C, 0x00]);

  const RemoteButton(this.down, this.up);

  final List<int> down;
  final List<int> up;
}

enum RemoteState { off, searching, connecting, pairing, ready }

enum RemoteProblem { bluetoothOff, noPermission, pairingFailed, remoteDisabled, connectionLost }

/// A Sony camera seen over Bluetooth.
class RemoteCamera {
  const RemoteCamera(this.address, this.name, {required this.isPairing});

  final String address;
  final String name;

  /// The camera is showing its pairing screen right now.
  final bool isPairing;

  /// [data] is the advertisement without the company id: tagged values after six fixed bytes.
  static bool isInPairingMode(Uint8List data) {
    for (var i = 6; i + 1 < data.length; i += 3) {
      if (data[i] == 0x22) return data[i + 1] & 0x40 != 0;
    }
    return false;
  }
}

/// The phone acting as Sony's Bluetooth remote. Sony offers buttons here, no picture and no
/// settings.
class BleRemote extends ChangeNotifier {
  BleRemote() {
    _subscription = _events.receiveBroadcastStream().listen(
      (event) => _onEvent(event as Map<Object?, Object?>),
      onError: (_) {},
    );
  }

  static const _channel = MethodChannel('lensmote/ble');
  static const _events = EventChannel('lensmote/ble/events');

  late final StreamSubscription<Object?> _subscription;
  final _found = <String, RemoteCamera>{};
  final _held = <RemoteButton>{};
  bool _disposed = false;

  RemoteState state = RemoteState.off;
  RemoteProblem? problem;
  bool isRecording = false;
  bool isFocused = false;
  String? address;

  List<RemoteCamera> get cameras => _found.values.toList();

  /// Asks for permission, then looks for cameras. Goes straight to [lastAddress] when given.
  Future<void> start({String? lastAddress}) async {
    problem = null;
    try {
      if (await _channel.invokeMethod<bool>('requestPermissions') != true) {
        return _fail(RemoteProblem.noPermission);
      }
      if (await _channel.invokeMethod<bool>('isEnabled') != true) {
        return _fail(RemoteProblem.bluetoothOff);
      }
      if (lastAddress != null) return await connect(lastAddress);
      await search();
    } on PlatformException catch (error) {
      _fail(error.code == 'permission' ? RemoteProblem.noPermission : RemoteProblem.bluetoothOff);
    } on MissingPluginException {
      _fail(RemoteProblem.bluetoothOff);
    }
  }

  Future<void> search() async {
    _found.clear();
    problem = null;
    _setState(RemoteState.searching);
    await _channel.invokeMethod<void>('disconnect');
    _setState(RemoteState.searching);
    await _channel.invokeMethod<void>('startScan');
  }

  Future<void> connect(String target) async {
    address = target;
    problem = null;
    _setState(RemoteState.connecting);
    await _channel.invokeMethod<void>('connect', {'address': target});
  }

  void press(RemoteButton button) {
    if (state != RemoteState.ready || !_held.add(button)) return;
    _send(button.down);
  }

  void release(RemoteButton button) {
    if (_held.remove(button)) _send(button.up);
  }

  Future<void> click(RemoteButton button) async {
    press(button);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    release(button);
  }

  /// The camera gets stuck unless the shutter goes down and up through the half press.
  Future<void> takePhoto() async {
    press(RemoteButton.halfPress);
    press(RemoteButton.fullPress);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    release(RemoteButton.fullPress);
    release(RemoteButton.halfPress);
  }

  void _send(List<int> command) {
    unawaited(
      _channel
          .invokeMethod<void>('send', {'data': Uint8List.fromList(command)})
          .catchError((_) => null),
    );
  }

  void _onEvent(Map<Object?, Object?> event) {
    switch (event['type']) {
      case 'found':
        final data = event['data']! as Uint8List;
        final camera = RemoteCamera(
          event['address']! as String,
          event['name']! as String,
          isPairing: RemoteCamera.isInPairingMode(data),
        );
        _found[camera.address] = camera;
        notifyListeners();
      case 'state':
        _onLinkState(event['state']! as String);
      case 'notify':
        _onNotification(event['data']! as Uint8List);
      case 'error':
        final reason = event['reason'];
        if (reason == 'pairing') _fail(RemoteProblem.pairingFailed);
        if (reason == 'remoteOff') _fail(RemoteProblem.remoteDisabled);
        if (reason == 'notFound' || reason == 'connect') _fail(RemoteProblem.connectionLost);
    }
  }

  void _onLinkState(String link) {
    switch (link) {
      case 'connecting' || 'discovering':
        _setState(RemoteState.connecting);
      case 'pairing':
        _setState(RemoteState.pairing);
      case 'ready':
        problem = null;
        _setState(RemoteState.ready);
      case 'disconnected':
        if (state == RemoteState.searching) return;
        _held.clear();
        isRecording = false;
        isFocused = false;
        if (state == RemoteState.ready) problem = RemoteProblem.connectionLost;
        _setState(RemoteState.off);
    }
  }

  void _onNotification(Uint8List data) {
    if (data.length < 3) return;
    final isOn = data[2] == 0x20;
    switch (data[1]) {
      case 0x3F:
        isFocused = isOn;
      case 0xD5:
        isRecording = isOn;
    }
    notifyListeners();
  }

  void _fail(RemoteProblem reason) {
    problem = reason;
    _setState(RemoteState.off);
  }

  void _setState(RemoteState next) {
    state = next;
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_subscription.cancel());
    unawaited(_channel.invokeMethod<void>('disconnect').catchError((_) => null));
    super.dispose();
  }
}
