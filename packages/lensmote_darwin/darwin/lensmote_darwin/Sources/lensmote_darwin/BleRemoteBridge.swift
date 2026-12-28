import CoreBluetooth

#if os(iOS)
  import Flutter
#else
  import FlutterMacOS
#endif

/// Bluetooth LE link that behaves like Sony's RMT-P1BT remote commander.
///
/// Core Bluetooth calls back on the main queue, so all state is confined to it.
final class BleRemoteBridge: NSObject {
  private static let service = CBUUID(string: "8000FF00-FF00-FFFF-FFFF-FFFFFFFFFFFF")
  private static let commandCharacteristic = CBUUID(string: "FF01")
  private static let notifyCharacteristic = CBUUID(string: "FF02")
  /// Company id 0x012D followed by device type 3, a camera.
  private static let advertisementPrefix = Data([0x2D, 0x01, 0x03, 0x00])

  private let events = EventSink()
  private var central: CBCentralManager?
  private var waitingForState: [(Bool) -> Void] = []
  private var found: [UUID: CBPeripheral] = [:]
  private var camera: CBPeripheral?
  private var command: CBCharacteristic?
  private var writes: [Data] = []
  private var isWriting = false

  init(messenger: FlutterBinaryMessenger) {
    super.init()
    FlutterEventChannel(name: "lensmote/ble/events", binaryMessenger: messenger)
      .setStreamHandler(events)
    FlutterMethodChannel(name: "lensmote/ble", binaryMessenger: messenger)
      .setMethodCallHandler { [weak self] call, result in self?.handle(call, result) }
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    switch call.method {
    case "requestPermissions":
      whenStateIsKnown { _ in result(CBCentralManager.authorization == .allowedAlways) }
    case "isEnabled":
      whenStateIsKnown { result($0) }
    case "startScan":
      guarded(result) { $0.scanForPeripherals(withServices: nil) }
    case "stopScan":
      guarded(result) { $0.stopScan() }
    case "connect":
      guarded(result) { self.connect(call.argument("address") ?? "", using: $0) }
    case "send":
      guarded(result) { _ in
        if let data: FlutterStandardTypedData = call.argument("data") { self.writes.append(data.data) }
        self.pumpWrites()
      }
    case "disconnect":
      guarded(result) { _ in self.disconnect() }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// Creating the manager is what shows the system permission prompt, so it happens on demand.
  private func whenStateIsKnown(_ done: @escaping (Bool) -> Void) {
    if let central, central.state != .unknown, central.state != .resetting {
      return done(central.state == .poweredOn)
    }
    waitingForState.append(done)
    if central == nil { central = CBCentralManager(delegate: self, queue: .main) }
  }

  private func guarded(_ result: FlutterResult, _ action: (CBCentralManager) -> Void) {
    guard let central, central.state == .poweredOn else {
      let denied = central?.state == .unauthorized
      return result(
        FlutterError(
          code: denied ? "permission" : "disabled",
          message: denied ? "Bluetooth permission is missing" : "Bluetooth is off",
          details: nil))
    }
    action(central)
    result(nil)
  }

  private func connect(_ address: String, using central: CBCentralManager) {
    central.stopScan()
    disconnect()
    guard let id = UUID(uuidString: address),
      let peripheral = found[id] ?? central.retrievePeripherals(withIdentifiers: [id]).first
    else { return fail("notFound") }
    camera = peripheral
    peripheral.delegate = self
    emitState("connecting")
    central.connect(peripheral)
  }

  private func disconnect() {
    guard let peripheral = camera else { return }
    clearLink()
    central?.cancelPeripheralConnection(peripheral)
    emitState("disconnected")
  }

  private func clearLink() {
    camera = nil
    command = nil
    writes.removeAll()
    isWriting = false
  }

  private func fail(_ reason: String) {
    events.send(["type": "error", "reason": reason])
    disconnect()
  }

  /// One write at a time keeps button presses and releases in order.
  private func pumpWrites() {
    guard !isWriting, let camera, let command, !writes.isEmpty else { return }
    isWriting = true
    camera.writeValue(writes.removeFirst(), for: command, type: .withResponse)
  }

  private func emitState(_ state: String) {
    events.send(["type": "state", "state": state])
  }
}

extension BleRemoteBridge: CBCentralManagerDelegate {
  func centralManagerDidUpdateState(_ central: CBCentralManager) {
    guard central.state != .unknown, central.state != .resetting else { return }
    let isOn = central.state == .poweredOn
    if !isOn, camera != nil {
      clearLink()
      emitState("disconnected")
    }
    let waiting = waitingForState
    waitingForState.removeAll()
    waiting.forEach { $0(isOn) }
  }

  func centralManager(
    _: CBCentralManager, didDiscover peripheral: CBPeripheral,
    advertisementData: [String: Any], rssi: NSNumber
  ) {
    guard let data = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data,
      data.starts(with: Self.advertisementPrefix)
    else { return }
    found[peripheral.identifier] = peripheral
    let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name
    events.send([
      "type": "found",
      "name": name ?? "Sony camera",
      "address": peripheral.identifier.uuidString,
      "rssi": rssi,
      // Android strips the company id, so do the same here.
      "data": FlutterStandardTypedData(bytes: Data(data.dropFirst(2))),
    ])
  }

  func centralManager(_: CBCentralManager, didConnect peripheral: CBPeripheral) {
    guard peripheral === camera else { return }
    emitState("discovering")
    peripheral.discoverServices([Self.service])
  }

  func centralManager(
    _: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error _: Error?
  ) {
    if peripheral === camera { fail("connect") }
  }

  func centralManager(
    _: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error _: Error?
  ) {
    guard peripheral === camera else { return }
    clearLink()
    emitState("disconnected")
  }
}

extension BleRemoteBridge: CBPeripheralDelegate {
  func peripheral(_ peripheral: CBPeripheral, didDiscoverServices _: Error?) {
    guard peripheral === camera else { return }
    guard let service = peripheral.services?.first(where: { $0.uuid == Self.service }) else {
      return fail("remoteOff")
    }
    peripheral.discoverCharacteristics(
      [Self.commandCharacteristic, Self.notifyCharacteristic], for: service)
  }

  func peripheral(
    _ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error _: Error?
  ) {
    guard peripheral === camera else { return }
    let characteristics = service.characteristics ?? []
    command = characteristics.first { $0.uuid == Self.commandCharacteristic }
    guard command != nil else { return fail("remoteOff") }
    guard let notify = characteristics.first(where: { $0.uuid == Self.notifyCharacteristic }) else {
      return emitState("ready")
    }
    // Touching this protected characteristic is what makes the system pair with the camera.
    emitState("pairing")
    peripheral.setNotifyValue(true, for: notify)
  }

  func peripheral(
    _ peripheral: CBPeripheral, didUpdateNotificationStateFor _: CBCharacteristic, error: Error?
  ) {
    guard peripheral === camera else { return }
    if error == nil { emitState("ready") } else { fail("pairing") }
  }

  func peripheral(
    _ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error _: Error?
  ) {
    guard peripheral === camera, let value = characteristic.value else { return }
    events.send(["type": "notify", "data": FlutterStandardTypedData(bytes: value)])
  }

  func peripheral(
    _ peripheral: CBPeripheral, didWriteValueFor _: CBCharacteristic, error: Error?
  ) {
    guard peripheral === camera else { return }
    isWriting = false
    if error != nil { events.send(["type": "error", "reason": "rejected"]) }
    pumpWrites()
  }
}
