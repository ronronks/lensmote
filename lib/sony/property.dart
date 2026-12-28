import 'dart:typed_data';

import '../ptp/bytes.dart';
import '../ptp/data_type.dart';

/// Which generation of Sony's PTP dialect the camera speaks.
///
/// Version 2 bodies, which is what the ZV-E10 has been observed to be, turn some settings like
/// a dial, one notch at a time. Version 3 bodies accept every value directly.
enum SonyProtocol { v2, v3 }

/// One entry of Sony's "all properties" dataset: a setting, its value and what it accepts.
class SonyProperty {
  const SonyProperty({
    required this.code,
    required this.type,
    required this.value,
    this.writable = false,
    this.isControl = false,
    this.options = const [],
    this.min,
    this.max,
    this.step,
  });

  final int code;
  final int type;
  final Object value;

  /// Whether the camera accepts a new value right now. Changes with mode and lens.
  final bool writable;

  /// A virtual button or dial rather than a setting.
  final bool isControl;
  final List<Object> options;
  final int? min;
  final int? max;
  final int? step;

  int get intValue => value is int ? value as int : 0;
  bool get hasRange => min != null && max != null && max! > min!;

  SonyProperty copyWith({Object? value, bool? writable, List<Object>? options}) => SonyProperty(
    code: code,
    type: type,
    value: value ?? this.value,
    writable: writable ?? this.writable,
    isControl: isControl,
    options: options ?? this.options,
    min: min,
    max: max,
    step: step,
  );

  /// Parses the reply to SDIO_GetAllExtDevicePropInfo.
  ///
  /// A malformed entry ends the parse and keeps what came before it: entries have no length
  /// field, so there is no way to find the start of the next one.
  static Map<int, SonyProperty> parseAll(Uint8List data, SonyProtocol protocol) {
    final properties = <int, SonyProperty>{};
    if (data.length <= 8) return properties;
    final reader = ByteReader(data)..offset = 8;
    try {
      while (reader.remaining >= 6) {
        final property = _parse(reader, protocol);
        properties[property.code] = property;
      }
    } on RangeError {
      // Truncated entry.
    } on FormatException {
      // Unknown data type.
    }
    return properties;
  }

  static SonyProperty _parse(ByteReader reader, SonyProtocol protocol) {
    final code = reader.u16();
    final type = reader.u16();
    final getSet = reader.u8();
    final enabled = reader.u8();
    DataType.read(reader, type); // Factory default, unused.
    final value = DataType.read(reader, type);
    final form = reader.remaining > 0 ? reader.u8() : 0;

    var options = const <Object>[];
    int? min, max, step;
    if (form == 1) {
      final range = [for (var i = 0; i < 3; i++) DataType.read(reader, type)];
      if (range case [final int a, final int b, final int c]) (min, max, step) = (a, b, c);
    } else if (form == 2) {
      options = _readOptions(reader, type);
      // Newer bodies append a second list with the values that can actually be set. Anything
      // this small cannot be the next property code, which starts at 0x5000.
      if (reader.remaining >= 2 && reader.peekU16() < 0x200) options = _readOptions(reader, type);
    }

    final isControl = getSet & 0x80 != 0;
    return SonyProperty(
      code: code,
      type: type,
      value: value,
      isControl: isControl,
      writable: isControl || _isWritable(protocol, code, getSet, enabled),
      options: options,
      min: min,
      max: max,
      step: step,
    );
  }

  static List<Object> _readOptions(ByteReader reader, int type) {
    final count = reader.u16();
    return [for (var i = 0; i < count; i++) DataType.read(reader, type)];
  }

  static bool _isWritable(SonyProtocol protocol, int code, int getSet, int enabled) {
    if (protocol == SonyProtocol.v3) return enabled == 1 && getSet != 0;
    // Version 2 bodies report focus mode and metering as display-only, and flash as disabled,
    // yet accept new values for all three.
    const settableWhenDisplayOnly = {0x500A, 0x500B};
    return enabled == 1 ||
        code == 0x500C ||
        (enabled == 2 && settableWhenDisplayOnly.contains(code));
  }
}
