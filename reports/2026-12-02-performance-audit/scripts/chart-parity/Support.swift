import SwiftUI

struct MonitorPanelTheme { let secondaryText: Color }
struct MonitorModule { let isPlaceholder: Bool; let pressureSamples: [Double]; let samples: [Double]; let fans: [FanInfo]? }
struct FanInfo { let maxRPM: Int; let currentRPM: Int }
enum MonitorKind { case cpu, gpu, fan, memory }
enum MonitorConstants {
    static let panelChartWidth: CGFloat = 72
    static let panelChartHeight: CGFloat = 24
    static let panelChartInset: CGFloat = 2
    static let sparklineMaxPoints = 24
}
