import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../app/live_view.dart';
import '../app/preferences.dart';
import '../sony/sony_camera.dart';
import 'strings.dart';
import 'theme.dart';

/// Live view with its monitoring aids. New pictures repaint one layer and rebuild nothing.
class Viewfinder extends StatefulWidget {
  const Viewfinder({
    required this.live,
    required this.camera,
    required this.preferences,
    required this.onFocus,
    this.onZoom,
    this.onExposure,
    this.isTight = false,
    super.key,
  });

  final LiveView live;
  final SonyCamera camera;
  final Preferences preferences;
  final void Function(double x, double y) onFocus;

  /// Pinching: 1 while the fingers move apart, -1 while they close, 0 when they stop.
  final ValueChanged<int>? onZoom;

  /// Dragging up or down: one step brighter or darker.
  final ValueChanged<int>? onExposure;

  /// Takes only the height of the picture instead of all the height available.
  final bool isTight;

  @override
  State<Viewfinder> createState() => _ViewfinderState();
}

class _ViewfinderState extends State<Viewfinder> {
  ui.FragmentShader? _shader;

  /// Where the user last tapped, from 0 to 1 across the picture as shown.
  Offset? _target;
  Timer? _hideTarget;
  double _aspect = 3 / 2;

  @override
  void initState() {
    super.initState();
    unawaited(_loadShader());
    widget.live.frame.addListener(_checkAspect);
  }

  Future<void> _loadShader() async {
    final program = await ui.FragmentProgram.fromAsset('shaders/monitor.frag');
    if (mounted) setState(() => _shader = program.fragmentShader());
  }

  /// The picture changes shape when the camera switches between photo and movie.
  void _checkAspect() {
    final image = widget.live.frame.value;
    if (image == null) return;
    final aspect = image.width / image.height;
    if ((aspect - _aspect).abs() > 0.01) setState(() => _aspect = aspect);
  }

  void _onTap(TapUpDetails details, Size size) {
    final point = Offset(
      details.localPosition.dx / size.width,
      details.localPosition.dy / size.height,
    );
    setState(() => _target = point);
    _hideTarget?.cancel();
    _hideTarget = Timer(const Duration(seconds: 4), () => setState(() => _target = null));
    widget.onFocus(widget.preferences.mirror ? 1 - point.dx : point.dx, point.dy);
  }

  /// Movement still to be turned into an exposure step.
  double _dragged = 0;
  double _pinchStart = 1;
  int _zoom = 0;

  void _onScaleUpdate(ScaleUpdateDetails details) {
    if (details.pointerCount < 2) {
      _dragged -= details.focalPointDelta.dy;
      const step = 28;
      if (_dragged.abs() < step) return;
      widget.onExposure?.call(_dragged > 0 ? 1 : -1);
      _dragged = 0;
      return;
    }
    // A zoom motor has a direction, not a position: compare with where the fingers last turned.
    final change = details.scale / _pinchStart;
    if (change > 1.06 || change < 0.94) {
      _setZoom(change > 1 ? 1 : -1);
      _pinchStart = details.scale;
    }
  }

  void _setZoom(int direction) {
    if (direction == _zoom) return;
    _zoom = direction;
    widget.onZoom?.call(direction);
  }

  @override
  void dispose() {
    // Turning the phone replaces this view, and a zoom motor runs until it is told to stop.
    _setZoom(0);
    widget.live.frame.removeListener(_checkAspect);
    _hideTarget?.cancel();
    _shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Center(
    heightFactor: widget.isTight ? 1 : null,
    child: AspectRatio(
      aspectRatio: _aspect,
      child: LayoutBuilder(
        builder: (context, box) => Semantics(
          label: tr('Live view. Tap to focus.'),
          child: GestureDetector(
            onTapUp: (details) => _onTap(details, box.biggest),
            onScaleStart: (_) {
              _dragged = 0;
              _pinchStart = 1;
            },
            onScaleUpdate: _onScaleUpdate,
            onScaleEnd: (_) => _setZoom(0),
            child: Stack(
              fit: StackFit.expand,
              children: [
                const ColoredBox(color: Color(0xFF111111)),
                RepaintBoundary(
                  child: CustomPaint(
                    painter: _PicturePainter(widget.live.frame, widget.preferences, _shader),
                  ),
                ),
                RepaintBoundary(
                  child: ListenableBuilder(
                    listenable: Listenable.merge([widget.camera, widget.preferences]),
                    builder: (context, _) => CustomPaint(
                      painter: _GuidePainter(
                        grid: widget.preferences.grid,
                        aspect: widget.preferences.guide.aspect,
                        target: _target,
                        inFocus: widget.camera.inFocus,
                      ),
                    ),
                  ),
                ),
                ListenableBuilder(
                  listenable: widget.preferences,
                  builder: (context, _) => widget.preferences.histogram
                      ? Positioned(
                          left: 10,
                          bottom: 10,
                          child: IgnorePointer(child: Histogram(widget.live.frame)),
                        )
                      : const SizedBox.shrink(),
                ),
                ListenableBuilder(
                  listenable: widget.live,
                  builder: (context, _) => widget.live.isStalled || widget.live.frame.value == null
                      ? Center(
                          child: Text(
                            tr(
                              widget.live.isStalled
                                  ? 'No picture from the camera'
                                  : 'Waiting for the picture',
                            ),
                            style: Type.body.copyWith(
                              shadows: const [Shadow(blurRadius: 6), Shadow(blurRadius: 12)],
                            ),
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class _PicturePainter extends CustomPainter {
  _PicturePainter(this.frame, this.preferences, this.shader)
    : super(repaint: Listenable.merge([frame, preferences]));

  final ValueNotifier<ui.Image?> frame;
  final Preferences preferences;
  final ui.FragmentShader? shader;

  @override
  void paint(Canvas canvas, Size size) {
    final image = frame.value;
    if (image == null) return;
    final needsShader =
        preferences.peaking ||
        preferences.zebra > 0 ||
        preferences.falseColor ||
        preferences.logAssist ||
        preferences.mirror;
    final program = shader;
    if (!needsShader || program == null) {
      final source = Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble());
      final paint = Paint()..filterQuality = FilterQuality.medium;
      canvas.drawImageRect(image, source, Offset.zero & size, paint);
      return;
    }
    program
      ..setFloat(0, size.width)
      ..setFloat(1, size.height)
      ..setFloat(2, image.width.toDouble())
      ..setFloat(3, image.height.toDouble())
      ..setFloat(4, preferences.peaking ? 1 : 0)
      ..setFloat(5, preferences.zebra / 100)
      ..setFloat(6, preferences.falseColor ? 1 : 0)
      ..setFloat(7, preferences.logAssist ? 1 : 0)
      ..setFloat(8, preferences.mirror ? 1 : 0)
      ..setImageSampler(0, image, filterQuality: FilterQuality.low);
    canvas.drawRect(Offset.zero & size, Paint()..shader = program);
  }

  @override
  bool shouldRepaint(_PicturePainter old) => old.shader != shader || old.frame != frame;
}

class _GuidePainter extends CustomPainter {
  _GuidePainter({
    required this.grid,
    required this.aspect,
    required this.target,
    required this.inFocus,
  });

  final Grid grid;
  final double? aspect;
  final Offset? target;
  final bool? inFocus;

  @override
  void paint(Canvas canvas, Size size) {
    var frame = Offset.zero & size;
    if (aspect case final aspect?) {
      frame = aspect > size.aspectRatio
          ? Rect.fromCenter(center: frame.center, width: size.width, height: size.width / aspect)
          : Rect.fromCenter(center: frame.center, width: size.height * aspect, height: size.height);
      canvas
        ..drawPath(
          Path()
            ..fillType = PathFillType.evenOdd
            ..addRect(Offset.zero & size)
            ..addRect(frame),
          Paint()..color = const Color(0x99000000),
        )
        ..drawRect(frame, _stroke(const Color(0xCCFFFFFF), 1));
    }

    switch (grid) {
      case Grid.off:
        break;
      case Grid.thirds:
        for (final part in const [1 / 3, 2 / 3]) {
          final x = frame.left + frame.width * part;
          final y = frame.top + frame.height * part;
          _line(canvas, Offset(x, frame.top), Offset(x, frame.bottom));
          _line(canvas, Offset(frame.left, y), Offset(frame.right, y));
        }
      case Grid.center:
        final arm = size.shortestSide * 0.06;
        _line(canvas, frame.center - Offset(arm, 0), frame.center + Offset(arm, 0));
        _line(canvas, frame.center - Offset(0, arm), frame.center + Offset(0, arm));
    }

    final point = target;
    if (point == null && inFocus != true) return;
    final center = point == null
        ? (Offset.zero & size).center
        : Offset(point.dx * size.width, point.dy * size.height);
    _brackets(canvas, center, size.shortestSide * 0.08);
  }

  void _brackets(Canvas canvas, Offset center, double half) {
    final color = switch (inFocus) {
      true => Tone.sharp,
      false => Tone.accent,
      null => Tone.text,
    };
    final corner = half * 0.45;
    for (final (sx, sy) in const [(-1, -1), (1, -1), (1, 1), (-1, 1)]) {
      final tip = center + Offset(half * sx, half * sy);
      final path = Path()
        ..moveTo(tip.dx - corner * sx, tip.dy)
        ..lineTo(tip.dx, tip.dy)
        ..lineTo(tip.dx, tip.dy - corner * sy);
      canvas
        ..drawPath(path, _stroke(const Color(0x80000000), 4))
        ..drawPath(path, _stroke(color, 2));
    }
  }

  /// A dark edge keeps lines visible on bright pictures.
  void _line(Canvas canvas, Offset from, Offset to) => canvas
    ..drawLine(from, to, _stroke(const Color(0x59000000), 3))
    ..drawLine(from, to, _stroke(const Color(0xB3FFFFFF), 1));

  Paint _stroke(Color color, double width) => Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = width;

  @override
  bool shouldRepaint(_GuidePainter old) =>
      old.grid != grid || old.aspect != aspect || old.target != target || old.inFocus != inFocus;
}

/// Red, green and blue levels of the current picture, five times a second.
class Histogram extends StatefulWidget {
  const Histogram(this.frame, {super.key});

  final ValueNotifier<ui.Image?> frame;

  @override
  State<Histogram> createState() => _HistogramState();
}

class _HistogramState extends State<Histogram> {
  static const _bins = 64;

  late final Timer _timer;
  bool _isMeasuring = false;
  List<Float32List> _levels = const [];

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 200), (_) => unawaited(_measure()));
  }

  /// Shrinks the picture on the GPU first, so only a few thousand pixels are read back.
  Future<void> _measure() async {
    final image = widget.frame.value;
    if (image == null || _isMeasuring) return;
    _isMeasuring = true;
    try {
      const width = 96, height = 64;
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawImageRect(
        image,
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
        const Rect.fromLTWH(0, 0, width * 1.0, height * 1.0),
        Paint()..filterQuality = FilterQuality.low,
      );
      final picture = recorder.endRecording();
      final small = await picture.toImage(width, height);
      picture.dispose();
      final pixels = await small.toByteData();
      small.dispose();
      if (pixels == null || !mounted) return;
      setState(() => _levels = _count(pixels));
    } finally {
      _isMeasuring = false;
    }
  }

  static List<Float32List> _count(ByteData pixels) {
    final levels = [for (var i = 0; i < 3; i++) Float32List(_bins)];
    for (var offset = 0; offset < pixels.lengthInBytes; offset += 4) {
      for (var channel = 0; channel < 3; channel++) {
        levels[channel][pixels.getUint8(offset + channel) * _bins ~/ 256]++;
      }
    }
    // Ignore the end bins when scaling: clipping would flatten everything else.
    var highest = 1.0;
    for (final channel in levels) {
      for (var i = 1; i < _bins - 1; i++) {
        highest = math.max(highest, channel[i]);
      }
    }
    for (final channel in levels) {
      for (var i = 0; i < _bins; i++) {
        channel[i] = math.min(1, math.sqrt(channel[i] / highest));
      }
    }
    return levels;
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Container(
    width: 144,
    height: 64,
    padding: const EdgeInsets.all(4),
    color: const Color(0xA6000000),
    child: CustomPaint(painter: _HistogramPainter(_levels)),
  );
}

class _HistogramPainter extends CustomPainter {
  _HistogramPainter(this.levels);

  final List<Float32List> levels;

  @override
  void paint(Canvas canvas, Size size) {
    const colors = [Color(0xFFFF4B3E), Color(0xFF3FD46A), Color(0xFF4A8BFF)];
    for (final (index, channel) in levels.indexed) {
      final path = Path()..moveTo(0, size.height);
      for (var i = 0; i < channel.length; i++) {
        path.lineTo(size.width * i / (channel.length - 1), size.height * (1 - channel[i]));
      }
      path.lineTo(size.width, size.height);
      canvas.drawPath(
        path,
        Paint()
          ..color = colors[index].withValues(alpha: 0.8)
          ..blendMode = BlendMode.plus,
      );
    }
  }

  @override
  bool shouldRepaint(_HistogramPainter old) => old.levels != levels;
}
