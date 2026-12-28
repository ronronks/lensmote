import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController
    self.setContentSize(NSSize(width: 1180, height: 760))
    self.minSize = NSSize(width: 380, height: 560)
    self.titlebarAppearsTransparent = true
    self.backgroundColor = NSColor(white: 0.106, alpha: 1)
    self.appearance = NSAppearance(named: .darkAqua)
    self.center()

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }
}
