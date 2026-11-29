// Prints the CGWindowID of the lab app's window (for screencapture -l).
import CoreGraphics
let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as! [[String: Any]]
for w in list where (w[kCGWindowOwnerName as String] as? String) == "spirit_canvas"
  && (w[kCGWindowLayer as String] as? Int) == 0 {
  if let b = w[kCGWindowBounds as String] as? [String: Any], (b["Height"] as? Double ?? 0) > 100 {
    print(w[kCGWindowNumber as String]!); break
  }
}
