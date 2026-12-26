import AppKit

func event(_ name: String) {
    let line = "\(name)\t\(Date().timeIntervalSince1970)\n"
    FileHandle.standardOutput.write(Data(line.utf8))
}

let args = CommandLine.arguments
guard args.count == 3, let height = Double(args[1]), let screen = NSScreen.main else { exit(64) }
let app = NSApplication.shared
app.setActivationPolicy(.accessory)

let width: CGFloat = 380
let frame = CGRect(x: screen.visibleFrame.maxX - width - 140, y: screen.visibleFrame.maxY - height,
                   width: width, height: height)
let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                    backing: .buffered, defer: false)
panel.isFloatingPanel = true
panel.level = .statusBar
panel.isOpaque = false
panel.backgroundColor = .clear
panel.hasShadow = false
panel.hidesOnDeactivate = false
panel.collectionBehavior = [.stationary, .moveToActiveSpace, .fullScreenAuxiliary]

let root = NSView(frame: CGRect(origin: .zero, size: frame.size))
root.wantsLayer = true
panel.contentView = root
let shape = CAShapeLayer()
shape.frame = root.bounds
shape.path = CGPath(roundedRect: CGRect(x: 10, y: height * 0.34, width: width - 20, height: height * 0.63),
                    cornerWidth: 20, cornerHeight: 20, transform: nil)

if args[2] == "mask" || args[2] == "blur-mask" {
    root.layer?.mask = shape
}

if args[2] == "blur-mask" {
    let effect = NSVisualEffectView(frame: root.bounds)
    effect.material = .popover
    effect.blendingMode = .behindWindow
    effect.state = .active
    root.addSubview(effect)
} else {
    root.layer?.backgroundColor = NSColor.systemGray.withAlphaComponent(0.5).cgColor
}

event("ready")
DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
    event("open_request")
    panel.orderFrontRegardless()
    event("opened")
}
DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
    event("close_request")
    panel.orderOut(nil)
    event("closed")
}
DispatchQueue.main.asyncAfter(deadline: .now() + 16.5) {
    app.terminate(nil)
}
app.run()
