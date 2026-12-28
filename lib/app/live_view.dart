import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import '../ptp/transport.dart';
import '../sony/live_view_frame.dart';
import 'live_stats.dart';

/// Build with `--dart-define=LENSMOTE_TRACE=true` to log every request to the system log.
const _trace = bool.fromEnvironment('LENSMOTE_TRACE');

/// Asks the camera for one picture.
typedef FrameSource = Future<LivePoll> Function();

/// Pulls live view as fast as the link allows and always shows the newest picture.
///
/// The next transfer starts while the previous picture is being decoded. If decoding falls
/// behind, pictures are dropped instead of queued, so delay never builds up.
class LiveView extends ChangeNotifier {
  LiveView(this._source);

  final FrameSource _source;

  /// The picture on screen. Kept apart from this notifier so that a new frame repaints the
  /// viewfinder without rebuilding any widget.
  final frame = ValueNotifier<ui.Image?>(null);

  final _clock = Stopwatch()..start();

  /// Identifies the running loop, so that a quick stop and start never leaves two of them.
  Object? _run;
  bool _decoding = false;
  bool _disposed = false;
  ({Uint8List bytes, int requestedAt})? _waiting;
  Uint8List? _lastBytes;
  int _shown = 0;
  int _delayTotal = 0;
  int _windowStart = 0;
  int _lastFrameAt = 0;

  double fps = 0;

  /// Time from asking the camera for a picture to having it ready to draw, in milliseconds.
  /// It leaves out the delay inside the camera and the screen, which software cannot see.
  int delay = 0;

  final _stats = LiveStats();

  /// The last five seconds, or the time since [restartStats].
  LiveSummary get summary => _stats.summary(_clock.elapsedMilliseconds);
  void restartStats() => _stats.reset(_clock.elapsedMilliseconds);

  bool isStalled = false;

  void start() {
    if (_run != null) return;
    final run = _run = Object();
    _windowStart = _lastFrameAt = _clock.elapsedMilliseconds;
    restartStats();
    unawaited(_loop(run));
  }

  void stop() => _run = null;

  Future<void> _loop(Object run) async {
    while (_run == run) {
      final requestedAt = _clock.elapsedMilliseconds;
      LivePoll? poll;
      try {
        poll = await _source();
      } on StateError {
        break; // The session closed.
      } on TransportException {
        // One missed deadline is not the end. A lost link ends the session elsewhere.
        await Future<void>.delayed(const Duration(milliseconds: 200));
      } on PtpException {
        poll = null;
      }
      if (_run != run) break;
      _measure();
      final bytes = poll?.picture;
      final isNew = bytes != null && !_isRepeat(bytes);
      if (poll != null) _stats.add(_clock.elapsedMilliseconds, poll, isNew: isNew);
      if (_trace && poll != null) _tracePoll(poll, isNew: isNew);
      if (!isNew) {
        await Future<void>.delayed(const Duration(milliseconds: 4));
        continue;
      }
      _lastBytes = bytes;
      final next = (bytes: bytes, requestedAt: requestedAt);
      if (_decoding) {
        if (_waiting != null) _stats.dropped();
        _waiting = next;
      } else {
        unawaited(_decode(next));
      }
    }
    if (_run == run) _run = null;
  }

  /// Polling can outrun the sensor and return the same picture twice.
  void _tracePoll(LivePoll poll, {required bool isNew}) {
    final timing = poll.timing;
    // ignore: avoid_print
    print(
      'LENSMOTE ${_clock.elapsedMicroseconds} ${isNew ? 'new' : 'old'} '
      '0x${poll.code.toRadixString(16)} queued=${poll.queued} total=${poll.total} '
      'wait=${timing?.wait} transfer=${timing?.transfer} tail=${timing?.tail} '
      'pause=${timing?.longestPause} bytes=${poll.picture?.length}',
    );
  }

  bool _isRepeat(Uint8List bytes) {
    final last = _lastBytes;
    return last != null && last.length == bytes.length && listEquals(last, bytes);
  }

  Future<void> _decode(({Uint8List bytes, int requestedAt}) first) async {
    _decoding = true;
    ({Uint8List bytes, int requestedAt})? current = first;
    while (current != null) {
      final started = _clock.elapsedMicroseconds;
      try {
        final buffer = await ui.ImmutableBuffer.fromUint8List(current.bytes);
        final codec = await ui.instantiateImageCodecFromBuffer(buffer);
        final image = (await codec.getNextFrame()).image;
        codec.dispose();
        if (_disposed) {
          image.dispose();
          return;
        }
        _show(image, current.requestedAt);
        _stats.decoded(_lastFrameAt, _clock.elapsedMicroseconds - started);
      } catch (_) {
        _stats.undecodable();
        // A damaged picture: the next one is already on its way.
      }
      current = _waiting;
      _waiting = null;
    }
    _decoding = false;
  }

  void _show(ui.Image image, int requestedAt) {
    final previous = frame.value;
    frame.value = image;
    previous?.dispose();
    _shown++;
    _lastFrameAt = _clock.elapsedMilliseconds;
    _delayTotal += _lastFrameAt - requestedAt;
  }

  void _measure() {
    final now = _clock.elapsedMilliseconds;
    final stalled = now - _lastFrameAt > 2500;
    final window = now - _windowStart;
    if (window < 1000 && stalled == isStalled) return;
    if (window >= 1000) {
      fps = _shown * 1000 / window;
      delay = _shown == 0 ? 0 : _delayTotal ~/ _shown;
      _shown = _delayTotal = 0;
      _windowStart = now;
    }
    isStalled = stalled;
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    stop();
    final last = frame.value;
    frame.value = null;
    last?.dispose();
    frame.dispose();
    super.dispose();
  }
}
