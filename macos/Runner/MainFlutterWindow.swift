import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var externalDisplayController: ExternalDisplayController?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    externalDisplayController = ExternalDisplayController(
      mainWindow: self, messenger: flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()
  }
}
