import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import '../ptp/bytes.dart';
import '../ptp/codes.dart';
import '../ptp/transport.dart';

/// PTP over Wi-Fi (PTP/IP, CIPA DC-X005).
class WifiTransport implements PtpTransport {
  WifiTransport._(this._command, this._replies, this._event, _PacketReader eventPackets) {
    eventPackets.listen(
      onPacket: (packet) {
        if (packet.type == _Type.event) {
          final reader = ByteReader(packet.body);
          final code = reader.u16();
          reader.u32(); // Transaction id.
          _events.add(PtpEvent(code, reader.remainingU32()));
        } else if (packet.type == _Type.probeRequest) {
          _event.add(_packet(_Type.probeResponse, Uint8List(0)));
        }
      },
      onEnd: _onLost,
    );
  }

  static const port = 15740;

  /// Address the camera gives itself when it is the access point.
  static const defaultHost = '192.168.122.1';

  final Socket _command;
  final _PacketReader _replies;
  final Socket _event;
  final _events = StreamController<PtpEvent>.broadcast();
  final _lost = Completer<void>();
  int _transactionId = 0;
  bool _closed = false;

  /// [clientId] identifies this phone to the camera and must stay the same between sessions,
  /// or the camera asks to pair again.
  static Future<WifiTransport> connect(
    String host, {
    required Uint8List clientId,
    int port = WifiTransport.port,
    Duration timeout = const Duration(seconds: 6),
  }) async {
    Socket? command;
    Socket? event;
    try {
      command = await Socket.connect(host, port, timeout: timeout);
      command.setOption(SocketOption.tcpNoDelay, true);
      final replies = _PacketReader(command);
      final hello = ByteWriter()..bytes(clientId);
      'Lensmote\u0000'.codeUnits.forEach(hello.u16);
      hello.u32(0x00010000); // Protocol version 1.0.
      command.add(_packet(_Type.initCommand, hello.take()));
      final ack = await replies.next(timeout);
      if (ack.type != _Type.initCommandAck) {
        throw const TransportException(
          'The camera refused this phone. Pair it from the camera menu',
        );
      }

      event = await Socket.connect(host, port, timeout: timeout);
      event.setOption(SocketOption.tcpNoDelay, true);
      final eventPackets = _PacketReader(event);
      final connectionId = ByteWriter()..u32(ByteReader(ack.body).u32());
      event.add(_packet(_Type.initEvent, connectionId.take()));
      if ((await eventPackets.next(timeout)).type != _Type.initEventAck) {
        throw const TransportException('The camera refused the event channel');
      }
      return WifiTransport._(command, replies, event, eventPackets);
    } on TransportException {
      command?.destroy();
      event?.destroy();
      rethrow;
    } catch (_) {
      command?.destroy();
      event?.destroy();
      throw TransportException('No camera answered at $host');
    }
  }

  @override
  String get label => 'Wi-Fi';

  @override
  bool get isSlow => true;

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
    if (_closed) throw const TransportException('The camera is not connected');
    final id = operation == Op.openSession ? 0 : ++_transactionId;
    if (operation == Op.openSession) _transactionId = 0;
    final clock = Stopwatch()..start();
    int? firstByte;
    int? lastByte;
    _replies.startTiming(clock);
    try {
      final request = ByteWriter()
        ..u32(data == null ? 1 : 2)
        ..u16(operation)
        ..u32(id);
      params.forEach(request.u32);
      _command.add(_packet(_Type.request, request.take()));
      if (data != null) {
        final start = ByteWriter()
          ..u32(id)
          ..u64(data.length);
        final end = ByteWriter()
          ..u32(id)
          ..bytes(data);
        _command
          ..add(_packet(_Type.startData, start.take()))
          ..add(_packet(_Type.endData, end.take()));
      }

      final received = BytesBuilder(copy: false);
      var hasData = false;
      var expected = 0;
      while (true) {
        final packet = await _replies.next(
          timeout,
          onBytes: onProgress == null || expected == 0
              ? null
              : (bytes) => onProgress(received.length + math.max(0, bytes - 4), expected),
        );
        switch (packet.type) {
          case _Type.startData:
            hasData = true;
            firstByte = clock.elapsedMicroseconds;
            expected = (ByteReader(packet.body)..u32()).u64();
          case _Type.data || _Type.endData:
            received.add(Uint8List.sublistView(packet.body, 4));
            lastByte = clock.elapsedMicroseconds;
            if (expected > 0) onProgress?.call(received.length, expected);
          case _Type.response:
            final reader = ByteReader(packet.body);
            final code = reader.u16();
            if (reader.u32() != id && operation != Op.openSession) {
              received.clear();
              hasData = false;
              expected = 0;
              firstByte = lastByte = null;
              continue;
            }
            return PtpReply(
              code,
              params: reader.remainingU32(),
              data: hasData ? received.takeBytes() : null,
              timing: _timing(firstByte, lastByte, clock.elapsedMicroseconds),
            );
        }
      }
    } on TransportException {
      // A stream that missed its deadline cannot be trusted to be in step any more.
      _onLost();
      rethrow;
    } catch (error) {
      _onLost();
      throw TransportException('Wi-Fi error: $error');
    }
  }

  PtpTiming _timing(int? firstByte, int? lastByte, int end) {
    final first = firstByte ?? end;
    final last = lastByte ?? first;
    return PtpTiming(
      wait: first,
      transfer: last - first,
      tail: end - last,
      longestPause: _replies.longestPause,
    );
  }

  @override
  Future<void> close() async {
    _closed = true;
    _command.destroy();
    _event.destroy();
    await _events.close();
  }

  void _onLost() {
    if (!_closed && !_lost.isCompleted) _lost.complete();
  }

  static Uint8List _packet(int type, Uint8List body) {
    final writer = ByteWriter()
      ..u32(body.length + 8)
      ..u32(type)
      ..bytes(body);
    return writer.take();
  }
}

/// Cuts a TCP byte stream back into packets, and tells how far a large one has come.
class _PacketReader {
  _PacketReader(this._socket) {
    _acknowledgeAtOnce();
    _socket.listen(_onBytes, onError: (_) => _end(), onDone: _end, cancelOnError: true);
  }

  static const _headerSize = 8;

  /// Linux keeps acknowledgements back for up to 40 ms. A camera that waits for them before
  /// sending the short end of a picture would lose that time on every picture. The system falls
  /// back to its habit after a while, so the option is set again with every arrival.
  static final _quickAck = Platform.isAndroid || Platform.isLinux
      ? RawSocketOption.fromInt(RawSocketOption.levelTcp, 12, 1)
      : null;

  final Socket _socket;
  bool _hasQuickAck = _quickAck != null;

  void _acknowledgeAtOnce() {
    if (!_hasQuickAck) return;
    try {
      _socket.setRawOption(_quickAck!);
    } on Object {
      // Not on this system, or the socket is closing. Everything works without it.
      _hasQuickAck = false;
    }
  }

  Stopwatch? _clock;
  int? _lastArrival;

  /// Microseconds of the longest silence within the current answer.
  int longestPause = 0;

  void startTiming(Stopwatch clock) {
    _clock = clock;
    _lastArrival = null;
    longestPause = 0;
  }

  void _noteArrival() {
    final now = _clock?.elapsedMicroseconds;
    if (now == null) return;
    if (_lastArrival case final last?) longestPause = math.max(longestPause, now - last);
    _lastArrival = now;
  }

  final _header = Uint8List(_headerSize);
  final _ready = Queue<_Packet>();
  Uint8List? _body;

  /// Bytes of the current header or body already received.
  int _filled = 0;
  Completer<_Packet>? _waiting;
  void Function(int bytes)? _onProgress;
  void Function(_Packet packet)? _onPacket;
  void Function()? _onEnd;
  bool _ended = false;

  /// The next packet. [timeout] counts from the last byte received, not from the call, so a large
  /// photo on a weak signal is not mistaken for a dead link. [onBytes] follows its arrival.
  Future<_Packet> next(Duration timeout, {void Function(int bytes)? onBytes}) async {
    if (_ready.isNotEmpty) return _ready.removeFirst();
    if (_ended) throw const TransportException('The camera closed the connection');
    _onProgress = onBytes;
    final waiting = _waiting = Completer<_Packet>();
    var before = (_body, _filled);
    final deadline = Timer.periodic(timeout, (_) {
      final now = (_body, _filled);
      if (now == before && !waiting.isCompleted) {
        waiting.completeError(const TransportException('The camera stopped answering'));
      }
      before = now;
    });
    try {
      return await waiting.future;
    } finally {
      deadline.cancel();
      _waiting = null;
      _onProgress = null;
    }
  }

  /// Hands over every packet as it comes, instead of [next].
  void listen({required void Function(_Packet packet) onPacket, required void Function() onEnd}) {
    _onPacket = onPacket;
    _onEnd = onEnd;
    while (_ready.isNotEmpty) {
      onPacket(_ready.removeFirst());
    }
    if (_ended) onEnd();
  }

  void _onBytes(Uint8List chunk) {
    _acknowledgeAtOnce();
    _noteArrival();
    var at = 0;
    while (at < chunk.length && !_ended) {
      final target = _body ?? _header;
      final take = math.min(target.length - _filled, chunk.length - at);
      target.setRange(_filled, _filled + take, chunk, at);
      _filled += take;
      at += take;
      if (_body != null) _onProgress?.call(_filled);
      if (_filled < target.length) return;
      _filled = 0;
      if (_body == null) {
        final length = ByteData.sublistView(_header).getUint32(0, Endian.little);
        if (length < _headerSize || length > 256 * 1024 * 1024) return _end();
        if (length > _headerSize) {
          _body = Uint8List(length - _headerSize);
          continue;
        }
      }
      final type = ByteData.sublistView(_header).getUint32(4, Endian.little);
      final packet = _Packet(type, _body ?? Uint8List(0));
      _body = null;
      _deliver(packet);
    }
  }

  void _deliver(_Packet packet) {
    final waiting = _waiting;
    if (_onPacket case final onPacket?) {
      onPacket(packet);
    } else if (waiting != null && !waiting.isCompleted) {
      waiting.complete(packet);
    } else {
      _ready.add(packet);
    }
  }

  void _end() {
    if (_ended) return;
    _ended = true;
    final waiting = _waiting;
    if (waiting != null && !waiting.isCompleted) {
      waiting.completeError(const TransportException('The camera closed the connection'));
    }
    _onEnd?.call();
  }
}

class _Packet {
  const _Packet(this.type, this.body);

  final int type;
  final Uint8List body;
}

abstract final class _Type {
  static const initCommand = 1;
  static const initCommandAck = 2;
  static const initEvent = 3;
  static const initEventAck = 4;
  static const request = 6;
  static const response = 7;
  static const event = 8;
  static const startData = 9;
  static const data = 10;
  static const endData = 12;
  static const probeRequest = 13;
  static const probeResponse = 14;
}
