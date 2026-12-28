import 'dart:async';

import 'package:flutter/material.dart';

import '../app/controller.dart';
import '../remote/ble_remote.dart';
import 'controls.dart';
import 'strings.dart';
import 'theme.dart';

/// The phone as a Bluetooth remote: large buttons, usable without looking.
class RemoteScreen extends StatefulWidget {
  const RemoteScreen({required this.controller, super.key});

  final AppController controller;

  @override
  State<RemoteScreen> createState() => _RemoteScreenState();
}

class _RemoteScreenState extends State<RemoteScreen> {
  late final BleRemote _remote = widget.controller.remote!;

  @override
  void initState() {
    super.initState();
    _remote.addListener(_remember);
  }

  void _remember() {
    if (_remote.state == RemoteState.ready) {
      widget.controller.preferences.remoteAddress = _remote.address;
    }
  }

  @override
  void dispose() {
    _remote.removeListener(_remember);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _remote,
    builder: (context, _) => Container(
      foregroundDecoration: BoxDecoration(
        border: _remote.isRecording ? Border.all(color: Tone.record, width: 5) : null,
      ),
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 20, 6),
              child: Row(
                children: [
                  IconTap(Icons.arrow_back, label: tr('Back'), onTap: widget.controller.leave),
                  const SizedBox(width: 4),
                  Expanded(child: Text(_status, style: Type.heading)),
                  if (_remote.isFocused)
                    Text(tr('In focus'), style: Type.body.copyWith(color: Tone.sharp)),
                ],
              ),
            ),
            Expanded(
              child: _remote.state == RemoteState.ready ? _Buttons(_remote) : _Search(_remote),
            ),
          ],
        ),
      ),
    ),
  );

  String get _status => switch (_remote.state) {
    RemoteState.ready => tr(_remote.isRecording ? 'Recording' : 'Connected'),
    RemoteState.searching => tr('Looking for cameras'),
    RemoteState.connecting => tr('Connecting…'),
    RemoteState.pairing => tr('Confirm on the camera'),
    RemoteState.off => tr('Not connected'),
  };
}

class _Search extends StatelessWidget {
  const _Search(this.remote);

  final BleRemote remote;

  @override
  Widget build(BuildContext context) {
    final problem = switch (remote.problem) {
      RemoteProblem.bluetoothOff => 'Turn on Bluetooth on this device, then try again.',
      RemoteProblem.noPermission => 'Lensmote needs the Bluetooth permission to find the camera.',
      RemoteProblem.pairingFailed =>
        'Pairing failed. Open Bluetooth Settings → Pairing on the camera and try again. If it was paired before, remove it from the Bluetooth settings of this device first.',
      RemoteProblem.remoteDisabled =>
        'The camera refused the remote. Turn on Bluetooth Rmt Ctrl in its Network menu.',
      RemoteProblem.connectionLost => 'The camera is out of range or switched off.',
      null => null,
    };
    final isBusy = remote.state == RemoteState.connecting || remote.state == RemoteState.pairing;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      children: [
        if (problem != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Text(tr(problem), style: Type.body.copyWith(color: Tone.accent)),
          ),
        if (remote.state == RemoteState.searching) ...[
          Text(
            tr('On the camera, open MENU → Network → Bluetooth Settings → Pairing.'),
            style: Type.body.copyWith(color: Tone.muted),
          ),
          const SizedBox(height: 16),
          for (final camera in remote.cameras)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Pressable(
                label: camera.name,
                onTap: () => unawaited(remote.connect(camera.address)),
                child: Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: Tone.panel,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      Expanded(child: Text(camera.name, style: Type.heading)),
                      if (camera.isPairing)
                        Text(tr('Ready to pair'), style: Type.body.copyWith(color: Tone.sharp)),
                    ],
                  ),
                ),
              ),
            ),
        ] else if (!isBusy)
          Align(
            alignment: Alignment.centerLeft,
            child: Choice(tr('Search again'), onTap: () => unawaited(remote.start())),
          )
        else
          Align(
            alignment: Alignment.centerLeft,
            child: Choice(tr('Choose another camera'), onTap: () => unawaited(remote.search())),
          ),
      ],
    );
  }
}

class _Buttons extends StatelessWidget {
  const _Buttons(this.remote);

  final BleRemote remote;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final isWide = box.maxWidth > box.maxHeight;
      final size = (box.biggest.shortestSide * 0.36).clamp(96.0, 180.0);
      final triggers = Flex(
        direction: isWide ? Axis.horizontal : Axis.vertical,
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          TriggerButton.record(
            label: tr(remote.isRecording ? 'Stop recording' : 'Record'),
            size: size,
            isActive: remote.isRecording,
            onTap: () => unawaited(remote.click(RemoteButton.record)),
          ),
          TriggerButton.photo(
            label: tr('Take photo'),
            size: size,
            onTap: () => unawaited(remote.takePhoto()),
          ),
        ],
      );
      final extras = Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          spacing: 10,
          children: [
            _pair(_hold('AF', RemoteButton.autofocus), _hold('C1', RemoteButton.custom1)),
            _pair(
              _hold(tr('Zoom W'), RemoteButton.zoomWide),
              _hold(tr('Zoom T'), RemoteButton.zoomTele),
            ),
            _pair(
              _hold(tr('Focus nearer'), RemoteButton.focusNear),
              _hold(tr('Focus farther'), RemoteButton.focusFar),
            ),
          ],
        ),
      );
      return isWide
          ? Row(
              children: [
                Expanded(child: extras),
                Expanded(child: triggers),
              ],
            )
          : Column(
              children: [
                Expanded(child: Center(child: triggers)),
                extras,
              ],
            );
    },
  );

  Widget _pair(Widget left, Widget right) => Row(
    spacing: 10,
    children: [
      Expanded(child: left),
      Expanded(child: right),
    ],
  );

  Widget _hold(String text, RemoteButton button) => Pressable(
    label: text,
    onHold: (down) => down ? remote.press(button) : remote.release(button),
    child: Container(
      height: 60,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: Tone.raised, borderRadius: BorderRadius.circular(10)),
      child: Text(text, style: Type.body.copyWith(fontSize: 18)),
    ),
  );
}
