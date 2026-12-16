import AppKit
import CoreGraphics

let opts: CGWindowListOption = [.optionAll]
guard let list = CGWindowListCopyWindowInfo(opts, kCGNullWindowID) as? [[String: Any]] else { exit(1) }
var target: CGWindowID = 0
var bestArea: CGFloat = 0
for w in list {
    let owner = w[kCGWindowOwnerName as String] as? String ?? ""
    if owner.localizedCaseInsensitiveContains("TouchBar") {
        let b = w[kCGWindowBounds as String] as? [String: CGFloat] ?? [:]
        let width = b["Width"] ?? 0
        let height = b["Height"] ?? 0
        // Main settings window is ~410 wide, ~480+ tall. Skip menu bars / popovers.
        if width < 380 || width > 440 || height < 400 { continue }
        let area = width * height
        if area > bestArea {
            bestArea = area
            target = CGWindowID(w[kCGWindowNumber as String] as? Int ?? 0)
        }
    }
}
guard target != 0 else { print("NO WINDOW"); exit(2) }
print(target)
