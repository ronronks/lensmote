import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app/links.dart';
import 'theme.dart';

/// The camera, this device and the link between them. The small screen shows what each link
/// really brings: a picture over USB and Wi-Fi, only buttons over Bluetooth.
class LinkPicture extends StatefulWidget {
  const LinkPicture({
    required this.link,
    required this.isFound,
    required this.isConnecting,
    super.key,
  });

  final Link link;

  /// The camera is there and ready to connect.
  final bool isFound;
  final bool isConnecting;

  @override
  State<LinkPicture> createState() => _LinkPictureState();
}

class _LinkPictureState extends State<LinkPicture> with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  void _update() {
    final moves = widget.isConnecting && !MediaQuery.disableAnimationsOf(context);
    if (moves && !_pulse.isAnimating) _pulse.repeat();
    if (!moves && _pulse.isAnimating) _pulse.reset();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _update();
  }

  @override
  void didUpdateWidget(LinkPicture old) {
    super.didUpdateWidget(old);
    _update();
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: RepaintBoundary(
      child: AspectRatio(
        aspectRatio: _LinkPainter.space.aspectRatio,
        child: CustomPaint(
          painter: _LinkPainter(widget.link, widget.isFound, widget.isConnecting, _pulse),
        ),
      ),
    ),
  );
}

class _LinkPainter extends CustomPainter {
  _LinkPainter(this.link, this.isFound, this.isConnecting, this.pulse) : super(repaint: pulse);

  static const space = Size(360, 200);

  final Link link;
  final bool isFound;
  final bool isConnecting;
  final Animation<double> pulse;

  Color get _signal => isConnecting
      ? Tone.accent
      : isFound
      ? Tone.sharp
      : const Color(0xFF6A6A6A);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / space.width);
    _paintLink(canvas);
    _paintCamera(canvas);
    _paintPhone(canvas);
  }

  static Paint _fill(Color color) => Paint()..color = color;

  static Paint _stroke(Color color, double width) => Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeCap = StrokeCap.round;

  void _paintCamera(Canvas canvas) {
    const body = Rect.fromLTWH(18, 56, 190, 112);
    // Top plate: shutter with its zoom lever, REC, and the three-capsule microphone.
    canvas
      ..drawRRect(
        RRect.fromLTRBR(34, 46, 62, 60, const Radius.circular(6)),
        _fill(const Color(0xFF585858)),
      )
      ..drawRRect(RRect.fromLTRBR(74, 50, 88, 60, const Radius.circular(4)), _fill(Tone.record))
      ..drawRRect(
        RRect.fromLTRBR(116, 45, 176, 62, const Radius.circular(6)),
        _fill(const Color(0xFF4B4B4B)),
      );
    for (var x = 122.0; x <= 170; x += 6) {
      canvas.drawCircle(Offset(x, 51), 1.3, _fill(const Color(0xFF1E1E1E)));
    }

    canvas
      ..drawRRect(
        RRect.fromRectAndRadius(body, const Radius.circular(16)),
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF515151), Color(0xFF353535)],
          ).createShader(body),
      )
      // Grip.
      ..drawRRect(
        RRect.fromLTRBAndCorners(
          18,
          70,
          54,
          168,
          bottomLeft: const Radius.circular(16),
          topRight: const Radius.circular(12),
          bottomRight: const Radius.circular(12),
        ),
        _fill(const Color(0xFF2B2B2B)),
      );

    const lens = Offset(126, 114);
    for (final (radius, color) in const [
      (50.0, Color(0xFF6B6B6B)),
      (47.0, Color(0xFF242424)),
      (39.0, Color(0xFF3B3B3B)),
      (36.0, Color(0xFF161616)),
      (27.0, Color(0xFF2A2A2A)),
    ]) {
      canvas.drawCircle(lens, radius, _fill(color));
    }
    final glass = Rect.fromCircle(center: lens, radius: 24);
    canvas
      ..drawCircle(
        lens,
        24,
        Paint()
          ..shader = const RadialGradient(
            center: Alignment(-0.35, -0.45),
            radius: 1.1,
            colors: [Color(0xFF8D99A3), Color(0xFF38414A), Color(0xFF0D0F11)],
            stops: [0, 0.35, 1],
          ).createShader(glass),
      )
      ..drawCircle(const Offset(117, 104), 4, _fill(const Color(0xB3FFFFFF)));

    // The lamp on the front lights up in the color of the link.
    final lamp = isFound || isConnecting;
    canvas.drawCircle(const Offset(191, 73), 4, _fill(lamp ? _signal : const Color(0xFF242424)));
  }

  void _paintPhone(Canvas canvas) {
    final frame = RRect.fromLTRBR(288, 26, 350, 154, const Radius.circular(11));
    final screen = RRect.fromLTRBR(292, 30, 346, 150, const Radius.circular(8));
    canvas
      ..drawRRect(frame, _fill(const Color(0xFF6B6B6B)))
      ..drawRRect(screen, _fill(const Color(0xFF141414)));
    if (link == Link.bluetooth) {
      canvas
        ..drawCircle(const Offset(319, 66), 15, _stroke(Tone.text, 2))
        ..drawCircle(const Offset(319, 66), 10.5, _fill(Tone.record))
        ..drawCircle(const Offset(319, 112), 15, _stroke(Tone.text, 2))
        ..drawCircle(const Offset(319, 112), 10.5, _fill(Tone.text));
      return;
    }
    // A picture with someone in it, a dial and the shutter.
    const picture = Rect.fromLTWH(292, 44, 54, 36);
    canvas
      ..save()
      ..clipRect(picture)
      ..drawRect(picture, _fill(const Color(0xFF6D777D)))
      ..drawCircle(const Offset(319, 60), 7, _fill(const Color(0xFFD9B392)))
      ..drawOval(const Rect.fromLTWH(305, 69, 28, 26), _fill(const Color(0xFF3F5B70)))
      ..restore();
    for (var i = -4; i <= 4; i++) {
      final isCenter = i == 0;
      canvas.drawLine(
        Offset(319 + i * 5.5, 94),
        Offset(319 + i * 5.5, isCenter ? 104 : 99),
        _stroke(isCenter ? Tone.accent : const Color(0xFF7A7A7A), isCenter ? 2 : 1.2),
      );
    }
    canvas
      ..drawCircle(const Offset(319, 128), 10, _stroke(Tone.text, 1.6))
      ..drawCircle(const Offset(319, 128), 7, _fill(Tone.text));
  }

  void _paintLink(Canvas canvas) {
    switch (link) {
      case Link.usb:
        final cable = Path()
          ..moveTo(204, 142)
          ..cubicTo(262, 142, 224, 190, 272, 190)
          ..cubicTo(312, 190, 319, 182, 319, 154);
        canvas
          ..drawPath(cable, _stroke(const Color(0xFF101010), 7))
          ..drawPath(cable, _stroke(_signal, 3.5));
        if (isConnecting) {
          final metric = cable.computeMetrics().first;
          final start = metric.length * pulse.value;
          canvas.drawPath(metric.extractPath(start - 26, start), _stroke(Tone.text, 3.5));
        }
      case Link.wifi:
        const center = Offset(212, 98);
        for (var i = 0; i < 3; i++) {
          final glow = isConnecting ? _wave(i / 3) : 1.0;
          canvas.drawArc(
            Rect.fromCircle(center: center, radius: 20.0 + i * 17),
            -math.pi / 4,
            math.pi / 2,
            false,
            _stroke(_signal.withValues(alpha: 0.25 + 0.75 * glow), 4),
          );
        }
      case Link.bluetooth:
        for (var i = 0; i < 6; i++) {
          final glow = isConnecting ? _wave(i / 6) : 1.0;
          canvas.drawCircle(
            Offset(222 + i * 11, 98),
            3,
            _fill(_signal.withValues(alpha: 0.25 + 0.75 * glow)),
          );
        }
    }
  }

  /// Brightness of one part of the signal as it travels from the camera to the device.
  double _wave(double position) => 0.5 + 0.5 * math.cos((pulse.value - position) * 2 * math.pi);

  @override
  bool shouldRepaint(_LinkPainter old) =>
      old.link != link || old.isFound != isFound || old.isConnecting != isConnecting;
}
