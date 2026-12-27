import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    // Leave a 4% margin on each side of the usable desktop.
    let windowFrame = (screen ?? NSScreen.main).map { display in
      let area = display.visibleFrame
      return area.insetBy(dx: (area.width * 0.04).rounded(), dy: (area.height * 0.04).rounded())
    } ?? frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: false)

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }
}
