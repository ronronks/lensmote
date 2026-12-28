import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../ptp/transport.dart';
import '../remote/ble_remote.dart';
import '../sony/catalog.dart';
import '../sony/sony_camera.dart';
import '../transport/simulator.dart';
import '../transport/usb_transport.dart';
import '../transport/wifi_transport.dart';
import 'demo_scene.dart';
import 'gallery.dart';
import 'live_view.dart';
import 'platform.dart';
import 'preferences.dart';
import 'setting_writer.dart';
import 'speed_test.dart';

enum Stage { home, connecting, monitor, remote }

/// What is on the USB port, as far as the home screen cares.
enum UsbStatus { nothing, wrongMode, ready }

/// Owns the current connection and decides which screen is showing.
class AppController extends ChangeNotifier with WidgetsBindingObserver {
  AppController(this.preferences) {
    WidgetsBinding.instance.addObserver(this);
    unawaited(gallery.refresh());
    if (kIsWeb) return; // The browser build only has the demo.
    _deviceChanges = UsbTransport.deviceChanges.listen((_) => refreshUsb(connect: true));
    unawaited(refreshUsb(connect: true));
  }

  final Preferences preferences;
  final gallery = Gallery();
  StreamSubscription<void>? _deviceChanges;
  StreamSubscription<CapturedImage>? _images;

  Stage stage = Stage.home;
  UsbStatus usb = UsbStatus.nothing;
  SonyCamera? camera;
  LiveView? live;
  SettingWriter? writer;

  /// The latest speed test of this connection.
  SpeedTest? speedTest;
  BleRemote? remote;

  /// Shown once on the home screen: why the last connection failed or ended.
  String? problem;

  /// Technical details of [problem], to copy into a bug report. Empty when there are none.
  String problemDetails = '';

  /// Short messages for the monitor, such as a saved photo.
  final notices = StreamController<Notice>.broadcast();

  // USB

  Future<void> refreshUsb({bool connect = false}) async {
    List<UsbCamera> cameras;
    try {
      cameras = await UsbTransport.list();
    } on MissingPluginException {
      return;
    } on PlatformException {
      return;
    }
    final ready = cameras.where((camera) => camera.isPtp).firstOrNull;
    usb = switch ((ready, cameras.isEmpty)) {
      (_?, _) => UsbStatus.ready,
      (null, false) => UsbStatus.wrongMode,
      (null, true) => UsbStatus.nothing,
    };
    notifyListeners();
    // Opening the app by plugging the camera in already carries the permission.
    if (connect && stage == Stage.home && ready != null && ready.hasPermission) {
      await connectUsb();
    }
  }

  /// Tries twice: a camera that was just plugged in can leave the port and come back.
  Future<void> connectUsb() => _connect(attempts: 2, details: UsbTransport.trace, () async {
    final cameras = await UsbTransport.list();
    final target = cameras.where((camera) => camera.isPtp).firstOrNull;
    if (target == null) {
      throw TransportException(
        cameras.isEmpty
            ? 'No camera on the USB port'
            : 'The camera is connected but PC Remote is off',
      );
    }
    if (!target.hasPermission && !await UsbTransport.requestPermission(target)) {
      throw const TransportException('Lensmote needs permission to use the camera');
    }
    return UsbTransport.open(target);
  });

  // Wi-Fi

  /// Leave [host] empty to use the camera's own access point.
  Future<void> connectWifi(String host) => _connect(() async {
    final gateway = await Platform.useWifi().catchError((_) => null);
    final address = host.trim().isNotEmpty ? host.trim() : gateway ?? WifiTransport.defaultHost;
    return WifiTransport.connect(address, clientId: preferences.wifiIdentity);
  });

  Future<void> startDemo([PtpTransport? body]) =>
      _connect(() async => body ?? SimulatedCamera(renderScene: renderDemoScene));

  Future<SonyCamera> _openCamera(Future<PtpTransport> Function() open, int attempts) async {
    for (var attempt = 1; ; attempt++) {
      SonyCamera? next;
      try {
        next = SonyCamera(await open());
        await next.connect();
        return next;
      } catch (error) {
        await next?.close();
        // Without [next] the port itself said no, for example a denied permission.
        if (next == null || error is! TransportException || attempt >= attempts) rethrow;
        await Future<void>.delayed(const Duration(seconds: 1));
      }
    }
  }

  Future<void> _connect(
    Future<PtpTransport> Function() open, {
    int attempts = 1,
    Future<String> Function()? details,
  }) async {
    if (stage != Stage.home) return;
    problem = null;
    problemDetails = '';
    _show(Stage.connecting);
    try {
      final next = await _openCamera(open, attempts);
      next
        ..recall(preferences.borrowedFrom(next.model))
        ..onBorrowed = (borrowed) => preferences.rememberBorrowed(next.model, borrowed);
      if (next.isSlowLink && preferences.quickWifi) {
        await next.useQuickTransfers();
      } else {
        await next.giveBack();
      }
      if (!next.isSlowLink && preferences.lightUsb) await next.setLiveQuality(1);
      camera = next;
      speedTest = null;
      live = LiveView(next.readLiveView)..start();
      writer = SettingWriter(
        next,
        onRefused: (code) => notices.add(
          Notice('The camera kept its value', detail: infoFor(code).label, isProblem: true),
        ),
      );
      _images = next.images.listen(_save);
      unawaited(next.lost.then((_) => _onLost(next)));
      unawaited(Platform.keepAwake(true));
      _show(Stage.monitor);
    } catch (error) {
      problem = switch (error) {
        PlatformException(:final message?) => message,
        _ => '$error',
      };
      problemDetails = [
        if (error case TransportException(:final detail?)) detail,
        if (await details?.call() case final log? when log.isNotEmpty) log,
      ].join('\n');
      unawaited(Platform.releaseWifi());
      _show(Stage.home);
    }
  }

  /// Measures live view under a few conditions and keeps the smoothest.
  Future<void> runSpeedTest() async {
    final (target, view) = (camera, live);
    if (target == null || view == null) return;
    final test = SpeedTest(target, view);
    try {
      await test.run();
    } on TransportException {
      return; // The link is gone, and [SonyCamera.lost] says so.
    } on StateError {
      return;
    }
    if (camera != target) return;
    speedTest = test;
    if (!target.isSlowLink && test.bestQuality != null) {
      preferences.lightUsb = test.bestQuality == 1;
    }
  }

  /// Runs a camera action and shows a message when the camera says no.
  Future<void> act(Future<void> Function(SonyCamera camera) action) async {
    final target = camera;
    if (target == null) return;
    try {
      await action(target);
    } on SettingRefused {
      notices.add(const Notice('The camera did not respond', isProblem: true));
    } on PtpException catch (error) {
      notices.add(Notice('Not possible right now', detail: '$error', isProblem: true));
    } on TransportException {
      // [SonyCamera.lost] brings the user back home.
    } on StateError {
      // The session closed while the action was waiting.
    }
  }

  void _onLost(SonyCamera lost) {
    if (camera != lost) return;
    problem = 'The connection to the camera was lost';
    problemDetails = '';
    unawaited(leave());
  }

  Future<void> _save(CapturedImage image) async {
    if (camera?.linkLabel == 'Demo') {
      gallery.addDemo(image);
      return notices.add(Notice('Photo received', detail: image.name));
    }
    try {
      await gallery.save(image);
      notices.add(Notice('Photo saved', detail: image.name));
    } on PlatformException catch (error) {
      notices.add(Notice('Photo not saved', detail: error.message, isProblem: true));
    }
  }

  // Bluetooth

  void openRemote() {
    if (stage != Stage.home) return;
    problem = null;
    problemDetails = '';
    remote = BleRemote();
    unawaited(remote!.start(lastAddress: preferences.remoteAddress));
    unawaited(Platform.keepAwake(true));
    _show(Stage.remote);
  }

  /// Back to the home screen, closing whatever is connected.
  Future<void> leave() async {
    final (oldCamera, oldLive, oldWriter, oldRemote) = (camera, live, writer, remote);
    camera = null;
    live = null;
    writer = null;
    remote = null;
    unawaited(_images?.cancel());
    unawaited(Platform.keepAwake(false));
    _show(Stage.home);
    // Dispose after the frame that removes the screens still listening to them.
    await WidgetsBinding.instance.endOfFrame;
    oldLive?.dispose();
    oldWriter?.dispose();
    oldRemote?.dispose();
    await oldCamera?.close();
    oldCamera?.dispose();
    await Platform.releaseWifi();
    await refreshUsb();
  }

  void _show(Stage next) {
    stage = next;
    notifyListeners();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        unawaited(gallery.refresh());
        live?.start();
        unawaited(refreshUsb());
      case AppLifecycleState.paused:
        // Nobody is watching: save both batteries.
        live?.stop();
      default:
        break;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_deviceChanges?.cancel());
    unawaited(notices.close());
    gallery.dispose();
    super.dispose();
  }
}

class Notice {
  const Notice(this.text, {this.detail, this.isProblem = false});

  /// A translation key.
  final String text;
  final String? detail;
  final bool isProblem;
}
