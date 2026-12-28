import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/controller.dart';
import '../app/links.dart';
import '../app/preferences.dart';
import '../transport/wifi_transport.dart';
import 'controls.dart';
import 'gallery_screen.dart';
import 'link_picture.dart';
import 'strings.dart';
import 'theme.dart';

/// Where the app starts: connect the camera, or look at the photos.
class HomeScreen extends StatefulWidget {
  const HomeScreen({required this.controller, super.key});

  final AppController controller;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  bool _showsGallery = false;

  void _show({required bool gallery}) => setState(() => _showsGallery = gallery);

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_showsGallery,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _show(gallery: false);
    },
    child: Column(
      children: [
        Expanded(
          child: _showsGallery
              ? GalleryScreen(controller: widget.controller)
              : _ConnectPage(widget.controller, onGallery: () => _show(gallery: true)),
        ),
        Container(
          decoration: const BoxDecoration(
            color: Tone.panel,
            border: Border(top: BorderSide(color: Tone.line)),
          ),
          child: SafeArea(
            top: false,
            child: Row(
              children: [
                _tab(Icons.photo_camera, tr('Camera'), gallery: false),
                _tab(Icons.photo_library, tr('Gallery'), gallery: true),
              ],
            ),
          ),
        ),
      ],
    ),
  );

  Widget _tab(IconData icon, String label, {required bool gallery}) {
    final isSelected = gallery == _showsGallery;
    final color = isSelected ? Tone.accent : Tone.muted;
    return Expanded(
      child: Pressable(
        label: label,
        selected: isSelected,
        onTap: () => _show(gallery: gallery),
        child: SizedBox(
          height: 62,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: 3,
            children: [
              Icon(icon, size: 24, color: color),
              Text(label, style: Type.label.copyWith(color: color)),
            ],
          ),
        ),
      ),
    );
  }
}

class _ConnectPage extends StatefulWidget {
  const _ConnectPage(this.controller, {required this.onGallery});

  final AppController controller;
  final VoidCallback onGallery;

  @override
  State<_ConnectPage> createState() => _ConnectPageState();
}

class _ConnectPageState extends State<_ConnectPage> {
  final _host = TextEditingController();

  AppController get _app => widget.controller;
  Link get _link => Link.named(_app.preferences.lastLink);

  void _choose(Link link) => setState(() => _app.preferences.lastLink = link.name);

  void _connect() => switch (_link) {
    Link.usb => unawaited(_app.connectUsb()),
    Link.wifi => unawaited(_app.connectWifi(_host.text)),
    Link.bluetooth => _app.openRemote(),
  };

  @override
  void dispose() {
    _host.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    bottom: false,
    child: LayoutBuilder(
      builder: (context, box) {
        final isWide = box.maxWidth >= 720;
        final isFound = _link == Link.usb && _app.usb == UsbStatus.ready;
        final picture = LinkPicture(
          link: _link,
          isFound: isFound,
          isConnecting: _app.stage == Stage.connecting,
        );
        return SingleChildScrollView(
          padding: EdgeInsets.symmetric(horizontal: isWide ? 48 : 20, vertical: 12),
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: isWide ? 1080 : 520),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _header(),
                  if (isWide)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 24),
                      child: Row(
                        spacing: 56,
                        children: [
                          Expanded(flex: 6, child: picture),
                          Expanded(flex: 5, child: _connection(isFound)),
                        ],
                      ),
                    )
                  else ...[
                    const SizedBox(height: 16),
                    picture,
                    const SizedBox(height: 24),
                    _connection(isFound),
                  ],
                  _recent(),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );

  Widget _header() => Row(
    children: [
      Container(
        width: 11,
        height: 24,
        decoration: BoxDecoration(color: Tone.record, borderRadius: BorderRadius.circular(3)),
      ),
      const SizedBox(width: 10),
      const Expanded(child: Text('Lensmote', style: Type.display)),
      IconTap(
        Icons.language,
        label: tr('Language'),
        onTap: () => _sheet(context, (_) => _Languages(_app)),
      ),
    ],
  );

  Widget _connection(bool isFound) {
    final isBusy = _app.stage == Stage.connecting;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(_title(isBusy), style: Type.display),
        const SizedBox(height: 6),
        Text(_offers, style: Type.body.copyWith(color: Tone.muted)),
        if (_app.problem case final problem?) ...[
          const SizedBox(height: 14),
          Semantics(
            liveRegion: true,
            child: Text(tr(problem), style: Type.body.copyWith(color: Tone.accent)),
          ),
          if (_app.problemDetails.isNotEmpty) _ProblemDetails(_app.problemDetails),
        ],
        const SizedBox(height: 20),
        _LinkPicker(_link, onChoose: isBusy ? null : _choose),
        const SizedBox(height: 12),
        PrimaryButton(
          tr(
            isBusy
                ? 'Connecting…'
                : _link == Link.bluetooth
                ? 'Open remote'
                : 'Connect',
          ),
          isBusy: isBusy,
          onTap: _connect,
        ),
        const SizedBox(height: 4),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          children: [
            _TextTap(
              tr('How to set up the camera'),
              onTap: () => _sheet(context, (_) => _Setup(_app.preferences, _link, _host)),
            ),
            _TextTap(tr('Try it without a camera'), onTap: isBusy ? null : _app.startDemo),
          ],
        ),
      ],
    );
  }

  String _title(bool isBusy) {
    if (isBusy) return tr('Connecting…');
    return switch ((_link, _app.usb)) {
      (Link.usb, UsbStatus.ready) => tr('Camera found'),
      (Link.usb, UsbStatus.wrongMode) => tr('Camera found, but PC Remote is off'),
      (Link.usb, UsbStatus.nothing) => tr('Plug the camera in'),
      (Link.wifi, _) => tr('Join the camera’s Wi-Fi'),
      (Link.bluetooth, _) => tr('Your phone as a remote'),
    };
  }

  String get _offers => tr(switch (_link) {
    Link.usb => 'Picture, every setting, shutter and REC. The shortest delay.',
    Link.wifi => 'Picture and settings without a cable, with a little more delay.',
    Link.bluetooth =>
      'Shutter, REC, focus and zoom. Sony sends no picture and no settings this way.',
  });

  /// The last photos, one tap away.
  Widget _recent() => ListenableBuilder(
    listenable: _app.gallery,
    builder: (context, _) {
      final photos = _app.gallery.photos.take(12).toList();
      if (photos.isEmpty) return const SizedBox(height: 12);
      return Padding(
        padding: const EdgeInsets.only(top: 20, bottom: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 10,
          children: [
            Text(tr('Latest photos'), style: Type.label),
            SizedBox(
              height: 84,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: photos.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (_, index) => Pressable(
                  label: photos[index].name,
                  onTap: widget.onGallery,
                  radius: 12,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: SizedBox.square(dimension: 84, child: PhotoTile(photos[index])),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
}

Future<void> _sheet(BuildContext context, WidgetBuilder content) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  backgroundColor: Tone.panel,
  constraints: const BoxConstraints(maxWidth: 620),
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
  ),
  builder: (context) => SafeArea(
    // The sheet sits in the middle, away from a camera notch at the side.
    left: false,
    right: false,
    child: Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 22, 20, 20),
        child: content(context),
      ),
    ),
  ),
);

class _TextTap extends StatelessWidget {
  const _TextTap(this.text, {required this.onTap});

  final String text;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    label: text,
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 2),
      child: Text(
        text,
        style: Type.body.copyWith(
          decoration: TextDecoration.underline,
          decorationColor: Tone.muted,
        ),
      ),
    ),
  );
}

class _LinkPicker extends StatelessWidget {
  const _LinkPicker(this.selected, {required this.onChoose});

  final Link selected;
  final ValueChanged<Link>? onChoose;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(4),
    decoration: BoxDecoration(color: Tone.panel, borderRadius: BorderRadius.circular(16)),
    child: Row(
      children: [
        for (final link in Link.values)
          Expanded(
            child: Pressable(
              label: link.label,
              selected: link == selected,
              onTap: onChoose == null ? null : () => onChoose!(link),
              radius: 12,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                height: 48,
                decoration: BoxDecoration(
                  color: link == selected ? Tone.line : Tone.panel,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  spacing: 7,
                  children: [
                    Icon(switch (link) {
                      Link.usb => Icons.usb,
                      Link.wifi => Icons.wifi,
                      Link.bluetooth => Icons.bluetooth,
                    }, size: 20),
                    Flexible(
                      child: Text(
                        link.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Type.body,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

/// The technical log of a failed connection: hidden until asked for, one tap to copy.
class _ProblemDetails extends StatefulWidget {
  const _ProblemDetails(this.text);

  final String text;

  @override
  State<_ProblemDetails> createState() => _ProblemDetailsState();
}

class _ProblemDetailsState extends State<_ProblemDetails> {
  bool _isOpen = false;
  bool _copied = false;

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.text));
    if (mounted) setState(() => _copied = true);
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            Choice(
              tr('Technical details'),
              selected: _isOpen,
              onTap: () => setState(() => _isOpen = !_isOpen),
            ),
            Choice(tr(_copied ? 'Copied' : 'Copy'), onTap: _copy),
          ],
        ),
        if (_isOpen) Text(widget.text, style: Type.label),
      ],
    ),
  );
}

const _usbSteps = [
  'MENU → Network → Smartphone Connect → Smartphone Connection: Off',
  'MENU → Network → PC Remote Function → PC Remote: On',
  'In the same menu, PC Remote Cnct Method: USB',
  'Still Img. Save Dest.: PC+Camera, to keep photos on both sides',
  'MENU → Setup → USB Power Supply: Off, so the camera does not drain the phone',
  'Use a USB-C cable that carries data, not a charge-only one',
];

const _bluetoothSteps = [
  'MENU → Network → Bluetooth Settings → Bluetooth Function: On',
  'MENU → Network → Bluetooth Rmt Ctrl: On',
  'Bluetooth Settings → Pairing, then choose the camera in Lensmote',
  'Confirm on the camera and on this device',
];

const _wifiSteps = [
  'MENU → Network → Smartphone Connect → Smartphone Connection: Off',
  'MENU → Network → PC Remote Function → PC Remote: On',
  'In the same menu, PC Remote Cnct Method: Wi-Fi Direct',
  'Open Wi-Fi Direct Info. and join that network from this device',
  'If the camera offers Wi-Fi Frequency Band in the Wi-Fi settings, 5 GHz is faster',
];

class _Setup extends StatelessWidget {
  const _Setup(this.preferences, this.link, this.host);

  final Preferences preferences;
  final Link link;
  final TextEditingController host;

  @override
  Widget build(BuildContext context) {
    final steps = switch (link) {
      Link.usb => _usbSteps,
      Link.wifi => _wifiSteps,
      Link.bluetooth => _bluetoothSteps,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(link.label, style: Type.display),
        const SizedBox(height: 16),
        for (final (index, step) in steps.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 28,
                  child: Text('${index + 1}', style: Type.body.copyWith(color: Tone.accent)),
                ),
                Expanded(child: Text(tr(step), style: Type.body)),
              ],
            ),
          ),
        if (link == Link.wifi) ...[
          const SizedBox(height: 6),
          ListenableBuilder(
            listenable: preferences,
            builder: (context, _) => Pressable(
              label: tr('Fast Wi-Fi'),
              selected: preferences.quickWifi,
              onTap: () => preferences.quickWifi = !preferences.quickWifi,
              child: Row(
                spacing: 16,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(tr('Fast Wi-Fi'), style: Type.body),
                        Text(
                          tr(
                            'Lighter live view and 2 MP photo copies. Originals stay on the camera card.',
                          ),
                          style: Type.label,
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    preferences.quickWifi ? Icons.toggle_on : Icons.toggle_off,
                    size: 44,
                    color: preferences.quickWifi ? Tone.accent : Tone.muted,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: host,
            keyboardType: TextInputType.url,
            autocorrect: false,
            style: Type.body,
            decoration: InputDecoration(
              labelText: tr('Camera address, only on a shared network'),
              hintText: WifiTransport.defaultHost,
              labelStyle: Type.label,
              hintStyle: Type.body.copyWith(color: Tone.muted),
              enabledBorder: const UnderlineInputBorder(borderSide: BorderSide(color: Tone.muted)),
              focusedBorder: const UnderlineInputBorder(
                borderSide: BorderSide(color: Tone.accent, width: 2),
              ),
            ),
          ),
        ],
        const SizedBox(height: 16),
        Choice(tr('Close'), onTap: () => Navigator.of(context).pop()),
      ],
    );
  }
}

class _Languages extends StatelessWidget {
  const _Languages(this.controller);

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final chosen = controller.preferences.language;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tr('Language'), style: Type.display),
        const SizedBox(height: 10),
        for (final (code, name) in [
          (null, tr('Same as this device')),
          for (final MapEntry(:key, :value) in languageNames.entries) (key, value),
        ])
          Pressable(
            label: name,
            selected: code == chosen,
            onTap: () {
              Navigator.of(context).pop();
              controller.preferences.language = code;
            },
            child: SizedBox(
              height: 50,
              child: Row(
                children: [
                  Expanded(child: Text(name, style: Type.body.copyWith(fontSize: 18))),
                  if (code == chosen) const Icon(Icons.check, color: Tone.accent),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
