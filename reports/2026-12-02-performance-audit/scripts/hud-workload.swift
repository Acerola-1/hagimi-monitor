import AppKit
import MetalKit

final class MetalWorkload: NSObject, MTKViewDelegate {
    let queue: MTLCommandQueue

    init(queue: MTLCommandQueue) {
        self.queue = queue
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let descriptor = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let buffer = queue.makeCommandBuffer(), let encoder = buffer.makeRenderCommandEncoder(descriptor: descriptor) else {
            return
        }
        encoder.endEncoding()
        buffer.present(drawable)
        buffer.commit()
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let desktop = CommandLine.arguments.contains("--desktop")
let gameSize = NSRect(x: 0, y: 0, width: 900, height: 600)
let rect = desktop ? NSScreen.main?.visibleFrame ?? gameSize : gameSize
let window = NSWindow(contentRect: rect, styleMask: [.titled, .closable, .miniaturizable],
                      backing: .buffered, defer: false)
var renderer: MetalWorkload?
if desktop {
    window.title = "HagimiMonitor Performance Desktop"
    let view = NSView(frame: rect)
    view.wantsLayer = true
    view.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
    window.contentView = view
    window.setFrame(rect, display: true)
} else {
    guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
        exit(1)
    }
    window.title = "HagimiMonitor HUD Performance Workload"
    let workload = MetalWorkload(queue: queue)
    let view = MTKView(frame: rect, device: device)
    view.preferredFramesPerSecond = 60
    view.clearColor = MTLClearColor(red: 0.08, green: 0.12, blue: 0.16, alpha: 1)
    view.delegate = workload
    window.contentView = view
    window.center()
    renderer = workload
}
window.makeKeyAndOrderFront(nil)
app.activate()
withExtendedLifetime((window, renderer)) { app.run() }
