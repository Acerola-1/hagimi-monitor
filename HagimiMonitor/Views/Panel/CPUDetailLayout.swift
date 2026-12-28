import SwiftUI

/// 核心簇按数量分配宽度，同时给较小的簇保留标题和百分比的空间。
/// 只依赖拓扑和父容器提议宽度，负载刷新不参与分列。
struct CPUClusterLayout: Layout {
    let counts: [Int]
    private let gap = MetricGridMetrics.rowSpacing

    func widths(in width: CGFloat) -> [CGFloat] {
        guard !counts.isEmpty else { return [] }
        let available = max(0, width - CGFloat(counts.count - 1) * gap)
        let minimum = min(available / CGFloat(counts.count), counts.count > 2 ? 72 : 96)
        let total = CGFloat(max(1, counts.reduce(0, +)))
        let desired = counts.map { max(0, available * CGFloat($0) / total - minimum) }
        let extra = desired.reduce(0, +)
        let remaining = available - minimum * CGFloat(counts.count)
        return desired.map { minimum + (extra > 0 ? $0 / extra * remaining : remaining / CGFloat(counts.count)) }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? CGFloat(MonitorConstants.panelMinWidth)
        let height = zip(subviews, widths(in: width)).map { view, column in
            view.sizeThatFits(ProposedViewSize(width: column, height: nil)).height
        }.max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (view, width) in zip(subviews, widths(in: bounds.width)) {
            view.place(at: CGPoint(x: x, y: bounds.minY),
                       proposal: ProposedViewSize(width: width, height: bounds.height))
            x += width + gap
        }
    }
}

struct CPUCluster: Identifiable {
    let kind: CPUCoreKind
    let cores: [CPUCoreLoad]
    let usage: Double?
    var id: CPUCoreKind { kind }
}

extension CPUCoreDetail {
    /// 按实际核数排布。某一簇暂时没有汇总读数时仍保留圆环和原始编号。
    var panelClusters: [CPUCluster] {
        let members = Dictionary(grouping: cores, by: \.kind)
        let readings = groups
        return [CPUCoreKind.superCore, .performance, .efficiency].compactMap { kind in
            guard let cores = members[kind] else { return nil }
            return CPUCluster(kind: kind, cores: cores.sorted { $0.index < $1.index },
                              usage: readings.first { $0.kind == kind }?.usage)
        }
    }

    /// 同样的总核数可能对应不同折行数，宿主测量缓存需区分每类核心的数量。
    var clusterKey: String {
        var counts = [0, 0, 0]
        for core in cores {
            switch core.kind {
            case .superCore: counts[0] += 1
            case .performance: counts[1] += 1
            case .efficiency: counts[2] += 1
            }
        }
        return "\(counts[0]):\(counts[1]):\(counts[2])"
    }
}

/// 采样保留三个原始字段，设置、排序和面板只使用一个整行标识。
nonisolated enum CPUUsageGroup {
    static let id = "usage-breakdown"
    static let ids = ["user", "system", "idle"]
    static let defaultOrder = ["core-split", id, "thermal-pressure", "uptime", "process-count"]

    static func settingID(for name: String) -> String {
        ids.contains(name) ? id : name
    }

    /// 旧顺序中最靠前的成员决定整组位置，其他指标的相对顺序不变。
    static func migratedOrder(_ order: [String]) -> [String] {
        var inserted = false
        return order.compactMap { name in
            guard settingID(for: name) == id else { return name }
            guard !inserted else { return nil }
            inserted = true
            return id
        }
    }

    static func readings(in metrics: [MonitorMetric]) -> [MonitorMetric] {
        ids.map { name in
            metrics.first { $0.name == name } ?? MonitorMetric(name: name, value: "—")
        }
    }

    static func fractions(_ values: [Double?]) -> [CGFloat]? {
        guard values.count == ids.count else { return nil }
        let valid = values.compactMap { $0 }.filter { (0...100).contains($0) }
        let total = valid.reduce(0, +)
        guard valid.count == values.count, total > 0 else { return nil }
        return valid.map { CGFloat($0 / total) }
    }
}

struct CPUUsageStrip: View {
    let metrics: [MonitorMetric]
    let theme: MonitorPanelTheme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func tint(_ id: String) -> Color {
        switch id {
        case "user": theme.palette.cpuUserTint
        case "system": theme.palette.cpuSystemTint
        default: theme.palette.cpuIdleTint
        }
    }

    var body: some View {
        VStack(spacing: MetricGridMetrics.gridRowGap) {
            GeometryReader { proxy in
                if let shares = CPUUsageGroup.fractions(metrics.map(\.numericValue)) {
                    HStack(spacing: 0) {
                        ForEach(metrics.indices, id: \.self) { i in
                            Rectangle().fill(tint(metrics[i].name))
                                .frame(width: proxy.size.width * shares[i])
                        }
                    }
                    .animation(isEnabled && !reduceMotion ? .easeOut(duration: 0.3) : nil, value: shares)
                } else {
                    Rectangle().fill(theme.trackFill)
                }
            }
            .frame(height: 5)
            .clipShape(Capsule())
            .accessibilityHidden(true)

            HStack(spacing: 0) {
                ForEach(metrics.indices, id: \.self) { i in
                    let metric = metrics[i]
                    let title = localizedMetricName(kind: .cpu, id: metric.name)
                    HStack(spacing: 4) {
                        Circle().fill(tint(metric.name)).frame(width: 5, height: 5)
                        Text(title).monitorPanelCaptionFont(.footnote).foregroundStyle(theme.secondaryText)
                        Text(localizedMetricValue(kind: .cpu, metric: metric))
                            .font(.subheadline.weight(.semibold)).monospacedDigit()
                            .foregroundStyle(theme.primaryText)
                    }
                    .frame(maxWidth: .infinity, alignment: i == 0 ? .leading : i == 1 ? .center : .trailing)
                }
            }
        }
        .padding(4)
    }
}
