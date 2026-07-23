// Prints the on-screen MiniMusic popover as: <windowID> <x> <y> <width> <height>
// (global screen points, origin top-left). Prints nothing when the popover is closed.
import CoreGraphics
import Foundation

let opts: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
guard let list = CGWindowListCopyWindowInfo(opts, kCGNullWindowID) as? [[String: Any]] else { exit(1) }
for w in list {
    let owner = w[kCGWindowOwnerName as String] as? String ?? ""
    guard owner.localizedCaseInsensitiveContains("MiniMusic") else { continue }
    guard let id = w[kCGWindowNumber as String] as? Int,
          let b = w[kCGWindowBounds as String] as? [String: Any],
          let x = b["X"] as? Double, let y = b["Y"] as? Double,
          let width = b["Width"] as? Double, let height = b["Height"] as? Double
    else { continue }
    print("\(id) \(Int(x)) \(Int(y)) \(Int(width)) \(Int(height))")
    break
}
