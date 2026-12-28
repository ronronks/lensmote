import '../sony/prop.dart';
import '../sony/sony_camera.dart';
import 'live_stats.dart';
import 'live_view.dart';

enum Trial {
  before('As it was'),
  light('Light picture'),
  high('High quality picture'),
  quiet('Without reading settings');

  const Trial(this.label);

  final String label;
}

/// Tries what can make live view smoother, one change at a time, and keeps what helps.
class SpeedTest {
  SpeedTest(
    this._camera,
    this._live, {
    this.settle = const Duration(milliseconds: 1500),
    this.measure = const Duration(seconds: 4),
  });

  final SonyCamera _camera;
  final LiveView _live;
  final Duration settle;
  final Duration measure;

  /// What was measured, for the report.
  final results = <(Trial, LiveSummary)>[];

  /// The live view quality that won, or null when the camera offers no choice.
  int? bestQuality;

  Future<void> run() async {
    final before = await _try(Trial.before);
    final quality = _camera[Prop.liveViewQuality]?.intValue;
    final other = quality == 1 ? 2 : 1;
    if (quality != null && await _camera.setLiveQuality(other)) {
      final after = await _try(other == 1 ? Trial.light : Trial.high);
      // A camera slowed by the dark says nothing about the link, so nothing changes then.
      final isSlowed = (before.rhythm ?? 25) < 20 || (after.rhythm ?? 25) < 20;
      // The better looking picture wins unless the light one is clearly smoother.
      final (light, full) = other == 1 ? (after, before) : (before, after);
      bestQuality = isSlowed ? quality : (light.fps > full.fps * 1.15 ? 1 : 2);
      if (bestQuality != other) await _camera.setLiveQuality(bestQuality!);
    }
    _camera.isQuiet = true;
    try {
      await _try(Trial.quiet);
    } finally {
      _camera.isQuiet = false;
    }
  }

  Future<LiveSummary> _try(Trial trial) async {
    await Future<void>.delayed(settle);
    _live.restartStats();
    await Future<void>.delayed(measure);
    final summary = _live.summary;
    results.add((trial, summary));
    return summary;
  }

  @override
  String toString() =>
      [for (final (trial, summary) in results) '[${trial.label}]\n$summary'].join('\n');
}
