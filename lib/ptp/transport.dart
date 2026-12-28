import 'dart:async';
import 'dart:typed_data';

import 'codes.dart';

/// Where the time of one operation went, in microseconds.
class PtpTiming {
  const PtpTiming({
    required this.wait,
    required this.transfer,
    required this.tail,
    this.longestPause = 0,
  });

  /// From the request to the first byte of the answer.
  final int wait;

  /// From the first byte to the last byte of the data.
  final int transfer;

  /// From the last byte of the data to the response that closes the operation.
  final int tail;

  /// The longest silence after the first byte. Only the network link measures it.
  final int longestPause;

  int get total => wait + transfer + tail;
}

class PtpReply {
  const PtpReply(this.code, {this.params = const [], this.data, this.timing});

  final int code;
  final List<int> params;
  final Uint8List? data;
  final PtpTiming? timing;

  bool get isOk => code == Rc.ok;
}

class PtpEvent {
  const PtpEvent(this.code, this.params);

  final int code;
  final List<int> params;
}

/// The link is gone: unplugged cable, closed socket. The session cannot continue.
class TransportException implements Exception {
  const TransportException(this.message, {this.detail});

  final String message;

  /// The technical reason, for a bug report.
  final String? detail;

  @override
  String toString() => message;
}

/// The camera answered, and the answer was an error.
class PtpException implements Exception {
  const PtpException(this.operation, this.code);

  final int operation;
  final int code;

  @override
  String toString() => 'Operation 0x${operation.toRadixString(16)} failed: ${Rc.describe(code)}';
}

/// Bytes received so far and bytes expected.
typedef Progress = void Function(int received, int total);

/// Carries PTP operations to a camera. Implementations: USB, Wi-Fi and the simulator.
///
/// Callers must wait for one operation to finish before starting the next. `PtpQueue` does that.
abstract interface class PtpTransport {
  String get label;

  /// Whether every operation costs noticeable time, as over Wi-Fi. The session then reads the
  /// settings less often, because the video waits while it does.
  bool get isSlow;

  Stream<PtpEvent> get events;

  /// Completes when the link is lost for a reason other than [close].
  Future<void> get lost;

  Future<PtpReply> transact(
    int operation, {
    List<int> params = const [],
    Uint8List? data,
    Duration timeout = const Duration(seconds: 5),
    Progress? onProgress,
  });

  Future<void> close();
}
