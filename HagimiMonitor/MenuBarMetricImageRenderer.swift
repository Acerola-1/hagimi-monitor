import AppKit
import CoreText
import Foundation

/// 菜单栏指标模式纯 AppKit / CoreText 栅格化渲染器。
///
/// 替代 `SwiftUI.ImageRenderer`：后者在 macOS 上会拉起 Metal / RenderBox 离屏管线，
/// 常驻数十 MB 图形内存。这里直接复用 `MenuBarMetricWidthEngine` 的字体、宽度、
/// 单位拆分与间距常量，在 22pt 高的离屏位图上绘制图标、文字和角标，保持视觉与布局同源。
@MainActor
enum MenuBarMetricImageRenderer {
    static let canvasHeight: CGFloat = 22

    // 透明度叠加在标签颜色之上，保留外观自带的透明度，与 SwiftUI 的 opacity 一致。
    private static let iconOpacity: CGFloat = 0.78
    private static let textPrefixOpacity: CGFloat = 0.68
    private static let horizontalUnitOpacity: CGFloat = 0.75
    private static let compactLabelOpacity: CGFloat = 0.64
    private static let compactUnitOpacity: CGFloat = 0.72
    private static let compactVerticalSpacing: CGFloat = -0.5

    static func image(
        items: [MenuBarMetricItem],
        layoutStyle: MenuBarMetricLayoutStyle,
        isDark: Bool,
        increaseContrast: Bool,
        scale: CGFloat,
        horizontalPadding: CGFloat,
        badge: MenuBarBadgePresentation,
        appearance: NSAppearance
    ) -> NSImage? {
        let safeScale = max(1, scale)
        let pointWidth = totalPointWidth(
            items: items,
            layoutStyle: layoutStyle,
            horizontalPadding: horizontalPadding
        )
        let pixelsWide = max(1, Int(ceil(pointWidth * safeScale)))
        let pixelsHigh = max(1, Int(ceil(canvasHeight * safeScale)))

        return autoreleasepool {
            guard let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: pixelsWide,
                pixelsHigh: pixelsHigh,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            ) else {
                return nil
            }
            rep.size = NSSize(width: pointWidth, height: canvasHeight)

            guard let graphicsContext = NSGraphicsContext(bitmapImageRep: rep) else {
                return nil
            }

            let fullRect = NSRect(x: 0, y: 0, width: pointWidth, height: canvasHeight)
            let cgContext = graphicsContext.cgContext

            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = graphicsContext
            graphicsContext.imageInterpolation = .high

            appearance.performAsCurrentDrawingAppearance {
                NSColor.clear.setFill()
                fullRect.fill()

                let primaryColor = resolvedPrimaryColor(
                    isDark: isDark,
                    increaseContrast: increaseContrast
                )

                if !items.isEmpty {
                    switch layoutStyle {
                    case .icon:
                        drawHorizontalIcon(
                            items: items,
                            in: cgContext,
                            startX: horizontalPadding,
                            primaryColor: primaryColor
                        )
                    case .text:
                        drawHorizontalText(
                            items: items,
                            in: cgContext,
                            startX: horizontalPadding,
                            primaryColor: primaryColor
                        )
                    case .compact:
                        drawCompact(
                            items: items,
                            in: cgContext,
                            startX: horizontalPadding,
                            primaryColor: primaryColor
                        )
                    }
                }

                if badge.drawsAlert {
                    MenuBarAlertBadge.draw(in: fullRect, darkMode: isDark)
                }
                if badge.drawsHUD {
                    MenuBarHUDBadge.draw(in: fullRect, darkMode: isDark)
                }
            }

            NSGraphicsContext.restoreGraphicsState()

            guard let cgImage = rep.cgImage else { return nil }
            let image = NSImage(cgImage: cgImage, size: NSSize(width: pointWidth, height: canvasHeight))
            image.isTemplate = false
            return image
        }
    }

    static func totalPointWidth(
        items: [MenuBarMetricItem],
        layoutStyle: MenuBarMetricLayoutStyle,
        horizontalPadding: CGFloat
    ) -> CGFloat {
        guard !items.isEmpty else {
            return max(24, horizontalPadding * 2)
        }
        switch layoutStyle {
        case .icon, .text:
            let layout = MenuBarMetricWidthEngine.horizontalLayout(for: items, layout: layoutStyle)
            return layout.totalWidth + horizontalPadding * 2
        case .compact:
            let contentWidth = items.reduce(CGFloat(0)) {
                $0 + MenuBarMetricWidthEngine.compactCellWidth(for: $1.kind)
            } + CGFloat(max(items.count - 1, 0)) * MenuBarMetricWidthEngine.compactInterCellSpacing
            return contentWidth + horizontalPadding * 2
        }
    }

    private static func resolvedPrimaryColor(isDark: Bool, increaseContrast: Bool) -> NSColor {
        let base: NSColor = increaseContrast
            ? (isDark ? .white : .black)
            : .labelColor
        return base.usingColorSpace(.sRGB) ?? (isDark ? .white : .black)
    }

    private static func drawHorizontalIcon(
        items: [MenuBarMetricItem],
        in cgContext: CGContext,
        startX: CGFloat,
        primaryColor: NSColor
    ) {
        let layout = MenuBarMetricWidthEngine.horizontalLayout(for: items, layout: .icon)
        let baseConfig = NSImage.SymbolConfiguration(
            pointSize: MenuBarMetricWidthEngine.iconFontSize,
            weight: .medium
        )
        let symbolColor = primaryColor.withAlphaComponent(primaryColor.alphaComponent * iconOpacity)
        let baselineY = centeredBaselineY(for: MenuBarMetricWidthEngine.horizontalValueFont)
        var x = startX

        for item in items {
            let cellWidth = max(
                MenuBarMetricWidthEngine.naturalPairWidth(for: item, layout: .icon),
                MenuBarMetricWidthEngine.commonPairWidth(for: item.kind, layout: .icon)
            )
            var valueX = x
            if let baseSymbol = NSImage(systemSymbolName: item.kind.symbol, accessibilityDescription: nil),
               let symbol = baseSymbol.withSymbolConfiguration(baseConfig) {
                let symbolSize = symbol.size
                let symbolY = (canvasHeight - symbolSize.height) / 2
                let symbolRect = NSRect(x: x, y: symbolY, width: symbolSize.width, height: symbolSize.height)
                drawMonochromeSymbol(symbol, in: symbolRect, color: symbolColor, into: cgContext)
                valueX += symbolSize.width + MenuBarMetricWidthEngine.symbolSpacing
            }

            let valueLine = makeValueLine(
                for: item,
                digitFont: MenuBarMetricWidthEngine.horizontalValueFont,
                unitFont: MenuBarMetricWidthEngine.unitFont,
                primaryColor: primaryColor,
                unitOpacity: horizontalUnitOpacity
            )
            drawLine(valueLine, at: CGPoint(x: valueX, y: baselineY), in: cgContext)
            x += cellWidth + layout.gap
        }
    }

    private static func drawHorizontalText(
        items: [MenuBarMetricItem],
        in cgContext: CGContext,
        startX: CGFloat,
        primaryColor: NSColor
    ) {
        let layout = MenuBarMetricWidthEngine.horizontalLayout(for: items, layout: .text)
        let baselineY = centeredBaselineY(for: MenuBarMetricWidthEngine.horizontalValueFont)
        let prefixColor = primaryColor.withAlphaComponent(primaryColor.alphaComponent * textPrefixOpacity)
        var x = startX

        for item in items {
            let cellWidth = max(
                MenuBarMetricWidthEngine.naturalPairWidth(for: item, layout: .text),
                MenuBarMetricWidthEngine.commonPairWidth(for: item.kind, layout: .text)
            )
            let prefix = MenuBarMetricWidthEngine.textPrefix(for: item.kind)
            let prefixLine = makeTextLine(
                prefix,
                font: MenuBarMetricWidthEngine.horizontalTextPrefixFont,
                color: prefixColor
            )
            drawLine(prefixLine, at: CGPoint(x: x, y: baselineY), in: cgContext)
            let prefixAdvance = lineWidth(prefixLine)

            let valueLine = makeValueLine(
                for: item,
                digitFont: MenuBarMetricWidthEngine.horizontalValueFont,
                unitFont: MenuBarMetricWidthEngine.unitFont,
                primaryColor: primaryColor,
                unitOpacity: horizontalUnitOpacity
            )
            drawLine(
                valueLine,
                at: CGPoint(x: x + prefixAdvance + MenuBarMetricWidthEngine.symbolSpacing, y: baselineY),
                in: cgContext
            )
            x += cellWidth + layout.gap
        }
    }

    private static func drawCompact(
        items: [MenuBarMetricItem],
        in cgContext: CGContext,
        startX: CGFloat,
        primaryColor: NSColor
    ) {
        let labelColor = primaryColor.withAlphaComponent(primaryColor.alphaComponent * compactLabelOpacity)
        let labelBounds = fontBounds(MenuBarMetricWidthEngine.compactLabelFont)
        let valueBounds = fontBounds(MenuBarMetricWidthEngine.compactValueFont)
        let labelLineHeight = labelBounds.ascent + labelBounds.descent
        let valueLineHeight = valueBounds.ascent + valueBounds.descent
        let blockHeight = labelLineHeight + compactVerticalSpacing + valueLineHeight
        let blockBottom = (canvasHeight - blockHeight) / 2
        let valueBaselineY = blockBottom + valueBounds.descent
        let labelBaselineY = blockBottom + valueLineHeight + compactVerticalSpacing + labelBounds.descent

        var x = startX
        for item in items {
            let cellWidth = MenuBarMetricWidthEngine.compactCellWidth(for: item.kind)
            let labelLine = makeTextLine(
                MenuBarMetricWidthEngine.textPrefix(for: item.kind),
                font: MenuBarMetricWidthEngine.compactLabelFont,
                color: labelColor
            )
            let labelX = x + (cellWidth - lineWidth(labelLine)) / 2
            drawLine(labelLine, at: CGPoint(x: labelX, y: labelBaselineY), in: cgContext)

            let valueLine = makeValueLine(
                for: item,
                digitFont: MenuBarMetricWidthEngine.compactValueFont,
                unitFont: MenuBarMetricWidthEngine.compactUnitFont,
                primaryColor: primaryColor,
                unitOpacity: compactUnitOpacity
            )
            let valueX = x + (cellWidth - lineWidth(valueLine)) / 2
            drawLine(valueLine, at: CGPoint(x: valueX, y: valueBaselineY), in: cgContext)

            x += cellWidth + MenuBarMetricWidthEngine.compactInterCellSpacing
        }
    }

    private static func drawMonochromeSymbol(
        _ symbol: NSImage,
        in rect: NSRect,
        color: NSColor,
        into cgContext: CGContext
    ) {
        var proposed = NSRect(origin: .zero, size: rect.size)
        guard let mask = symbol.cgImage(forProposedRect: &proposed, context: nil, hints: nil) else {
            symbol.draw(in: rect, from: .zero, operation: .sourceOver, fraction: color.alphaComponent)
            return
        }
        // 使用单色蒙版着色，避免 paletteColors 把部分双层 SF Symbol 填充为实心块。
        cgContext.saveGState()
        cgContext.clip(to: rect, mask: mask)
        cgContext.setFillColor(color.cgColor)
        cgContext.fill(rect)
        cgContext.restoreGState()
    }

    private static func makeTextLine(_ string: String, font: NSFont, color: NSColor) -> CTLine {
        let attributed = NSAttributedString(
            string: string,
            attributes: [
                .font: font,
                .foregroundColor: color,
            ]
        )
        return CTLineCreateWithAttributedString(attributed)
    }

    private static func makeValueLine(
        for item: MenuBarMetricItem,
        digitFont: NSFont,
        unitFont: NSFont,
        primaryColor: NSColor,
        unitOpacity: CGFloat
    ) -> CTLine {
        let raw = MenuBarMetricWidthEngine.displayValue(for: item)
        let parts = MenuBarMetricWidthEngine.splitValueUnit(raw)
        let attributed = NSMutableAttributedString(
            string: parts.digits,
            attributes: [
                .font: digitFont,
                .foregroundColor: primaryColor,
            ]
        )
        if !parts.unit.isEmpty {
            attributed.append(NSAttributedString(
                string: parts.unit,
                attributes: [
                    .font: unitFont,
                    .foregroundColor: primaryColor.withAlphaComponent(primaryColor.alphaComponent * unitOpacity),
                ]
            ))
        }
        return CTLineCreateWithAttributedString(attributed)
    }

    private static func drawLine(_ line: CTLine, at point: CGPoint, in cgContext: CGContext) {
        cgContext.saveGState()
        cgContext.textMatrix = .identity
        cgContext.textPosition = point
        CTLineDraw(line, cgContext)
        cgContext.restoreGState()
    }

    private static func lineWidth(_ line: CTLine) -> CGFloat {
        CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }

    private static func fontBounds(_ font: NSFont) -> (ascent: CGFloat, descent: CGFloat) {
        let ctFont = font as CTFont
        return (CTFontGetAscent(ctFont), CTFontGetDescent(ctFont))
    }

    private static func centeredBaselineY(for font: NSFont) -> CGFloat {
        let bounds = fontBounds(font)
        return (canvasHeight - (bounds.ascent + bounds.descent)) / 2 + bounds.descent
    }
}
