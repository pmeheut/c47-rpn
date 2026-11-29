import Cocoa
import FlutterMacOS

/// The calculator's window: tall like the calculator, centred, never smaller than the keyboard
/// needs (the family's window rule: the tall calculators open at 420 x 780). It reopens where it
/// was: its frame in normal state (not full screen) is kept in the app's defaults, key
/// "WindowFrame" (NSStringFromRect), when a move or resize ends and on close, and comes back
/// fitted onto today's screens by `fit` (the family's rule, as window_fit.h for Windows/Linux).
enum WindowShape {
  static let initial = NSSize(width: 420, height: 780)
  static let minimum = NSSize(width: 320, height: 560)
  static let key = "WindowFrame"

  /// The saved frame on the visible area (screen minus menu bar and Dock) that overlaps it the
  /// most, its size kept between `min` and that area and moved fully inside it; nil when it
  /// overlaps no screen any more, for the centred default.
  static func fit(_ saved: NSRect, in areas: [NSRect], min: NSSize) -> NSRect? {
    guard saved.width > 0, saved.height > 0 else { return nil }
    var best: NSRect?
    var bestArea: CGFloat = 0
    for a in areas {
      let o = saved.intersection(a)
      if !o.isNull, o.width * o.height > bestArea {
        bestArea = o.width * o.height
        best = a
      }
    }
    guard let a = best else { return nil }
    var r = saved
    r.size.width = Swift.max(min.width, Swift.min(r.width, a.width))
    r.size.height = Swift.max(min.height, Swift.min(r.height, a.height))
    if r.maxX > a.maxX { r.origin.x = a.maxX - r.width }
    if r.maxY > a.maxY { r.origin.y = a.maxY - r.height }
    if r.minX < a.minX { r.origin.x = a.minX }
    if r.minY < a.minY { r.origin.y = a.minY }
    return r
  }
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
    if let text = UserDefaults.standard.string(forKey: WindowShape.key),
       let saved = WindowShape.fit(
         NSRectFromString(text), in: NSScreen.screens.map { $0.visibleFrame },
         min: self.frameRect(forContentRect: NSRect(origin: .zero, size: WindowShape.minimum)).size) {
      frame = saved
    }
    self.setFrame(frame, display: true)
    for name in [NSWindow.didMoveNotification, NSWindow.didEndLiveResizeNotification,
                 NSWindow.willCloseNotification] {
      NotificationCenter.default.addObserver(forName: name, object: self, queue: nil) {
        [weak self] _ in self?.keepFrame()
      }
    }

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }

  private func keepFrame() {
    guard !styleMask.contains(.fullScreen), !isMiniaturized else { return }
    UserDefaults.standard.set(NSStringFromRect(frame), forKey: WindowShape.key)
  }
}
