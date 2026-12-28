/// The ways to reach the camera.
enum Link {
  usb('USB'),
  wifi('Wi-Fi'),
  bluetooth('Bluetooth');

  const Link(this.label);

  final String label;

  static Link named(String? name) =>
      Link.values.where((link) => link.name == name).firstOrNull ?? Link.usb;
}
