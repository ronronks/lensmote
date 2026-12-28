import 'dart:async';

import 'package:flutter/foundation.dart';

import '../ptp/bytes.dart';
import '../ptp/codes.dart';
import '../ptp/data_type.dart';
import '../ptp/queue.dart';
import '../ptp/transport.dart';
import 'live_view_frame.dart';
import 'prop.dart';
import 'property.dart';

/// A photo the camera handed over instead of, or as well as, writing it to its card.
class CapturedImage {
  const CapturedImage(this.name, this.bytes);

  final String name;
  final Uint8List bytes;

  String get mimeType => switch (name.split('.').last.toLowerCase()) {
    'arw' => 'image/x-sony-arw',
    'heif' || 'hif' => 'image/heif',
    _ => 'image/jpeg',
  };
}

/// The camera understood the request but kept its old value.
class SettingRefused implements Exception {
  const SettingRefused(this.code);

  final int code;
}

/// A live remote-control session with a Sony body.
///
/// Notifies listeners whenever a setting changes on either side: the camera's own dials stay in
/// sync with the app.
class SonyCamera extends ChangeNotifier {
  SonyCamera(
    this._transport, {
    this.settle = const Duration(milliseconds: 60),
    this.warmUp = const Duration(seconds: 3),
  });

  final PtpTransport _transport;

  /// Pause between reads while waiting for the camera to apply a change.
  final Duration settle;

  /// Bodies of this generation ignore the shutter for a few seconds after connecting.
  final Duration warmUp;

  final _sinceConnect = Stopwatch();
  final _queue = PtpQueue();
  final _images = StreamController<CapturedImage>.broadcast();
  StreamSubscription<PtpEvent>? _events;
  Timer? _poll;
  Timer? _delayedRefresh;
  final _sinceRefresh = Stopwatch()..start();
  bool _refreshQueued = false;
  bool _isZooming = false;
  bool _collecting = false;
  bool _closed = false;

  String model = '';
  String firmware = '';
  SonyProtocol protocol = SonyProtocol.v2;
  Map<int, SonyProperty> _properties = const {};
  Uint8List? _lastProperties;

  /// How much of a photo has arrived, from 0 to 1. Null when none is on its way.
  final transfer = ValueNotifier<double?>(null);

  /// What this app changed for its own sake: the value before and the value written.
  final _borrowed = <int, (int, int)>{};

  /// Told about every change to [_borrowed], so that it can be remembered. The link can drop or
  /// the system can end the app before [close] puts the values back.
  void Function(Map<int, (int, int)> borrowed)? onBorrowed;

  void _remember(int code, (int, int)? change) {
    if (change == null) {
      _borrowed.remove(code);
    } else {
      _borrowed[code] = change;
    }
    onBorrowed?.call(Map.of(_borrowed));
  }

  /// Takes over what an earlier session could not put back. [close] or [giveBack] will.
  void recall(Map<int, (int, int)> earlier) {
    for (final MapEntry(key: code, value: change) in earlier.entries) {
      // Another value means that someone has chosen it since. None means it is hidden for now.
      final value = _raw(code)?.value;
      if (value == null || value == change.$2) _borrowed[code] = change;
    }
  }

  Future<void> giveBack() async {
    if (_borrowed.isEmpty) return;
    await _queue.run(Priority.user, _giveBack);
    await refresh();
  }

  /// Stops reading settings in the background, to measure what they cost.
  bool isQuiet = false;

  String get linkLabel => _transport.label;
  bool get isSlowLink => _transport.isSlow;
  Future<void> get lost => _transport.lost;
  Stream<CapturedImage> get images => _images.stream;
  Iterable<SonyProperty> get all => _properties.values;

  bool get isRecording => _raw(Prop.recordingState)?.intValue == 1;

  /// Null while no focus attempt is active, otherwise whether the subject is sharp.
  bool? get inFocus => switch (_raw(Prop.focusStatus)?.intValue) {
    2 || 6 => true,
    3 || 7 => false,
    _ => null,
  };

  /// Movie and S&Q programs. Sony puts the still/movie family in the upper half on v3 bodies.
  bool get isMovieMode {
    final program = (_raw(Prop.exposureProgram)?.intValue ?? 0) & 0xFFFF;
    return (program >= 0x8050 && program <= 0x805E) || (program >= 0x8080 && program <= 0x8088);
  }

  SonyProperty? _raw(int code) => _properties[code];

  /// The setting as the interface should see it.
  ///
  /// Version 2 bodies split shutter, ISO and exposure bias in two: one property holds the value,
  /// a second one lists the choices and accepts writes. This joins them back together.
  SonyProperty? operator [](int code) {
    final base = _raw(code);
    final direct = _raw(_directCode(code));
    if (direct == null || identical(base, direct)) return base;
    if (base == null) return direct;
    return base.copyWith(options: direct.options, writable: direct.writable);
  }

  int _directCode(int code) {
    if (protocol == SonyProtocol.v3) return code;
    final direct = switch (code) {
      Prop.shutterSpeed => Prop.shutterSpeedDirect,
      Prop.iso => Prop.isoDirect,
      Prop.exposureBias => Prop.exposureBiasDirect,
      _ => code,
    };
    return (_raw(direct)?.options.isNotEmpty ?? false) ? direct : code;
  }

  // Session

  Future<void> connect() async {
    _events = _transport.events.listen(_onEvent);
    await _queue.run(Priority.user, () async {
      final session = await _transport.transact(Op.openSession, params: [1]);
      if (!session.isOk && session.code != Rc.sessionAlreadyOpen) {
        throw PtpException(Op.openSession, session.code);
      }
      _readDeviceInfo(await _expect(Op.getDeviceInfo));

      await _expect(Op.sonyConnect, params: [1, 0, 0]);
      await _expect(Op.sonyConnect, params: [2, 0, 0]);
      await _negotiate();
      await _expect(Op.sonyConnect, params: [3, 0, 0]);
      // Gives the app priority over the camera's dials. Bodies without the property refuse.
      await _transport.transact(
        Op.sonySetProperty,
        params: [Prop.priorityMode],
        data: DataType.encode(1, DataType.uint8),
      );
    });

    // The first reads after the handshake can be empty while the camera switches mode.
    for (var attempt = 0; attempt < 20 && _properties.isEmpty; attempt++) {
      if (attempt > 0) await Future<void>.delayed(settle * 2);
      await refresh();
    }
    if (_properties.isEmpty) {
      throw const TransportException('The camera did not share its settings');
    }
    _sinceConnect.start();
    // Events cover most changes; the timer catches the ones the camera does not announce.
    _poll = Timer.periodic(
      isSlowLink ? const Duration(seconds: 3) : const Duration(milliseconds: 1500),
      (_) {
        if (!isQuiet) _requestRefresh();
      },
    );
  }

  /// Makes the camera send less over a slow link: lighter live view, and small copies of photos
  /// whose originals stay on the card. [close] puts everything back.
  Future<void> useQuickTransfers() async {
    await _borrow(Prop.liveViewQuality, from: 2, to: 1);
    // Only with the original safe on the card, never when this device gets the only copy.
    if (_raw(Prop.saveDestination)?.intValue == 0x11) {
      await _borrow(Prop.pcSaveSize, from: 1, to: 2);
      // 2 MP copies are always JPEG, and the camera keeps its RAW choice for later by itself.
      // Only a body without small copies needs to be told to leave the RAW files out.
      if (!_borrowed.containsKey(Prop.pcSaveSize)) {
        await _borrow(Prop.pcSaveFormat, from: 1, to: 2);
      }
    }
    if (_borrowed.isNotEmpty) await refresh();
  }

  /// Chooses the live view quality for this session: 1 is light, 2 is high. False when the camera
  /// does not offer it or keeps its own value. [close] puts the first value back.
  Future<bool> setLiveQuality(int value) async {
    const code = Prop.liveViewQuality;
    final property = _raw(code);
    if (property == null || !property.writable || !property.options.contains(value)) return false;
    final original = _borrowed[code]?.$1 ?? property.intValue;
    try {
      await set(code, value);
    } on SettingRefused {
      return false;
    } on PtpException {
      return false;
    }
    _remember(code, original == value ? null : (original, value));
    return true;
  }

  Future<void> _borrow(int code, {required int from, required int to}) async {
    final property = _raw(code);
    if (property == null || !property.writable || property.value != from) return;
    if (!property.options.contains(to)) return;
    try {
      _remember(code, (from, to));
      await _write(Op.sonySetProperty, code, to, property.type);
    } on PtpException {
      _remember(code, null);
      // This body keeps its own value, which works too.
    }
  }

  /// The camera hides some settings while others are changed: the RAW choice is gone during 2 MP
  /// copies, and takes a moment to return. So this looks again for a while after the rest is back.
  Future<void> _giveBack() async {
    for (var pass = 0; pass < 7 && _borrowed.isNotEmpty; pass++) {
      if (pass > 0) {
        await Future<void>.delayed(settle * 4);
        await _readProperties();
      }
      for (final MapEntry(key: code, value: (before, written)) in {..._borrowed}.entries) {
        final property = _raw(code);
        if (property == null) continue;
        // A value the user picked in the meantime stays.
        if (property.value == written) {
          final reply = await _transport.transact(
            Op.sonySetProperty,
            params: [code],
            data: DataType.encode(before, property.type),
            timeout: const Duration(seconds: 1),
          );
          if (!reply.isOk) continue;
        }
        _remember(code, null);
      }
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _poll?.cancel();
    _delayedRefresh?.cancel();
    await _events?.cancel();
    _queue.close();
    try {
      if (_isZooming) {
        await _transport.transact(
          Op.sonyControl,
          params: [Prop.zoom],
          data: DataType.encode(0, DataType.int8),
          timeout: const Duration(seconds: 1),
        );
      }
      await _giveBack().timeout(const Duration(seconds: 3));
      await _transport
          .transact(Op.closeSession, timeout: const Duration(seconds: 1))
          .timeout(const Duration(seconds: 2));
    } catch (_) {
      // The link may already be gone; closing it below is what matters.
    }
    await _transport.close();
    await _images.close();
  }

  Future<Uint8List> _expect(int operation, {List<int> params = const [], Uint8List? data}) async {
    final reply = await _transport.transact(operation, params: params, data: data);
    if (!reply.isOk) throw PtpException(operation, reply.code);
    return reply.data ?? Uint8List(0);
  }

  void _readDeviceInfo(Uint8List data) {
    final reader = ByteReader(data)..offset = 8; // Versions and vendor id.
    reader.string(); // Vendor extension description.
    reader.u16(); // Functional mode.
    for (var i = 0; i < 5; i++) {
      reader.u16Array();
    }
    reader.string(); // Manufacturer.
    model = reader.string();
    firmware = reader.string();
  }

  Future<void> _negotiate() async {
    for (var attempt = 0; attempt < 20; attempt++) {
      // 300 asks for version 3; older bodies answer with the highest version they have.
      final info = await _expect(Op.sonyGetExtDeviceInfo, params: [300, 1]);
      if (info.length >= 6) {
        protocol = ByteReader(info).u16() >= 300 ? SonyProtocol.v3 : SonyProtocol.v2;
        return;
      }
      await Future<void>.delayed(settle);
    }
    throw const TransportException('The camera refused remote control');
  }

  void _onEvent(PtpEvent event) {
    switch (event.code) {
      case Ev.sonyObjectAdded:
        _requestRefresh();
      case Ev.sonyPropertyChanged:
        _refreshSoon();
    }
  }

  // Reading

  /// The camera announces every small change, many times a second while it focuses. Each read
  /// holds up the video, so they keep a distance. The first change after a calm shows at once.
  void _refreshSoon() {
    if (isQuiet || (_delayedRefresh?.isActive ?? false)) return;
    final gap = settle * (isSlowLink ? 16 : 8) - _sinceRefresh.elapsed;
    if (gap <= Duration.zero) return _requestRefresh();
    _delayedRefresh = Timer(gap, _requestRefresh);
  }

  /// Many events can arrive together; one read covers all of them.
  void _requestRefresh() {
    if (_refreshQueued || _closed) return;
    _refreshQueued = true;
    refresh().catchError((_) {}).whenComplete(() => _refreshQueued = false);
  }

  /// Whether anything changed since the last read.
  Future<bool> _readProperties() async {
    final reply = await _transport.transact(Op.sonyGetAllProperties);
    _sinceRefresh.reset();
    final data = reply.data;
    if (!reply.isOk || data == null || listEquals(data, _lastProperties)) return false;
    final parsed = SonyProperty.parseAll(data, protocol);
    if (parsed.isEmpty) return false;
    _lastProperties = data;
    _properties = parsed;
    return true;
  }

  Future<void> refresh({Priority priority = Priority.sync}) async {
    final hasNews = await _queue.run(priority, _readProperties);
    if (_closed) return;
    // Most reads bring nothing new, and the interface then has nothing to redraw.
    if (hasNews) notifyListeners();
    // Bit 15 means the image is complete. Reading it earlier can crash the camera.
    if ((_raw(Prop.objectInMemory)?.intValue ?? 0) & 0x8000 != 0) unawaited(_collectImage());
  }

  /// Fetches a finished photo. The camera will not shoot again until its memory is emptied.
  Future<void> _collectImage() async {
    if (_collecting) return;
    _collecting = true;
    transfer.value = 0;
    try {
      final image = await _queue.run(Priority.sync, () async {
        final info = ByteReader(
          await _expect(Op.getObjectInfo, params: [SonyObject.capturedImage]),
        );
        info.offset = 52; // Fixed-size part of ObjectInfo; the file name follows.
        final name = info.string();
        final reply = await _transport.transact(
          Op.getObject,
          params: [SonyObject.capturedImage],
          timeout: const Duration(seconds: 30),
          onProgress: (received, total) {
            // Whole percents are plenty, and spare the screen a repaint per network packet.
            transfer.value = (received * 100 ~/ total) / 100;
          },
        );
        if (!reply.isOk || reply.data == null) throw PtpException(Op.getObject, reply.code);
        return CapturedImage(name.isEmpty ? 'capture.jpg' : name, reply.data!);
      });
      if (!_images.isClosed) _images.add(image);
    } on PtpException {
      // Not ready after all: the next refresh tries again.
    } on TransportException {
      // The session is ending.
    } on StateError {
      // The queue closed while waiting.
    } on RangeError {
      // Unreadable object info: the next refresh tries again.
    } finally {
      _collecting = false;
      transfer.value = null;
    }
  }

  /// Asks for one live view picture. The answer has none while the camera prepares the next.
  Future<LivePoll> readLiveView() async {
    final clock = Stopwatch()..start();
    var queued = 0;
    final reply = await _queue.run(Priority.video, () {
      queued = clock.elapsedMicroseconds;
      return _transport.transact(
        Op.getObject,
        params: [SonyObject.liveView],
        timeout: const Duration(seconds: 2),
      );
    });
    const notReady = {Rc.accessDenied, Rc.invalidObjectHandle, Rc.deviceBusy, Rc.generalError};
    if (!reply.isOk && !notReady.contains(reply.code)) {
      throw PtpException(Op.getObject, reply.code);
    }
    final data = reply.data;
    return LivePoll(
      reply.code,
      reply.isOk && data != null ? extractLiveViewImage(data) : null,
      queued: queued,
      total: clock.elapsedMicroseconds - queued,
      timing: reply.timing,
    );
  }

  // Writing

  /// Changes a setting and waits until the camera reports it.
  ///
  /// Throws [SettingRefused] when the camera keeps its old value, which happens for example with
  /// apertures the lens does not have.
  Future<void> set(int code, int value) async {
    final target = this[code];
    if (target == null) throw SettingRefused(code);
    if (sameValue(code, target.intValue, value)) return;
    final direct = _directCode(code);
    if (_turnsByNotch(code, direct)) return _turnTo(code, value);
    // ZV-E10 owners report that the first write is sometimes ignored, so try twice.
    for (var attempt = 0; attempt < 2; attempt++) {
      await _write(Op.sonySetProperty, direct, value, _raw(direct)!.type);
      if (await _waitFor(code, (current) => sameValue(code, current, value))) return;
    }
    throw SettingRefused(code);
  }

  bool _turnsByNotch(int code, int direct) {
    if (protocol == SonyProtocol.v3 || direct != code) return false;
    const dials = {Prop.aperture, Prop.shutterSpeed, Prop.iso, Prop.exposureBias};
    return dials.contains(code);
  }

  /// Turns a virtual dial until it shows [target], checking the real value after every move.
  Future<void> _turnTo(int code, int target) async {
    final options = _raw(code)!.options;
    var current = _raw(code)!.intValue;
    // The dial follows the camera's own list when there is one. Otherwise compare amounts, and
    // for shutter speed that means durations: a larger raw number is not a longer time.
    num rank(int raw) {
      final index = options.indexOf(raw);
      if (index >= 0) return index;
      return code == Prop.shutterSpeed ? shutterSeconds(raw) : raw;
    }

    final upwards = code == Prop.shutterSpeed && options.isEmpty ? -1 : 1;
    final direction = rank(target) > rank(current) ? 1 : -1;

    for (var turns = 0; turns < 60 && current != target; turns++) {
      final before = current;
      await _write(Op.sonyControl, code, direction * upwards, DataType.int8);
      if (!await _waitFor(code, (value) => value != before)) break;
      current = _raw(code)!.intValue;
      final overshot = (rank(current) - rank(target)) * direction > 0;
      if (overshot) break;
    }
    if (current != target) throw SettingRefused(code);
  }

  Future<bool> _waitFor(int code, bool Function(int value) accept) async {
    for (var attempt = 0; attempt < 20; attempt++) {
      await refresh(priority: Priority.user);
      final value = _raw(code)?.intValue;
      if (value != null && accept(value)) return true;
      await Future<void>.delayed(settle);
    }
    return false;
  }

  Future<void> _write(int operation, int code, int value, int type) => _queue.run(
    Priority.user,
    () => _expect(operation, params: [code], data: DataType.encode(value, type)),
  );

  Future<void> _button(int code, {required bool down}) =>
      _write(Op.sonyControl, code, down ? 2 : 1, DataType.uint16);

  // Actions

  /// Holds or releases autofocus, like a half-pressed shutter button.
  Future<void> holdFocus(bool hold) => _button(Prop.halfPress, down: hold);

  /// Takes a photo: half press, full press, wait for focus, release.
  Future<void> takePhoto() async {
    final early = warmUp - _sinceConnect.elapsed;
    if (early > Duration.zero) await Future<void>.delayed(early);
    await _button(Prop.halfPress, down: true);
    try {
      await _button(Prop.fullPress, down: true);
      final manual = _raw(Prop.focusMode)?.intValue == 1;
      final deadline = DateTime.now().add(const Duration(seconds: 1));
      while (!manual && DateTime.now().isBefore(deadline)) {
        await refresh(priority: Priority.user);
        if (inFocus != null) break;
        await Future<void>.delayed(settle);
      }
    } finally {
      // Always let go, or the camera keeps shooting.
      await _button(Prop.fullPress, down: false);
      await _button(Prop.halfPress, down: false);
    }
    _requestRefresh();
  }

  Future<void> toggleRecording() async {
    final target = !isRecording;
    await _button(Prop.movieButton, down: true);
    await _button(Prop.movieButton, down: false);
    final changed = await _waitFor(Prop.recordingState, (state) => (state == 1) == target);
    if (!changed) throw const SettingRefused(Prop.recordingState);
  }

  /// Focuses on a point. [x] and [y] go from 0 to 1 across the picture.
  Future<void> focusAt(double x, double y) async {
    final column = (x.clamp(0, 1) * 639).round();
    final row = (y.clamp(0, 1) * 479).round();
    await _write(Op.sonyControl, Prop.focusPoint, column * 0x10000 + row, DataType.uint32);
    // Continuous autofocus follows the new point by itself; single autofocus needs a push.
    if (_raw(Prop.focusMode)?.intValue != 2) return;
    await holdFocus(true);
    try {
      await _waitFor(Prop.focusStatus, (_) => inFocus != null);
    } finally {
      await holdFocus(false);
    }
  }

  /// Nudges manual focus. Negative is nearer; the size goes from 1 (fine) to 7 (coarse).
  Future<void> nudgeFocus(int amount) =>
      _write(Op.sonyControl, Prop.focusNudge, amount.clamp(-7, 7), DataType.int16);

  /// Whether something can zoom right now: a power zoom lens, or Clear Image and digital zoom.
  bool get canZoom => _raw(Prop.zoomEnabled)?.intValue != 0;

  /// Magnification from Clear Image or digital zoom. Null when the camera does not say.
  double? get zoomFactor {
    final scale = _raw(Prop.zoomScale)?.intValue;
    return scale == null || scale < 1000 ? null : scale / 1000;
  }

  /// Drives a power zoom: 1 towards tele, -1 towards wide, 0 stops.
  Future<void> zoom(int direction) {
    _isZooming = direction != 0;
    return _write(Op.sonyControl, Prop.zoom, direction.sign, DataType.int8);
  }

  Future<void> holdExposureLock(bool hold) => _button(Prop.aeLock, down: hold);

  Future<void> magnifyFocus(bool on) async {
    final code = on ? Prop.focusMagnifier : Prop.focusMagnifierOff;
    await _button(code, down: true);
    await _button(code, down: false);
  }

  @override
  void dispose() {
    unawaited(close().whenComplete(transfer.dispose));
    super.dispose();
  }
}

/// Whether two raw values mean the same thing. The camera writes 8 seconds as both 8/1 and 80/10.
bool sameValue(int code, int a, int b) {
  if (a == b) return true;
  if (code != Prop.shutterSpeed || a == 0 || b == 0) return false;
  return (a >>> 16) * (b & 0xFFFF) == (b >>> 16) * (a & 0xFFFF);
}

/// Exposure time in seconds. Sony packs it as numerator and denominator; zero means Bulb.
double shutterSeconds(int raw) {
  if (raw == 0) return double.infinity;
  final denominator = raw & 0xFFFF;
  return denominator == 0 ? 0 : (raw >>> 16) / denominator;
}
