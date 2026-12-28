import 'dart:async';

import 'package:flutter/foundation.dart';

import '../ptp/transport.dart';
import '../sony/sony_camera.dart';

/// Sends setting changes from dials and buttons, always aiming for the latest choice.
///
/// Turning a dial produces values faster than a camera can apply them. Only the newest one is
/// kept while a change is under way, so the camera never works through a backlog.
class SettingWriter extends ChangeNotifier {
  SettingWriter(this._camera, {required this.onRefused});

  final SonyCamera _camera;
  final void Function(int code) onRefused;
  final _wanted = <int, int>{};
  final _busy = <int>{};
  bool _disposed = false;

  /// The value to show: the one just chosen, or what the camera reports.
  int? operator [](int code) => _wanted[code] ?? _camera[code]?.intValue;

  void write(int code, int value) {
    _wanted[code] = value;
    notifyListeners();
    if (_busy.add(code)) unawaited(_apply(code));
  }

  Future<void> _apply(int code) async {
    int target;
    do {
      target = _wanted[code]!;
      try {
        await _camera.set(code, target);
      } on SettingRefused {
        if (_wanted[code] == target && !_disposed) onRefused(code);
      } on PtpException {
        if (_wanted[code] == target && !_disposed) onRefused(code);
      } on TransportException {
        break; // The session reports the lost link.
      } on StateError {
        break;
      }
    } while (_wanted[code] != target);
    _wanted.remove(code);
    _busy.remove(code);
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
