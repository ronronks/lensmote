#if os(iOS)
  import Flutter
#else
  import FlutterMacOS
#endif
import Foundation

/// Registers the same channels as the Android side, so the Dart code has no platform branches.
public final class LensmoteDarwinPlugin: NSObject, FlutterPlugin {
  private let camera: PtpCameraBridge
  private let remote: BleRemoteBridge
  private let system: SystemBridge

  private init(messenger: FlutterBinaryMessenger) {
    camera = PtpCameraBridge(messenger: messenger)
    remote = BleRemoteBridge(messenger: messenger)
    system = SystemBridge(messenger: messenger)
  }

  public static func register(with registrar: FlutterPluginRegistrar) {
    #if os(iOS)
      let messenger = registrar.messenger()
    #else
      let messenger = registrar.messenger
    #endif
    registrar.publish(LensmoteDarwinPlugin(messenger: messenger))
  }
}

/// Holds the Dart listener of an event channel and delivers to it on the main thread.
final class EventSink: NSObject, FlutterStreamHandler {
  private var sink: FlutterEventSink?

  func send(_ event: [String: Any]) {
    DispatchQueue.main.async { self.sink?(event) }
  }

  func onListen(withArguments _: Any?, eventSink: @escaping FlutterEventSink) -> FlutterError? {
    sink = eventSink
    return nil
  }

  func onCancel(withArguments _: Any?) -> FlutterError? {
    sink = nil
    return nil
  }
}

extension FlutterMethodCall {
  func argument<T>(_ name: String) -> T? {
    (arguments as? [String: Any])?[name] as? T
  }
}
