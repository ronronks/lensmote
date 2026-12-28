import 'dart:math' as math;

import '../ptp/codes.dart';
import '../sony/live_view_frame.dart';

/// What holds the frame rate down.
enum Bottleneck {
  none('Almost every picture the camera makes arrives here.'),
  dark(
    'The camera has slowed down, usually because it is dark. More light, a movie mode, or S or M with a fast shutter speeds it up.',
  ),
  camera('The camera is the limit: it has no newer picture ready.'),
  link('The connection is the limit: each picture takes long to arrive.'),
  settings('Reading the settings holds up the video.'),
  device('This device is the limit.');

  const Bottleneck(this.explanation);

  final String explanation;
}

/// Watches the last seconds of live view and tells where the time goes.
class LiveStats {
  /// Long enough to find the camera's rhythm, short enough to follow a change of mode, which starts
  /// a new beat.
  static const _span = 5000;

  final _polls = <({int at, LivePoll poll, bool isNew})>[];
  final _decodes = <({int at, int micros})>[];
  int _dropped = 0;
  int _undecodable = 0;
  int _startedAt = 0;

  void reset(int now) {
    _polls.clear();
    _decodes.clear();
    _dropped = _undecodable = 0;
    _startedAt = now;
  }

  /// Times are in milliseconds on one clock.
  void add(int now, LivePoll poll, {required bool isNew}) {
    _polls.add((at: now, poll: poll, isNew: isNew));
    final oldest = now - _span;
    if (_startedAt < oldest) _startedAt = oldest;
    _polls.removeWhere((entry) => entry.at < oldest);
    _decodes.removeWhere((entry) => entry.at < oldest);
  }

  void decoded(int now, int micros) => _decodes.add((at: now, micros: micros));
  void dropped() => _dropped++;
  void undecodable() => _undecodable++;

  /// How many pictures a second the camera makes, learned from when they arrive. It depends on the
  /// PAL or NTSC choice, the mode and the light, so nothing here is taken for granted.
  ///
  /// Arrivals jitter and some pictures are missed, but the rest stay on the camera's own beat. A
  /// beat also fits every multiple of it, so the slowest one that fits about as well is right.
  static double? rhythm(List<int> arrivals) {
    if (arrivals.length < 16) return null;
    final seconds = (arrivals.last - arrivals.first) / 1000;
    final slowest = (arrivals.length - 1) / seconds * 0.97;
    final fits = {
      for (final rate in _rates)
        if (rate >= slowest) rate: _fit(arrivals, rate),
    };
    final best = fits.values.fold(0.0, math.max);
    if (best < 0.3) return null;
    return fits.entries.firstWhere((entry) => entry.value > best * 0.8).key;
  }

  static const _rates = [5.0, 6.25, 7.5, 10.0, 12.0, 12.5, 15.0, 24.0, 25.0, 30.0, 50.0, 60.0];

  /// From 0, no relation, to 1, every arrival exactly on the beat.
  static double _fit(List<int> arrivals, double rate) {
    var x = 0.0, y = 0.0;
    for (final at in arrivals) {
      final angle = 2 * math.pi * at * rate / 1000;
      x += math.cos(angle);
      y += math.sin(angle);
    }
    return math.sqrt(x * x + y * y) / arrivals.length;
  }

  LiveSummary summary(int now) {
    final fresh = [
      for (final entry in _polls)
        if (entry.isNew) entry,
    ];
    final count = math.max(1, fresh.length);
    var queued = 0, wait = 0, transfer = 0, tail = 0, overhead = 0, wasted = 0;
    var repeats = 0, notReady = 0, bytes = 0;
    final pauses = <int>[];
    for (final (at: _, :poll, :isNew) in _polls) {
      queued += poll.queued;
      if (!isNew) {
        // A whole request that brought nothing to show.
        wasted += poll.total;
        poll.code == Rc.ok ? repeats++ : notReady++;
        continue;
      }
      final timing = poll.timing;
      if (timing == null) {
        wait += poll.total;
      } else {
        wait += timing.wait;
        transfer += timing.transfer;
        tail += timing.tail;
        overhead += math.max(0, poll.total - timing.total);
        pauses.add(timing.longestPause);
      }
      bytes += poll.picture?.length ?? 0;
    }
    final gaps = [for (var i = 1; i < fresh.length; i++) fresh[i].at - fresh[i - 1].at];
    final seconds = math.max(1, now - _startedAt) / 1000;
    return LiveSummary(
      fps: fresh.length / seconds,
      rhythm: rhythm([for (final entry in fresh) entry.at]),
      polls: _polls.length / seconds,
      repeats: repeats / seconds,
      notReady: notReady / seconds,
      settings: queued / count / 1000,
      camera: wait / count / 1000,
      wasted: wasted / count / 1000,
      transfer: transfer / count / 1000,
      tail: tail / count / 1000,
      overhead: overhead / count / 1000,
      longestPause: _percentile(pauses, 0.5) / 1000,
      decode: _percentile([for (final entry in _decodes) entry.micros], 0.5) / 1000,
      gapMedian: _percentile(gaps, 0.5),
      gapWorst: _percentile(gaps, 0.95),
      kilobytes: bytes ~/ count ~/ 1024,
      dropped: _dropped,
      undecodable: _undecodable,
    );
  }

  static int _percentile(List<int> values, double share) {
    if (values.isEmpty) return 0;
    values.sort();
    return values[((values.length - 1) * share).round()];
  }
}

/// Averages in milliseconds per picture shown, unless noted. Rates are per second.
class LiveSummary {
  const LiveSummary({
    required this.fps,
    required this.rhythm,
    required this.polls,
    required this.repeats,
    required this.notReady,
    required this.settings,
    required this.camera,
    required this.wasted,
    required this.transfer,
    required this.tail,
    required this.overhead,
    required this.longestPause,
    required this.decode,
    required this.gapMedian,
    required this.gapWorst,
    required this.kilobytes,
    required this.dropped,
    required this.undecodable,
  });

  final double fps;

  /// Pictures a second the camera makes, or null while that is unclear.
  final double? rhythm;

  /// Requests, and how many of them brought an old picture or none.
  final double polls;
  final double repeats;
  final double notReady;

  /// Waiting for other operations: settings, commands, photos.
  final double settings;

  /// From the request to the first byte of a new picture.
  final double camera;

  /// Requests that brought nothing new.
  final double wasted;
  final double transfer;

  /// From the last byte of the picture to the camera's "done".
  final double tail;

  /// Time inside this app and the system around it.
  final double overhead;

  /// Median of the longest silence while a picture arrives. Around 40 ms points to TCP.
  final double longestPause;
  final double decode;
  final int gapMedian;
  final int gapWorst;
  final int kilobytes;
  final int dropped;
  final int undecodable;

  Bottleneck get bottleneck {
    final made = rhythm;
    if (made != null && fps >= made * 0.85) return made < 20 ? Bottleneck.dark : Bottleneck.none;
    // Decoding runs beside the transfers, so it only counts when it alone fills the time.
    if (fps > 0 && decode > 900 / fps) return Bottleneck.device;
    final shares = {
      // With a known rhythm above what arrives, the camera is not what holds pictures back.
      if (made == null) Bottleneck.camera: camera + wasted,
      Bottleneck.link: transfer + tail,
      Bottleneck.settings: settings,
      Bottleneck.device: overhead,
    };
    return shares.entries.reduce((a, b) => b.value > a.value ? b : a).key;
  }

  @override
  String toString() {
    String n(double value) => value.toStringAsFixed(1);
    return '${n(fps)} new pictures/s, camera makes ${rhythm ?? 'unknown'}, from ${n(polls)} requests/s '
        '(${n(repeats)} repeated, ${n(notReady)} not ready)\n'
        'ms per picture: settings ${n(settings)}, camera ${n(camera)}, wasted ${n(wasted)}, '
        'transfer ${n(transfer)}, tail ${n(tail)}, app ${n(overhead)}\n'
        'gap median $gapMedian, p95 $gapWorst; longest pause ${n(longestPause)}; '
        'decode ${n(decode)}; $kilobytes KB; dropped $dropped, undecodable $undecodable';
  }
}
