import SwiftUI

/// 成对读数共用标签、数值与几何，网络和电源行保持一致的高度和右缘对齐。
enum RowHeaderPillMetrics {
    static let width: CGFloat = 70
    /// 维持原有读数槽尺寸，确保不同模块的两列数值对齐。
    static let height: CGFloat = 30
    static let labelFont = NSFont.systemFont(ofSize: 10, weight: .regular)
    static let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium)
    static let enamelLabelFont = NSFont.systemFont(ofSize: 9.5, weight: .medium)
    static let enamelValueFont = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)
    static let horizontalPadding: CGFloat = 5
    static let valueWidth = width - 2 * horizontalPadding
    static let verticalPadding = (MonitorConstants.panelRowHeaderHeight - height) / 2
    /// 右缘与上下留白等距。
    static let trailingPadding = verticalPadding
    static let spacing: CGFloat = 6

    static func labelFont(for style: PanelStyle) -> NSFont {
        style == .enamel ? enamelLabelFont : labelFont
    }

    static func valueFont(for style: PanelStyle) -> NSFont {
        style == .enamel ? enamelValueFont : valueFont
    }
}

struct MetricLabelPill: View {
    let title: String
    let value: String
    let theme: MonitorPanelTheme

    var body: some View {
        VStack(spacing: 0) {
            Text(title)
                .font(Font(RowHeaderPillMetrics.labelFont(for: theme.palette.style)))
                .foregroundStyle(theme.captionText)
                .fixedSize()
            Text(value)
                .font(Font(RowHeaderPillMetrics.valueFont(for: theme.palette.style)))
                .foregroundStyle(theme.valueText)
                .fixedSize()
        }
        .padding(.horizontal, RowHeaderPillMetrics.horizontalPadding)
        .frame(width: RowHeaderPillMetrics.width, height: RowHeaderPillMetrics.height)
        .accessibilityElement(children: .combine)
    }
}

struct NetworkHeaderPills: View {
    let upload: String
    let download: String
    let theme: MonitorPanelTheme

    var body: some View {
        PairedHeaderReadings(theme: theme) {
            MetricLabelPill(title: String(localized: "panel.network.upload"), value: upload, theme: theme)
            MetricLabelPill(title: String(localized: "panel.network.download"), value: download, theme: theme)
        }
    }
}

/// 只有两列读数同时存在时才画中线，单个读数和设备图标保持完整。
struct PairedHeaderReadings<Content: View>: View {
    let theme: MonitorPanelTheme
    let divided: Bool
    let content: Content

    init(theme: MonitorPanelTheme, divided: Bool = true, @ViewBuilder content: () -> Content) {
        self.theme = theme
        self.divided = divided
        self.content = content()
    }

    var body: some View {
        HStack(spacing: RowHeaderPillMetrics.spacing) { content }
            .fixedSize(horizontal: true, vertical: false)
            .overlay {
                if divided {
                    Rectangle()
                        .fill(theme.captionText.opacity(0.22))
                        .frame(width: 0.5, height: MonitorConstants.trailingSlotHeight)
                        .allowsHitTesting(false)
                }
            }
    }
}
