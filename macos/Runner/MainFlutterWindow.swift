import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    AppDelegate.acquireSingleInstance()
    // 保留 AppKit 的可缩放窗口和全屏支持，让 Flutter 绘制完整的窗口内容。
    styleMask.insert(.fullSizeContentView)
    titleVisibility = .hidden
    titlebarAppearsTransparent = true
    titlebarSeparatorStyle = .none
    standardWindowButton(.closeButton)?.isHidden = true
    standardWindowButton(.miniaturizeButton)?.isHidden = true
    standardWindowButton(.zoomButton)?.isHidden = true

    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController
    self.setContentSize(NSSize(width: 1180, height: 780))
    self.contentMinSize = NSSize(width: 430, height: 660)
    self.center()

    RegisterGeneratedPlugins(registry: flutterViewController)
    MediaControls.shared.attach(
      messenger: flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()
  }
}
