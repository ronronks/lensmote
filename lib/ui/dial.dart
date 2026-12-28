import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import 'theme.dart';

/// A ruler that slides under a fixed marker, for values with a natural order.
class Dial extends StatefulWidget {
  const Dial({
    required this.values,
    required this.value,
    required this.format,
    required this.onChanged,
    required this.label,
    super.key,
  });

  final List<int> values;
  final int value;
  final String Function(int value) format;
  final ValueChanged<int> onChanged;
  final String label;

  @override
  State<Dial> createState() => _DialState();
}

class _DialState extends State<Dial> {
  static const _spacing = 68.0;

  late final ScrollController _scroll;
  late int _index = _indexOf(widget.value);

  /// True from the first touch until the ruler comes to rest: the camera must not pull the
  /// ruler away from the finger.
  bool _isHeld = false;

  int _indexOf(int value) => widget.values.indexOf(value);

  @override
  void initState() {
    super.initState();
    _scroll = ScrollController(initialScrollOffset: _index < 0 ? 0 : _index * _spacing);
  }

  @override
  void didUpdateWidget(Dial old) {
    super.didUpdateWidget(old);
    if (!_isHeld) _follow();
  }

  void _follow() {
    final index = _indexOf(widget.value);
    if (index == _index) return;
    _index = index;
    if (index >= 0) _slideTo(index);
  }

  void _slideTo(int index) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      _scroll.animateTo(
        index * _spacing,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
      );
    });
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification is ScrollStartNotification && notification.dragDetails != null) {
      _isHeld = true;
    } else if (notification is ScrollUpdateNotification && _isHeld) {
      _select((_scroll.offset / _spacing).round());
    } else if (notification is ScrollEndNotification && _isHeld) {
      _isHeld = false;
      _select((_scroll.offset / _spacing).round());
    }
    return true;
  }

  void _select(int index) {
    final next = index.clamp(0, widget.values.length - 1);
    if (next == _index) return;
    setState(() => _index = next);
    HapticFeedback.selectionClick();
    widget.onChanged(widget.values[next]);
  }

  void _step(int steps) {
    _select(_index + steps);
    _slideTo(_index);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    slider: true,
    label: widget.label,
    value: widget.format(widget.value),
    increasedValue: _index + 1 < widget.values.length
        ? widget.format(widget.values[_index + 1])
        : null,
    decreasedValue: _index > 0 ? widget.format(widget.values[_index - 1]) : null,
    onIncrease: _index + 1 < widget.values.length ? () => _step(1) : null,
    onDecrease: _index > 0 ? () => _step(-1) : null,
    excludeSemantics: true,
    child: SizedBox(
      height: 64,
      child: LayoutBuilder(
        builder: (context, box) => Stack(
          alignment: Alignment.topCenter,
          children: [
            ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (bounds) => const LinearGradient(
                colors: [
                  Color(0x00000000),
                  Color(0xFF000000),
                  Color(0xFF000000),
                  Color(0x00000000),
                ],
                stops: [0, 0.18, 0.82, 1],
              ).createShader(bounds),
              child: NotificationListener<ScrollNotification>(
                onNotification: _onScroll,
                child: ScrollConfiguration(
                  behavior: const _DragWithAnything(),
                  child: ListView.builder(
                    controller: _scroll,
                    scrollDirection: Axis.horizontal,
                    physics: const _SnapPhysics(_spacing),
                    itemExtent: _spacing,
                    padding: EdgeInsets.symmetric(horizontal: (box.maxWidth - _spacing) / 2),
                    itemCount: widget.values.length,
                    itemBuilder: (context, index) => GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        _select(index);
                        _slideTo(index);
                      },
                      child: CustomPaint(
                        painter: const _TickPainter(),
                        child: Align(
                          alignment: const Alignment(0, 0.55),
                          child: Text(
                            widget.format(widget.values[index]),
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.visible,
                            style: Type.reading.copyWith(
                              fontSize: 19,
                              color: index == _index ? Tone.accent : Tone.muted,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            IgnorePointer(child: Container(width: 3, height: 22, color: Tone.accent)),
          ],
        ),
      ),
    ),
  );
}

class _DragWithAnything extends MaterialScrollBehavior {
  const _DragWithAnything();

  @override
  Set<PointerDeviceKind> get dragDevices => PointerDeviceKind.values.toSet();

  @override
  Widget buildScrollbar(BuildContext context, Widget child, ScrollableDetails details) => child;
}

/// Always comes to rest with a value exactly under the marker.
class _SnapPhysics extends ScrollPhysics {
  const _SnapPhysics(this.spacing, {super.parent});

  final double spacing;

  @override
  _SnapPhysics applyTo(ScrollPhysics? ancestor) =>
      _SnapPhysics(spacing, parent: buildParent(ancestor));

  @override
  Simulation? createBallisticSimulation(ScrollMetrics position, double velocity) {
    final coast = FrictionSimulation(0.05, position.pixels, velocity).finalX;
    final target = ((coast / spacing).round() * spacing).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if ((target - position.pixels).abs() < 0.5) return null;
    return ScrollSpringSimulation(spring, position.pixels, target, velocity);
  }

  @override
  bool get allowImplicitScrolling => false;
}

class _TickPainter extends CustomPainter {
  const _TickPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Tone.line
      ..strokeWidth = 1.5;
    for (var i = 0; i < 4; i++) {
      // The long tick sits in the middle of the cell, right above its value.
      final x = size.width * (0.5 + (i - 2) / 4);
      canvas.drawLine(Offset(x, 0), Offset(x, i == 2 ? 16 : 8), paint);
    }
  }

  @override
  bool shouldRepaint(_TickPainter old) => false;
}
