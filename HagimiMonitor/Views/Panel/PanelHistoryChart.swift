import SwiftUI

/// 主行历史图共用固定纵轴、时间槽与透明绘图区。
struct PanelHistoryChart: View {
    let samples: [Double]
    let tint: Color
    let theme: MonitorPanelTheme
    var scale = PanelChartScale()
    var referenceValue: Double? = nil
    var style: PanelHistoryChartStyle = .bars

    private static let plot = CGRect(x: 0, y: 0,
                                     width: MonitorConstants.panelChartWidth,
                                     height: MonitorConstants.panelChartHeight)
        .insetBy(dx: MonitorConstants.panelChartInset, dy: MonitorConstants.panelChartInset)
    private static let capacity = MonitorConstants.sparklineMaxPoints
    private static let step = plot.width / CGFloat(capacity)
    private static let guides = Path { path in
        path.move(to: CGPoint(x: plot.minX, y: plot.minY))
        path.addLine(to: CGPoint(x: plot.minX, y: plot.maxY))
        path.addLine(to: CGPoint(x: plot.maxX, y: plot.maxY))
    }

    var body: some View {
        ZStack {
            Self.guides.stroke(theme.secondaryText.opacity(0.42), lineWidth: 0.75)
            if let referenceValue, let fraction = scale.fraction(referenceValue) {
                reference(at: fraction).stroke(theme.secondaryText.opacity(0.24),
                                               style: StrokeStyle(lineWidth: 0.5, dash: [2, 2]))
            }
            switch style {
            case .bars: bars
            case .line: line
            }
        }
        .frame(width: MonitorConstants.panelChartWidth, height: MonitorConstants.panelChartHeight)
        .accessibilityHidden(true)
    }

    private func reference(at fraction: Double) -> Path {
        let y = Self.plot.maxY - Self.plot.height * fraction
        return Path { path in
            path.move(to: CGPoint(x: Self.plot.minX, y: y))
            path.addLine(to: CGPoint(x: Self.plot.maxX, y: y))
        }
    }

    private var bars: some View {
        let values = samples.suffix(Self.capacity)
        let start = Self.plot.maxX - Self.step * CGFloat(values.count)
        let width = max(0.5, Self.step - 0.8)
        var history = Path()
        var latest = Path()
        var zeros = Path()
        for (index, value) in values.enumerated() {
            guard let fraction = scale.fraction(value) else { continue }
            let x = start + CGFloat(index) * Self.step + 0.4
            if value == scale.lower {
                // 实测零值画短横；缺失值保留时间槽。
                zeros.move(to: CGPoint(x: x, y: Self.plot.maxY))
                zeros.addLine(to: CGPoint(x: x + width, y: Self.plot.maxY))
                continue
            }
            guard fraction > 0 else { continue }
            let height = Self.plot.height * fraction
            let rect = CGRect(x: x, y: Self.plot.maxY - height, width: width, height: height)
            if index == values.count - 1 {
                latest.addRoundedRect(in: rect, cornerSize: CGSize(width: 0.5, height: 0.5))
            } else {
                history.addRoundedRect(in: rect, cornerSize: CGSize(width: 0.5, height: 0.5))
            }
        }

        // 同样式的形状合并为一条路径，历史图直接进入 SwiftUI 的矢量图层。
        return ZStack {
            history.fill(tint.opacity(0.75))
            latest.fill(tint)
            zeros.stroke(tint.opacity(0.9), lineWidth: 1.25)
        }
    }

    private var line: some View {
        let segments = PanelChartReadings.lineSegments(samples, scale: scale)
        var strokes = Path()
        var markers = Path()
        for segment in segments {
            guard let first = segment.first else { continue }
            if segment.count == 1 {
                markers.addEllipse(in: marker(at: first, radius: 1))
            } else {
                strokes.move(to: point(at: first))
                for reading in segment.dropFirst() {
                    strokes.addLine(to: point(at: reading))
                }
            }
        }
        return ZStack {
            strokes.stroke(tint, style: StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round))
            markers.fill(tint)
            if let last = segments.last?.last, last.slot == Self.capacity - 1 {
                Path(ellipseIn: marker(at: last, radius: 1.25)).fill(tint)
            }
        }
    }

    private func point(at reading: PanelChartLinePoint) -> CGPoint {
        CGPoint(x: Self.plot.minX + (CGFloat(reading.slot) + 0.5) * Self.step,
                y: Self.plot.maxY - Self.plot.height * reading.fraction)
    }

    private func marker(at reading: PanelChartLinePoint, radius: CGFloat) -> CGRect {
        let center = point(at: reading)
        return CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
    }
}
