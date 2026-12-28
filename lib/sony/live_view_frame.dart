import 'dart:typed_data';

import '../ptp/transport.dart';

/// One request for a live view picture, and where its time went.
class LivePoll {
  const LivePoll(this.code, this.picture, {this.queued = 0, this.total = 0, this.timing});

  final int code;

  /// The encoded picture, or null when the camera had none ready.
  final Uint8List? picture;

  /// Microseconds spent waiting for other operations to finish.
  final int queued;

  /// Microseconds from the request to the answer, as this app sees it.
  final int total;
  final PtpTiming? timing;
}

/// Finds the picture inside a live view object.
///
/// Layout: picture offset (u32), picture size (u32), focus metadata, then the JPEG. The JPEG
/// marker alone is not a safe guide because the metadata can contain the same two bytes.
Uint8List? extractLiveViewImage(Uint8List object) {
  if (object.length < 8) return null;
  final header = ByteData.sublistView(object);
  final offset = header.getUint32(0, Endian.little);
  final size = header.getUint32(4, Endian.little);
  if (offset >= 8 && size > 0 && offset + size <= object.length) {
    return Uint8List.sublistView(object, offset, offset + size);
  }
  if (offset + 1 < object.length && _isJpeg(object, offset)) {
    return Uint8List.sublistView(object, offset);
  }
  for (var i = 0; i + 1 < object.length; i++) {
    if (_isJpeg(object, i)) return Uint8List.sublistView(object, i);
  }
  return null;
}

bool _isJpeg(Uint8List bytes, int at) => bytes[at] == 0xFF && bytes[at + 1] == 0xD8;
