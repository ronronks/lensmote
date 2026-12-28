import 'dart:convert';

import 'package:flutter/services.dart';

/// Small services each platform implements natively. In a browser there is no native side, so
/// every call quietly does nothing there.
abstract final class Platform {
  static const _channel = MethodChannel('lensmote/system');

  static Future<Map<String, Object?>> readPreferences() async {
    final text = await _call<String>('readPreferences');
    if (text == null) return {};
    try {
      return jsonDecode(text) as Map<String, Object?>;
    } on FormatException {
      return {};
    }
  }

  static Future<void> writePreferences(Map<String, Object?> values) =>
      _call<void>('writePreferences', jsonEncode(values));

  static Future<void> keepAwake(bool on) => _call<void>('keepAwake', on);

  /// Throws [PlatformException] when the gallery refuses the file.
  static Future<void> saveMedia(String name, String mime, Uint8List data) =>
      _call<void>('saveMedia', {'name': name, 'mime': mime, 'data': data});

  /// Photos saved with [saveMedia], newest first.
  static Future<List<Map<Object?, Object?>>> listMedia() async =>
      (await _call<List<Object?>>('listMedia') ?? const []).cast();

  /// A saved photo as a JPEG that fits in [edge] pixels.
  static Future<Uint8List?> loadMedia(String id, int edge) =>
      _call<Uint8List>('loadMedia', {'id': id, 'edge': edge});

  static Future<void> deleteMedia(String id) => _call<void>('deleteMedia', id);

  /// Opens the system's share sheet. On a Mac it shows the file in Finder.
  static Future<void> shareMedia(String id) => _call<void>('shareMedia', id);

  /// Sends the app's traffic through Wi-Fi and returns the access point's address, if known.
  static Future<String?> useWifi() => _call<String>('useWifi');

  static Future<void> releaseWifi() => _call<void>('releaseWifi');

  static Future<T?> _call<T>(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      return null;
    }
  }
}
