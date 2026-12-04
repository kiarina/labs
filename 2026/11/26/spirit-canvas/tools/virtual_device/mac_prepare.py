"""Configure a disposable copy of the lab app as a non-activating macOS renderer."""
import argparse
from pathlib import Path


def replace(path, before, after):
    text = path.read_text()
    if text.count(before) != 1:
        raise ValueError(f"expected one match in {path}")
    path.write_text(text.replace(before, after))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("copy", type=Path, help="disposable copy of the Flutter app directory")
    args = parser.parse_args()
    root = args.copy.resolve()
    if root == Path(__file__).resolve().parents[2] / "app":
        raise ValueError("supply a disposable app copy")
    runner = root / "macos/Runner"
    replace(runner / "Info.plist", "<dict>", "<dict>\n  <key>LSUIElement</key><true/>")
    replace(runner / "Configs/AppInfo.xcconfig", "dev.kiarina.labs.spiritCanvas",
            "dev.kiarina.labs.virtualDevice")
    replace(runner / "Base.lproj/MainMenu.xib", '<window title="APP_NAME"',
            '<window visibleAtLaunch="NO" title="APP_NAME"')
    replace(runner / "AppDelegate.swift", "class AppDelegate: FlutterAppDelegate {", """
class AppDelegate: FlutterAppDelegate {
  private var rendererWindow: MainFlutterWindow?
  override func applicationDidFinishLaunching(_ notification: Notification) {
    let window = (mainFlutterWindow as? MainFlutterWindow) ?? MainFlutterWindow(
      contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
      styleMask: [.titled], backing: .buffered, defer: false)
    rendererWindow = window
    window.startRenderer()
  }
""")
    path = runner / "MainFlutterWindow.swift"
    replace(path, "  override func awakeFromNib() {", """
  // Never show content on a user's display. "transparent" orders a real
  // alpha-zero window as a separate control; it is not the ordered-out case.
  private var mode: String {
    ProcessInfo.processInfo.environment["VIRTUAL_WINDOW_MODE"] ?? "ordered-out"
  }
  private var orderRequests = 0
  private var greatestVisibleAlpha: CGFloat = 0
  override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
    if place == .out { super.order(place, relativeTo: otherWin); return }
    orderRequests += 1
    if mode == "transparent" {
      alphaValue = 0
      super.order(.below, relativeTo: 0)
      greatestVisibleAlpha = max(greatestVisibleAlpha, alphaValue)
    }
  }

  override func awakeFromNib() { super.awakeFromNib() }
  func startRenderer() {
    NSLog("virtual renderer starting")
    let transparent = mode == "transparent"
    if transparent { alphaValue = 0 }
""")
    replace(path, "    let flutterViewController = FlutterViewController()", """
    let engine = FlutterEngine(name: "VirtualCanvas", project: nil, allowHeadlessExecution: true)
    let flutterViewController = FlutterViewController(engine: engine, nibName: nil, bundle: nil)
    let started = engine.run(withEntrypoint: nil)
    NSLog("virtual engine run: %d", started)
""")
    replace(path, "    super.awakeFromNib()", """
    _ = flutterViewController.view
    let virtual = FlutterMethodChannel(
      name: "spirit_canvas/virtual_window",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    virtual.setMethodCallHandler { [weak self] call, result in
      guard let self = self, call.method == "state" else {
        result(FlutterMethodNotImplemented); return
      }
      let inList = (CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID)
          as? [[String: Any]] ?? []).filter {
        ($0[kCGWindowOwnerPID as String] as? Int32) == getpid()
          && ($0[kCGWindowLayer as String] as? Int) == 0
      }.count
      result(["mode": self.mode, "ordered": self.isVisible,
              "occlusionVisible": self.occlusionState.contains(.visible),
              "alpha": self.alphaValue, "onScreenLayer0Count": inList,
              "orderRequests": self.orderRequests, "greatestOrderedAlpha": self.greatestVisibleAlpha,
              "nativeWidth": self.contentView?.bounds.width ?? 0,
              "nativeHeight": self.contentView?.bounds.height ?? 0,
              "active": NSApp.isActive, "screens": NSScreen.screens.count])
    }
    if transparent { order(.below, relativeTo: 0) }
""")

if __name__ == "__main__":
    main()
