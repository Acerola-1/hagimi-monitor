import AppKit
import SwiftUI

@main
struct Compare {
    @MainActor
    static func main() throws {
        _ = NSApplication.shared
        let out = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let cases: [(String, [Double], PanelChartScale, Double?)] = [
            ("gaps", [0, 0, .nan, 27, .infinity, 90, 100, .nan, 46], PanelChartScale(), nil),
            ("rpm", [0, 0, 600, 2300, 3200, .nan, 0, 6500], PanelChartScale(upper: 6500), 2300),
            ("full", Array(0..<24).map { Double($0) * 4.2 }, PanelChartScale(), nil),
            ("latest-missing", [65, .nan, 68, 72, .nan], PanelChartScale(), 50),
            ("zero", [0], PanelChartScale(), 50),
            ("empty", [], PanelChartScale(), nil)
        ]
        for (name, samples, scale, reference) in cases {
            for style in PanelHistoryChartStyle.allCases {
                for dark in [false, true] {
                    let tint: Color = dark ? .cyan : .blue
                    let theme = MonitorPanelTheme(secondaryText: dark ? .white : .black)
                    let old = CanvasBaselineChart(samples: samples, tint: tint, theme: theme,
                                                  scale: scale, referenceValue: reference, style: style)
                    let new = PanelHistoryChart(samples: samples, tint: tint, theme: theme,
                                                scale: scale, referenceValue: reference, style: style)
                    for pixels: CGFloat in [1, 2] {
                        let first = render(old, pixels: pixels)
                        let second = render(new, pixels: pixels)
                        precondition(first.width == second.width && first.height == second.height)
                        let oldData = rgba(first)
                        let newData = rgba(second)
                        let total = first.width * first.height
                        var changed = 0
                        var significant = 0
                        var maximum = 0
                        var absolute = 0
                        for i in 0..<total {
                            let delta = (0..<4).map { abs(Int(oldData[i * 4 + $0]) - Int(newData[i * 4 + $0])) }
                            let peak = delta.max()!
                            if peak > 0 { changed += 1 }
                            if peak > 32 { significant += 1 }
                            maximum = max(maximum, peak)
                            absolute += delta.reduce(0, +)
                        }
                        let label = "\(name)-\(style.rawValue)-\(dark ? "dark" : "light")-\(Int(pixels))x"
                        print("\(label)\t\(first.width)x\(first.height)\t\(changed)\t\(significant)\t\(maximum)\t\(Double(absolute) / Double(total * 4))")
                        if pixels == 2, (name == "rpm" || name == "gaps") {
                            try write(first, to: out.appendingPathComponent(label + "-canvas.png"))
                            try write(second, to: out.appendingPathComponent(label + "-vector.png"))
                        }
                    }
                }
            }
        }
    }

    @MainActor
    static func render(_ view: some View, pixels: CGFloat) -> CGImage {
        let renderer = ImageRenderer(content: view)
        renderer.scale = pixels
        return renderer.cgImage!
    }

    static func rgba(_ image: CGImage) -> [UInt8] {
        let context = CGContext(data: nil, width: image.width, height: image.height,
                                bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Array(UnsafeRawBufferPointer(start: context.data, count: image.width * image.height * 4))
    }

    static func write(_ image: CGImage, to url: URL) throws {
        try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: url)
    }
}
