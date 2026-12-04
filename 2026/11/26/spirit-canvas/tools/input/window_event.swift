// Deliver one HID input to the disposable lab UI. Coordinates are fractions of its macOS window.
import AppKit
import CoreGraphics

let args = Array(CommandLine.arguments.dropFirst())
guard args.count >= 2, let pid = Int32(args[0]),
      NSRunningApplication(processIdentifier: pid)?.executableURL?.lastPathComponent == "spirit_canvas",
      CGPreflightPostEventAccess(),
      let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]]
else { exit(2) }

func frame(_ row: [String: Any]) -> CGRect? {
    guard let bounds = row[kCGWindowBounds as String] else { return nil }
    return CGRect(dictionaryRepresentation: bounds as! CFDictionary)
}
guard let window = windows.first(where: {
    ($0[kCGWindowOwnerPID as String] as? Int32) == pid && ($0[kCGWindowLayer as String] as? Int) == 0
}), let bounds = frame(window) else { exit(3) }

let source = CGEventSource(stateID: .hidSystemState)
switch args[1] {
case "size":
    print(Double(bounds.width), Double(bounds.height))
case "window":
    print(window[kCGWindowNumber as String]!)
case "click":
    guard args.count == 4, let x = Double(args[2]), let y = Double(args[3]),
          (0...1).contains(x), (0...1).contains(y) else { exit(4) }
    let point = CGPoint(x: bounds.minX + x * bounds.width, y: bounds.minY + y * bounds.height)
    guard let top = windows.first(where: {
        ($0[kCGWindowLayer as String] as? Int ?? -1) >= 0 && frame($0)?.contains(point) == true
    }), (top[kCGWindowNumber as String] as? Int) == (window[kCGWindowNumber as String] as? Int)
    else { exit(5) }
    for kind: CGEventType in [.mouseMoved, .leftMouseDown, .leftMouseUp] {
        let event = CGEvent(mouseEventSource: source, mouseType: kind, mouseCursorPosition: point, mouseButton: .left)!
        event.setIntegerValueField(.mouseEventClickState, value: 1)
        event.post(tap: .cghidEventTap)
        Thread.sleep(forTimeInterval: 0.06)
    }
case "key":
    guard args.count == 3, let code = UInt16(args[2]),
          NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { exit(6) }
    for down in [true, false] {
        CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)!.post(tap: .cghidEventTap)
        Thread.sleep(forTimeInterval: 0.06)
    }
default: exit(7)
}
