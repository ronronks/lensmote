import '../sony/catalog.dart';
import '../sony/sony_camera.dart';
import 'live_view.dart';
import 'speed_test.dart';

/// Everything the camera says about itself, as text to paste into a bug report.
///
/// Text values are left out because they can hold serial numbers or names.
String cameraReport(SonyCamera camera, LiveView? live, {SpeedTest? speed}) {
  final lines = [
    'Lensmote camera report',
    '${camera.model}, firmware ${camera.firmware}, ${camera.linkLabel}, ${camera.protocol.name}',
    if (live != null)
      'Live view: ${live.fps.toStringAsFixed(1)} fps, ${live.delay} ms\n${live.summary}',
    if (speed != null) 'Speed test\n$speed',
    '',
  ];
  for (final property in camera.all) {
    final value = property.value;
    final info = infoFor(property.code);
    lines.add(
      [
        '0x${property.code.toRadixString(16).toUpperCase()}',
        if (isCatalogued(property.code)) info.label,
        value is int ? '$value' : '(not a number)',
        property.isControl ? 'control' : (property.writable ? 'writable' : 'read only'),
        if (property.options.isNotEmpty) 'options ${property.options.whereType<int>().join(' ')}',
        if (property.hasRange) 'range ${property.min}..${property.max} step ${property.step}',
      ].join(' | '),
    );
  }
  return lines.join('\n');
}
