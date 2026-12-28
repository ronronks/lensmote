import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/controller.dart';
import '../sony/catalog.dart';
import '../sony/prop.dart';
import '../sony/sony_camera.dart';
import 'assist_bar.dart';
import 'controls.dart';
import 'gallery_screen.dart';
import 'settings.dart';
import 'speed_sheet.dart';
import 'strings.dart';
import 'theme.dart';
import 'viewfinder.dart';

/// What the strip under the picture offers.
enum _Tool {
  mode('Mode', Prop.exposureProgram),
  shutter('Shutter', Prop.shutterSpeed),
  aperture('Aperture', Prop.aperture),
  iso('ISO', Prop.iso),
  bias('Compensation', Prop.exposureBias),
  whiteBalance('White balance', Prop.whiteBalance),
  focus('Focus', Prop.focusMode),
  drive('Drive', Prop.driveMode);

  const _Tool(this.label, this.code);

  final String label;
  final int code;
}

class MonitorScreen extends StatefulWidget {
  const MonitorScreen({required this.controller, super.key});

  final AppController controller;

  @override
  State<MonitorScreen> createState() => _MonitorScreenState();
}

class _MonitorScreenState extends State<MonitorScreen> {
  late final SonyCamera _camera = widget.controller.camera!;
  late final StreamSubscription<Notice> _notices;
  final _recordingTime = Stopwatch();
  _Tool _tool = _Tool.shutter;

  /// Sideways the dial covers part of the picture, so it only opens on request.
  bool _isEditorOpen = false;
  bool _isPanelOpen = false;
  String? _panelTopic;

  /// Changes with every request, so asking for a topic always leads to it.
  Key _panelKey = UniqueKey();

  /// Nothing but the picture.
  bool _isClean = false;
  bool _isBlinking = false;
  Notice? _notice;
  Timer? _hideNotice;

  AppController get _app => widget.controller;

  @override
  void initState() {
    super.initState();
    _notices = _app.notices.stream.listen(_showNotice);
    _camera.addListener(_trackRecording);
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky));
  }

  void _trackRecording() {
    if (_camera.isRecording == _recordingTime.isRunning) return;
    if (_camera.isRecording) {
      _recordingTime
        ..reset()
        ..start();
    } else {
      _recordingTime.stop();
    }
  }

  void _showNotice(Notice notice) {
    _hideNotice?.cancel();
    setState(() => _notice = notice);
    _hideNotice = Timer(const Duration(seconds: 3), () => setState(() => _notice = null));
  }

  void _photo() {
    unawaited(HapticFeedback.mediumImpact());
    setState(() => _isBlinking = true);
    unawaited(_app.act((camera) => camera.takePhoto()));
  }

  void _record() {
    unawaited(HapticFeedback.mediumImpact());
    unawaited(_app.act((camera) => camera.toggleRecording()));
  }

  /// What the large button, the space bar and the volume keys do.
  void _trigger() => _camera.isMovieMode ? _record() : _photo();

  void _zoom(int direction) {
    if (_camera.canZoom) return unawaited(_app.act((camera) => camera.zoom(direction)));
    if (direction == 0) return;
    _showNotice(
      const Notice(
        'Nothing to zoom with',
        detail: 'Use a power zoom lens, or turn on Clear Image Zoom',
        isProblem: true,
      ),
    );
  }

  void _choose(_Tool tool) => setState(() => _tool = tool);

  void _chooseSideways(_Tool tool) => setState(() {
    _isEditorOpen = tool != _tool || !_isEditorOpen;
    _tool = tool;
  });

  void _step(int direction) => _stepValue(_tool.code, direction);

  /// Dragging a finger over the picture, like on a phone camera.
  void _expose(int direction) {
    if (!_stepValue(Prop.exposureBias, direction)) return;
    unawaited(HapticFeedback.selectionClick());
    final value = _app.writer![Prop.exposureBias]!;
    _showNotice(Notice('Compensation', detail: infoFor(Prop.exposureBias).describe(value)));
  }

  /// Moves a setting one choice up or down. False when it cannot move.
  bool _stepValue(int code, int direction) {
    final property = _camera[code];
    if (property == null) return false;
    final choices = choicesFor(property);
    final value = _app.writer![code]!;
    final index = choices.indexWhere((choice) => sameValue(code, choice, value));
    final next = index + direction;
    if (index < 0 || next < 0 || next >= choices.length) return false;
    _app.writer!.write(code, choices[next]);
    return true;
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.keyF && event is! KeyRepeatEvent) {
      unawaited(_app.act((camera) => camera.holdFocus(event is KeyDownEvent)));
      return KeyEventResult.handled;
    }
    // A phone in a rig: the volume keys are the easiest buttons to find by touch.
    if (key == LogicalKeyboardKey.audioVolumeUp || key == LogicalKeyboardKey.audioVolumeDown) {
      if (event is KeyDownEvent) _trigger();
      return KeyEventResult.handled;
    }
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.arrowLeft) {
      _step(-1);
    } else if (key == LogicalKeyboardKey.arrowRight) {
      _step(1);
    } else if (event is KeyRepeatEvent) {
      return KeyEventResult.ignored;
    } else if (key == LogicalKeyboardKey.space) {
      _trigger();
    } else if (key == LogicalKeyboardKey.keyR) {
      _record();
    } else if (key == LogicalKeyboardKey.keyP) {
      _app.preferences.peaking = !_app.preferences.peaking;
    } else if (key == LogicalKeyboardKey.keyZ) {
      _app.preferences.zebra = _app.preferences.zebra == 0 ? 95 : 0;
    } else if (key == LogicalKeyboardKey.keyG) {
      unawaited(GalleryScreen.show(context, _app));
    } else if (key == LogicalKeyboardKey.keyV) {
      setState(() => _isClean = !_isClean);
    } else if (key == LogicalKeyboardKey.escape && (_isPanelOpen || _isClean)) {
      setState(() => _isPanelOpen = _isClean = false);
    } else {
      final digit = int.tryParse(key.keyLabel) ?? 0;
      if (digit < 1 || digit > _Tool.values.length) return KeyEventResult.ignored;
      _choose(_Tool.values[digit - 1]);
    }
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    _camera.removeListener(_trackRecording);
    unawaited(_notices.cancel());
    _hideNotice?.cancel();
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    unawaited(SystemChrome.setPreferredOrientations(const []));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
    autofocus: true,
    onKeyEvent: _onKey,
    child: Stack(
      children: [
        SafeArea(
          child: LayoutBuilder(
            builder: (context, box) {
              if (_isClean) return _clean();
              if (box.maxWidth >= 980 && box.maxHeight >= 560) return _desk();
              return box.maxWidth > box.maxHeight ? _landscape(box) : _portrait(box);
            },
          ),
        ),
        // The tally lamp: impossible to miss, even from across the room.
        IgnorePointer(
          child: ListenableBuilder(
            listenable: _camera,
            builder: (context, _) => AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              decoration: BoxDecoration(
                border: _camera.isRecording ? Border.all(color: Tone.record, width: 5) : null,
              ),
            ),
          ),
        ),
      ],
    ),
  );

  // Layouts

  /// Tablets and computers: everything visible at once.
  Widget _desk() => Row(
    children: [
      Expanded(
        child: Column(
          children: [
            _StatusBar(_app, _recordingTime),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: _picture(),
              ),
            ),
            Center(heightFactor: 1, child: _assists()),
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 72),
              child: Center(heightFactor: 1, child: _editor()),
            ),
            Row(
              children: [
                Expanded(child: _strip()),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 20, 12),
                  child: Row(spacing: 14, children: [_photos(), _sideTrigger(), _mainTrigger()]),
                ),
              ],
            ),
          ],
        ),
      ),
      SizedBox(
        width: 360,
        child: SettingsPanel(key: _panelKey, controller: _app, initialTopic: _panelTopic),
      ),
    ],
  );

  /// A phone held sideways, as on a rig: the picture gets the whole height and the controls
  /// float over its edges, with the large button under the right thumb.
  Widget _landscape(BoxConstraints box) => Row(
    children: [
      Expanded(
        child: Stack(
          fit: StackFit.expand,
          children: [
            _picture(zoomAxis: Axis.vertical),
            Align(
              alignment: Alignment.topCenter,
              child: _StatusBar(_app, _recordingTime, isOverlay: true),
            ),
            Positioned(
              left: 8,
              top: 40,
              bottom: _isPanelOpen ? 8 : (_isEditorOpen ? 122 : 58),
              child: Center(child: _assists(isOverlay: true)),
            ),
            // The panel lists the same settings, with room to read them.
            if (!_isPanelOpen)
              Align(
                alignment: Alignment.bottomCenter,
                child: Container(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.bottomCenter,
                      end: Alignment.topCenter,
                      colors: [
                        const Color(0xD9101010),
                        Color(_isEditorOpen ? 0xD9101010 : 0xB3101010),
                        const Color(0x00101010),
                      ],
                      stops: const [0, 0.75, 1],
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_isEditorOpen)
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.only(left: 56, top: 14),
                          constraints: BoxConstraints(maxHeight: box.maxHeight * 0.45),
                          child: _editor(),
                        )
                      else
                        const SizedBox(height: 10),
                      _strip(onChoose: _chooseSideways, showsSelection: _isEditorOpen),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
      if (_isPanelOpen)
        SizedBox(width: 340, child: _panel())
      else
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              IconTap(Icons.tune, label: tr('All settings'), onTap: () => _openPanel(null)),
              _cleanButton(),
              _sideTrigger(),
              _mainTrigger(),
              _photos(),
            ],
          ),
        ),
    ],
  );

  /// A phone held upright: picture on top, controls within reach of one thumb.
  Widget _portrait(BoxConstraints box) => Column(
    children: [
      _StatusBar(_app, _recordingTime),
      ConstrainedBox(
        constraints: BoxConstraints(maxHeight: box.maxHeight * 0.5),
        child: _picture(isTight: true),
      ),
      if (_isPanelOpen) ...[
        const SizedBox(height: 8),
        Expanded(child: _panel()),
      ] else ...[
        _assists(),
        Expanded(
          child: Center(child: SingleChildScrollView(child: _editor())),
        ),
        Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: _strip(columns: 4)),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _photos(),
              _sideTrigger(),
              _mainTrigger(),
              _cleanButton(),
              IconTap(Icons.tune, label: tr('All settings'), onTap: () => _openPanel(null)),
            ],
          ),
        ),
      ],
    ],
  );

  /// For framing, or for someone else to watch.
  Widget _clean() => Stack(
    fit: StackFit.expand,
    children: [
      _picture(zoomAxis: null),
      Positioned(
        top: 10,
        right: 10,
        child: Row(
          spacing: 10,
          children: [
            ?_turnButton(),
            OverlayTap(
              Icons.fullscreen_exit,
              label: tr('Show the controls'),
              onTap: () => setState(() => _isClean = false),
            ),
          ],
        ),
      ),
    ],
  );

  /// Turns the screen even when the phone's own rotation is off, and keeps it there.
  /// Leaving the camera gives the choice back to the phone.
  void _turn({required bool sideways}) => unawaited(
    SystemChrome.setPreferredOrientations(
      sideways
          ? const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]
          : const [DeviceOrientation.portraitUp],
    ),
  );

  void _openPanel(String? topic) => setState(() {
    _isPanelOpen = true;
    _panelTopic = topic;
    _panelKey = UniqueKey();
  });

  // Parts

  Widget _panel() => SettingsPanel(
    key: _panelKey,
    controller: _app,
    initialTopic: _panelTopic,
    onClose: () => setState(() => _isPanelOpen = false),
  );

  Widget _assists({bool isOverlay = false}) => AssistBar(
    _app.preferences,
    isOverlay: isOverlay,
    onMore: () => _openPanel(SettingsPanel.monitor),
  );

  Widget _cleanButton() => IconTap(
    Icons.fullscreen,
    label: tr('Only the picture'),
    onTap: () => setState(() => _isClean = true),
  );

  Widget _photos() => _LatestPhoto(_app, onTap: () => unawaited(GalleryScreen.show(context, _app)));

  /// Only for phones: a computer has nothing to turn, and tablets do not let apps decide.
  Widget? _turnButton() {
    final isMobile =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS);
    final size = MediaQuery.sizeOf(context);
    if (!isMobile || size.shortestSide >= 600) return null;
    final isUpright = size.height >= size.width;
    return OverlayTap(
      Icons.screen_rotation,
      label: tr(isUpright ? 'Turn sideways' : 'Turn upright'),
      onTap: () => _turn(sideways: isUpright),
    );
  }

  /// [isTight] leaves no empty space above and below the picture.
  Widget _picture({bool isTight = false, Axis? zoomAxis = Axis.horizontal}) => Stack(
    alignment: Alignment.center,
    children: [
      Viewfinder(
        live: _app.live!,
        camera: _camera,
        preferences: _app.preferences,
        isTight: isTight,
        onFocus: (x, y) => unawaited(_app.act((camera) => camera.focusAt(x, y))),
        onZoom: _zoom,
        onExposure: _expose,
      ),
      // The picture goes dark for an instant when a photo is taken.
      Positioned.fill(
        child: IgnorePointer(
          child: AnimatedOpacity(
            opacity: _isBlinking ? 1 : 0,
            duration: const Duration(milliseconds: 70),
            onEnd: () => setState(() => _isBlinking = false),
            child: const ColoredBox(color: Color(0xCC000000)),
          ),
        ),
      ),
      if (zoomAxis != null)
        Positioned(
          bottom: zoomAxis == Axis.horizontal ? 10 : null,
          right: zoomAxis == Axis.vertical ? 10 : null,
          child: _ZoomControl(_camera, axis: zoomAxis, onZoom: _zoom),
        ),
      if (zoomAxis != null)
        if (_turnButton() case final button?)
          Positioned(
            right: 10,
            top: zoomAxis == Axis.vertical ? 46 : null,
            bottom: zoomAxis == Axis.horizontal ? 10 : null,
            child: button,
          ),
      if (_notice case final notice?) Positioned(top: 48, child: _NoticeBubble(notice)),
    ],
  );

  Widget _strip({int? columns, void Function(_Tool tool)? onChoose, bool showsSelection = true}) =>
      ListenableBuilder(
        listenable: Listenable.merge([_camera, _app.writer]),
        builder: (context, _) {
          final cells = [
            for (final tool in _Tool.values)
              Expanded(child: _cell(tool, onChoose ?? _choose, showsSelection && tool == _tool)),
          ];
          if (columns == null) return Row(children: cells);
          return Column(
            children: [
              for (var i = 0; i < cells.length; i += columns)
                Row(children: cells.sublist(i, i + columns)),
            ],
          );
        },
      );

  Widget _cell(_Tool tool, void Function(_Tool tool) onChoose, bool isSelected) {
    final code = tool.code;
    final value = _app.writer?[code];
    final property = _camera[code];
    final canChange = property != null && choicesFor(property).isNotEmpty;
    // In Kelvin mode the number says more than the mode's name.
    final text = switch (tool) {
      _Tool.whiteBalance when value == 0x8012 => infoFor(
        Prop.colorTemperature,
      ).describe(_app.writer?[Prop.colorTemperature] ?? 0),
      _ => value == null ? '--' : tr(infoFor(code).describe(value)),
    };
    return Pressable(
      label: '${tr(tool.label)}, $text',
      selected: isSelected,
      onTap: () => onChoose(tool),
      radius: 12,
      child: Container(
        height: 56,
        margin: const EdgeInsets.all(1),
        decoration: BoxDecoration(
          color: isSelected ? Tone.raised : null,
          borderRadius: BorderRadius.circular(12),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 5),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(tr(tool.label), style: Type.label.copyWith(fontSize: 13)),
            ),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                text,
                style: Type.reading.copyWith(
                  color: isSelected
                      ? Tone.accent
                      : canChange
                      ? Tone.text
                      : Tone.muted,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _editor() {
    Widget setting(int code) => SettingEditor(code, controller: _app, isSingleLine: true);
    return switch (_tool) {
      _Tool.mode => ListenableBuilder(
        listenable: _camera,
        builder: (context, _) {
          final property = _camera[Prop.exposureProgram];
          if (property != null && property.writable) return setting(Prop.exposureProgram);
          return Padding(
            padding: const EdgeInsets.all(14),
            child: Text(tr('Change the shooting mode on the camera'), style: Type.label),
          );
        },
      ),
      _Tool.whiteBalance => ListenableBuilder(
        listenable: _app.writer!,
        builder: (context, _) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_app.writer?[Prop.whiteBalance] == 0x8012) setting(Prop.colorTemperature),
            setting(Prop.whiteBalance),
          ],
        ),
      ),
      _Tool.focus => SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            setting(Prop.focusMode),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: LensControls(controller: _app),
            ),
          ],
        ),
      ),
      _ => setting(_tool.code),
    };
  }

  /// Follows the camera: REC in the movie modes, shutter in the photo modes.
  Widget _mainTrigger() => _triggerFor(isMain: true, size: 78);

  /// The other one, smaller.
  Widget _sideTrigger() => _triggerFor(isMain: false, size: 50);

  Widget _triggerFor({required bool isMain, required double size}) => ListenableBuilder(
    listenable: _camera,
    builder: (context, _) => _camera.isMovieMode == isMain
        ? TriggerButton.record(
            label: tr(_camera.isRecording ? 'Stop recording' : 'Record'),
            size: size,
            isActive: _camera.isRecording,
            onTap: _record,
          )
        : TriggerButton.photo(label: tr('Take photo'), size: size, onTap: _photo),
  );
}

/// The last photo, as in every phone camera: tap to open the gallery. A ring shows a photo on
/// its way from the camera.
class _LatestPhoto extends StatelessWidget {
  const _LatestPhoto(this.controller, {required this.onTap});

  final AppController controller;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tr('Gallery'),
    child: Pressable(
      label: tr('Gallery'),
      onTap: onTap,
      radius: 14,
      child: SizedBox.square(
        dimension: 52,
        child: ListenableBuilder(
          listenable: Listenable.merge([controller.gallery, controller.camera?.transfer]),
          builder: (context, _) {
            final photo = controller.gallery.latest;
            final transfer = controller.camera?.transfer.value;
            return Stack(
              fit: StackFit.expand,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 200),
                    child: photo == null
                        ? const ColoredBox(
                            key: ValueKey('none'),
                            color: Tone.raised,
                            child: Center(child: Icon(Icons.photo_library_outlined, size: 24)),
                          )
                        : SizedBox.expand(key: ValueKey(photo.id), child: PhotoTile(photo)),
                  ),
                ),
                if (transfer != null)
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Tone.scrim,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: CircularProgressIndicator(
                      value: transfer == 0 ? null : transfer,
                      strokeWidth: 3.5,
                      color: Tone.accent,
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    ),
  );
}

/// Hold W or T to zoom, for as long as the finger stays down.
class _ZoomControl extends StatelessWidget {
  const _ZoomControl(this.camera, {required this.axis, required this.onZoom});

  final SonyCamera camera;
  final Axis axis;
  final ValueChanged<int> onZoom;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: camera,
    builder: (context, _) {
      final factor = camera.zoomFactor;
      final parts = [
        _end('W', tr('Zoom out'), -1),
        if (factor != null && factor > 1)
          Text('${factor.toStringAsFixed(1)}×', style: Type.reading.copyWith(fontSize: 15)),
        _end('T', tr('Zoom in'), 1),
      ];
      return AnimatedOpacity(
        opacity: camera.canZoom ? 1 : 0.55,
        duration: const Duration(milliseconds: 150),
        child: DecoratedBox(
          decoration: BoxDecoration(color: Tone.scrim, borderRadius: BorderRadius.circular(24)),
          child: Flex(
            direction: axis,
            mainAxisSize: MainAxisSize.min,
            // Tele sits on top, as if pushing the lens away.
            children: axis == Axis.vertical ? parts.reversed.toList() : parts,
          ),
        ),
      );
    },
  );

  Widget _end(String letter, String label, int direction) => Tooltip(
    message: label,
    child: Pressable(
      label: label,
      radius: 24,
      onHold: (down) => onZoom(down ? direction : 0),
      child: SizedBox.square(
        dimension: 46,
        child: Center(
          child: Text(letter, style: Type.body.copyWith(fontWeight: FontWeight.w700)),
        ),
      ),
    ),
  );
}

class _NoticeBubble extends StatelessWidget {
  const _NoticeBubble(this.notice);

  final Notice notice;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Container(
      constraints: const BoxConstraints(maxWidth: 340),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      decoration: BoxDecoration(
        color: const Color(0xE6262626),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Text.rich(
        textAlign: TextAlign.center,
        TextSpan(
          text: tr(notice.text),
          style: Type.body.copyWith(color: notice.isProblem ? Tone.accent : Tone.text),
          children: [
            if (notice.detail case final detail?)
              TextSpan(
                text: '  ${tr(detail)}',
                style: const TextStyle(color: Tone.muted),
              ),
          ],
        ),
      ),
    ),
  );
}

/// Link quality, recording time, card and battery.
class _StatusBar extends StatelessWidget {
  const _StatusBar(this.controller, this.recordingTime, {this.isOverlay = false});

  final AppController controller;
  final Stopwatch recordingTime;
  final bool isOverlay;

  @override
  Widget build(BuildContext context) {
    final camera = controller.camera;
    final live = controller.live;
    if (camera == null || live == null) return const SizedBox.shrink();
    return Container(
      height: 44,
      padding: const EdgeInsets.fromLTRB(4, 0, 14, 0),
      decoration: isOverlay
          ? const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xB3101010), Color(0x00101010)],
              ),
            )
          : null,
      child: ListenableBuilder(
        listenable: Listenable.merge([camera, live]),
        builder: (context, _) {
          final battery = camera[Prop.batteryLevel]?.intValue ?? -1;
          final shots = camera[Prop.cardShots]?.intValue;
          final minutes = (camera[Prop.cardSeconds]?.intValue ?? 0) ~/ 60;
          return DefaultTextStyle.merge(
            style: Type.reading.copyWith(fontSize: 15, color: Tone.text),
            child: Row(
              spacing: 12,
              children: [
                IconTap(Icons.close, label: tr('Disconnect'), onTap: controller.leave),
                Expanded(
                  child: Tooltip(
                    message: tr('Pictures per second, and time from request to screen'),
                    child: Pressable(
                      label: '${camera.linkLabel}, ${live.fps.round()} fps, ${live.delay} ms',
                      onTap: () => unawaited(SpeedSheet.show(context, controller)),
                      child: Container(
                        height: 44,
                        alignment: Alignment.centerLeft,
                        child: Text.rich(
                          TextSpan(
                            text: camera.linkLabel,
                            children: [
                              TextSpan(
                                text: '   ${live.fps.round()} fps   ${live.delay} ms',
                                style: const TextStyle(color: Tone.muted),
                              ),
                            ],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ),
                ),
                if (camera.isRecording)
                  _RecordingTime(recordingTime)
                else if (camera.isMovieMode && minutes > 0)
                  Text('$minutes min')
                else if (shots != null)
                  Text('$shots ${tr('photos')}'),
                if (battery >= 0) _Battery(battery),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _Battery extends StatelessWidget {
  const _Battery(this.percent);

  final int percent;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 5,
    children: [
      Text('$percent%'),
      Container(
        width: 24,
        height: 12,
        padding: const EdgeInsets.all(1.5),
        decoration: BoxDecoration(
          border: Border.all(color: Tone.muted),
          borderRadius: BorderRadius.circular(3.5),
        ),
        child: FractionallySizedBox(
          alignment: Alignment.centerLeft,
          widthFactor: percent.clamp(5, 100) / 100,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: percent <= 15 ? Tone.record : Tone.text,
              borderRadius: BorderRadius.circular(1.5),
            ),
          ),
        ),
      ),
    ],
  );
}

class _RecordingTime extends StatefulWidget {
  const _RecordingTime(this.stopwatch);

  final Stopwatch stopwatch;

  @override
  State<_RecordingTime> createState() => _RecordingTimeState();
}

class _RecordingTimeState extends State<_RecordingTime> {
  late final Timer _timer = Timer.periodic(
    const Duration(milliseconds: 500),
    (_) => setState(() {}),
  );

  @override
  void initState() {
    super.initState();
    _timer; // Starts it.
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final seconds = widget.stopwatch.elapsed.inSeconds;
    String two(int value) => '$value'.padLeft(2, '0');
    return Text(
      'REC ${two(seconds ~/ 60)}:${two(seconds % 60)}',
      style: const TextStyle(color: Tone.record, fontWeight: FontWeight.w700),
    );
  }
}
