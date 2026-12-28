import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'platform.dart';

enum Grid { off, thirds, center }

enum FrameGuide {
  off('Off', null),
  wide('16:9', 16 / 9),
  vertical('9:16', 9 / 16),
  square('1:1', 1),
  portrait('4:5', 4 / 5),
  cinema('2.39', 2.39);

  const FrameGuide(this.label, this.aspect);

  final String label;
  final double? aspect;
}

/// What the monitor draws over the picture, plus the few things worth remembering between runs.
class Preferences extends ChangeNotifier {
  Preferences([Map<String, Object?>? stored]) : _values = {...?stored};

  static Future<Preferences> load() async => Preferences(await Platform.readPreferences());

  final Map<String, Object?> _values;

  bool get peaking => _flag('peaking');
  set peaking(bool on) => _set('peaking', on);

  /// Brightness from which zebra stripes appear, in percent. Zero turns them off.
  int get zebra => _values['zebra'] as int? ?? 0;
  set zebra(int level) => _set('zebra', level);

  bool get falseColor => _flag('falseColor');
  set falseColor(bool on) => _set('falseColor', on);

  /// Shows S-Log3 footage with normal contrast.
  bool get logAssist => _flag('logAssist');
  set logAssist(bool on) => _set('logAssist', on);

  bool get mirror => _flag('mirror');
  set mirror(bool on) => _set('mirror', on);

  bool get histogram => _flag('histogram');
  set histogram(bool on) => _set('histogram', on);

  Grid get grid => Grid.values[(_values['grid'] as int? ?? 0) % Grid.values.length];
  set grid(Grid grid) => _set('grid', grid.index);

  FrameGuide get guide =>
      FrameGuide.values[(_values['guide'] as int? ?? 0) % FrameGuide.values.length];
  set guide(FrameGuide guide) => _set('guide', guide.index);

  /// Lighter pictures and small photo copies over Wi-Fi.
  bool get quickWifi => _values['quickWifi'] != false;
  set quickWifi(bool on) => _set('quickWifi', on);

  /// Lighter live view over USB, when the speed test found it smoother.
  bool get lightUsb => _values['lightUsb'] == true;
  set lightUsb(bool on) => _set('lightUsb', on);

  /// Settings the camera with this [model] still has to get back: before and written, by code.
  Map<int, (int, int)> borrowedFrom(String model) => {
    if (_values['borrowed'] case {
      'model': final String name,
      'values': final Map values,
    } when name == model)
      for (final MapEntry(:key, :value) in values.entries)
        if ((int.tryParse('$key'), value) case (
          final int code,
          [final int before, final int written],
        ))
          code: (before, written),
  };

  void rememberBorrowed(String model, Map<int, (int, int)> borrowed) => _set('borrowed', {
    'model': model,
    'values': {
      for (final MapEntry(:key, value: (before, written)) in borrowed.entries)
        '$key': [before, written],
    },
  });

  /// Language code chosen in the app. Null follows the device.
  String? get language => _values['language'] as String?;
  set language(String? code) => _set('language', code);

  /// The link chosen last on the home screen.
  String? get lastLink => _values['lastLink'] as String?;
  set lastLink(String? link) => _set('lastLink', link);

  /// Bluetooth address of the last camera, to reconnect without searching.
  String? get remoteAddress => _values['remoteAddress'] as String?;
  set remoteAddress(String? address) => _set('remoteAddress', address);

  /// Random identity this device shows to the camera over Wi-Fi. Pairing is tied to it.
  Uint8List get wifiIdentity {
    final stored = _values['wifiIdentity'];
    if (stored is List && stored.length == 16) return Uint8List.fromList(stored.cast<int>());
    final random = Random.secure();
    final identity = Uint8List.fromList([for (var i = 0; i < 16; i++) random.nextInt(256)]);
    _set('wifiIdentity', identity.toList());
    return identity;
  }

  Map<String, Object?> toJson() => {..._values};

  bool _flag(String key) => _values[key] == true;

  void _set(String key, Object? value) {
    if (_values[key] == value) return;
    _values[key] = value;
    unawaited(Platform.writePreferences(_values));
    notifyListeners();
  }
}
