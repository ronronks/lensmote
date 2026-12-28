#if os(iOS)
  import Flutter
#else
  import FlutterMacOS
#endif
import Foundation
import ImageCaptureCore

/// PTP over the USB cable, through Apple's ImageCaptureCore.
///
/// The system owns the USB interface and the PTP session; this class sends raw operations in it.
/// Everything that knows about Sony lives in Dart. State is confined to the main thread.
final class PtpCameraBridge: NSObject {
  private static let sonyVendorId = 0x054C
  private static let openSession = 0x1002
  private static let closeSession = 0x1003
  private static let responseOk = 0x2001

  private let events = EventSink()
  private let browser = ICDeviceBrowser()
  private var cameras: [String: ICCameraDevice] = [:]
  private var active: ICCameraDevice?
  private var transactionId: UInt32 = 0
  private var whenReady: (() -> Void)?

  init(messenger: FlutterBinaryMessenger) {
    super.init()
    FlutterEventChannel(name: "lensmote/usb/events", binaryMessenger: messenger)
      .setStreamHandler(events)
    FlutterMethodChannel(name: "lensmote/usb", binaryMessenger: messenger)
      .setMethodCallHandler { [weak self] call, result in self?.handle(call, result) }
    browser.delegate = self
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    switch call.method {
    case "list":
      startBrowsing()
      result(cameras.map(describe))
    case "requestPermission":
      requestControl { [events] granted in
        events.send(["type": "permission", "granted": granted])
      }
      result(nil)
    case "open":
      open(call.argument("name") ?? "", result)
    case "transact":
      transact(call, result)
    case "close":
      close()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: Discovery

  private func startBrowsing() {
    guard !browser.isBrowsing else { return }
    let mask = ICDeviceTypeMask.camera.rawValue | ICDeviceLocationTypeMask.local.rawValue
    if let cameras = ICDeviceTypeMask(rawValue: mask) { browser.browsedDeviceTypeMask = cameras }
    browser.start()
  }

  private func describe(id: String, camera: ICCameraDevice) -> [String: Any] {
    [
      "name": id,
      "product": camera.name ?? "Sony camera",
      "productId": Int(camera.usbProductID),
      "ptp": camera.capabilities.contains(ICDeviceCapability.cameraDeviceCanAcceptPTPCommands.rawValue),
      "permission": hasControl,
    ]
  }

  private var hasControl: Bool {
    #if os(iOS)
      return browser.controlAuthorizationStatus == .authorized
    #else
      return true
    #endif
  }

  private func requestControl(_ done: @escaping (Bool) -> Void) {
    #if os(iOS)
      browser.requestControlAuthorization { status in done(status == .authorized) }
    #else
      done(true)
    #endif
  }

  // MARK: Session

  private func open(_ id: String, _ result: @escaping FlutterResult) {
    guard let camera = cameras[id] else { return result(failure("The camera was unplugged")) }
    close()
    camera.delegate = self
    camera.requestOpenSession(options: nil) { [weak self] error in
      DispatchQueue.main.async {
        guard let self else { return }
        if let error { return result(self.failure(error.localizedDescription)) }
        self.active = camera
        self.transactionId = 0
        // ImageCaptureCore lists the card first and is busy until then. In PC Remote mode there
        // is nothing to list and some systems never say so, hence the time limit.
        self.whenReady = { result(nil) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.finishOpening() }
      }
    }
  }

  private func finishOpening() {
    whenReady?()
    whenReady = nil
  }

  private func close() {
    finishOpening()
    active?.requestCloseSession(options: nil) { _ in }
    active = nil
  }

  // MARK: Operations

  private func transact(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    guard let camera = active else { return result(failure("The camera is not connected")) }
    let code: Int = call.argument("code") ?? 0
    // The system opened the session already and closes it when this app lets go.
    if code == Self.openSession || code == Self.closeSession {
      return result([Self.responseOk, [Int](), NSNull()] as [Any])
    }

    let parameters: [NSNumber] = call.argument("params") ?? []
    let data: FlutterStandardTypedData? = call.argument("data")
    let timeout: Int = call.argument("timeout") ?? 5000
    transactionId += 1
    let command = PtpContainer.command(
      code: UInt16(truncatingIfNeeded: code),
      transactionId: transactionId,
      parameters: parameters.map { UInt32(truncatingIfNeeded: $0.int64Value) }
    )

    var answered = false
    func answer(_ value: Any) {
      DispatchQueue.main.async {
        guard !answered else { return }
        answered = true
        result(value)
      }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(timeout)) { [weak self] in
      if let self, !answered { answer(self.failure("The camera stopped answering")) }
    }
    camera.requestSendPTPCommand(command, outData: data?.data) { received, response, error in
      guard let reply = PtpContainer(response) else {
        let reason = error?.localizedDescription ?? "The camera sent an unreadable answer"
        return answer(FlutterError(code: "usb", message: reason, details: nil))
      }
      let payload = PtpContainer.payload(of: received, operation: UInt16(truncatingIfNeeded: code))
      answer(
        [
          Int(reply.code),
          reply.parameters.map(Int.init),
          payload.isEmpty ? NSNull() : FlutterStandardTypedData(bytes: payload),
        ] as [Any])
    }
  }

  private func failure(_ message: String) -> FlutterError {
    FlutterError(code: "usb", message: message, details: nil)
  }
}

extension PtpCameraBridge: ICDeviceBrowserDelegate {
  func deviceBrowser(_: ICDeviceBrowser, didAdd device: ICDevice, moreComing _: Bool) {
    guard let camera = device as? ICCameraDevice, camera.usbVendorID == Self.sonyVendorId else {
      return
    }
    cameras[camera.uuidString ?? UUID().uuidString] = camera
    events.send(["type": "devices"])
  }

  func deviceBrowser(_: ICDeviceBrowser, didRemove device: ICDevice, moreGoing _: Bool) {
    cameras = cameras.filter { $0.value !== device }
    if device === active {
      active = nil
      events.send(["type": "detached"])
    }
    events.send(["type": "devices"])
  }
}

extension PtpCameraBridge: ICCameraDeviceDelegate {
  func cameraDevice(_: ICCameraDevice, didReceivePTPEvent eventData: Data) {
    guard let event = PtpContainer(eventData) else { return }
    events.send(["type": "ptp", "code": Int(event.code), "params": event.parameters.map(Int.init)])
  }

  func deviceDidBecomeReady(withCompleteContentCatalog _: ICCameraDevice) {
    DispatchQueue.main.async { self.finishOpening() }
  }

  func deviceDidBecomeReady(_: ICDevice) {
    DispatchQueue.main.async { self.finishOpening() }
  }

  func didRemove(_: ICDevice) {}
  func device(_: ICDevice, didOpenSessionWithError _: Error?) {}
  func device(_: ICDevice, didCloseSessionWithError _: Error?) {}
  func cameraDevice(_: ICCameraDevice, didAdd _: [ICCameraItem]) {}
  func cameraDevice(_: ICCameraDevice, didRemove _: [ICCameraItem]) {}
  func cameraDevice(_: ICCameraDevice, didRenameItems _: [ICCameraItem]) {}
  func cameraDevice(
    _: ICCameraDevice, didReceiveThumbnail _: CGImage?, for _: ICCameraItem, error _: Error?
  ) {}
  func cameraDevice(
    _: ICCameraDevice, didReceiveMetadata _: [AnyHashable: Any]?, for _: ICCameraItem,
    error _: Error?
  ) {}
  func cameraDeviceDidChangeCapability(_: ICCameraDevice) {}
  func cameraDeviceDidRemoveAccessRestriction(_: ICDevice) {}
  func cameraDeviceDidEnableAccessRestriction(_: ICDevice) {}
}

/// The 12-byte header and 32-bit parameters shared by PTP commands, responses and events.
struct PtpContainer {
  private static let headerSize = 12
  private static let commandType: UInt16 = 1
  private static let dataType: UInt16 = 2

  let code: UInt16
  let parameters: [UInt32]

  init?(_ data: Data) {
    guard data.count >= Self.headerSize else { return nil }
    code = data.littleEndian(at: 6)
    parameters = stride(from: Self.headerSize, through: data.count - 4, by: 4).map {
      data.littleEndian(at: $0)
    }
  }

  static func command(code: UInt16, transactionId: UInt32, parameters: [UInt32]) -> Data {
    var data = Data()
    data.appendLittleEndian(UInt32(headerSize + parameters.count * 4))
    data.appendLittleEndian(commandType)
    data.appendLittleEndian(code)
    data.appendLittleEndian(transactionId)
    parameters.forEach { data.appendLittleEndian($0) }
    return data
  }

  /// Apple does not document whether received data keeps its PTP header, so check for one.
  static func payload(of data: Data, operation: UInt16) -> Data {
    guard data.count >= headerSize,
      data.littleEndian(at: 0) == UInt32(truncatingIfNeeded: data.count),
      data.littleEndian(at: 4) == dataType,
      data.littleEndian(at: 6) == operation
    else { return data }
    return data.dropFirst(headerSize)
  }
}

extension Data {
  fileprivate func littleEndian<T: FixedWidthInteger>(at offset: Int) -> T {
    var value: T = 0
    _ = Swift.withUnsafeMutableBytes(of: &value) { target in
      copyBytes(to: target, from: startIndex + offset..<startIndex + offset + target.count)
    }
    return T(littleEndian: value)
  }

  fileprivate mutating func appendLittleEndian<T: FixedWidthInteger>(_ value: T) {
    Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
  }
}
