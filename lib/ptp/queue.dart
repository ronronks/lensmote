import 'dart:async';
import 'dart:collection';

/// Who goes first when the link is busy. A PTP link handles one operation at a time, so the
/// order decides how fast the camera reacts while video is streaming.
enum Priority {
  /// Something the user just did: shutter, dial, tap to focus.
  user,

  /// Reading settings back.
  sync,

  /// The next live view frame.
  video,
}

/// Runs tasks one at a time, most urgent first, in order within the same priority.
///
/// With live view running, a user command waits for one frame transfer at most.
class PtpQueue {
  final _waiting = {for (final p in Priority.values) p: Queue<_Task<Object?>>()};
  bool _running = false;
  bool _closed = false;

  Future<T> run<T>(Priority priority, Future<T> Function() action) {
    if (_closed) return Future.error(StateError('The camera session is closed'));
    final task = _Task<T>(action);
    _waiting[priority]!.add(task);
    if (!_running) unawaited(_drain());
    return task.completer.future;
  }

  /// Fails everything still waiting. The running task is left to finish.
  void close() {
    _closed = true;
    for (final queue in _waiting.values) {
      while (queue.isNotEmpty) {
        queue.removeFirst().cancel();
      }
    }
  }

  Future<void> _drain() async {
    _running = true;
    while (true) {
      final next = Priority.values
          .map((p) => _waiting[p]!)
          .where((queue) => queue.isNotEmpty)
          .firstOrNull;
      if (next == null) break;
      await next.removeFirst().execute();
    }
    _running = false;
  }
}

class _Task<T> {
  _Task(this.action);

  final Future<T> Function() action;
  final completer = Completer<T>();

  Future<void> execute() async {
    try {
      completer.complete(await action());
    } catch (error, stack) {
      completer.completeError(error, stack);
    }
  }

  void cancel() => completer.completeError(StateError('The camera session is closed'));
}
