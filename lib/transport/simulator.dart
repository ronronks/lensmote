import 'dart:async';
import 'dart:typed_data';

import '../ptp/bytes.dart';
import '../ptp/codes.dart';
import '../ptp/data_type.dart';
import '../ptp/transport.dart';
import '../sony/prop.dart';
import '../sony/property.dart';

/// Draws what the simulated camera sees, as an encoded picture.
typedef SceneRenderer = Future<Uint8List> Function(SimulatedCamera camera);

/// A ZV-E10 made of bytes: it answers real PTP operations with real Sony datasets, so the demo
/// mode and the tests exercise the same code as a physical camera.
///
/// Its settings and quirks follow a dump of a version 2 body and the bug reports of ZV-E10
/// owners: shutter, ISO and exposure bias are written through a second property, and aperture
/// only moves one notch at a time.
class SimulatedCamera implements PtpTransport {
  SimulatedCamera({
    required this.renderScene,
    this.latency = const Duration(milliseconds: 6),
    this.lensMinAperture = 180,
  });

  final SceneRenderer renderScene;
  final Duration latency;

  /// Widest aperture of the mounted lens, times 100.
  final int lensMinAperture;

  final _events = StreamController<PtpEvent>.broadcast();
  final _lost = Completer<void>();
  final _settings = _initialSettings();
  int _handshake = 0;
  Uint8List? _pendingImage;
  int _shots = 0;
  bool _halfPressed = false;

  /// Focus point in the camera's 640×480 grid.
  (int, int) focusPoint = (320, 240);

  int value(int code) => _settings[code]!.value;
  bool get isRecording => value(Prop.recordingState) == 1;

  @override
  String get label => 'Demo';

  @override
  bool get isSlow => false;

  @override
  Stream<PtpEvent> get events => _events.stream;

  @override
  Future<void> get lost => _lost.future;

  /// Simulates pulling the cable.
  void unplug() {
    if (!_lost.isCompleted) _lost.complete();
  }

  @override
  Future<void> close() => _events.close();

  @override
  Future<PtpReply> transact(
    int operation, {
    List<int> params = const [],
    Uint8List? data,
    Duration timeout = const Duration(seconds: 5),
    Progress? onProgress,
  }) async {
    if (_lost.isCompleted) throw const TransportException('The camera was unplugged');
    if (latency > Duration.zero) await Future<void>.delayed(latency);
    switch (operation) {
      case Op.openSession || Op.closeSession:
        return const PtpReply(Rc.ok);
      case Op.getDeviceInfo:
        return PtpReply(Rc.ok, data: _deviceInfo());
      case Op.sonyConnect:
        // Phases must arrive in order, as on the real body.
        if (params.first != _handshake + 1) return const PtpReply(Rc.invalidParameter);
        _handshake = params.first;
        return PtpReply(Rc.ok, data: Uint8List(8));
      case Op.sonyGetExtDeviceInfo:
        final reply = ByteWriter()
          ..u16(200)
          ..u16Array(_settings.keys.toList())
          ..u16Array(const [Prop.halfPress, Prop.fullPress, Prop.movieButton]);
        return PtpReply(Rc.ok, data: reply.take());
    }
    if (_handshake < 3) return const PtpReply(Rc.accessDenied);
    return switch (operation) {
      Op.sonyGetAllProperties => PtpReply(Rc.ok, data: _allProperties()),
      Op.sonySetProperty => _setProperty(params.first, data!),
      Op.sonyControl => _control(params.first, data!),
      Op.getObjectInfo => _objectInfo(params.first),
      Op.getObject => await _object(params.first),
      _ => const PtpReply(Rc.operationNotSupported),
    };
  }

  // Datasets

  Uint8List _deviceInfo() {
    final writer = ByteWriter()
      ..u16(100)
      ..u32(0x11)
      ..u16(100)
      ..string('Sony PTP Extensions')
      ..u16(0);
    for (var i = 0; i < 5; i++) {
      writer.u16Array(const []);
    }
    writer
      ..string('Sony Corporation')
      ..string('ZV-E10')
      ..string('2.00')
      ..string('');
    return writer.take();
  }

  Uint8List _allProperties() {
    // A real body hides the RAW choice while it sends 2 MP copies.
    final hidden = {if (value(Prop.pcSaveSize) == 2) Prop.pcSaveFormat};
    final shown = _settings.entries.where((entry) => !hidden.contains(entry.key));
    final writer = ByteWriter()
      ..u32(shown.length)
      ..u32(0);
    for (final MapEntry(key: code, value: setting) in shown) {
      setting.write(writer, code);
    }
    return writer.take();
  }

  // Settings

  PtpReply _setProperty(int code, Uint8List data) {
    final setting = _settings[code];
    if (setting == null) return const PtpReply(Rc.invalidParameter);
    final value = DataType.read(ByteReader(data), setting.type) as int;
    // Real bodies answer OK to values they then ignore.
    if (!setting.accepts(value) || !setting.settable) return const PtpReply(Rc.ok);
    _update(code, value);
    const twins = {
      Prop.shutterSpeedDirect: Prop.shutterSpeed,
      Prop.isoDirect: Prop.iso,
      Prop.exposureBiasDirect: Prop.exposureBias,
    };
    if (twins[code] case final twin?) _update(twin, value);
    return const PtpReply(Rc.ok);
  }

  PtpReply _control(int code, Uint8List data) {
    final reader = ByteReader(data);
    switch (code) {
      case Prop.aperture:
        _turnAperture(reader.i8());
      case Prop.halfPress:
        _halfPressed = reader.u16() == 2;
        final manual = value(Prop.focusMode) == 1;
        _update(Prop.focusStatus, _halfPressed && !manual ? 2 : 1);
      case Prop.fullPress:
        if (reader.u16() == 2 && _halfPressed) unawaited(_shoot());
      case Prop.movieButton:
        if (reader.u16() == 2) _update(Prop.recordingState, isRecording ? 0 : 1);
      case Prop.focusPoint:
        final packed = reader.u32();
        focusPoint = (packed >> 16, packed & 0xFFFF);
      case Prop.focusNudge:
        final position = value(Prop.focusPosition) + reader.i16();
        _update(Prop.focusPosition, position.clamp(0, 100));
      case Prop.zoom:
        final scale = value(Prop.zoomScale) + reader.i8() * 100;
        _update(Prop.zoomScale, scale.clamp(1000, 2000));
      case Prop.aeLock || Prop.focusMagnifier || Prop.focusMagnifierOff:
        break;
      default:
        return const PtpReply(Rc.invalidParameter);
    }
    return const PtpReply(Rc.ok);
  }

  void _turnAperture(int notches) {
    const stops = [
      180, 200, 220, 250, 280, 320, 350, 400, 450, 500, 560, 630, 710, 800, 900, 1000, 1100, //
      1300, 1400, 1600, 1800, 2000, 2200,
    ];
    final available = stops.where((stop) => stop >= lensMinAperture).toList();
    final index = available.indexOf(value(Prop.aperture)) + notches;
    _update(Prop.aperture, available[index.clamp(0, available.length - 1)]);
  }

  void _update(int code, int value) {
    final setting = _settings[code]!;
    if (setting.value == value) return;
    setting.value = value;
    if (!_events.isClosed) _events.add(PtpEvent(Ev.sonyPropertyChanged, [code]));
  }

  // Objects

  Future<void> _shoot() async {
    _update(Prop.cardShots, value(Prop.cardShots) - 1);
    if (value(Prop.saveDestination) == 0x10) return;
    _pendingImage = await renderScene(this);
    _shots++;
    _update(Prop.objectInMemory, 0x8001);
  }

  PtpReply _objectInfo(int handle) {
    if (handle != SonyObject.capturedImage || _pendingImage == null) {
      return const PtpReply(Rc.invalidObjectHandle);
    }
    final writer = ByteWriter()
      ..bytes(Uint8List(52))
      ..string('DSC${'$_shots'.padLeft(5, '0')}.JPG')
      ..string('')
      ..string('')
      ..string('');
    return PtpReply(Rc.ok, data: writer.take());
  }

  Future<PtpReply> _object(int handle) async {
    if (handle == SonyObject.capturedImage) {
      final image = _pendingImage;
      if (image == null) return const PtpReply(Rc.invalidObjectHandle);
      _pendingImage = null;
      _update(Prop.objectInMemory, 0);
      return PtpReply(Rc.ok, data: image);
    }
    if (handle != SonyObject.liveView) return const PtpReply(Rc.invalidObjectHandle);
    final picture = await renderScene(this);
    const headerSize = 136;
    final frame = ByteWriter()
      ..u32(headerSize)
      ..u32(picture.length)
      // A stray JPEG marker in the metadata, as seen on real bodies.
      ..bytes([0xFF, 0xD8, ...List.filled(headerSize - 10, 0)])
      ..bytes(picture);
    return PtpReply(Rc.ok, data: frame.take());
  }
}

class _Setting {
  _Setting(
    this.type,
    this.value, {
    this.options = const [],
    this.range,
    this.settable = true,
    this.enabled,
  });

  final int type;
  int value;
  final List<int> options;
  final (int, int, int)? range;
  final bool settable;
  final int? enabled;

  bool accepts(int candidate) {
    if (options.isNotEmpty) return options.contains(candidate);
    final limits = range;
    return limits == null || (candidate >= limits.$1 && candidate <= limits.$2);
  }

  void write(ByteWriter writer, int code) {
    writer
      ..u16(code)
      ..u16(type)
      ..u8(0)
      ..u8(enabled ?? (settable ? 1 : 2));
    DataType.write(writer, value, type);
    DataType.write(writer, value, type);
    final limits = range;
    if (options.isNotEmpty) {
      writer
        ..u8(2)
        ..u16(options.length);
      for (final option in options) {
        DataType.write(writer, option, type);
      }
    } else if (limits != null) {
      writer.u8(1);
      for (final bound in [limits.$1, limits.$2, limits.$3]) {
        DataType.write(writer, bound, type);
      }
    } else {
      writer.u8(0);
    }
  }
}

Map<int, _Setting> _initialSettings() {
  const u8 = DataType.uint8, u16 = DataType.uint16, i16 = DataType.int16, u32 = DataType.uint32;
  int time(int numerator, int denominator) => numerator * 0x10000 + denominator;
  final times = [
    for (final tenths in [
      300,
      250,
      200,
      150,
      130,
      100,
      80,
      60,
      50,
      40,
      32,
      25,
      20,
      16,
      13,
      10,
      8,
      6,
      5,
      4,
    ])
      time(tenths, 10),
    for (final part in [
      3, 4, 5, 6, 8, 10, 13, 15, 20, 25, 30, 40, 50, 60, 80, 100, 125, 160, 200, 250, 320, //
      400, 500, 640, 800, 1000, 1250, 1600, 2000, 2500, 3200, 4000,
    ])
      time(1, part),
  ];
  const sensitivities = [
    0xFFFFFF, 100, 125, 160, 200, 250, 320, 400, 500, 640, 800, 1000, 1250, 1600, 2000, 2500, //
    3200, 4000, 5000, 6400, 8000, 10000, 12800, 16000, 20000, 25600, 32000,
  ];
  const biases = [
    5000, 4700, 4300, 4000, 3700, 3300, 3000, 2700, 2300, 2000, 1700, 1300, 1000, 700, 300, 0, //
    -300, -700, -1000, -1300, -1700, -2000, -2300, -2700, -3000, -3300, -3700, -4000, -4300, //
    -4700, -5000,
  ];
  return {
    Prop.compression: _Setting(u8, 3, options: [16, 19, 4, 3, 2]),
    Prop.whiteBalance: _Setting(
      u16,
      2,
      options: [2, 4, 0x8011, 0x8010, 6, 0x8001, 0x8002, 0x8003, 0x8004, 7, 0x8012, 0x8020],
    ),
    Prop.aperture: _Setting(u16, 280, range: (0, 65535, 1), settable: true),
    Prop.focusMode: _Setting(u16, 0x8004, options: [2, 0x8005, 0x8004, 0x8006, 1], enabled: 2),
    Prop.metering: _Setting(
      u16,
      0x8001,
      options: [0x8001, 0x8002, 0x8004, 0x8005, 0x8003, 0x8006],
      enabled: 2,
    ),
    Prop.flashMode: _Setting(u16, 3, enabled: 0),
    Prop.exposureProgram: _Setting(u16, 0x8053, settable: false),
    Prop.exposureBias: _Setting(i16, 0, settable: false),
    Prop.driveMode: _Setting(
      u16,
      1,
      options: [1, 0x8010, 2, 0x8015, 0x8012, 0x8004, 0x8003, 0x8005, 0x8008, 0x8337, 0x8311],
    ),
    Prop.dynamicRange: _Setting(u8, 31, options: [1, 31, 17, 18, 19, 20, 21]),
    Prop.imageSize: _Setting(u8, 1, options: [1, 2, 3]),
    Prop.shutterSpeed: _Setting(u32, time(1, 50), range: (0, 0xFFFFFFFF, 1), settable: false),
    Prop.colorTemperature: _Setting(u16, 5500, range: (2500, 9900, 100)),
    Prop.tintGreenMagenta: _Setting(u8, 192, range: (164, 220, 1)),
    Prop.aspectRatio: _Setting(u8, 1, options: [1, 3, 2, 4]),
    Prop.focusStatus: _Setting(u8, 1, settable: false),
    Prop.objectInMemory: _Setting(u16, 0, settable: false),
    Prop.batteryLevel: _Setting(DataType.int8, 78, range: (-1, 100, 1), settable: false),
    Prop.pictureEffect: _Setting(u16, 0x8000, options: [0x8000, 0x8001, 0x8010, 0x8020, 0x8030]),
    Prop.tintAmberBlue: _Setting(u8, 192, range: (164, 220, 2)),
    Prop.recordingState: _Setting(u8, 0, range: (0, 2, 1), settable: false),
    Prop.iso: _Setting(u32, 800, settable: false),
    Prop.saveDestination: _Setting(u16, 0x11, options: [1, 17, 16]),
    Prop.exposureBiasDirect: _Setting(i16, 0, options: biases),
    Prop.isoDirect: _Setting(u32, 800, options: sensitivities),
    Prop.shutterSpeedDirect: _Setting(u32, time(1, 50), options: times),
    Prop.focusArea: _Setting(u16, 1, options: [1, 2, 3, 0x101, 0x102, 0x103, 0x104, 0x201]),
    Prop.pictureProfile: _Setting(u8, 0, options: [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10]),
    Prop.creativeStyle: _Setting(u8, 1, options: [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13]),
    Prop.movieFormat: _Setting(u8, 8, options: [8, 9, 3]),
    Prop.movieSetting: _Setting(u16, 33, options: [32, 33, 34, 35, 36, 37]),
    Prop.cardStatus: _Setting(u8, 1, settable: false),
    Prop.cardShots: _Setting(u32, 1240, settable: false),
    Prop.cardSeconds: _Setting(u32, 5160, settable: false),
    Prop.focusPosition: _Setting(u8, 50, settable: false),
    Prop.intervalMode: _Setting(u8, 1, options: [1, 2]),
    Prop.zoomEnabled: _Setting(u8, 1, settable: false),
    Prop.zoomScale: _Setting(u32, 1000, range: (1000, 2000, 100), settable: false),
    Prop.pcSaveSize: _Setting(u8, 1, options: [1, 2]),
    Prop.pcSaveFormat: _Setting(u8, 1, options: [1, 2, 3]),
    Prop.liveViewQuality: _Setting(u8, 2, options: [1, 2]),
    Prop.zoomSetting: _Setting(u8, 3, options: [1, 3, 4]),
  };
}

/// Parsed view of the simulated settings, for tests that compare both sides.
extension SimulatedProperties on SimulatedCamera {
  Map<int, SonyProperty> get properties => SonyProperty.parseAll(_allProperties(), SonyProtocol.v2);
}
