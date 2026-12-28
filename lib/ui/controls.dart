import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'theme.dart';

/// Anything that reacts to touch, mouse, keyboard and screen readers alike.
///
/// Give it [onTap], or [onHold] for controls that act for as long as they are pressed.
class Pressable extends StatefulWidget {
  const Pressable({
    required this.label,
    required this.child,
    this.onTap,
    this.onHold,
    this.selected,
    this.radius = 8,
    super.key,
  });

  final String label;
  final Widget child;
  final VoidCallback? onTap;
  final ValueChanged<bool>? onHold;
  final bool? selected;
  final double radius;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _isDown = false;
  bool _hasFocus = false;
  bool _isHovered = false;

  bool get _isEnabled => widget.onTap != null || widget.onHold != null;

  void _setDown(bool down) {
    if (_isDown == down) return;
    setState(() => _isDown = down);
    widget.onHold?.call(down);
  }

  /// Keyboards and screen readers cannot hold, so they get a short press instead.
  Future<void> _activate() async {
    final hold = widget.onHold;
    if (hold == null) return widget.onTap?.call();
    hold(true);
    await Future<void>.delayed(const Duration(milliseconds: 350));
    hold(false);
  }

  @override
  void dispose() {
    if (_isDown) widget.onHold?.call(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final body = AnimatedOpacity(
      opacity: !_isEnabled
          ? 0.4
          : _isDown
          ? 0.6
          : 1,
      duration: const Duration(milliseconds: 80),
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(widget.radius),
          border: _hasFocus ? Border.all(color: Tone.text, width: 2) : null,
          color: _isHovered && _isEnabled ? const Color(0x0DFFFFFF) : null,
        ),
        child: widget.child,
      ),
    );
    return Semantics(
      button: true,
      enabled: _isEnabled,
      selected: widget.selected,
      label: widget.label,
      onTap: _isEnabled ? _activate : null,
      excludeSemantics: true,
      child: FocusableActionDetector(
        enabled: _isEnabled,
        mouseCursor: _isEnabled ? SystemMouseCursors.click : MouseCursor.defer,
        onShowFocusHighlight: (focused) => setState(() => _hasFocus = focused),
        onShowHoverHighlight: (hovered) => setState(() => _isHovered = hovered),
        actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => _activate())},
        child: widget.onHold != null
            ? Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: (_) {
                  HapticFeedback.lightImpact();
                  _setDown(true);
                },
                onPointerUp: (_) => _setDown(false),
                onPointerCancel: (_) => _setDown(false),
                child: body,
              )
            : GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: _isEnabled ? (_) => _setDown(true) : null,
                onTapUp: (_) => _setDown(false),
                onTapCancel: () => _setDown(false),
                onTap: widget.onTap,
                child: body,
              ),
      ),
    );
  }
}

/// A text button that can stay selected, for choices and switches.
class Choice extends StatelessWidget {
  const Choice(this.text, {required this.onTap, this.selected = false, this.onHold, super.key});

  final String text;
  final bool selected;
  final VoidCallback? onTap;
  final ValueChanged<bool>? onHold;

  @override
  Widget build(BuildContext context) => Pressable(
    label: text,
    selected: selected,
    onTap: onTap,
    onHold: onHold,
    child: Container(
      constraints: const BoxConstraints(minHeight: 44, minWidth: 52),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: selected ? Tone.accent : Tone.raised,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Center(
        widthFactor: 1,
        heightFactor: 1,
        child: Text(
          text,
          style: Type.body.copyWith(
            height: 1.2,
            color: selected ? const Color(0xFF1B1B1B) : Tone.text,
          ),
        ),
      ),
    ),
  );
}

class IconTap extends StatelessWidget {
  const IconTap(this.icon, {required this.label, required this.onTap, super.key});

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: label,
    child: Pressable(
      label: label,
      onTap: onTap,
      child: SizedBox.square(dimension: 44, child: Icon(icon, size: 24, color: Tone.text)),
    ),
  );
}

/// A round button that stays readable on top of the picture.
class OverlayTap extends StatelessWidget {
  const OverlayTap(
    this.icon, {
    required this.label,
    this.onTap,
    this.onHold,
    this.selected = false,
    this.size = 44,
    super.key,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final ValueChanged<bool>? onHold;
  final bool selected;
  final double size;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: label,
    child: Pressable(
      label: label,
      selected: selected,
      onTap: onTap,
      onHold: onHold,
      radius: size / 2,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: selected ? Tone.accent : Tone.scrim,
          shape: BoxShape.circle,
        ),
        child: Icon(icon, size: size * 0.5, color: selected ? Tone.surround : Tone.text),
      ),
    ),
  );
}

/// The one button a screen is about.
class PrimaryButton extends StatelessWidget {
  const PrimaryButton(this.text, {required this.onTap, this.isBusy = false, super.key});

  final String text;
  final VoidCallback? onTap;
  final bool isBusy;

  @override
  Widget build(BuildContext context) => Pressable(
    label: text,
    onTap: isBusy ? null : onTap,
    radius: 16,
    child: Container(
      height: 60,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: Tone.accent, borderRadius: BorderRadius.circular(16)),
      child: Text(
        text,
        style: Type.heading.copyWith(color: Tone.surround, fontWeight: FontWeight.w700),
      ),
    ),
  );
}

/// The round shutter and record buttons.
class TriggerButton extends StatelessWidget {
  const TriggerButton.photo({
    required this.label,
    this.size = 68,
    this.onTap,
    this.onHold,
    super.key,
  }) : isRecord = false,
       isActive = false;

  const TriggerButton.record({
    required this.label,
    required this.isActive,
    this.size = 68,
    this.onTap,
    super.key,
  }) : isRecord = true,
       onHold = null;

  final String label;
  final bool isRecord;
  final bool isActive;
  final double size;
  final VoidCallback? onTap;
  final ValueChanged<bool>? onHold;

  @override
  Widget build(BuildContext context) => Pressable(
    label: label,
    onTap: onTap,
    onHold: onHold,
    radius: size / 2,
    child: Container(
      width: size,
      height: size,
      padding: EdgeInsets.all(size * 0.09),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: Tone.text, width: size * 0.045),
      ),
      child: Center(
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOut,
          width: size * (isActive ? 0.4 : 0.72),
          height: size * (isActive ? 0.4 : 0.72),
          decoration: BoxDecoration(
            color: isRecord ? Tone.record : Tone.text,
            borderRadius: BorderRadius.circular(size * (isActive ? 0.07 : 0.36)),
          ),
        ),
      ),
    ),
  );
}
