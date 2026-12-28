import CoreGraphics
import Foundation

let main = CGMainDisplayID()
let current = CGDisplayCopyDisplayMode(main)
let options = [kCGDisplayShowDuplicateLowResolutionModes as String: true] as CFDictionary
let all = CGDisplayCopyAllDisplayModes(main, options) as? [CGDisplayMode] ?? []

func info(_ mode: CGDisplayMode) -> [String: Any] {
    ["id": mode.ioDisplayModeID, "width": mode.width, "height": mode.height,
     "pixel_width": mode.pixelWidth, "pixel_height": mode.pixelHeight,
     "refresh_hz": mode.refreshRate, "usable": mode.isUsableForDesktopGUI()]
}

func writeJSON(_ data: Any) throws {
    print(String(decoding: try JSONSerialization.data(withJSONObject: data, options: [.sortedKeys]), as: UTF8.self))
}

guard let current else { exit(2) }
if CommandLine.arguments.count == 1 {
    try writeJSON(["current": info(current), "builtin": CGDisplayIsBuiltin(main) != 0,
                   "display_id": main, "modes": all.map(info)])
    exit(0)
}

guard CommandLine.arguments.count == 2,
      let modeID = Int32(CommandLine.arguments[1]),
      let mode = all.first(where: { $0.ioDisplayModeID == modeID && $0.isUsableForDesktopGUI() }),
      mode.width == current.width, mode.height == current.height,
      mode.pixelWidth == current.pixelWidth, mode.pixelHeight == current.pixelHeight else {
    fputs("请传入同分辨率的可用模式 ID\n", stderr)
    exit(2)
}

var configuration: CGDisplayConfigRef?
guard CGBeginDisplayConfiguration(&configuration) == .success, let configuration else { exit(3) }
guard CGConfigureDisplayWithDisplayMode(configuration, main, mode, nil) == .success else {
    CGCancelDisplayConfiguration(configuration)
    exit(4)
}
guard CGCompleteDisplayConfiguration(configuration, .forSession) == .success,
      let updated = CGDisplayCopyDisplayMode(main) else { exit(5) }
try writeJSON(["current": info(updated), "display_id": main])
if updated.ioDisplayModeID != modeID { exit(6) }
