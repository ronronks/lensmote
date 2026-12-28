import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/controller.dart';
import '../app/preferences.dart';
import '../app/report.dart';
import '../sony/catalog.dart';
import '../sony/prop.dart';
import '../sony/sony_camera.dart';
import 'controls.dart';
import 'dial.dart';
import 'strings.dart';
import 'theme.dart';

/// Values with a natural order get a ruler; names get buttons.
const _ordered = {
  Prop.shutterSpeed,
  Prop.aperture,
  Prop.iso,
  Prop.exposureBias,
  Prop.flashCompensation,
  Prop.colorTemperature,
  Prop.tintAmberBlue,
  Prop.tintGreenMagenta,
};

/// Changes one camera setting, whatever its kind. Follows the camera when it changes there.
class SettingEditor extends StatelessWidget {
  const SettingEditor(this.code, {required this.controller, this.isSingleLine = false, super.key});

  final int code;
  final AppController controller;

  /// Keeps buttons on one scrolling line instead of wrapping them.
  final bool isSingleLine;

  @override
  Widget build(BuildContext context) {
    final camera = controller.camera;
    final writer = controller.writer;
    if (camera == null || writer == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: Listenable.merge([camera, writer]),
      builder: (context, _) {
        final property = camera[code];
        final info = infoFor(code);
        final choices = property == null ? const <int>[] : choicesFor(property);
        final value = writer[code] ?? 0;
        if (choices.isEmpty) {
          return Padding(
            padding: const EdgeInsets.all(12),
            child: Text(tr('The camera does not allow this change right now'), style: Type.label),
          );
        }
        final current = choices.where((choice) => sameValue(code, choice, value)).firstOrNull;
        if (_ordered.contains(code)) {
          return Dial(
            // A new list of values means a new ruler.
            key: ValueKey((code, choices.length, choices.first)),
            label: tr(info.label),
            values: choices,
            value: current ?? value,
            format: info.describe,
            onChanged: (next) => writer.write(code, next),
          );
        }
        final buttons = [
          for (final choice in choices)
            Choice(
              tr(info.describe(choice)),
              selected: choice == current,
              onTap: () => writer.write(code, choice),
            ),
        ];
        return isSingleLine ? _Line(children: buttons) : _Flow(children: buttons);
      },
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    child: Row(spacing: 8, children: children),
  );
}

class _Flow extends StatelessWidget {
  const _Flow({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Wrap(spacing: 8, runSpacing: 8, children: children),
  );
}

/// Manual focus steps, magnifier and power zoom: the controls that move glass.
class LensControls extends StatelessWidget {
  const LensControls({required this.controller, super.key});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final camera = controller.camera;
    if (camera == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: camera,
      builder: (context, _) {
        final mode = camera[Prop.focusMode]?.intValue;
        final isManual = mode == 1 || mode == 0x8006;
        final hasZoom = camera[Prop.zoomEnabled]?.intValue == 1;
        void nudge(int amount) => controller.act((camera) => camera.nudgeFocus(amount));
        void zoom(int direction, bool on) =>
            controller.act((camera) => camera.zoom(on ? direction : 0));
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [
            if (isManual) ...[
              for (final (text, amount) in const [('◂◂◂', -7), ('◂◂', -3), ('◂', -1)])
                _Nudge(text, tr('Focus nearer'), () => nudge(amount)),
              for (final (text, amount) in const [('▸', 1), ('▸▸', 3), ('▸▸▸', 7)])
                _Nudge(text, tr('Focus farther'), () => nudge(amount)),
              Choice(tr('Magnify'), onTap: () => controller.act((c) => c.magnifyFocus(true))),
              Choice(tr('Full view'), onTap: () => controller.act((c) => c.magnifyFocus(false))),
            ] else
              Choice(
                tr('Hold to focus'),
                onTap: null,
                onHold: (on) => controller.act((camera) => camera.holdFocus(on)),
              ),
            if (hasZoom) ...[
              Choice(tr('Zoom W'), onTap: null, onHold: (on) => zoom(-1, on)),
              Choice(tr('Zoom T'), onTap: null, onHold: (on) => zoom(1, on)),
            ],
          ],
        );
      },
    );
  }
}

class _Nudge extends StatelessWidget {
  const _Nudge(this.arrows, this.label, this.onTap);

  final String arrows;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    label: '$label $arrows',
    onTap: onTap,
    child: Container(
      width: 52,
      height: 44,
      decoration: BoxDecoration(color: Tone.raised, borderRadius: BorderRadius.circular(8)),
      child: CustomPaint(painter: _ArrowPainter(arrows.length, arrows.startsWith('◂'))),
    ),
  );
}

class _ArrowPainter extends CustomPainter {
  const _ArrowPainter(this.count, this.pointsLeft);

  final int count;
  final bool pointsLeft;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Tone.text
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    final direction = pointsLeft ? -1.0 : 1.0;
    for (var i = 0; i < count; i++) {
      final x = size.width / 2 + (i - (count - 1) / 2) * 9;
      canvas.drawPath(
        Path()
          ..moveTo(x - 3 * direction, size.height / 2 - 7)
          ..lineTo(x + 3 * direction, size.height / 2)
          ..lineTo(x - 3 * direction, size.height / 2 + 7),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_ArrowPainter old) => old.count != count || old.pointsLeft != pointsLeft;
}

/// Switches for what the app draws over the picture. None of this touches the recording.
class AssistControls extends StatelessWidget {
  const AssistControls(this.preferences, {super.key});

  final Preferences preferences;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: preferences,
    builder: (context, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Flow(
          children: [
            Choice(
              tr('Peaking'),
              selected: preferences.peaking,
              onTap: () => preferences.peaking = !preferences.peaking,
            ),
            Choice(
              tr('False color'),
              selected: preferences.falseColor,
              onTap: () => preferences.falseColor = !preferences.falseColor,
            ),
            Choice(
              tr('Histogram'),
              selected: preferences.histogram,
              onTap: () => preferences.histogram = !preferences.histogram,
            ),
            Choice(
              'S-Log3 → 709',
              selected: preferences.logAssist,
              onTap: () => preferences.logAssist = !preferences.logAssist,
            ),
            Choice(
              tr('Mirror'),
              selected: preferences.mirror,
              onTap: () => preferences.mirror = !preferences.mirror,
            ),
          ],
        ),
        _Caption(tr('Zebra')),
        _Flow(
          children: [
            for (final level in const [0, 60, 70, 80, 95, 100])
              Choice(
                level == 0 ? tr('Off') : '$level%',
                selected: preferences.zebra == level,
                onTap: () => preferences.zebra = level,
              ),
          ],
        ),
        _Caption(tr('Grid')),
        _Flow(
          children: [
            for (final (grid, name) in const [
              (Grid.off, 'Off'),
              (Grid.thirds, 'Thirds'),
              (Grid.center, 'Center mark'),
            ])
              Choice(
                tr(name),
                selected: preferences.grid == grid,
                onTap: () => preferences.grid = grid,
              ),
          ],
        ),
        _Caption(tr('Frame')),
        _Flow(
          children: [
            for (final guide in FrameGuide.values)
              Choice(
                tr(guide.label),
                selected: preferences.guide == guide,
                onTap: () => preferences.guide = guide,
              ),
          ],
        ),
      ],
    ),
  );
}

class _Caption extends StatelessWidget {
  const _Caption(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: Text(text, style: Type.label),
  );
}

/// Every setting the connected camera offers, by topic.
class SettingsPanel extends StatefulWidget {
  const SettingsPanel({required this.controller, this.initialTopic, this.onClose, super.key});

  /// The topic with the viewing aids.
  static const monitor = 'Monitor';

  final AppController controller;
  final String? initialTopic;
  final VoidCallback? onClose;

  @override
  State<SettingsPanel> createState() => _SettingsPanelState();
}

class _SettingsPanelState extends State<SettingsPanel> {
  static const _about = 'Camera';

  late String _topic = widget.initialTopic ?? SettingGroup.exposure.label;
  int? _open;

  @override
  Widget build(BuildContext context) {
    final camera = widget.controller.camera;
    if (camera == null) return const SizedBox.shrink();
    return ColoredBox(
      color: Tone.panel,
      child: ListenableBuilder(
        listenable: Listenable.merge([camera, widget.controller.writer]),
        builder: (context, _) {
          final settings = editableSettings(camera.all, (code) => camera[code]);
          final topics = [
            for (final group in SettingGroup.values)
              if (settings.any((setting) => infoFor(setting.code).group == group)) group.label,
            SettingsPanel.monitor,
            _about,
          ];
          final topic = topics.contains(_topic) ? _topic : topics.first;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(child: _topics(topics, topic)),
                  if (widget.onClose case final close?)
                    IconTap(Icons.close, label: tr('Close'), onTap: close),
                ],
              ),
              const Divider(height: 1, color: Tone.line),
              Expanded(
                child: ListView(
                  key: ValueKey(topic),
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                  children: switch (topic) {
                    SettingsPanel.monitor => [AssistControls(widget.controller.preferences)],
                    _about => [_About(widget.controller, camera)],
                    _ => [
                      for (final setting in settings)
                        if (infoFor(setting.code).group.label == topic) _row(setting.code),
                    ],
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _topics(List<String> topics, String selected) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    padding: const EdgeInsets.symmetric(horizontal: 8),
    child: Row(
      children: [
        for (final topic in topics)
          Pressable(
            label: tr(topic),
            selected: topic == selected,
            onTap: () => setState(() {
              _topic = topic;
              _open = null;
            }),
            child: Container(
              height: 48,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              alignment: Alignment.center,
              child: Text(
                tr(topic),
                style: Type.body.copyWith(color: topic == selected ? Tone.accent : Tone.muted),
              ),
            ),
          ),
      ],
    ),
  );

  Widget _row(int code) {
    final info = infoFor(code);
    final value = widget.controller.writer?[code] ?? 0;
    final isOpen = _open == code;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Pressable(
          label: '${tr(info.label)}, ${tr(info.describe(value))}',
          selected: isOpen,
          onTap: () => setState(() => _open = isOpen ? null : code),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 52),
            child: Row(
              spacing: 12,
              children: [
                Expanded(child: Text(tr(info.label), style: Type.body)),
                Expanded(
                  child: Text(
                    tr(info.describe(value)),
                    textAlign: TextAlign.end,
                    style: Type.body.copyWith(color: isOpen ? Tone.accent : Tone.muted),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (isOpen)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: SettingEditor(code, controller: widget.controller),
          ),
      ],
    );
  }
}

class _About extends StatefulWidget {
  const _About(this.controller, this.camera);

  final AppController controller;
  final SonyCamera camera;

  @override
  State<_About> createState() => _AboutState();
}

class _AboutState extends State<_About> {
  bool _copied = false;

  Future<void> _copy() async {
    await Clipboard.setData(
      ClipboardData(
        text: cameraReport(
          widget.camera,
          widget.controller.live,
          speed: widget.controller.speedTest,
        ),
      ),
    );
    if (mounted) setState(() => _copied = true);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (final (name, value) in [
        ('Model', widget.camera.model),
        ('Firmware', widget.camera.firmware),
        ('Connection', widget.camera.linkLabel),
        ('Settings offered', '${widget.camera.all.length}'),
      ])
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(
            children: [
              Expanded(child: Text(tr(name), style: Type.body)),
              Text(value, style: Type.body.copyWith(color: Tone.muted)),
            ],
          ),
        ),
      const SizedBox(height: 12),
      Text(
        tr(
          'Is a setting missing or wrong? Attach this report to an issue. It holds no serial number.',
        ),
        style: Type.label,
      ),
      const SizedBox(height: 10),
      Choice(tr(_copied ? 'Copied' : 'Copy camera report'), onTap: _copy),
      const SizedBox(height: 28),
      Choice(tr('Disconnect'), onTap: widget.controller.leave),
    ],
  );
}
