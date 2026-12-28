import 'dart:typed_data';

/// Little-endian cursor over a PTP dataset. Throws [RangeError] when it runs out of bytes.
class ByteReader {
  ByteReader(Uint8List bytes) : _bytes = bytes, _view = ByteData.sublistView(bytes);

  final Uint8List _bytes;
  final ByteData _view;
  int offset = 0;

  int get length => _bytes.length;
  int get remaining => length - offset;

  int _advance(int count) {
    final at = offset;
    offset += count;
    return at;
  }

  int u8() => _view.getUint8(_advance(1));
  int i8() => _view.getInt8(_advance(1));
  int u16() => _view.getUint16(_advance(2), Endian.little);
  int i16() => _view.getInt16(_advance(2), Endian.little);
  int u32() => _view.getUint32(_advance(4), Endian.little);
  int i32() => _view.getInt32(_advance(4), Endian.little);

  /// Composed from two halves because dart2js has no 64-bit ByteData accessors.
  int u64() => u32() + u32() * 0x100000000;

  int peekU16() => _view.getUint16(offset, Endian.little);

  Uint8List bytes(int count) {
    final at = _advance(count);
    if (offset > length) throw RangeError.range(offset, 0, length);
    return Uint8List.sublistView(_bytes, at, offset);
  }

  /// PTP string: one byte with the number of UTF-16 units, terminator included.
  String string() {
    final units = u8();
    final codes = [for (var i = 0; i < units; i++) u16()];
    if (codes.isNotEmpty && codes.last == 0) codes.removeLast();
    return String.fromCharCodes(codes);
  }

  List<int> u16Array() {
    final count = u32();
    if (count * 2 > remaining) throw RangeError.range(count, 0, remaining ~/ 2);
    return [for (var i = 0; i < count; i++) u16()];
  }

  /// Everything left, as the list of 32-bit parameters that ends a response or an event.
  List<int> remainingU32() => [for (var i = remaining ~/ 4; i > 0; i--) u32()];
}

/// Little-endian builder for PTP datasets.
class ByteWriter {
  final BytesBuilder _out = BytesBuilder();

  void u8(int value) => _out.addByte(value & 0xFF);

  void u16(int value) {
    u8(value);
    u8(value >> 8);
  }

  void u32(int value) {
    u16(value & 0xFFFF);
    u16((value >> 16) & 0xFFFF);
  }

  void u64(int value) {
    u32(value % 0x100000000);
    u32(value ~/ 0x100000000);
  }

  void bytes(List<int> value) => _out.add(value);

  void string(String value) {
    if (value.isEmpty) return u8(0);
    u8(value.length + 1);
    value.codeUnits.forEach(u16);
    u16(0);
  }

  void u16Array(List<int> values) {
    u32(values.length);
    values.forEach(u16);
  }

  Uint8List take() => _out.takeBytes();
}
