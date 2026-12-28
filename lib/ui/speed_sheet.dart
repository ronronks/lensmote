import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/controller.dart';
import '../app/live_stats.dart';
import '../app/report.dart';
import '../sony/sony_camera.dart';
import 'controls.dart';
import 'strings.dart';
import 'theme.dart';

/// Why live view is as smooth as it is, and a test that tries to improve it.
class SpeedSheet extends StatefulWidget {
  const SpeedSheet(this.controller, {super.key});

  final AppController controller;

  static Future<void> show(BuildContext context, AppController controller) =>
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Tone.panel,
        constraints: const BoxConstraints(maxWidth: 620),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        builder: (_) => SpeedSheet(controller),
      );

  @override
  State<SpeedSheet> createState() => _SpeedSheetState();
}

class _SpeedSheetState extends State<SpeedSheet> {
  late final Timer _update = Timer.periodic(
    const Duration(milliseconds: 500),
    (_) => setState(() {}),
  );
  bool _isTesting = false;
  bool _copied = false;

  AppController get _app => widget.controller;

  @override
  void initState() {
    super.initState();
    _update;
  }

  @override
  void dispose() {
    _update.cancel();
    super.dispose();
  }

  Future<void> _test() async {
    setState(() {
      _isTesting = true;
      _copied = false;
    });
    await _app.runSpeedTest();
    if (mounted) setState(() => _isTesting = false);
  }

  Future<void> _copy(SonyCamera camera) async {
    await Clipboard.setData(
      ClipboardData(text: cameraReport(camera, _app.live, speed: _app.speedTest)),
    );
    if (mounted) setState(() => _copied = true);
  }

  @override
  Widget build(BuildContext context) {
    final camera = _app.camera;
    final live = _app.live;
    if (camera == null || live == null) return const SizedBox.shrink();
    final summary = live.summary;
    final test = _app.speedTest;
    final made = summary.rhythm;
    return SafeArea(
      // The sheet sits in the middle, away from a camera notch at the side.
      left: false,
      right: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 22, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              made == null
                  ? '${summary.fps.round()} fps, ${camera.linkLabel}'
                  : '${math.min(summary.fps, made).round()} / ${made.round()} fps, ${camera.linkLabel}',
              style: Type.display,
            ),
            const SizedBox(height: 6),
            Text(tr(summary.bottleneck.explanation), style: Type.body),
            const SizedBox(height: 18),
            _TimeBar(summary),
            const SizedBox(height: 20),
            if (_isTesting)
              Text(tr('Testing, about 20 seconds. Keep the camera still.'), style: Type.body)
            else if (test != null) ...[
              for (final (name, result) in test.results)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    children: [
                      Expanded(child: Text(tr(name.label), style: Type.body)),
                      Text('${result.fps.toStringAsFixed(1)} fps', style: Type.reading),
                    ],
                  ),
                ),
              Text(tr('Lensmote keeps the faster choice.'), style: Type.label),
            ],
            const SizedBox(height: 16),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                Choice(
                  tr('Speed test'),
                  selected: !_isTesting,
                  onTap: _isTesting ? null : () => unawaited(_test()),
                ),
                Choice(
                  tr(_copied ? 'Copied' : 'Copy camera report'),
                  onTap: _isTesting ? null : () => unawaited(_copy(camera)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// How the time of one picture divides up.
class _TimeBar extends StatelessWidget {
  const _TimeBar(this.summary);

  final LiveSummary summary;

  @override
  Widget build(BuildContext context) {
    final parts = [
      ('Camera', summary.camera + summary.wasted, Tone.accent),
      ('Connection', summary.transfer + summary.tail, const Color(0xFF8FA9B8)),
      ('Settings', summary.settings, Tone.record),
      ('This device', summary.overhead, Tone.muted),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: SizedBox(
            height: 14,
            child: Row(
              children: [
                for (final (_, time, color) in parts)
                  if (time > 0)
                    Expanded(
                      flex: (time * 100).ceil(),
                      child: ColoredBox(color: color, child: const SizedBox.expand()),
                    ),
              ],
            ),
          ),
        ),
        Wrap(
          spacing: 18,
          runSpacing: 6,
          children: [
            for (final (name, time, color) in parts)
              Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 6,
                children: [
                  Icon(Icons.circle, size: 10, color: color),
                  Text('${tr(name)} ${time.round()} ms', style: Type.label),
                ],
              ),
          ],
        ),
      ],
    );
  }
}
