import 'dart:typed_data';

import 'bytes.dart';

/// PTP data type codes and how to read and write a single value of each.
abstract final class DataType {
  static const int8 = 0x0001;
  static const uint8 = 0x0002;
  static const int16 = 0x0003;
  static const uint16 = 0x0004;
  static const int32 = 0x0005;
  static const uint32 = 0x0006;
  static const int64 = 0x0007;
  static const uint64 = 0x0008;
  static const int128 = 0x0009;
  static const uint128 = 0x000A;
  static const arrayFlag = 0x4000;
  static const string = 0xFFFF;

  /// Returns an [int], a [String], or raw bytes for the types nothing needs to interpret.
  static Object read(ByteReader reader, int type) {
    switch (type) {
      case int8:
        return reader.i8();
      case uint8:
        return reader.u8();
      case int16:
        return reader.i16();
      case uint16:
        return reader.u16();
      case int32:
        return reader.i32();
      case uint32:
        return reader.u32();
      case int64 || uint64:
        return reader.u64();
      case int128 || uint128:
        return reader.bytes(16);
      case string:
        return reader.string();
    }
    if (type & arrayFlag != 0) {
      final size = _size(type & ~arrayFlag);
      if (size != null) return reader.bytes(reader.u32() * size);
    }
    throw FormatException('Unknown PTP data type 0x${type.toRadixString(16)}');
  }

  static Uint8List encode(Object value, int type) {
    final writer = ByteWriter();
    write(writer, value, type);
    return writer.take();
  }

  static void write(ByteWriter writer, Object value, int type) {
    switch (type) {
      case int8 || uint8:
        writer.u8(value as int);
      case int16 || uint16:
        writer.u16(value as int);
      case int32 || uint32:
        writer.u32(value as int);
      case int64 || uint64:
        writer.u64(value as int);
      case string:
        writer.string(value as String);
      default:
        throw FormatException('Cannot write PTP data type 0x${type.toRadixString(16)}');
    }
  }

  static int? _size(int type) => switch (type) {
    int8 || uint8 => 1,
    int16 || uint16 => 2,
    int32 || uint32 => 4,
    int64 || uint64 => 8,
    int128 || uint128 => 16,
    _ => null,
  };
}
