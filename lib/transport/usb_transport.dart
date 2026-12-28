import 'dart:async';

import 'package:flutter/services.dart';

import '../ptp/transport.dart';

/// A Sony device on this phone's, tablet's or computer's USB port.
class UsbCamera {
  const UsbCamera({
    required this.name,
    required this.product,
    required this.isPtp,
    required this.hasPermission,
  });

  factory UsbCamera._fromMap(Map<Object?, Object?> map) => UsbCamera(
    name: map['name']! as String,
    product: map['product']! as String,
    isPtp: map['ptp']! as bool,
    hasPermission: map['permission']! as bool,
  );

  final String name;
  final String product;

  /// False when the camera is only charging or shows itself as a memory card.
  final bool isPtp;
  final bool hasPermission;
}

/// PTP over the USB cable. The byte work is in `PtpUsbConnection.kt` on Android and
/// `PtpCameraBridge.swift` on Apple systems.
class UsbTransport implements PtpTransport {
  UsbTransport._() {
    _subscription = _allEvents.listen((event) {
      switch (event['type']) {
        case 'ptp':
          _events.add(PtpEvent(event['code']! as int, _unsigned(event['params'])));
        case 'detached':
          if (!_lost.isCompleted) _lost.complete();
      }
    });
  }

  static const noAnswer =
      'The camera does not answer over USB. Turn it off and on, plug the cable in again and retry.';

  static const _channel = MethodChannel('lensmote/usb');
  static final Stream<Map<Object?, Object?>> _allEvents = const EventChannel(
    'lensmote/usb/events',
  ).receiveBroadcastStream().map((event) => event as Map<Object?, Object?>);

  final _events = StreamController<PtpEvent>.broadcast();
  final _lost = Completer<void>();
  late final StreamSubscription<Object?> _subscription;

  /// Fires when a camera is plugged in, unplugged, or changes USB mode.
  static Stream<void> get deviceChanges =>
      _allEvents.where((event) => event['type'] == 'devices').map((_) {});

  static Future<List<UsbCamera>> list() async {
    final devices = await _channel.invokeListMethod<Map<Object?, Object?>>('list') ?? const [];
    return devices.map(UsbCamera._fromMap).toList();
  }

  static Future<bool> requestPermission(UsbCamera camera) async {
    final answer = _allEvents.firstWhere((event) => event['type'] == 'permission');
    await _channel.invokeMethod<void>('requestPermission', {'name': camera.name});
    return (await answer)['granted']! as bool;
  }

  static Future<UsbTransport> open(UsbCamera camera) async {
    try {
      await _channel.invokeMethod<void>('open', {'name': camera.name});
    } on PlatformException catch (error) {
      throw TransportException(error.message ?? 'Cannot open the camera');
    }
    return UsbTransport._();
  }

  /// What happened on the cable during the last attempts, for a bug report. Android only.
  static Future<String> trace() async {
    try {
      return await _channel.invokeMethod<String>('trace') ?? '';
    } on MissingPluginException {
      return '';
    }
  }

  /// Android sends 32-bit parameters as signed integers.
  static List<int> _unsigned(Object? values) => [
    for (final value in values! as List) (value as int) & 0xFFFFFFFF,
  ];

  @override
  String get label => 'USB';

  @override
  bool get isSlow => false;

  @override
  Stream<PtpEvent> get events => _events.stream;

  @override
  Future<void> get lost => _lost.future;

  @override
  Future<PtpReply> transact(
    int operation, {
    List<int> params = const [],
    Uint8List? data,
    Duration timeout = const Duration(seconds: 5),
    Progress? onProgress,
  }) async {
    try {
      final reply = await _channel.invokeListMethod<Object?>('transact', {
        'code': operation,
        'params': params,
        'data': data,
        'timeout': timeout.inMilliseconds,
      });
      // Android adds where the time went. Apple systems do not.
      final micros = reply!.length > 3 ? reply[3] as List<Object?>? : null;
      return PtpReply(
        reply[0]! as int,
        params: _unsigned(reply[1]),
        data: reply[2] as Uint8List?,
        timing: micros == null
            ? null
            : PtpTiming(
                wait: micros[0]! as int,
                transfer: micros[1]! as int,
                tail: micros[2]! as int,
              ),
      );
    } on PlatformException catch (error) {
      throw TransportException(noAnswer, detail: error.message);
    }
  }

  @override
  Future<void> close() async {
    await _subscription.cancel();
    await _events.close();
    await _channel.invokeMethod<void>('close');
  }
}
