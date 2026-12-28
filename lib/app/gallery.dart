import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';

import '../sony/sony_camera.dart';
import 'platform.dart';

/// A photo that reached this device.
class Photo {
  const Photo({
    required this.id,
    required this.name,
    required this.time,
    required this.size,
    this.bytes,
  });

  final String id;
  final String name;
  final DateTime time;
  final int size;

  /// Set for demo photos, which only live in memory.
  final Uint8List? bytes;

  bool get isDemo => bytes != null;
  bool get isRaw => name.toLowerCase().endsWith('.arw');
}

/// The photos Lensmote received, newest first. The files live in the system's own gallery folder,
/// so photos deleted elsewhere disappear here too.
class Gallery extends ChangeNotifier {
  List<Photo> _saved = const [];
  final _demo = <Photo>[];

  List<Photo> get photos => [..._demo, ..._saved];
  Photo? get latest => _demo.firstOrNull ?? _saved.firstOrNull;

  Future<void> refresh() async {
    try {
      final entries = await Platform.listMedia();
      _saved = [
        for (final entry in entries)
          Photo(
            id: entry['id']! as String,
            name: entry['name']! as String,
            time: DateTime.fromMillisecondsSinceEpoch(entry['time']! as int),
            size: entry['size']! as int,
          ),
      ];
      notifyListeners();
    } on PlatformException {
      // Keep what was there: a gallery that fails to list is not an empty one.
    }
  }

  /// Throws [PlatformException] when the system refuses the file.
  Future<void> save(CapturedImage image) async {
    try {
      await Platform.saveMedia(image.name, image.mimeType, image.bytes);
    } finally {
      await refresh();
    }
  }

  void addDemo(CapturedImage image) {
    final now = DateTime.now();
    _demo.insert(
      0,
      Photo(
        id: 'demo-${now.microsecondsSinceEpoch}',
        name: image.name,
        time: now,
        size: image.bytes.length,
        bytes: image.bytes,
      ),
    );
    notifyListeners();
  }

  Future<void> delete(Photo photo) async {
    if (photo.isDemo) {
      _demo.remove(photo);
      notifyListeners();
      return;
    }
    await Platform.deleteMedia(photo.id);
    await refresh();
  }
}

/// Draws a [Photo] at a given size. The system decodes it, which also covers RAW and HEIF.
@immutable
class PhotoImage extends ImageProvider<PhotoImage> {
  const PhotoImage(this.photo, {required this.edge});

  final Photo photo;

  /// Longest side, in pixels.
  final int edge;

  @override
  Future<PhotoImage> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(PhotoImage key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: _load(decode), scale: 1);

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    final bytes = photo.bytes ?? await Platform.loadMedia(photo.id, edge);
    if (bytes == null) throw StateError('No picture for ${photo.name}');
    return decode(await ui.ImmutableBuffer.fromUint8List(bytes));
  }

  @override
  bool operator ==(Object other) =>
      other is PhotoImage && other.photo.id == photo.id && other.edge == edge;

  @override
  int get hashCode => Object.hash(photo.id, edge);
}
