import 'prop.dart';
import 'property.dart';

enum SettingGroup {
  exposure('Exposure'),
  focus('Focus'),
  color('Color'),
  photo('Photo'),
  movie('Movie'),
  output('Transfer'),
  other('Other');

  const SettingGroup(this.label);

  final String label;
}

/// How a setting is named, grouped and read out. English strings double as translation keys.
class SettingInfo {
  const SettingInfo(this.code, this.group, this.label, {this.names = const {}, this.format});

  final int code;
  final SettingGroup group;
  final String label;

  /// Raw value to name. Looked up by the lower 16 bits too, because version 3 bodies add a
  /// category in the upper half of exposure program and drive mode.
  final Map<int, String> names;
  final String Function(int raw)? format;

  String describe(int raw) =>
      names[raw] ?? names[raw & 0xFFFF] ?? format?.call(raw) ?? describeUnknown(raw);
}

/// Values without a verified name are shown as they are rather than guessed.
String describeUnknown(int raw) => raw < 0x100 ? '$raw' : '0x${raw.toRadixString(16)}';

SettingInfo infoFor(int code) =>
    _byCode[code] ??
    SettingInfo(
      code,
      SettingGroup.other,
      '0x${code.toRadixString(16).toUpperCase()}',
      format: describeUnknown,
    );

bool isCatalogued(int code) => _byCode.containsKey(code);

/// Settings worth showing an editor for, in catalog order, then anything the camera offers that
/// this app has no name for yet.
List<SonyProperty> editableSettings(
  Iterable<SonyProperty> properties,
  SonyProperty? Function(int code) resolve,
) {
  final known = <SonyProperty>[];
  for (final info in _catalog) {
    final property = resolve(info.code);
    if (property != null && choicesFor(property).isNotEmpty) known.add(property);
  }
  final unknown = properties.where(
    (p) =>
        p.writable &&
        !p.isControl &&
        !isCatalogued(p.code) &&
        !_hidden.contains(p.code) &&
        p.value is int &&
        p.options.length > 1,
  );
  return [...known, ...unknown];
}

/// The values to offer for [property]. Where the camera only describes a dial, the standard
/// photographic scale stands in for the missing list.
List<int> choicesFor(SonyProperty property) {
  if (!property.writable) return const [];
  final reported = property.options.whereType<int>().toList();
  if (reported.isNotEmpty) {
    // Compensation reads like a number line, whatever order the camera lists it in.
    return infoFor(property.code).format == formatStops ? (reported..sort()) : reported;
  }
  return switch (property.code) {
    Prop.aperture => _apertures,
    Prop.shutterSpeed => _shutterSpeeds,
    _ => _rangeOf(property),
  };
}

List<int> _rangeOf(SonyProperty property) {
  if (!property.hasRange) return const [];
  final step = (property.step ?? 1) < 1 ? 1 : property.step!;
  // A range covering the whole data type means the camera does not know the real limits.
  if ((property.max! - property.min!) ~/ step > 500) return const [];
  return [for (var value = property.min!; value <= property.max!; value += step) value];
}

const _apertures = [
  100, 110, 120, 140, 160, 180, 200, 220, 250, 280, 320, 350, 400, 450, 500, 560, 630, //
  710, 800, 900, 1000, 1100, 1300, 1400, 1600, 1800, 2000, 2200,
];

final _shutterSpeeds = [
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
    tenths * 0x10000 + 10,
  for (final part in [
    3, 4, 5, 6, 8, 10, 13, 15, 20, 25, 30, 40, 50, 60, 80, 100, 125, 160, 200, 250, 320, 400, //
    500, 640, 800, 1000, 1250, 1600, 2000, 2500, 3200, 4000,
  ])
    0x10000 + part,
];

/// Status, duplicates of another setting, or switches the session manages itself.
const _hidden = {
  Prop.shutterSpeedDirect,
  Prop.isoDirect,
  Prop.exposureBiasDirect,
  Prop.priorityMode,
  Prop.batteryIndicator,
  Prop.batteryLevel,
  Prop.focusStatus,
  Prop.objectInMemory,
  Prop.recordingState,
  Prop.liveViewStatus,
  Prop.cardStatus,
  Prop.cardShots,
  Prop.cardSeconds,
  Prop.focusPosition,
  Prop.zoomEnabled,
  Prop.zoomScale,
  Prop.overheating,
  Prop.aeLockStatus,
};

String formatAperture(int raw) {
  if (raw <= 0 || raw >= 0xFFFF) return 'F--';
  final value = raw / 100;
  return 'F${value >= 10 || value == value.roundToDouble() ? value.round() : value.toStringAsFixed(1)}';
}

String formatShutter(int raw) {
  if (raw == 0) return 'BULB';
  final numerator = raw >>> 16;
  final denominator = raw & 0xFFFF;
  if (denominator == 0) return '--';
  final seconds = numerator / denominator;
  if (seconds >= 0.35) {
    return seconds == seconds.roundToDouble()
        ? '${seconds.round()}"'
        : '${seconds.toStringAsFixed(1)}"';
  }
  return '1/${(denominator / numerator).round()}';
}

String formatIso(int raw) {
  final base = raw & 0xFFFFFF;
  final noiseReduction = (raw >>> 24) > 0 ? ' NR' : '';
  return '${base == 0xFFFFFF ? 'AUTO' : base}$noiseReduction';
}

String formatStops(int raw) {
  if (raw == 0) return '±0';
  final stops = (raw.abs() / 1000).toStringAsFixed(1);
  return '${raw > 0 ? '+' : '−'}$stops';
}

String _kelvin(int raw) => '${raw}K';

/// Sony centers tint on 192 with four units per step.
String _tint(int raw) {
  final steps = (raw - 192) / 4;
  if (steps == 0) return '0';
  final text = steps.abs().toStringAsFixed(steps == steps.roundToDouble() ? 0 : 2);
  return '${steps > 0 ? '+' : '−'}$text';
}

const _offOn = {1: 'Off', 2: 'On'};

final Map<int, SettingInfo> _byCode = {for (final info in _catalog) info.code: info};

const _drive = {
  0x0001: 'Single',
  0x0002: 'Continuous Hi',
  0x8010: 'Continuous Hi+',
  0x8012: 'Continuous Lo',
  0x8013: 'Continuous',
  0x8014: 'Speed priority',
  0x8015: 'Continuous Mid',
  0x8003: 'Timer 5 s',
  0x8004: 'Timer 10 s',
  0x8005: 'Timer 2 s',
  0x8008: 'Timer 10 s ×3',
  0x8009: 'Timer 10 s ×5',
  0x800C: 'Timer 5 s ×3',
  0x800D: 'Timer 5 s ×5',
  0x800E: 'Timer 2 s ×3',
  0x800F: 'Timer 2 s ×5',
  0x8018: 'WB bracket Lo',
  0x8028: 'WB bracket Hi',
  0x8019: 'DRO bracket Lo',
  0x8029: 'DRO bracket Hi',
};

/// Exposure brackets follow a pattern: 0x8, shots, step, then 7/6 or 1/0 for continuous/single.
String _driveName(int raw) {
  final value = raw & 0xFFFF;
  final shots = (value >> 8) & 0xF;
  final step = (value >> 4) & 0xF;
  final kind = value & 0xF;
  final stops = switch ((step, kind)) {
    (3, 6 || 7) => '0.3',
    (5, 6 || 7) => '0.5',
    (7, 6 || 7) => '0.7',
    (1, 0 || 1) => '1.0',
    (2, 0 || 1) => '2.0',
    (3, 0 || 1) => '3.0',
    _ => null,
  };
  if (value >> 12 != 8 || shots == 0 || stops == null) return describeUnknown(raw);
  return 'BRK ${kind.isOdd ? 'C' : 'S'} $stops EV ×$shots';
}

const _catalog = [
  // Exposure
  SettingInfo(
    Prop.exposureProgram,
    SettingGroup.exposure,
    'Mode',
    names: {
      0x0001: 'M',
      0x0002: 'P',
      0x0003: 'A',
      0x0004: 'S',
      0x8000: 'Auto',
      0x8001: 'Auto+',
      0x8050: 'Movie P',
      0x8051: 'Movie A',
      0x8052: 'Movie S',
      0x8053: 'Movie M',
      0x8054: 'Movie Auto',
      0x8059: 'S&Q P',
      0x805A: 'S&Q A',
      0x805B: 'S&Q S',
      0x805C: 'S&Q M',
      0x805D: 'S&Q Auto',
      0x8084: 'S&Q P',
      0x8085: 'S&Q A',
      0x8086: 'S&Q S',
      0x8087: 'S&Q M',
      0x8088: 'Movie',
      0x8089: 'Photo',
      0x8011: 'Sports',
      0x8012: 'Sunset',
      0x8013: 'Night scene',
      0x8014: 'Landscape',
      0x8015: 'Macro',
      0x8016: 'Handheld twilight',
      0x8017: 'Night portrait',
      0x8018: 'Anti motion blur',
      0x0007: 'Portrait',
    },
  ),
  SettingInfo(Prop.shutterSpeed, SettingGroup.exposure, 'Shutter', format: formatShutter),
  SettingInfo(Prop.aperture, SettingGroup.exposure, 'Aperture', format: formatAperture),
  SettingInfo(Prop.iso, SettingGroup.exposure, 'ISO', format: formatIso),
  SettingInfo(Prop.exposureBias, SettingGroup.exposure, 'Compensation', format: formatStops),
  SettingInfo(
    Prop.metering,
    SettingGroup.exposure,
    'Metering',
    names: {
      0x8001: 'Multi',
      0x8002: 'Center',
      0x8003: 'Average',
      0x8004: 'Spot',
      0x8005: 'Spot Large',
      0x8006: 'Highlight',
    },
  ),
  SettingInfo(
    Prop.dynamicRange,
    SettingGroup.exposure,
    'DRO / Auto HDR',
    names: {
      0x01: 'Off',
      0x02: 'DRO',
      0x10: 'DRO+',
      0x11: 'DRO 1',
      0x12: 'DRO 2',
      0x13: 'DRO 3',
      0x14: 'DRO 4',
      0x15: 'DRO 5',
      0x1F: 'DRO Auto',
      0x20: 'HDR Auto',
      0x21: 'HDR 1 EV',
      0x22: 'HDR 2 EV',
      0x23: 'HDR 3 EV',
      0x24: 'HDR 4 EV',
      0x25: 'HDR 5 EV',
      0x26: 'HDR 6 EV',
    },
  ),
  // Focus
  SettingInfo(
    Prop.focusMode,
    SettingGroup.focus,
    'Focus mode',
    names: {
      0x0001: 'MF',
      0x0002: 'AF-S',
      0x0003: 'AF Macro',
      0x8004: 'AF-C',
      0x8005: 'AF-A',
      0x8006: 'DMF',
      0x8008: 'AF-D',
      0x8009: 'Preset',
    },
  ),
  SettingInfo(
    Prop.focusArea,
    SettingGroup.focus,
    'Focus area',
    names: {
      0x001: 'Wide',
      0x002: 'Zone',
      0x003: 'Center',
      0x101: 'Spot S',
      0x102: 'Spot M',
      0x103: 'Spot L',
      0x104: 'Expanded spot',
      0x201: 'Tracking Wide',
      0x202: 'Tracking Zone',
      0x203: 'Tracking Center',
      0x204: 'Tracking Spot S',
      0x205: 'Tracking Spot M',
      0x206: 'Tracking Spot L',
      0x207: 'Tracking Expanded spot',
    },
  ),
  // Color
  SettingInfo(
    Prop.whiteBalance,
    SettingGroup.color,
    'White balance',
    names: {
      0x0002: 'AWB',
      0x0004: 'Daylight',
      0x0006: 'Tungsten',
      0x0007: 'Flash',
      0x8001: 'Fluor. Warm',
      0x8002: 'Fluor. Cool',
      0x8003: 'Fluor. Day White',
      0x8004: 'Fluor. Daylight',
      0x8010: 'Cloudy',
      0x8011: 'Shade',
      0x8012: 'Kelvin',
      0x8020: 'Custom 1',
      0x8021: 'Custom 2',
      0x8022: 'Custom 3',
      0x8023: 'Custom',
      0x8030: 'Underwater',
    },
  ),
  SettingInfo(Prop.colorTemperature, SettingGroup.color, 'Color temperature', format: _kelvin),
  SettingInfo(Prop.tintAmberBlue, SettingGroup.color, 'A–B shift', format: _tint),
  SettingInfo(Prop.tintGreenMagenta, SettingGroup.color, 'G–M shift', format: _tint),
  SettingInfo(Prop.pictureProfile, SettingGroup.color, 'Picture Profile', format: _pictureProfile),
  SettingInfo(Prop.creativeStyle, SettingGroup.color, 'Creative Style', format: _style),
  SettingInfo(
    Prop.pictureEffect,
    SettingGroup.color,
    'Picture Effect',
    names: {
      0x8000: 'Off',
      0x8001: 'Toy Camera',
      0x8002: 'Toy Camera Cool',
      0x8003: 'Toy Camera Warm',
      0x8004: 'Toy Camera Green',
      0x8005: 'Toy Camera Magenta',
      0x8010: 'Pop Color',
      0x8020: 'Posterization B/W',
      0x8021: 'Posterization Color',
      0x8030: 'Retro',
      0x8040: 'Soft High-key',
      0x8050: 'Partial Red',
      0x8051: 'Partial Green',
      0x8052: 'Partial Blue',
      0x8053: 'Partial Yellow',
      0x8060: 'High Contrast Mono',
    },
  ),
  // Photo
  SettingInfo(Prop.driveMode, SettingGroup.photo, 'Drive mode', names: _drive, format: _driveName),
  SettingInfo(
    Prop.compression,
    SettingGroup.photo,
    'Quality',
    names: {
      0x01: 'JPEG Light',
      0x02: 'JPEG Standard',
      0x03: 'JPEG Fine',
      0x04: 'JPEG X.Fine',
      0x10: 'RAW',
      0x11: 'RAW+J Light',
      0x12: 'RAW+J Standard',
      0x13: 'RAW+J Fine',
      0x14: 'RAW+J X.Fine',
      0x31: 'HEIF Light',
      0x32: 'HEIF Standard',
      0x33: 'HEIF Fine',
    },
  ),
  SettingInfo(
    Prop.fileFormat,
    SettingGroup.photo,
    'File format',
    names: {1: 'RAW', 2: 'RAW+JPEG', 3: 'JPEG'},
  ),
  SettingInfo(
    Prop.jpegQuality,
    SettingGroup.photo,
    'JPEG quality',
    names: {1: 'X.Fine', 2: 'Fine', 3: 'Standard', 4: 'Light'},
  ),
  SettingInfo(Prop.imageSize, SettingGroup.photo, 'Image size', names: {1: 'L', 2: 'M', 3: 'S'}),
  SettingInfo(
    Prop.aspectRatio,
    SettingGroup.photo,
    'Aspect ratio',
    names: {1: '3:2', 2: '16:9', 3: '4:3', 4: '1:1'},
  ),
  SettingInfo(
    Prop.flashMode,
    SettingGroup.photo,
    'Flash',
    names: {
      0x0001: 'Auto',
      0x0002: 'Off',
      0x0003: 'Fill',
      0x8001: 'Slow Sync',
      0x8003: 'Rear Sync',
      0x8004: 'Wireless',
    },
  ),
  SettingInfo(
    Prop.flashCompensation,
    SettingGroup.photo,
    'Flash compensation',
    format: formatStops,
  ),
  SettingInfo(Prop.redEye, SettingGroup.photo, 'Red-eye reduction', names: {0: 'Off', 1: 'On'}),
  SettingInfo(Prop.intervalMode, SettingGroup.photo, 'Interval shooting', names: _offOn),
  // Movie
  SettingInfo(
    Prop.movieFormat,
    SettingGroup.movie,
    'Movie format',
    names: {3: 'AVCHD', 4: 'MP4', 8: 'XAVC S 4K', 9: 'XAVC S HD'},
  ),
  SettingInfo(
    Prop.movieSetting,
    SettingGroup.movie,
    'Frame rate and bitrate',
    names: {
      1: '60p 50M',
      2: '30p 50M',
      3: '24p 50M',
      4: '50p 50M',
      5: '25p 50M',
      6: '60i 24M',
      7: '50i 24M',
      8: '60i 17M',
      9: '50i 17M',
      10: '60p 28M',
      11: '50p 28M',
      12: '24p 24M',
      13: '25p 24M',
      14: '24p 17M',
      15: '25p 17M',
      24: '60p 25M',
      25: '50p 25M',
      26: '30p 16M',
      27: '25p 16M',
      28: '120p 100M',
      29: '100p 100M',
      30: '120p 60M',
      31: '100p 60M',
      32: '30p 100M',
      33: '25p 100M',
      34: '24p 100M',
      35: '30p 60M',
      36: '25p 60M',
      37: '24p 60M',
    },
  ),
  SettingInfo(Prop.sensorCrop, SettingGroup.movie, 'Sensor crop', names: _offOn),
  SettingInfo(
    Prop.zoomSetting,
    SettingGroup.movie,
    'Zoom type',
    names: {1: 'Optical only', 2: 'Smart zoom', 3: 'Clear Image Zoom', 4: 'Digital zoom'},
  ),
  // Transfer
  SettingInfo(
    Prop.saveDestination,
    SettingGroup.output,
    'Save photos to',
    names: {0x01: 'Phone', 0x10: 'Camera card', 0x11: 'Phone and card'},
  ),
  SettingInfo(
    Prop.pcSaveSize,
    SettingGroup.output,
    'Transfer size',
    names: {1: 'Original', 2: '2 MP'},
  ),
  SettingInfo(
    Prop.pcSaveFormat,
    SettingGroup.output,
    'RAW+JPEG transfer',
    names: {0: 'Off', 1: 'RAW and JPEG', 2: 'JPEG only', 3: 'RAW only'},
  ),
  SettingInfo(
    Prop.liveViewEffect,
    SettingGroup.output,
    'Settings effect in live view',
    names: {1: 'On', 2: 'Off'},
  ),
  SettingInfo(
    Prop.liveViewQuality,
    SettingGroup.output,
    'Live view quality',
    names: {1: 'Fast', 2: 'High'},
  ),
];

String _pictureProfile(int raw) => raw == 0 ? 'Off' : 'PP$raw';
String _style(int raw) => 'Style $raw';
