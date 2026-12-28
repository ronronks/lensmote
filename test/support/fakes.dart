import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:lensmote/ptp/bytes.dart';
import 'package:lensmote/ptp/transport.dart';
import 'package:lensmote/sony/sony_camera.dart';
import 'package:lensmote/transport/simulator.dart';

/// Bytes standing in for a picture. The session never looks inside them.
final picture = Uint8List.fromList([0xFF, 0xD8, 1, 2, 3, 4, 0xFF, 0xD9]);

SimulatedCamera simulatedCamera({int lensMinAperture = 180}) => SimulatedCamera(
  renderScene: (_) async => picture,
  latency: Duration.zero,
  lensMinAperture: lensMinAperture,
);

SonyCamera sessionWith(PtpTransport transport) =>
    SonyCamera(transport, settle: const Duration(milliseconds: 1), warmUp: Duration.zero);

/// Records operations on their way to another transport.
class RecordingTransport implements PtpTransport {
  RecordingTransport(this.inner);

  final PtpTransport inner;
  final log = <({int operation, List<int> params, Uint8List? data})>[];

  @override
  String get label => inner.label;
  @override
  bool get isSlow => inner.isSlow;
  @override
  Stream<PtpEvent> get events => inner.events;
  @override
  Future<void> get lost => inner.lost;
  @override
  Future<void> close() => inner.close();

  @override
  Future<PtpReply> transact(
    int operation, {
    List<int> params = const [],
    Uint8List? data,
    Duration timeout = const Duration(seconds: 5),
    Progress? onProgress,
  }) {
    log.add((operation: operation, params: params, data: data));
    return inner.transact(
      operation,
      params: params,
      data: data,
      timeout: timeout,
      onProgress: onProgress,
    );
  }
}

/// A camera on the network: speaks PTP/IP on a real local socket and hands every operation to a
/// simulated body. Replies are cut into odd-sized pieces, as TCP may do.
class PtpIpServer {
  PtpIpServer._(this._server, this._camera) {
    _server.listen(_serve);
  }

  static Future<PtpIpServer> start(SimulatedCamera camera) async =>
      PtpIpServer._(await ServerSocket.bind(InternetAddress.loopbackIPv4, 0), camera);

  final ServerSocket _server;
  final SimulatedCamera _camera;
  final _sockets = <Socket>[];
  Uint8List? clientId;
  bool refusesClient = false;

  /// Waits this long between the pieces of a reply, like a weak signal.
  Duration pause = Duration.zero;

  /// Takes requests and never answers them.
  bool isSilent = false;

  int get port => _server.port;

  Future<void> stop() async {
    for (final socket in _sockets) {
      socket.destroy();
    }
    await _server.close();
  }

  Future<void> _serve(Socket socket) async {
    _sockets.add(socket);
    var pending = Uint8List(0);
    ({int operation, int id, List<int> params})? waiting;
    try {
      await for (final chunk in socket) {
        pending = Uint8List.fromList([...pending, ...chunk]);
        while (pending.length >= 8) {
          final header = ByteReader(pending);
          final length = header.u32();
          final type = header.u32();
          if (pending.length < length) break;
          final body = Uint8List.sublistView(pending, 8, length);
          pending = Uint8List.sublistView(pending, length);
          final reader = ByteReader(body);
          switch (type) {
            case 1:
              clientId = Uint8List.fromList(reader.bytes(16));
              if (refusesClient) {
                _send(socket, 5, (w) => w.u32(1));
              } else {
                _send(socket, 2, (w) => w.u32(7));
              }
            case 3:
              if (reader.u32() != 7) return socket.destroy();
              _send(socket, 4, (_) {});
              _camera.events.listen(
                (event) => _send(socket, 8, (w) {
                  w
                    ..u16(event.code)
                    ..u32(0);
                  event.params.forEach(w.u32);
                }),
              );
            case 6:
              final sendsData = reader.u32() == 2;
              final request = (
                operation: reader.u16(),
                id: reader.u32(),
                params: reader.remainingU32(),
              );
              if (sendsData) {
                waiting = request;
              } else {
                await _answer(socket, request, null);
              }
            case 12:
              await _answer(socket, waiting!, Uint8List.sublistView(body, 4));
          }
        }
      }
    } on SocketException {
      // The test closed the connection.
    }
  }

  Future<void> _answer(
    Socket socket,
    ({int operation, int id, List<int> params}) request,
    Uint8List? data,
  ) async {
    if (isSilent) return;
    final reply = await _camera.transact(request.operation, params: request.params, data: data);
    if (reply.data case final payload?) {
      await _send(socket, 9, (w) {
        w
          ..u32(request.id)
          ..u64(payload.length);
      });
      final half = payload.length ~/ 2;
      await _send(socket, 10, (w) {
        w
          ..u32(request.id)
          ..bytes(payload.sublist(0, half));
      });
      await _send(socket, 12, (w) {
        w
          ..u32(request.id)
          ..bytes(payload.sublist(half));
      });
    }
    await _send(socket, 7, (w) {
      w
        ..u16(reply.code)
        ..u32(request.id);
      reply.params.forEach(w.u32);
    });
  }

  Future<void> _send(Socket socket, int type, void Function(ByteWriter writer) write) async {
    final body = ByteWriter();
    write(body);
    final bytes = body.take();
    final packet = ByteWriter()
      ..u32(bytes.length + 8)
      ..u32(type)
      ..bytes(bytes);
    final whole = packet.take();
    for (var at = 0; at < whole.length; at += 5) {
      socket.add(whole.sublist(at, at + 5 > whole.length ? whole.length : at + 5));
      if (pause > Duration.zero) await Future<void>.delayed(pause);
    }
  }
}
