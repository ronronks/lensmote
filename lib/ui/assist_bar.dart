import 'package:flutter/material.dart';

import '../app/preferences.dart';
import 'controls.dart';
import 'strings.dart';
import 'theme.dart';

/// One-tap switches for the viewing aids. Upright it is a row with names, sideways a column of
/// round buttons over the picture.
class AssistBar extends StatelessWidget {
  const AssistBar(this.preferences, {required this.onMore, this.isOverlay = false, super.key});

  final Preferences preferences;

  /// Opens every option: zebra level, frame shapes.
  final VoidCallback onMore;
  final bool isOverlay;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: preferences,
    builder: (context, _) {
      final p = preferences;
      final items = [
        (Icons.filter_center_focus, tr('Peaking'), p.peaking, () => p.peaking = !p.peaking),
        (Icons.texture, tr('Zebra'), p.zebra > 0, () => p.zebra = p.zebra > 0 ? 0 : 95),
        (Icons.gradient, tr('False color'), p.falseColor, () => p.falseColor = !p.falseColor),
        (Icons.bar_chart, tr('Histogram'), p.histogram, () => p.histogram = !p.histogram),
        (
          Icons.grid_on,
          tr('Grid'),
          p.grid != Grid.off,
          () => p.grid = Grid.values[(p.grid.index + 1) % Grid.values.length],
        ),
        (
          Icons.crop,
          p.guide == FrameGuide.off ? tr('Frame') : p.guide.label,
          p.guide != FrameGuide.off,
          () => p.guide = FrameGuide.values[(p.guide.index + 1) % FrameGuide.values.length],
        ),
        (Icons.palette_outlined, 'S-Log3', p.logAssist, () => p.logAssist = !p.logAssist),
        (Icons.flip, tr('Mirror'), p.mirror, () => p.mirror = !p.mirror),
        (Icons.more_horiz, tr('More'), false, onMore),
      ];
      if (isOverlay) {
        return SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            spacing: 8,
            children: [
              for (final (icon, label, isOn, onTap) in items)
                OverlayTap(icon, label: label, selected: isOn, onTap: onTap),
            ],
          ),
        );
      }
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          children: [
            for (final (icon, label, isOn, onTap) in items)
              Pressable(
                label: label,
                selected: isOn,
                onTap: onTap,
                child: SizedBox(
                  width: 72,
                  height: 56,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    spacing: 3,
                    children: [
                      Icon(icon, size: 22, color: isOn ? Tone.accent : Tone.text),
                      Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Type.label.copyWith(
                          fontSize: 12.5,
                          color: isOn ? Tone.accent : Tone.muted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );
}
