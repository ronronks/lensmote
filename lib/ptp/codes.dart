/// Operation, response and event codes used by Lensmote.
abstract final class Op {
  static const getDeviceInfo = 0x1001;
  static const openSession = 0x1002;
  static const closeSession = 0x1003;
  static const getObjectInfo = 0x1008;
  static const getObject = 0x1009;

  static const sonyConnect = 0x9201;
  static const sonyGetExtDeviceInfo = 0x9202;

  /// Writes a setting.
  static const sonySetProperty = 0x9205;

  /// Presses a virtual button or turns a virtual dial.
  static const sonyControl = 0x9207;
  static const sonyGetAllProperties = 0x9209;
}

abstract final class Rc {
  static const ok = 0x2001;
  static const generalError = 0x2002;
  static const sessionNotOpen = 0x2003;
  static const operationNotSupported = 0x2005;
  static const invalidObjectHandle = 0x2009;
  static const accessDenied = 0x200F;
  static const deviceBusy = 0x2019;
  static const invalidParameter = 0x201D;
  static const sessionAlreadyOpen = 0x201E;

  static String describe(int code) => switch (code) {
    generalError => 'general error',
    sessionNotOpen => 'session not open',
    operationNotSupported => 'not supported',
    invalidObjectHandle => 'nothing to read yet',
    accessDenied => 'access denied',
    deviceBusy => 'camera busy',
    invalidParameter => 'invalid value',
    sessionAlreadyOpen => 'session already open',
    _ => '0x${code.toRadixString(16)}',
  };
}

abstract final class Ev {
  static const sonyObjectAdded = 0xC201;
  static const sonyPropertyChanged = 0xC203;
}

/// Fixed object handles Sony uses instead of real storage objects.
abstract final class SonyObject {
  /// A photo waiting in the camera's memory.
  static const capturedImage = 0xFFFFC001;
  static const liveView = 0xFFFFC002;
}
