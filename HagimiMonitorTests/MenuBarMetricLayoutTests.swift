import AppKit
import Foundation
import SwiftUI
import Testing
@testable import HagimiMonitorDirect

@MainActor
@Suite("Menu bar metric layout")
struct MenuBarMetricLayoutTests {

    private var sevenMetricSample: [MenuBarMetricItem] {
        [
            MenuBarMetricItem(kind: .cpuUsage, value: " 19%"),
            MenuBarMetricItem(kind: .cpuTemperature, value: " 75°"),
            MenuBarMetricItem(kind: .gpuUsage, value: " 71%"),
            MenuBarMetricItem(kind: .fanSpeed, value: "2492"),
            MenuBarMetricItem(kind: .displayRefreshRate, value: "120Hz"),
            MenuBarMetricItem(kind: .storageFree, value: "549G"),
            MenuBarMetricItem(kind: .memorySwapUsed, value: "540M")
        ]
    }

    @Test("splitValueUnit separates single-char and Hz units while leaving bare placeholders intact")
    func splitsUnitsAndPreservesBarePlaceholders() {
        #expect(MenuBarMetricWidthEngine.splitValueUnit("120Hz") == ("120", "Hz"))
        #expect(MenuBarMetricWidthEngine.splitValueUnit("--Hz") == ("--", "Hz"))
        #expect(MenuBarMetricWidthEngine.splitValueUnit("549G") == ("549", "G"))
        #expect(MenuBarMetricWidthEngine.splitValueUnit("540M") == ("540", "M"))
        #expect(MenuBarMetricWidthEngine.splitValueUnit("75°") == ("75", "°"))
        #expect(MenuBarMetricWidthEngine.splitValueUnit("19%") == ("19", "%"))
        #expect(MenuBarMetricWidthEngine.splitValueUnit("2492") == ("2492", ""))
        #expect(MenuBarMetricWidthEngine.splitValueUnit("--") == ("--", ""))
        #expect(MenuBarMetricWidthEngine.splitValueUnit("%") == ("%", ""))
        #expect(MenuBarMetricWidthEngine.splitValueUnit("Hz") == ("Hz", ""))
    }

    @Test("All menu bar metric symbols are distinct and valid SF Symbols")
    func metricSymbolsAreUniqueAndValid() {
        let symbols = MenuBarMetricKind.allCases.map(\.symbol)
        #expect(Set(symbols).count == MenuBarMetricKind.allCases.count)
        for kind in MenuBarMetricKind.allCases {
            #expect(
                NSImage(systemSymbolName: kind.symbol, accessibilityDescription: nil) != nil,
                "Missing SF Symbol \(kind.symbol) for \(kind.rawValue)"
            )
        }
    }

    @Test("All metric text prefixes are non-empty in runtime and English catalog")
    func prefixesAreNonEmpty() throws {
        for kind in MenuBarMetricKind.allCases {
            #expect(!MenuBarMetricWidthEngine.textPrefix(for: kind).isEmpty)
        }

        let xcstringsURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("HagimiMonitor/Localizable.xcstrings")
        let data = try Data(contentsOf: xcstringsURL)
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try #require(json["strings"] as? [String: [String: Any]])
        let refreshEntry = try #require(strings["menu-bar-metric-prefix.display-refresh-rate"])
        let locations = try #require(refreshEntry["localizations"] as? [String: [String: Any]])

        for locale in ["en", "zh-Hans"] {
            let value = ((locations[locale]?["stringUnit"] as? [String: Any])?["value"] as? String) ?? ""
            #expect(!value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    @Test("Horizontal layouts lock totalWidth and maintain minimum inter-pair separation")
    func horizontalLayoutWidthStabilityAndMinimumGap() {
        let lowLoad = [
            MenuBarMetricItem(kind: .cpuUsage, value: "  4%"),
            MenuBarMetricItem(kind: .cpuTemperature, value: " 39°"),
            MenuBarMetricItem(kind: .gpuUsage, value: "  2%"),
            MenuBarMetricItem(kind: .fanSpeed, value: " 800"),
            MenuBarMetricItem(kind: .displayRefreshRate, value: " 60Hz"),
            MenuBarMetricItem(kind: .storageFree, value: "549G"),
            MenuBarMetricItem(kind: .memorySwapUsed, value: "  0B")
        ]
        let maxLoad = [
            MenuBarMetricItem(kind: .cpuUsage, value: "100%"),
            MenuBarMetricItem(kind: .cpuTemperature, value: "105°"),
            MenuBarMetricItem(kind: .gpuUsage, value: "100%"),
            MenuBarMetricItem(kind: .fanSpeed, value: "6200"),
            MenuBarMetricItem(kind: .displayRefreshRate, value: "120Hz"),
            MenuBarMetricItem(kind: .storageFree, value: "549G"),
            MenuBarMetricItem(kind: .memorySwapUsed, value: "12.8G")
        ]

        for style in [MenuBarMetricLayoutStyle.icon, .text] {
            let lowLayout = MenuBarMetricWidthEngine.horizontalLayout(for: lowLoad, layout: style)
            let highLayout = MenuBarMetricWidthEngine.horizontalLayout(for: maxLoad, layout: style)
            #expect(lowLayout.totalWidth == highLayout.totalWidth)
            #expect(highLayout.gap >= MenuBarMetricWidthEngine.minInterPairGap(for: style))
            #expect(lowLayout.gap > MenuBarMetricWidthEngine.symbolSpacing * 2.5)
        }
        #expect(MenuBarMetricWidthEngine.minInterPairGap(for: .icon) == 7)
        #expect(MenuBarMetricWidthEngine.minInterPairGap(for: .text) == 8)
    }

    @Test("Compact column widths cover prefix and split units within 22pt menu bar height")
    func compactWidthsAndRenderedHeightFitMenuBar() throws {
        #expect(MenuBarMetricWidthEngine.compactInterCellSpacing == 7)

        let worstSamples: [MenuBarMetricKind: String] = [
            .cpuUsage: "100%",
            .gpuUsage: "100%",
            .memoryUsage: "100%",
            .memoryPressure: "100%",
            .batteryLevel: "100%",
            .cpuTemperature: "888°",
            .fanSpeed: "9999",
            .displayRefreshRate: "120Hz",
            .storageFree: "888G",
            .memorySwapUsed: "888G",
            .systemPower: "888W",
            .gpuPower: "888W",
            .displayPower: "99.9W",
            .memoryBandwidth: "888G",
            .networkDownload: "888M",
            .networkUpload: "888M"
        ]

        for kind in MenuBarMetricKind.allCases {
            let cellWidth = MenuBarMetricWidthEngine.compactCellWidth(for: kind)
            let prefixWidth = MenuBarMetricWidthEngine.measuredTextWidth(
                of: MenuBarMetricWidthEngine.textPrefix(for: kind),
                font: MenuBarMetricWidthEngine.compactLabelFont
            )
            let sampleWidth = MenuBarMetricWidthEngine.measuredCompactValueWidth(
                of: try #require(worstSamples[kind])
            )
            #expect(cellWidth >= ceil(max(prefixWidth, sampleWidth)))
        }

        for style in MenuBarMetricLayoutStyle.allCases {
            let view = MenuBarMetricLabel(items: sevenMetricSample, style: .menuBar, layoutStyle: style)
                .padding(.horizontal, 2)
                .fixedSize()
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            let cgImage = try #require(renderer.cgImage)
            let pointHeight = CGFloat(cgImage.height) / 2.0
            #expect(cgImage.width > 0)
            #expect(pointHeight <= 22.0, "Layout \(style.rawValue) exceeded 22pt height: \(pointHeight)")
        }
    }

    @Test("Horizontal digits match system body text and stand out from smaller units")
    func horizontalDigitAndUnitHierarchy() throws {
        typealias Width = MenuBarMetricWidthEngine
        #expect(Width.horizontalValueFont == NSFont.systemFont(ofSize: NSFont.systemFontSize))
        #expect(Width.unitFont.pointSize == 9)
        #expect(Width.compactValueFont.pointSize == 10)
        #expect(Width.compactUnitFont.pointSize == 7.5)

        // 直接检查光栅结果，避免仅验证测量字体而漏掉实际绘制路径。
        let item = MenuBarMetricItem(kind: .cpuUsage, value: "88%")
        let appearance = try #require(NSAppearance(named: .aqua))
        let scale: CGFloat = 2
        let image = try #require(MenuBarMetricImageRenderer.image(
            items: [item], layoutStyle: .text, isDark: false, increaseContrast: false,
            scale: scale, horizontalPadding: 2,
            badge: .init(showsAlert: false, showsHUDBadge: false), appearance: appearance
        ))
        let cg = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let bitmap = NSBitmapImageRep(cgImage: cg)
        let prefix = Width.measuredTextWidth(of: Width.textPrefix(for: .cpuUsage), font: Width.horizontalTextPrefixFont)
        let start = 2 + prefix + Width.symbolSpacing
        let split = start + Width.measuredTextWidth(of: "88", font: Width.horizontalValueFont)
        func inkRows(_ columns: Range<Int>) -> Int {
            (0..<bitmap.pixelsHigh).filter { y in
                columns.contains { x in (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.2 }
            }.count
        }
        let digits = inkRows(Int(ceil(start * scale))..<Int(floor(split * scale)))
        let unit = inkRows(Int(ceil(split * scale))..<bitmap.pixelsWide)
        #expect(unit > 0)
        #expect(digits >= unit + 4)
    }

    @Test("CoreText metric renderer matches layout sizing, renders every kind, and exports visual comparison")
    func coreTextRendererMatchesSizingAndBadges() throws {
        let scale: CGFloat = 2
        let padding: CGFloat = 2
        let badges: [MenuBarBadgePresentation] = [
            .init(showsAlert: false, showsHUDBadge: false),
            .init(showsAlert: true, showsHUDBadge: true)
        ]

        // 验证每种排布 × 浅深外观 × 角标组合的尺寸与非空像素输出。
        for isDark in [false, true] {
            let appearance = try #require(NSAppearance(named: isDark ? .darkAqua : .aqua))
            for style in MenuBarMetricLayoutStyle.allCases {
                let expectedWidth = MenuBarMetricImageRenderer.totalPointWidth(
                    items: sevenMetricSample,
                    layoutStyle: style,
                    horizontalPadding: padding
                )
                for badge in badges {
                    let image = try #require(MenuBarMetricImageRenderer.image(
                        items: sevenMetricSample,
                        layoutStyle: style,
                        isDark: isDark,
                        increaseContrast: false,
                        scale: scale,
                        horizontalPadding: padding,
                        badge: badge,
                        appearance: appearance
                    ))
                    #expect(!image.isTemplate)
                    #expect(image.size.height == 22)
                    #expect(abs(image.size.width - expectedWidth) < 0.01)
                    let cg = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
                    #expect(hasVisiblePixel(in: cg))
                }
            }
        }

        // 逐个验证所有指标种类在 .icon / .text / .compact 下都有非透明像素绘制。
        let lightAppearance = try #require(NSAppearance(named: .aqua))
        for kind in MenuBarMetricKind.allCases {
            let sample = [MenuBarMetricItem(kind: kind, value: "42%")]
            for style in MenuBarMetricLayoutStyle.allCases {
                let image = try #require(MenuBarMetricImageRenderer.image(
                    items: sample,
                    layoutStyle: style,
                    isDark: false,
                    increaseContrast: false,
                    scale: scale,
                    horizontalPadding: padding,
                    badge: .init(showsAlert: false, showsHUDBadge: false),
                    appearance: lightAppearance
                ))
                let cg = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
                #expect(hasVisiblePixel(in: cg), "Missing pixels for \(kind.rawValue) in \(style.rawValue)")
            }
        }

        // 导出旧 SwiftUI ImageRenderer 与新 CoreText 渲染并排对照图供人工审图。
        try writeComparisonSheet(scale: scale, padding: padding)
    }

    private func hasVisiblePixel(in cgImage: CGImage) -> Bool {
        let rep = NSBitmapImageRep(cgImage: cgImage)
        for y in 0..<rep.pixelsHigh {
            for x in stride(from: 0, to: rep.pixelsWide, by: 2) {
                if (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.1 {
                    return true
                }
            }
        }
        return false
    }

    private func writeComparisonSheet(scale: CGFloat, padding: CGFloat) throws {
        let outputDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("tmp/mem-verify", isDirectory: true)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        let rows: [(String, MenuBarMetricLayoutStyle, Bool, MenuBarBadgePresentation)] = [
            ("icon-light", .icon, false, .init(showsAlert: false, showsHUDBadge: false)),
            ("icon-dark-badge", .icon, true, .init(showsAlert: true, showsHUDBadge: true)),
            ("text-light", .text, false, .init(showsAlert: false, showsHUDBadge: false)),
            ("text-dark-badge", .text, true, .init(showsAlert: true, showsHUDBadge: true)),
            ("compact-light", .compact, false, .init(showsAlert: false, showsHUDBadge: false)),
            ("compact-dark-badge", .compact, true, .init(showsAlert: true, showsHUDBadge: true))
        ]
        let rowHeight: CGFloat = 58
        let labelColumnWidth: CGFloat = 140
        let sampleLeftX = labelColumnWidth + 10
        let maxSampleWidth = rows.map { entry in
            MenuBarMetricImageRenderer.totalPointWidth(
                items: sevenMetricSample,
                layoutStyle: entry.1,
                horizontalPadding: padding
            )
        }.max() ?? 420
        let sheetWidth = ceil(sampleLeftX + max(maxSampleWidth, 420) + 24)
        let sheetHeight = CGFloat(rows.count) * rowHeight + 42
        let sheetRep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(sheetWidth * scale),
            pixelsHigh: Int(sheetHeight * scale),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        sheetRep.size = NSSize(width: sheetWidth, height: sheetHeight)
        let context = try #require(NSGraphicsContext(bitmapImageRep: sheetRep))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context

        NSColor(srgbRed: 0.46, green: 0.48, blue: 0.52, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: sheetWidth, height: sheetHeight).fill()
        let headerAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.boldSystemFont(ofSize: 11),
            .foregroundColor: NSColor.white
        ]
        let subLabelAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 9.5, weight: .medium),
            .foregroundColor: NSColor(white: 0.92, alpha: 1)
        ]
        ("REF   SwiftUI preview          NEW   Menu bar Core Text" as NSString)
            .draw(at: NSPoint(x: sampleLeftX, y: sheetHeight - 24), withAttributes: headerAttrs)

        for (index, entry) in rows.enumerated() {
            let (label, style, isDark, badge) = entry
            let appearance = try #require(NSAppearance(named: isDark ? .darkAqua : .aqua))
            let rowBottomY = sheetHeight - 34 - CGFloat(index + 1) * rowHeight
            let bg = isDark
                ? NSColor(srgbRed: 0.15, green: 0.16, blue: 0.18, alpha: 1)
                : NSColor(srgbRed: 0.93, green: 0.94, blue: 0.96, alpha: 1)

            // 标签列
            (label as NSString).draw(at: NSPoint(x: 12, y: rowBottomY + 24), withAttributes: headerAttrs)
            ("REF" as NSString).draw(at: NSPoint(x: labelColumnWidth - 28, y: rowBottomY + 35), withAttributes: subLabelAttrs)
            ("NEW" as NSString).draw(at: NSPoint(x: labelColumnWidth - 28, y: rowBottomY + 9), withAttributes: subLabelAttrs)

            // 背景条（上下各一条，独立无重叠）
            let stripWidth = sheetWidth - sampleLeftX - 12
            bg.setFill()
            NSRect(x: sampleLeftX, y: rowBottomY + 30, width: stripWidth, height: 24).fill()
            NSRect(x: sampleLeftX, y: rowBottomY + 4, width: stripWidth, height: 24).fill()

            let swiftUIView = MenuBarMetricLabel(items: sevenMetricSample, style: .menuBar, layoutStyle: style)
                .environment(\.colorScheme, isDark ? .dark : .light)
                .padding(.horizontal, padding)
                .fixedSize()
            let renderer = ImageRenderer(content: swiftUIView)
            renderer.proposedSize = ProposedViewSize(width: nil, height: 22)
            renderer.scale = scale
            var refCG: CGImage?
            appearance.performAsCurrentDrawingAppearance { refCG = renderer.cgImage }
            if let refCG {
                let refSize = NSSize(width: CGFloat(refCG.width) / scale, height: CGFloat(refCG.height) / scale)
                let refImg = NSImage(cgImage: refCG, size: refSize)
                let refRect = NSRect(x: sampleLeftX, y: rowBottomY + 42 - refSize.height / 2, width: refSize.width, height: refSize.height)
                refImg.draw(in: refRect)
                if badge.drawsAlert { MenuBarAlertBadge.draw(in: refRect, darkMode: isDark) }
                if badge.drawsHUD { MenuBarHUDBadge.draw(in: refRect, darkMode: isDark) }
            }

            if let newImg = MenuBarMetricImageRenderer.image(
                items: sevenMetricSample,
                layoutStyle: style,
                isDark: isDark,
                increaseContrast: false,
                scale: scale,
                horizontalPadding: padding,
                badge: badge,
                appearance: appearance
            ) {
                newImg.draw(in: NSRect(x: sampleLeftX, y: rowBottomY + 5, width: newImg.size.width, height: newImg.size.height))
            }
        }
        NSGraphicsContext.restoreGraphicsState()

        let png = try #require(sheetRep.representation(using: .png, properties: [:]))
        try png.write(to: outputDir.appendingPathComponent("metrics-compare.png"), options: .atomic)
    }
}
