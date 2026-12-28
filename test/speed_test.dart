import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lensmote/app/live_stats.dart';
import 'package:lensmote/app/live_view.dart';
import 'package:lensmote/app/speed_test.dart';
import 'package:lensmote/ptp/codes.dart';
import 'package:lensmote/ptp/transport.dart';
import 'package:lensmote/sony/live_view_frame.dart';
import 'package:lensmote/sony/prop.dart';
import 'package:lensmote/transport/wifi_transport.dart';

import 'support/fakes.dart';

LivePoll _poll({
  int code = Rc.ok,
  int queued = 0,
  int wait = 0,
  int transfer = 0,
  int tail = 0,
  int overhead = 0,
}) => LivePoll(
  code,
  Uint8List(2048),
  queued: queued * 1000,
  total: (wait + transfer + tail + overhead) * 1000,
  timing: PtpTiming(wait: wait * 1000, transfer: transfer * 1000, tail: tail * 1000),
);

void main() {
  group('names what holds the frame rate down', () {
    /// One second at 15 pictures: [every] poll has the same shape.
    LiveSummary second(LivePoll poll, {bool alternates = false}) {
      final stats = LiveStats()..reset(0);
      final step = alternates ? 33 : 66;
      for (var i = 1; i * step <= 1000; i++) {
        stats.add(i * step, poll, isNew: !alternates || i.isEven);
      }
      return stats.summary(1000);
    }

    test('the camera, when every other answer is the same picture', () {
      final summary = second(_poll(wait: 8, transfer: 20), alternates: true);
      expect(summary.fps, 15);
      expect(summary.polls, 30);
      expect(summary.repeats, 15);
      expect(summary.bottleneck, Bottleneck.camera);
    });

    test('the link, when the bytes take the time', () {
      final summary = second(_poll(wait: 6, transfer: 50, tail: 4));
      expect(summary.fps, summary.polls);
      expect(summary.transfer, closeTo(50, 0.01));
      expect(summary.bottleneck, Bottleneck.link);
    });

    test('the settings, when pictures wait for them', () {
      expect(second(_poll(queued: 40, wait: 10, transfer: 10)).bottleneck, Bottleneck.settings);
    });

    test('this device, when decoding alone fills the time', () {
      final stats = LiveStats()..reset(0);
      for (var i = 1; i <= 15; i++) {
        stats
          ..add(i * 66, _poll(wait: 5, transfer: 5), isNew: true)
          ..decoded(i * 66, 64000);
      }
      expect(stats.summary(1000).bottleneck, Bottleneck.device);
    });

    test('only the last five seconds count', () {
      final stats = LiveStats()..reset(0);
      for (var at = 100; at <= 60000; at += 100) {
        stats.add(at, _poll(wait: 1), isNew: true);
      }
      expect(stats.summary(60000).fps, closeTo(10, 0.2));
    });
  });

  group('learns how many pictures the camera makes', () {
    List<int> beat(double rate, {double lost = 0.15, int jitter = 6, int seconds = 10}) {
      final random = math.Random(7);
      return [
        for (var i = 0; i < rate * seconds; i++)
          if (random.nextDouble() >= lost) (i * 1000 / rate).round() + random.nextInt(jitter + 1),
      ];
    }

    // Recorded on a ZV-E10 set to PAL, over Wi-Fi.
    for (final name in ['auto', 'p', 'movie']) {
      test('from a recording in $name', () {
        final lines = File('test/data/zv_e10_$name.txt').readAsLinesSync();
        final arrivals = [for (final line in lines) int.parse(line)];
        final recent = arrivals.where((at) => at > arrivals.last - 5000).toList();
        expect(LiveStats.rhythm(recent), 25);
      });
    }

    for (final rate in [12.5, 15.0, 24.0, 25.0, 30.0, 50.0, 60.0]) {
      test('at $rate a second', () => expect(LiveStats.rhythm(beat(rate)), rate));
    }

    test('NTSC runs at 29.97', () => expect(LiveStats.rhythm(beat(29.97)), 30));

    test('again after a change of mode, which shifts the beat', () {
      final stats = LiveStats()..reset(0);
      for (final now in beat(12.5)) {
        stats.add(now, _poll(wait: 20), isNew: true);
      }
      for (final now in beat(25)) {
        stats.add(10020 + now, _poll(wait: 20), isNew: true);
      }
      expect(stats.summary(20020).rhythm, 25);
    });

    test('and admits when it cannot tell', () {
      final random = math.Random(3);
      final arrivals = List.generate(200, (_) => random.nextInt(10000))..sort();
      expect(LiveStats.rhythm(arrivals), isNull);
      expect(LiveStats.rhythm([0, 40, 80]), isNull);
    });

    test('a full stream has no limit to blame, a slowed camera does', () {
      Bottleneck at(double rate) {
        final stats = LiveStats()..reset(0);
        for (final now in beat(rate, lost: 0.05)) {
          stats.add(now, _poll(wait: 20, transfer: 10), isNew: true);
        }
        return stats.summary(10000).bottleneck;
      }

      expect(at(25), Bottleneck.none);
      expect(at(12.5), Bottleneck.dark);
    });
  });

  test('the network link tells waiting, transfer and closing apart', () async {
    final server = await PtpIpServer.start(simulatedCamera());
    addTearDown(server.stop);
    final link = await WifiTransport.connect(
      '127.0.0.1',
      port: server.port,
      clientId: Uint8List(16),
    );
    addTearDown(link.close);
    server.pause = const Duration(milliseconds: 15);
    final clock = Stopwatch()..start();
    final timing = (await link.transact(Op.getDeviceInfo)).timing!;
    expect(timing.total, lessThanOrEqualTo(clock.elapsedMicroseconds));
    expect(timing.transfer, greaterThan(15000));
    expect(timing.longestPause, greaterThan(14000));
  });

  testWidgets('the speed test keeps the high quality picture when light is no faster', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final body = simulatedCamera();
      final camera = sessionWith(body);
      await camera.connect();
      final live = LiveView(camera.readLiveView)..start();
      final test = SpeedTest(
        camera,
        live,
        settle: const Duration(milliseconds: 20),
        measure: const Duration(milliseconds: 80),
      );
      await test.run();
      expect(test.results.map((entry) => entry.$1), [Trial.before, Trial.light, Trial.quiet]);
      expect(test.bestQuality, 2);
      expect(body.value(Prop.liveViewQuality), 2);
      expect(camera.isQuiet, isFalse);
      live.dispose();
      await camera.close();
    });
  });

  test('a quality chosen for the session is put back at the end', () async {
    final body = simulatedCamera();
    final camera = sessionWith(body);
    await camera.connect();
    expect(await camera.setLiveQuality(1), isTrue);
    expect(body.value(Prop.liveViewQuality), 1);
    expect(await camera.setLiveQuality(9), isFalse);
    await camera.close();
    expect(body.value(Prop.liveViewQuality), 2);
  });

  test('the interface is told only when a setting changed', () async {
    final camera = sessionWith(simulatedCamera());
    await camera.connect();
    addTearDown(camera.close);
    var changes = 0;
    camera.addListener(() => changes++);
    await camera.refresh();
    await camera.refresh();
    expect(changes, 0);
    await camera.set(Prop.liveViewQuality, 1);
    expect(changes, 1);
  });
}
