import Foundation

nonisolated enum MonitorConstants {
    // MARK: - Severity Thresholds
    static let criticalThreshold = 88.0
    static let warningThreshold = 72.0
    static let storageCriticalThreshold = 95.0
    static let storageWarningThreshold = 85.0
    static let memoryFallbackCriticalThreshold = 92.0
    static let memoryFallbackWarningThreshold = 85.0
    static let fanCriticalRatio = 0.95
    static let fanWarningRatio = 0.85
    static let networkWarningThreshold = 85.0
    static let batteryCriticalThreshold = 10.0
    static let batteryWarningThreshold = 20.0

    // MARK: - Animation
    static let menuBarLoadChangeThreshold = 5.0
    // 临界阻尼按实际时间求解，约 0.6s 走完 95%，转向保留当前位置及速度。
    static let menuBarLoadMotionFrequency = 8.0
    static let menuBarLoadSmoothStopThreshold = 0.5
    static let menuBarLoadSmoothStopVelocity = 1.0
    // 小尺寸图标只在跨整数桶时发布；24Hz 是采样上限，稳定后停止。
    static let menuBarLoadSmoothFrameInterval = 1.0 / 24.0
    static let menuBarLoadLevelBoundaries = [25.0, 50.0, 78.0]
    static let menuBarCoreRecoveryMargin = 3.0

    // MARK: - Panel Dimensions
    static let panelMinWidth: Double = 300
    static let panelIdealWidth: Double = 340
    static let panelMaxWidth: Double = 460
    /// 顶层模块行头的统一高度，保证不同尾部控件不会改变卡片基线。
    /// 有意锁死:面板走固定字号排版,不随系统动态字体缩放,避免行高被撑破。
    static let panelRowHeaderHeight: CGFloat = 34
    /// 行头尾部可视化槽位:sparkline/进度条统一落在 56×18 盒内(细条居中),
    /// 与胶囊行(高 20)共用行头垂直中线,右缘视觉节奏一致。
    static let trailingSlotWidth: CGFloat = 56
    static let trailingSlotHeight: CGFloat = 18
    static let panelChartWidth: CGFloat = 72
    static let panelChartHeight: CGFloat = 24
    static let panelChartInset: CGFloat = 2
    static let rowCornerRadius = 10.0
    static let panelCornerRadius = 16.0
    static let classicCornerRadius = 14.0
    static let rowTintPlateau = 46.0
    static let rowTintFadeEnd = 128.0
    static let rowTintFaintOpacity = 0.02

    // MARK: - Panel Expansion
    // SwiftUI 弹簧参数:内容高度 / chevron / 滚动揭示等所有展开相关动画。
    // 弹簧在中断时保持当前速度重定向,不像 easeInOut 从零重启,
    // 快速连点展开/收起时内容平滑过渡、无重启顿挫。
    static let panelExpansionSpringResponse: TimeInterval = 0.32
    static let panelExpansionSpringDamping: Double = 0.82
    // 弹簧衰减到不可察觉的时间。采样推迟 / 校准 / 负载环暂停均以此为窗口,
    // 覆盖弹簧尾段微振,避免校准过早捕获中间态。
    static let panelExpansionSettleTime: TimeInterval = 0.50

    static let panelNativeMotionFrequency: Double = 20
    static let panelNativeMotionDuration: TimeInterval = 0.75
    static let panelNativeMotionSamplingRate: Double = 120
    static let panelNativeShadowInset: CGFloat = 20
    static let panelScrollFadeLength: CGFloat = 12

    // MARK: - Sampling
    static let sparklineMaxPoints = 24

    // MARK: - Compute Load Aggregation
    // softmax(归一化 LSE)锐度 k：越大越接近 max(突出瓶颈)，越小越接近均值。
    // 1/k≈12.5 ⇒ 子系统差距 >12 分时由瓶颈主导，<12 分时融合。
    static let computeLoadSoftmaxSharpness = 0.08
}
