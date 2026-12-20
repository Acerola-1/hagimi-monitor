import AppKit
import SwiftUI
import Testing
@testable import HagimiMonitorDirect

@MainActor
struct CPUDetailLayoutTests {
    @Test func singleOptionControlsAllThreeReadings() throws {
        let domain = "cpu-usage-switch-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let settings = MonitorSettings(defaults: defaults)
        let options = MonitorKind.cpu.availableMetrics.map(\.id)
        #expect(options.filter { $0 == CPUUsageGroup.id }.count == 1)
        #expect(Set(options).isDisjoint(with: CPUUsageGroup.ids))
        #expect(CPUUsageGroup.ids.allSatisfy { settings.isMetricEnabled($0, for: .cpu) })
        settings.setMetric(CPUUsageGroup.id, enabled: false, for: .cpu)
        let reopened = MonitorSettings(defaults: defaults)
        #expect(!reopened.isMetricEnabled(CPUUsageGroup.id, for: .cpu))
        #expect(CPUUsageGroup.ids.allSatisfy { !reopened.isMetricEnabled($0, for: .cpu) })
        #expect(reopened.isMetricEnabled("uptime", for: .cpu))
        reopened.resetMetrics(for: .cpu)
        #expect(CPUUsageGroup.ids.allSatisfy { reopened.isMetricEnabled($0, for: .cpu) })
    }

    @Test func legacySelectionsAndOrderMigrateTogether() throws {
        for old in [[], ["uptime"], ["user"], ["闲置"], ["System", "uptime"], ["system", "idle", "user"]] {
            let domain = "cpu-usage-legacy-\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: domain))
            defer { defaults.removePersistentDomain(forName: domain) }
            let key = "settings.enabledMetrics.cpu"
            let scope = PanelOrderScope.metrics(.cpu)
            defaults.set(old, forKey: key)
            defaults.set([scope.storageKey: ["core-split", "idle", "uptime", "system", "user", "process-count"],
                          "metrics.memory": ["used"]], forKey: "settings.panel.orders")
            for _ in 0..<2 {
                let settings = MonitorSettings(defaults: defaults)
                let enabled = old.contains { $0 != "uptime" }
                #expect(settings.isMetricEnabled(CPUUsageGroup.id, for: .cpu) == enabled)
                let stored = try #require(defaults.stringArray(forKey: key))
                #expect(Set(stored).isDisjoint(with: CPUUsageGroup.ids))
                #expect(stored.contains(CPUUsageGroup.id) == enabled)
                #expect(settings.panelOrders[scope.storageKey] == ["core-split", CPUUsageGroup.id, "uptime", "process-count"])
                #expect(settings.panelOrders["metrics.memory"] == ["used"])
            }
        }
    }

    @Test func usageStripMovesAsOneFullRow() throws {
        let domain = "cpu-usage-order-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let settings = MonitorSettings(defaults: defaults)
        let controller = PanelReorderController()
        let scope = PanelOrderScope.metrics(.cpu)
        let ids = ["core-split", CPUUsageGroup.id, "uptime"]
        for (i, id) in ids.enumerated() {
            controller.register(scope: scope, id: id, title: id, span: 2,
                                frame: CGRect(x: 0, y: i * 40, width: 300, height: 36))
        }
        #expect(controller.availableDirections(CPUUsageGroup.id, scope: scope, settings: settings) == [.up, .down])
        controller.move(CPUUsageGroup.id, scope: scope, direction: .up, settings: settings)
        #expect(settings.orderedPanelIDs(for: scope, available: ids) == [CPUUsageGroup.id, "core-split", "uptime"])
        controller.begin(scope: scope, id: CPUUsageGroup.id, location: CGPoint(x: 120, y: 45), settings: settings)
        controller.update(location: CGPoint(x: 120, y: 112))
        controller.finish(settings: settings)
        #expect(settings.orderedPanelIDs(for: scope, available: ids) == ["core-split", "uptime", CPUUsageGroup.id])
    }

    @Test func compositionKeepsAllLabelsWithMissingData() {
        let readings = CPUUsageGroup.readings(in: [
            MonitorMetric(name: "system", value: "12%", numericValue: 12),
            MonitorMetric(name: "idle", value: "66%", numericValue: 66)
        ])
        #expect(readings.map(\.name) == ["user", "system", "idle"])
        #expect(readings.map(\.value) == ["—", "12%", "66%"])
        #expect(CPUUsageGroup.fractions(readings.map(\.numericValue)) == nil)
        #expect(CPUUsageGroup.fractions([22, 12, 66]) == [0.22, 0.12, 0.66])
        #expect(CPUUsageGroup.fractions([.nan, 20, 80]) == nil)
        #expect(CPUUsageGroup.fractions([0, 0, 0]) == nil)
    }

    @Test func clusterWidthsCoverAvailableSpaceAndAllowWrapping() {
        for counts in [[10], [4, 6], [6, 2], [2, 4, 6], [8, 16, 8]] {
            for width: CGFloat in [268, 308, 428] {
                let widths = CPUClusterLayout(counts: counts).widths(in: width)
                let gaps = CGFloat(counts.count - 1) * MetricGridMetrics.rowSpacing
                #expect(abs(widths.reduce(0, +) + gaps - width) < 0.01)
                #expect(widths.allSatisfy { $0 >= (counts.count > 2 ? 72 : 96) })
            }
        }
    }

    @Test func clusterIdentityAndOrderDoNotDependOnReadings() {
        let cores = [
            CPUCoreLoad(index: 7, usage: 10, kind: .efficiency),
            CPUCoreLoad(index: 2, usage: 20, kind: .performance),
            CPUCoreLoad(index: 3, usage: 30, kind: .superCore),
            CPUCoreLoad(index: 1, usage: 30, kind: .performance)
        ]
        let detail = CPUCoreDetail(cores: cores, performanceUsage: 25, efficiencyUsage: nil, superUsage: 30)
        #expect(detail.panelClusters.map { $0.cores.map(\.index) } == [[3], [1, 2], [7]])
        #expect(detail.panelClusters.map(\.usage) == [30, 25, nil])
        #expect(detail.clusterKey == CPUCoreDetail(cores: cores.reversed(), performanceUsage: nil,
                                                   efficiencyUsage: 20).clusterKey)
        #expect(detail.clusterKey != CPUCoreDetail(cores: Array(repeating: cores[0], count: 4),
                                                   performanceUsage: nil, efficiencyUsage: 10).clusterKey)
    }

    @Test func performanceAndEfficiencyCoresStayVioletAndBlueInBothAppearances() throws {
        for scheme in [ColorScheme.light, .dark] {
            let palette = MonitorPalette(colorScheme: scheme)
            let p = try #require(NSColor(palette.performanceCoreTint).usingColorSpace(.sRGB))
            let e = try #require(NSColor(palette.efficiencyCoreTint).usingColorSpace(.sRGB))
            #expect(p.blueComponent > p.redComponent)
            #expect(p.redComponent > p.greenComponent)
            #expect(e.blueComponent > e.greenComponent)
            #expect(e.greenComponent > e.redComponent)
            #expect(e.greenComponent - e.redComponent > 0.20)
        }
    }
}
