import Cocoa
import FlutterMacOS

/// The calculator's window: tall like the calculator, centred, never smaller than the keyboard
/// needs (the family's window rule: the tall calculators open at 420 x 780).
enum WindowShape {
  static let initial = NSSize(width: 420, height: 780)
  static let minimum = NSSize(width: 320, height: 560)
}

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    // One window, no tabs: the View menu then has no Show Tab Bar items (family rule).
    NSWindow.allowsAutomaticWindowTabbing = false
    self.tabbingMode = .disallowed
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController
    self.contentMinSize = WindowShape.minimum
    var frame = self.frameRect(forContentRect: NSRect(origin: .zero, size: WindowShape.initial))
    if let screen = self.screen ?? NSScreen.main {
      let v = screen.visibleFrame
      frame.size.height = min(frame.size.height, v.height)
      frame.origin = NSPoint(x: v.midX - frame.width / 2, y: v.midY - frame.height / 2)
    }
    self.setFrame(frame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }
}
